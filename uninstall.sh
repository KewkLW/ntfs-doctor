#!/bin/bash
# Leaves /etc/ntfs-doctor.conf and /var/lib/ntfs-doctor (logs and undo data) in place.
set -euo pipefail
sudo bash -euc '
  systemctl disable --now ntfs-doctor.timer ntfs-doctor-record.service || true
  systemctl stop ntfs-doctor.service || true
  rm -f /etc/systemd/system/ntfs-doctor.timer /etc/systemd/system/ntfs-doctor{,-record}.service /etc/systemd/system/ntfs-doctor{,-record}.service.d/mounts.conf
  rmdir /etc/systemd/system/ntfs-doctor{,-record}.service.d 2>/dev/null || true
  rm -f /usr/local/bin/ntfs-doctor /usr/local/lib/ntfs-doctor/ntfsck
  rmdir /usr/local/lib/ntfs-doctor || true
  systemctl daemon-reload'
