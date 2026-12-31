#!/usr/bin/env bash
# Create the AWS side of Study 1 (all four schemes, one region): a VPC, a security
# group and seven EC2 instances with their data volumes. Run it on your own machine
# with the AWS CLI signed in. THE INSTANCES COST MONEY until stopped or terminated.
#
#   KEY_NAME=<ec2 key pair> create-instances.sh            print the commands; nothing is created
#   KEY_NAME=<ec2 key pair> create-instances.sh --create   run them
#
# Optional: AWS_REGION (ap-southeast-1), AZ (<region>a), SSH_CIDR (your public IP/32).
# The key pair must already exist in that region:
#   aws ec2 create-key-pair --region ap-southeast-1 --key-name fair --query KeyMaterial --output text > ~/.ssh/fair.pem
# Re-running after a partial failure skips what already exists.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REGION="${AWS_REGION:-ap-southeast-1}"
AZ="${AZ:-${REGION}a}"
NAME=fair
create=0
case "${1:-}" in
--create) create=1 ;;
"") ;;
*) sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d;s/^# \{0,1\}//' >&2; exit 2 ;;
esac
: "${KEY_NAME:?set KEY_NAME to an existing EC2 key pair in $REGION}"

# name  private-ip  type  boot-GB  data-GB(0 = none)  arch
INSTANCES="
hmfaudit          10.148.0.12 m7g.large  20 20 arm64
evseb             10.148.0.13 m7g.large  20 20 arm64
dhtbacked         10.148.0.14 m7g.large  20 20 arm64
blas              10.148.0.15 m7g.large  20 20 arm64
cloudprovider     10.148.0.16 m7g.large  20 60 arm64
blockchainanchor  10.148.0.17 t3.medium  20 0  amd64
runner            10.148.0.18 m7g.xlarge 80 0  arm64
"
RUNNER_IP=10.148.0.18
# Every data volume gets the same provisioned performance (the gp3 defaults, stated here).
DATA_IOPS=3000
DATA_MBPS=125

user_data="$here/mount-data-disk.sh"
command -v cygpath >/dev/null 2>&1 && user_data="$(cygpath -m "$user_data")"

if [[ $create == 0 ]]; then
    echo "Region $REGION, zone $AZ. Would create: one VPC 10.148.0.0/24, one security group, and:"
    echo "$INSTANCES" | awk 'NF {printf "  %-17s %-12s %-11s boot %s GB, data %s GB\n", $1, $2, $3, $4, $5}'
    echo "(nothing was created; add --create)"
    exit 0
fi

aws() { command aws --region "$REGION" "$@"; }
# first <command...>: the command's output, or nothing when AWS answers "None".
first() { local out; out="$("$@")"; [[ "$out" == None ]] || printf '%s' "$out"; }
tag() { echo "ResourceType=$1,Tags=[{Key=Name,Value=$2},{Key=project,Value=$NAME}]"; }

for type in m7g.large m7g.xlarge t3.medium; do
    offered="$(first aws ec2 describe-instance-type-offerings --location-type availability-zone \
        --filters "Name=location,Values=$AZ" "Name=instance-type,Values=$type" \
        --query 'InstanceTypeOfferings[0].InstanceType' --output text)"
    [[ -n "$offered" ]] || { echo "error: $type is not offered in $AZ; choose another AZ" >&2; exit 1; }
done

# An instance type has its own disk limit, which can be lower than the volume's. Record both.
echo "EBS limits per instance type (baseline is sustained; maximum is a time-limited burst):"
aws ec2 describe-instance-types --instance-types m7g.large m7g.xlarge t3.medium --output table \
    --query 'InstanceTypes[].{type:InstanceType,baseline_MBps:EbsInfo.EbsOptimizedInfo.BaselineThroughputInMBps,baseline_IOPS:EbsInfo.EbsOptimizedInfo.BaselineIops,max_MBps:EbsInfo.EbsOptimizedInfo.MaximumThroughputInMBps,max_IOPS:EbsInfo.EbsOptimizedInfo.MaximumIops}'
echo "data volumes: gp3, $DATA_IOPS IOPS, $DATA_MBPS MB/s"

SSH_CIDR="${SSH_CIDR:-$(curl -fsS https://checkip.amazonaws.com)/32}"

vpc="$(first aws ec2 describe-vpcs --filters "Name=tag:Name,Values=$NAME-vpc" --query 'Vpcs[0].VpcId' --output text)"
if [[ -z "$vpc" ]]; then
    vpc="$(aws ec2 create-vpc --cidr-block 10.148.0.0/24 --tag-specifications "$(tag vpc $NAME-vpc)" \
        --query Vpc.VpcId --output text)"
    aws ec2 wait vpc-available --vpc-ids "$vpc"
    subnet="$(aws ec2 create-subnet --vpc-id "$vpc" --cidr-block 10.148.0.0/24 --availability-zone "$AZ" \
        --tag-specifications "$(tag subnet $NAME-subnet)" --query Subnet.SubnetId --output text)"
    aws ec2 modify-subnet-attribute --subnet-id "$subnet" --map-public-ip-on-launch
    igw="$(aws ec2 create-internet-gateway --tag-specifications "$(tag internet-gateway $NAME-igw)" \
        --query InternetGateway.InternetGatewayId --output text)"
    aws ec2 attach-internet-gateway --internet-gateway-id "$igw" --vpc-id "$vpc"
    routes="$(aws ec2 describe-route-tables --filters "Name=vpc-id,Values=$vpc" \
        --query 'RouteTables[0].RouteTableId' --output text)"
    aws ec2 create-route --route-table-id "$routes" --destination-cidr-block 0.0.0.0/0 --gateway-id "$igw" >/dev/null
fi
subnet="$(aws ec2 describe-subnets --filters "Name=vpc-id,Values=$vpc" --query 'Subnets[0].SubnetId' --output text)"

group="$(first aws ec2 describe-security-groups --filters "Name=vpc-id,Values=$vpc" "Name=group-name,Values=$NAME-sg" \
    --query 'SecurityGroups[0].GroupId' --output text)"
if [[ -z "$group" ]]; then
    group="$(aws ec2 create-security-group --group-name "$NAME-sg" --description "fair benchmark" --vpc-id "$vpc" \
        --query GroupId --output text)"
    aws ec2 authorize-security-group-ingress --group-id "$group" --protocol tcp --port 22 --cidr "$SSH_CIDR" >/dev/null
    # Only the runner may reach the databases and the anchor.
    for port in 9042 5432 8545; do
        aws ec2 authorize-security-group-ingress --group-id "$group" --protocol tcp --port "$port" \
            --cidr "$RUNNER_IP/32" >/dev/null
    done
fi

ami() { aws ssm get-parameter --query Parameter.Value --output text \
    --name "/aws/service/canonical/ubuntu/server/24.04/stable/current/$1/hvm/ebs-gp3/ami-id"; }

while read -r host ip type boot data arch; do
    [[ -n "$host" ]] || continue
    existing="$(first aws ec2 describe-instances --filters "Name=tag:Name,Values=$NAME-$host" \
        "Name=instance-state-name,Values=pending,running,stopping,stopped" \
        --query 'Reservations[0].Instances[0].InstanceId' --output text)"
    if [[ -n "$existing" ]]; then
        echo "exists: $host"
        continue
    fi
    disks="[{\"DeviceName\":\"/dev/sda1\",\"Ebs\":{\"VolumeSize\":$boot,\"VolumeType\":\"gp3\"}}"
    extra=()
    if ((data > 0)); then
        disks+=",{\"DeviceName\":\"/dev/sdf\",\"Ebs\":{\"VolumeSize\":$data,\"VolumeType\":\"gp3\",\"Iops\":$DATA_IOPS,\"Throughput\":$DATA_MBPS}}"
        extra=(--user-data "file://$user_data")
    fi
    disks+="]"
    aws ec2 run-instances --image-id "$(ami "$arch")" --instance-type "$type" --key-name "$KEY_NAME" \
        --subnet-id "$subnet" --security-group-ids "$group" --private-ip-address "$ip" \
        --block-device-mappings "$disks" --tag-specifications "$(tag instance "$NAME-$host")" \
        "${extra[@]}" --query 'Instances[0].InstanceId' --output text </dev/null
done <<<"$INSTANCES"

aws ec2 describe-instances --filters "Name=tag:project,Values=$NAME" "Name=instance-state-name,Values=pending,running" \
    --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,PrivateIpAddress,PublicIpAddress]' --output table
echo "SSH as: ssh -i <key>.pem ubuntu@<public ip>"
echo "Stop them when idle: aws ec2 stop-instances --region $REGION --instance-ids ..."
