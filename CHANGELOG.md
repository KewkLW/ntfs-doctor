# Changelog

## 0.1.1
- **Fixed: 0.1.0 could write to a damaged drive while claiming to only read it.** The kernel's `ntfs3` driver can change a damaged volume even when it is mounted read-only. 0.1.0 made such mounts in two places:
  - Before a repair, when looking for a hibernated Windows. This mounted the drive to be repaired and every other NTFS partition that was not mounted, before any original bytes were saved. A damaged folder block or free-space map could be rewritten, with no undo data and no message.
  - After refusing a drive from `/etc/fstab`, when mounting it read-only. The message said "Nothing was written to it", which could be wrong.
- Both mounts now go through a read-only loop device, which rejects every write. If that cannot be set up, the drive is not mounted and the message says why.
- A refused drive that is mounted read-only now also stays write protected until you lift that or restart. The message gives the command.

## 0.1.0
- Boot-time check and safe repair of NTFS drives left marked in use.
- Rehearsal on an overlay, full scan before and after, saved original bytes.
- The repair writes only the `$Volume` record and its backup; `ntfsck` is used for scanning only.
- Shutdown recorder that names programs holding a drive open.
