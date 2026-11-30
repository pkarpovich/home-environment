#!/usr/bin/env bash
# Install the host's Alloy config from the repo and reload the service.
#
#   sudo ./alloy/install.sh alpha
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
host="${1:?usage: $0 <host>}"
src="$here/hosts/$host/config.alloy"

if [ "$(id -u)" -ne 0 ]; then
    echo "run as root (sudo $0 $host)" >&2
    exit 1
fi

alloy fmt "$src" >/dev/null
install -o root -g alloy -m 640 "$src" /etc/alloy/config.alloy
systemctl reload alloy
sleep 3
systemctl is-active alloy
