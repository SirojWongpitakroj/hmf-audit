#!/usr/bin/env bash
# Startup script of a database VM: formats the attached data disk on first boot
# and mounts it at /var/lib/fair-data. An already formatted disk is never
# reformatted.
set -euo pipefail
disk=/dev/disk/by-id/google-fair-data
[[ -b "$disk" ]] || exit 0
blkid "$disk" >/dev/null 2>&1 || mkfs.ext4 -q "$disk"
mkdir -p /var/lib/fair-data
grep -q "^$disk " /etc/fstab || echo "$disk /var/lib/fair-data ext4 defaults,nofail 0 2" >>/etc/fstab
mountpoint -q /var/lib/fair-data || mount /var/lib/fair-data
