#!/usr/bin/env bash
# Create the seven VMs, their data disks and the firewall rule of
# systems/cloud/README.md in the active Google Cloud project. Run it on your own
# machine with gcloud signed in. THE VMS COST MONEY until stopped or deleted.
#
#   create-vms.sh            print the commands; nothing is created
#   create-vms.sh --create   run them (an existing VM or rule is left as it is)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ZONE="${ZONE:-asia-southeast1-c}"
NETWORK="${NETWORK:-default}"
create=0
case "${1:-}" in
--create) create=1 ;;
"") ;;
*) sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac

run() {
    if [[ $create == 1 ]]; then "$@"; else printf '%q ' "$@"; echo; fi
}
exists() { [[ $create == 1 ]] && gcloud compute "$@" >/dev/null 2>&1; }

startup="$here/mount-data-disk.sh"
command -v cygpath >/dev/null 2>&1 && startup="$(cygpath -m "$startup")"

# vm <name> <internal ip> <machine type> <image family> <boot disk GB> [data disk GB]
vm() {
    local name="$1" ip="$2" type="$3" image="$4" boot="$5" data="${6:-}"
    if exists instances describe "$name" --zone "$ZONE"; then
        echo "exists: $name"
        return
    fi
    local args=(compute instances create "$name" --zone "$ZONE" --machine-type "$type"
        --network "$NETWORK" --private-network-ip "$ip" --tags "fair-vm"
        --image-family "$image" --image-project debian-cloud --boot-disk-size "${boot}GB")
    if [[ -n "$data" ]]; then
        args+=(--create-disk "name=$name-data,device-name=fair-data,size=${data}GB,type=pd-ssd,auto-delete=yes"
            --metadata-from-file "startup-script=$startup")
    fi
    run gcloud "${args[@]}"
}

#  name             internal ip  type            image            boot data
vm hmfaudit         10.148.0.2   t2a-standard-2  debian-13-arm64  20   20
vm evseb            10.148.0.3   t2a-standard-2  debian-13-arm64  20   20
vm dhtbacked        10.148.0.4   t2a-standard-2  debian-13-arm64  20   20
vm blas             10.148.0.5   t2a-standard-2  debian-13-arm64  20   20
vm cloudprovider    10.148.0.6   t2a-standard-2  debian-13-arm64  20   60
vm blockchainanchor 10.148.0.7   e2-medium       debian-13        20
# The runner builds the dataset itself (12 GB combined file plus two 3.4 GB subsets).
vm runner           10.148.0.8   t2a-standard-4  debian-13-arm64  80

# Only the runner may reach the databases and the anchor.
if exists firewall-rules describe fair-runner-to-stores; then
    echo "exists: firewall rule fair-runner-to-stores"
else
    run gcloud compute firewall-rules create fair-runner-to-stores --network "$NETWORK" \
        --direction INGRESS --source-ranges 10.148.0.8/32 --target-tags fair-vm \
        --allow tcp:9042,tcp:5432,tcp:8545
fi
[[ $create == 1 ]] || echo "(nothing was created; add --create to run these)"
