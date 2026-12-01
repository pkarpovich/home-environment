#!/bin/sh
# usage: install.sh [mount point]   (default /mnt/nas)
set -eu

kit_dir="$(dirname "$(readlink -f "$0")")"
dropin=/etc/systemd/system/nas-recover.service.d

ln -sf "$kit_dir/nas-recover.sh" /usr/local/bin/nas-recover
cp "$kit_dir/systemd/nas-recover.service" /etc/systemd/system/
cp "$kit_dir/systemd/nas-recover.timer" /etc/systemd/system/
if [ -n "${1:-}" ]; then
    mkdir -p "$dropin"
    printf '[Service]\nEnvironment=MOUNT_POINT=%s\n' "$1" >"$dropin/mount-point.conf"
else
    rm -f "$dropin/mount-point.conf"
fi
systemctl daemon-reload
systemctl enable --now nas-recover.timer
