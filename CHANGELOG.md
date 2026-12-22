# Changelog

## 1.1

- Windows 11: setup, start and removal with PowerShell, in the folder `windows`. The drive uses NTFS.
- iSCSI drives that exist already, for example on a NAS, on Linux and Windows. SSH is not needed for them. CHAP logins and any drive number (LUN) work.
- On Linux, existing ext4 drives work too.
- Drives created over SSH give the space of deleted files back to the server.

## 1.0

- First public version: creates an iSCSI drive on the server, connects it when Steam starts and disconnects it when Steam ends.
