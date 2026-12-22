#!/bin/bash
# Build as you, install as root. Run without sudo.
set -euo pipefail
PATH=$PATH:/usr/sbin:/sbin
cd "$(dirname "$(realpath "$0")")"
for c in python3 qemu-img qemu-nbd findfs curl gcc make autoconf automake libtoolize pkg-config; do
  command -v "$c" >/dev/null || { echo "missing: $c"; exit 1; }
done
modinfo nbd >/dev/null 2>&1 || { echo "missing: nbd kernel module"; exit 1; }
[[ -x build/ntfsck ]] || scripts/build-checker.sh build/ntfsck
[[ $EUID = 0 ]] && sudo=() || sudo=(sudo)
"${sudo[@]}" bash -euc '
  install -Dm755 build/ntfsck /usr/local/lib/ntfs-doctor/ntfsck
  install -Dm755 bin/ntfs-doctor /usr/local/bin/ntfs-doctor
  install -Dm644 -t /etc/systemd/system systemd/ntfs-doctor.service systemd/ntfs-doctor.timer systemd/ntfs-doctor-record.service
  [[ -e /etc/ntfs-doctor.conf ]] || install -Dm644 ntfs-doctor.conf /etc/ntfs-doctor.conf
  /usr/local/bin/ntfs-doctor setup
  systemctl enable ntfs-doctor.timer
  systemctl enable --now ntfs-doctor-record.service'
echo "Installed. Try: sudo ntfs-doctor status"
