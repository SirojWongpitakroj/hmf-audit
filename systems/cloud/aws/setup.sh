#!/usr/bin/env bash
# Set up one AWS instance for its role. Run it ON the instance, from a clone of
# this repository:
#
#   CLOUD_PG_PASSWORD=<letters and digits> bash systems/cloud/aws/setup.sh <role>
#
# Roles: hmfaudit evseb dhtbacked blas cloudprovider blockchainanchor runner.
# Use the same password on every instance; without the variable it is asked for.
# It is written to the git-ignored systems/cloud/cloud.env and never printed.
set -euo pipefail

cloud="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
role="${1:-}"
case "$role" in
hmfaudit) step=(cassandra-vm.sh hmf) ;;
evseb) step=(cassandra-vm.sh evseb) ;;
dhtbacked) step=(cassandra-vm.sh dht) ;;
blas) step=(postgres-vm.sh blas) ;;
cloudprovider) step=(postgres-vm.sh shared) ;;
blockchainanchor) step=(anchor-vm.sh) ;;
runner) step=(runner-vm.sh) ;;
*) sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d;s/^# \{0,1\}//' >&2; exit 2 ;;
esac

if [[ ! -f "$cloud/cloud.env" ]]; then
    password="${CLOUD_PG_PASSWORD:-}"
    [[ -n "$password" ]] || read -rsp "database password (letters and digits): " password
    echo
    [[ "$password" =~ ^[A-Za-z0-9]+$ ]] || { echo "error: the password must be letters and digits only" >&2; exit 1; }
    (umask 077; sed "s/^CLOUD_PG_PASSWORD=.*/CLOUD_PG_PASSWORD=$password/" "$cloud/aws/cloud.env.aws" >"$cloud/cloud.env")
fi

# Use a separate data volume if one is attached; otherwise the data stays on the
# boot volume (provisioning then warns, and the run should say so).
case "$role" in
hmfaudit | evseb | dhtbacked | blas | cloudprovider)
    mountpoint -q /var/lib/fair-data || sudo bash "$cloud/aws/mount-data-disk.sh" \
        || echo "no separate data volume: using the boot volume" >&2 ;;
esac
exec bash "$cloud/provision/${step[0]}" "${step[@]:1}"
