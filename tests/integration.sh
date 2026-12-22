#!/bin/bash
# Root test on throwaway loop images. Never touches a real drive, apart from read-only Windows hibernation checks.
# usage: sudo MKNTFS=/path/to/mkntfs CHECKER=/path/to/ntfsck tests/integration.sh
set -uo pipefail
here=$(dirname "$(realpath "$0")")/..
mk=$(realpath "${MKNTFS:-$(command -v mkntfs)}"); export NTFS_DOCTOR_CHECKER=$(realpath "${CHECKER:-$here/build/ntfsck}")
T=$(mktemp -d); mkdir "$T/m"; export NTFS_DOCTOR_STATE=$T/state NTFS_DOCTOR_CONF=$T/none
fails=0; L=; H=
cleanup(){ mountpoint -q "$T/m" && umount "$T/m"; for l in $L $H; do losetup -d "$l"; done 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT
ok(){ if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails+1)); [ -f "$T/out" ] && sed 's/^/     /' "$T/out"; fi; }
attach(){ L=$(losetup -f --show "$1"); udevadm settle; }
detach(){ losetup -d "$L"; L=; udevadm settle; }
hash(){ sha256sum < "$1"; }
doctor(){ python3 -I "$here/bin/ntfs-doctor" "$@" >"$T/out" 2>&1; }

truncate -s 256M "$T/clean.img"; attach "$T/clean.img"
"$mk" -q -F -L "nd test $$" "$L" >/dev/null 2>&1 || { echo "mkntfs failed"; exit 2; }
mount -t ntfs3 "$L" "$T/m"; mkdir "$T/m/dir"; for i in $(seq 200); do echo "file $i" >"$T/m/dir/$i.txt"; done; umount "$T/m"
h=$(hash "$T/clean.img"); doctor repair "$L"; rc=$?
ok "clean volume is left alone" '[ $rc = 0 ] && [ "$h" = "$(hash "$T/clean.img")" ]'
# A power cut: ntfs3 clears the in-use flag on every filesystem sync, so change something after the last one
# and flush only the block device before copying the disk.
mount -t ntfs3 "$L" "$T/m"; echo late >"$T/m/late.txt"; sync -f "$T/m/late.txt"; rm "$T/m/dir/200.txt"; sync "$L"
cp "$T/clean.img" "$T/crash.img"; umount "$T/m"; detach

cp "$T/crash.img" "$T/a.img"; h=$(hash "$T/a.img"); attach "$T/a.img"
ok "kernel refuses the crashed volume" '! mount -t ntfs3 "$L" "$T/m" 2>/dev/null'
doctor check "$L"; rc=$?
ok "check reports an unclean unmount and writes nothing" '[ $rc = 1 ] && grep -q "^unclean-unmount" "$T/out" && [ "$h" = "$(hash "$T/a.img")" ]'
doctor repair "$L"; rc=$?; sync "$L"
ok "repair writes only the two \$Volume records" 'n=$(cmp -l "$T/crash.img" "$T/a.img" | awk "{print int((\$1-1)/1024)}" | sort -u | wc -l); [ "$n" -ge 1 ] && [ "$n" -le 2 ]'
ok "repair succeeds" '[ $rc = 0 ] && grep -q "^repaired" "$T/out"'
ok "volume mounts read-write with its files" 'mount -t ntfs3 "$L" "$T/m" && [ "$(ls "$T/m/dir" | wc -l)" -ge 199 ] && [ "$(cat "$T/m/dir/77.txt")" = "file 77" ] && [ "$(cat "$T/m/late.txt")" = late ] && touch "$T/m/new"'
umount "$T/m"; detach

cp "$T/crash.img" "$T/u.img"; attach "$T/u.img"; rm -rf "$T/state"; doctor repair "$L"; detach
python3 -I - "$T" <<'P'
import glob,json,sys
u=glob.glob(sys.argv[1]+'/state/*/undo.json')[0]
with open(sys.argv[1]+'/u.img','r+b') as f:
    for r in json.load(open(u))['regions']:
        f.seek(r['offset']); f.write(open(u.replace('undo.json',r['file']),'rb').read())
P
ok "saved bytes undo the repair exactly" '[ "$(hash "$T/u.img")" = "$(hash "$T/crash.img")" ]'

damage(){ # name, python expression editing d (bytearray) with mft/mirr byte offsets
  cp "$T/crash.img" "$T/d.img"
  python3 -I - "$T/d.img" "$2" <<'P'
import struct,sys
d=bytearray(open(sys.argv[1],'rb').read()); bps,spc=struct.unpack_from('<HB',d,11); mft,mirr=(x*bps*spc for x in struct.unpack_from('<QQ',d,48))
exec(sys.argv[2]); open(sys.argv[1],'wb').write(d)
P
  h=$(hash "$T/d.img"); attach "$T/d.img"; doctor repair "$L"; rc=$?
  why=${3:?}; ok "$1" '[ $rc = 1 ] && grep -q "^review: .*$why" "$T/out" && [ "$h" = "$(hash "$T/d.img")" ]'; detach; }
damage "damaged file record is refused, nothing written" 'd[mft+70*1024:mft+70*1024+4]=b"XXXX"' "full scan found"
damage "damaged backup file table is refused, nothing written" 'd[mirr+1024+200]^=0xff' "backup file table differs"
damage "torn system record is refused, nothing written" 'd[mft+3*1024+510]^=0xff' "torn record"
damage "damaged subfolder index is refused, nothing written" 'i=0
while not (d[i:i+4]==b"INDX" and "150.txt".encode("utf-16le") in d[i:i+4096]): i+=4096
d[i:i+4]=b"BAAD"' "full scan found"

# Windows journals, which ntfsck -n does not check. First one with an open client, then one closed properly.
journal='p=bytearray(4096); p[0:4]=b"RSTR"; struct.pack_into("<HH",p,4,30,9); struct.pack_into("<IIH",p,16,4096,4096,48); struct.pack_into("<QHHHH",p,48,99,1,0xffff,CLIENT,0); p[30:32]=b"\1\0"
for i in range(1,9): p[i*512-2:i*512]=b"\1\0"
r=mft+2*1024; a=r+struct.unpack_from("<H",d,r+20)[0]
while struct.unpack_from("<I",d,a)[0]!=0x80: a+=struct.unpack_from("<I",d,a+4)[0]
a+=struct.unpack_from("<H",d,a+32)[0]; n=d[a]&15; i=int.from_bytes(d[a+1+n:a+1+n+(d[a]>>4)],"little")*bps*spc
assert d[i:i+8192]==b"\xff"*8192; d[i:i+4096]=p; d[i+4096:i+8192]=p'
damage "pending Windows journal is refused, nothing written" "${journal/CLIENT/0}" "journal has unfinished"
v2=${journal/CLIENT/0xffff}; damage "fast startup (2.0) journal is refused, nothing written" "${v2/4096,4096,48)/4096,4096,48); struct.pack_into(\"<h\",p,28,2)}" "fast startup"
damage "pending journal, second image for the next check" "${journal/CLIENT/0}" "journal"
attach "$T/d.img"; python3 -I - "$T/d.img" "${journal/CLIENT/0xffff}" <<'P'
import struct,sys
d=bytearray(open(sys.argv[1],'rb').read()); bps,spc=struct.unpack_from('<HB',d,11); mft=struct.unpack_from('<Q',d,48)[0]*bps*spc
exec(sys.argv[2].replace('assert d[i:i+8192]==b"\\xff"*8192','assert d[i:i+4]==b"RSTR"')); open(sys.argv[1],'r+b').write(d)
P
doctor check "$L"; rc=$?
ok "properly closed Windows journal is accepted" 'grep -q "^unclean-unmount" "$T/out"'
detach

# Interrupted mid-scan: a stand-in checker that hangs, printing bytes that are not UTF-8.
printf '#!/bin/bash\nprintf "\\xff\\xfe damaged name\\n"; [ -e %q ] && exec sleep 20\nexit 0\n' "$T/hang" >"$T/slow"; chmod +x "$T/slow"; touch "$T/hang"
cp "$T/crash.img" "$T/s.img"; h=$(hash "$T/s.img"); attach "$T/s.img"; uuid=$(blkid -p -s UUID -o value "$L")
NTFS_DOCTOR_CHECKER=$T/slow python3 -I "$here/bin/ntfs-doctor" repair "$L" >"$T/out" 2>&1 & pid=$!
for i in $(seq 100); do pgrep -f "^sleep 20" >/dev/null && break; sleep 0.1; done; udevadm settle
nbd=$(lsblk -dpno NAME,SIZE | awk '/nbd/ && $2!="0B"{print $1; exit}')
ok "overlay cannot be mounted or found by UUID" '[ -n "$nbd" ] && ! mount -t ntfs3 "$nbd" "$T/m" 2>/dev/null && [ "$(readlink -f "/dev/disk/by-uuid/$uuid")" != "$nbd" ]'
ok "real drive cannot be mounted during a rehearsal" '! mount -t ntfs3 -o ro "$L" "$T/m" 2>/dev/null'
kill -TERM $pid; wait $pid; rc=$?; sync
ok "SIGTERM cleans up and leaves the drive writable" '[ $rc != 0 ] && [ "$(blockdev --getro "$L")" = 0 ] && [ "$(cat /sys/class/block/${nbd#/dev/}/size)" = 0 ] && [ ! -e /run/udev/rules.d/59-ntfs-doctor.rules ] && [ "$h" = "$(hash "$T/s.img")" ]'
rm "$T/hang"; NTFS_DOCTOR_CHECKER=$T/slow doctor repair "$L"; rc=$?
ok "unreadable scan output counts as damage" '[ $rc = 1 ] && grep -q "^review" "$T/out" && [ "$h" = "$(hash "$T/s.img")" ]'
# A checker that passes the rehearsal but breaks after the real write.
printf '#!/bin/bash\n[ -e %q ] && exit 9; touch %q; exec %q "$@"\n' "$T/ran" "$T/ran" "$NTFS_DOCTOR_CHECKER" >"$T/breaks"; chmod +x "$T/breaks"
cp "$T/crash.img" "$T/f.img"; F=$(losetup -f --show "$T/f.img"); printf '[ntfs-doctor]\ndevices = %s\n' "$F" >"$T/fconf"; : >"$T/fstab0"
NTFS_DOCTOR_CHECKER=$T/breaks NTFS_DOCTOR_CONF=$T/fconf NTFS_DOCTOR_FSTAB=$T/fstab0 doctor boot; losetup -d "$F"
ok "failure after the write is never reported as untouched" 'grep -q "original bytes are saved" "$T/out" && ! grep -q "Nothing was written" "$T/out"'
unshare -m --propagation private bash -c "mount -t ntfs3 -o ro $L $T/m && exec sleep 6" & ns=$!; sleep 1; doctor repair "$L"; rc=$?; kill $ns; wait $ns 2>/dev/null
ok "drive mounted in another namespace is refused" '[ $rc != 0 ] && [ "$h" = "$(hash "$T/s.img")" ]'
detach

truncate -s 64M "$T/win.img"; H=$(losetup -f --show "$T/win.img"); "$mk" -q -F "$H" >/dev/null 2>&1; mount -t ntfs3 "$H" "$T/m"
printf 'hibr0000' >"$T/m/hiberfil.sys"; umount "$T/m"; udevadm trigger --settle "$H" 2>/dev/null; sleep 1
cp "$T/crash.img" "$T/w.img"; h=$(hash "$T/w.img"); attach "$T/w.img"; doctor repair "$L"; rc=$?
ok "hibernated Windows blocks the repair" '[ $rc = 1 ] && grep -q "hibernated" "$T/out" && [ "$h" = "$(hash "$T/w.img")" ]'
losetup -d "$H"; H=; udevadm settle
mount -t ntfs3 -o ro "$L" "$T/m"; doctor repair "$L"; rc=$?
ok "mounted volume is refused" '[ $rc != 0 ] && grep -q "is mounted" "$T/out" && [ "$h" = "$(hash "$T/w.img")" ]'
umount "$T/m"
detach
# The boot service: safe faults are repaired, anything else is mounted read-only and reported.
printf '#!/bin/bash\necho "$1|$2" >>%q\n' "$T/notes" >"$T/notify"; chmod +x "$T/notify"
cp "$T/crash.img" "$T/b.img"; attach "$T/b.img"; : >"$T/fstab"; export NTFS_DOCTOR_FSTAB=$T/fstab NTFS_DOCTOR_CONF=$T/conf
printf '[ntfs-doctor]\nnotify = %s\ndevices = %s\n' "$T/notify" "$L" >"$T/conf"; doctor boot; rc=$?
ok "boot repairs a listed drive and reports it" '[ $rc = 0 ] && grep -q "^Drive repaired" "$T/notes"'
detach; cp "$T/crash.img" "$T/n.img"; h=$(hash "$T/n.img"); attach "$T/n.img"; rm "$T/notes"
printf '[ntfs-doctor]\nrepair = never\nnotify = %s\n' "$T/notify" >"$T/conf"
echo "LABEL=nd\\040test\\040$$ $T/m ntfs3 defaults,nofail,big_writes 0 0" >"$T/fstab"; doctor boot; rc=$?
ok "boot falls back to read-only and reports it" '[ $rc = 1 ] && findmnt -no OPTIONS "$T/m" | grep -q "^ro" && [ "$(ls "$T/m/dir" | wc -l)" -ge 199 ] && grep -q "^Drive needs attention" "$T/notes" && [ "$h" = "$(hash "$T/n.img")" ]'
(cd "$T/m" && exec sleep 30) & hold=$!; sleep 0.3; doctor record-stop; kill $hold
ok "recorder names what kept a drive busy" 'grep -q "\"unmounted\": false.*sleep" "$T/state/unmounts.jsonl"'
umount "$T/m"; doctor record-stop
ok "recorder logs a finished unmount" 'tail -1 "$T/state/unmounts.jsonl" | grep -q "\"unmounted\": true"'
echo "repair = never" >"$T/conf"; doctor status; rc=$?; doctor repair "$L"
ok "status finds a drive by a label with spaces" '[ $rc = 0 ]'
echo; [ $fails = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
