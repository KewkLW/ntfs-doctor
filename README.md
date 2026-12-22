# ntfs-doctor

Windows checks a dirty NTFS drive at boot and carries on. Linux refuses to mount it:

```
ntfs3(nvme0n1p2): volume is dirty and "force" flag is not set!
```

ntfs-doctor fills that gap. It repairs the one fault that is known to be safe, a stale "in use" flag left by an unclean unmount. For anything else it changes nothing, mounts drives from `/etc/fstab` read-only and write protected, and says so in the journal, or through a notification command you choose.

**Status: early (0.1). Keep backups.** It has been tested on disk images and a small number of real drives.

## What it does at boot

1. Reads the drive's system records directly. A clean drive takes milliseconds and is left alone.
2. If the drive is marked in use, checks that its Windows journal has no unfinished changes, and that no Windows installation on this machine is hibernated.
3. Claims the drive, so that nothing else can mount it, and rehearses the repair on a copy-on-write overlay.
4. Runs a full read-only `ntfsck` scan on the repaired overlay. Any other fault stops here.
5. Saves the original bytes, clears the flag on the real drive, scans it in full again and mounts it.

The repair is two small writes: the `$Volume` record and its backup copy. `ntfsck` only ever scans. Left to repair on its own it can do more, such as creating a `lost+found` folder. Its verdict is not trusted either: version 1.0.0 can report a corrupted folder index and still finish with "Clean, No errors", so ntfs-doctor accepts a scan only when every line of it is one a clean volume produces.

It starts from a timer about 20 seconds after boot, so it never holds up boot. A scan of a 2 TB NVMe drive holding 1.5 TB took about 80 seconds; hard disks take longer.

At shutdown it also records whether each drive unmounted, and which programs were holding it open if not. That is how you find the cause instead of repairing the same drive every week.

A read-only mount alone does not protect a damaged drive: the `ntfs3` driver can still write to it, and setting the drive read-only with `blockdev --setro` does not stop that. So whenever ntfs-doctor mounts a drive itself, to look for a hibernated Windows or because it refused to repair it, it goes through a read-only loop device, which rejects every write. If that is not possible, it does not mount the drive. A drive that it leaves mounted is also set read-only with `blockdev`, so that nothing mounts it read-write by accident; the message says how to lift that. Do not mount such a drive a second time by hand: that would bypass the loop device.

## What it does not do

It is not a `chkdsk` replacement. It never fixes damaged files, folders or indexes. Use Windows `chkdsk` for those. Windows can also set the same flag when it finds damage, so a full clean scan is strong evidence that the flag is stale, not proof. It also cannot restore writes that were lost when the drive was cut off.

If a BitLocker partition is present, hibernation cannot be checked, so it will not repair anything.

## Install

Needs systemd, a kernel with `ntfs3`, the `nbd` and `loop` modules, Python 3.9 or newer, `qemu-img` and `qemu-nbd`, plus curl, gcc, make, autoconf, automake, libtool and pkg-config for the build.

```bash
git clone https://github.com/KewkLW/ntfs-doctor && cd ntfs-doctor
./install.sh
```

The installer downloads [ntfsprogs-plus](https://github.com/ntfsprogs-plus/ntfsprogs-plus) 1.0.0, verifies its checksum and builds a private `ntfsck` that depends only on libc, so a system update cannot break it. Run `sudo ntfs-doctor setup` again after changing NTFS lines in `/etc/fstab`.

## Use

```bash
sudo ntfs-doctor status              # quick look, reads only
sudo ntfs-doctor check  /dev/sdX1    # rehearse and scan, never writes to the drive
sudo ntfs-doctor repair /dev/sdX1    # the same, then repair if it is safe
```

Settings are in `/etc/ntfs-doctor.conf`: turn off automatic repair, set a notification command, or add drives that are not in `/etc/fstab`.

Each run keeps its logs in `/var/lib/ntfs-doctor/`, with `undo.json` and the original bytes for every repair. `undo.json` names the drive by UUID and size, because names like `/dev/sdb1` change. Undo is only valid before the drive has been mounted read-write again. Unmount history is in `unmounts.jsonl` in the same place.

## Tests

`sudo tests/integration.sh` creates, crashes and damages throwaway NTFS images, and checks that every unsafe case leaves the image byte for byte unchanged. It needs `mkntfs`.

## License

GPL-2.0-or-later. `ntfsck` is built from ntfsprogs-plus, which has its own copyright holders and license.
