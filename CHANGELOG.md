# Changelog

## 0.1.0
- Boot-time check and safe repair of NTFS drives left marked in use.
- Rehearsal on an overlay, full scan before and after, saved original bytes.
- The repair writes only the `$Volume` record and its backup; `ntfsck` is used for scanning only.
- Shutdown recorder that names programs holding a drive open.
