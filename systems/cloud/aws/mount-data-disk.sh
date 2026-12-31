#!/usr/bin/env bash
# First-boot script of a database instance: mounts the attached data volume at
# /var/lib/fair-data, formatting it only if it has no filesystem. On Nitro
# instances the volume appears as an NVMe disk whose name is not fixed, so it is
# found as the one disk with no partitions.
set -euo pipefail
target=/var/lib/fair-data
mountpoint -q "$target" && exit 0
for ((i = 0; i < 30; i++)); do
    for disk in /dev/nvme?n1; do
        [[ -b "$disk" ]] || continue
        (($(lsblk -nro NAME "$disk" | wc -l) == 1)) || continue # has partitions: the boot disk
        blkid "$disk" >/dev/null 2>&1 || mkfs.ext4 -q "$disk"
        uuid="$(blkid -s UUID -o value "$disk")"
        mkdir -p "$target"
        grep -q "UUID=$uuid " /etc/fstab || echo "UUID=$uuid $target ext4 defaults,nofail 0 2" >>/etc/fstab
        mount "$target"
        exit 0
    done
    sleep 2
done
echo "no data volume found" >&2
exit 1
