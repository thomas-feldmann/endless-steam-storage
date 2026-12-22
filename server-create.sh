#!/bin/bash
# Creates the network drive on the server. install.sh runs this over SSH as root; it can be repeated.
# Arguments: folder name size-in-GB target-name initiator-name
set -euo pipefail
folder=$1 name=$2 size=$3 target=$4 initiator=$5
export PATH=/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH
say() { echo "$*" >&2; }

command -v targetcli >/dev/null || {
  say "targetcli is missing on the server."
  say "Debian/Ubuntu: apt install targetcli-fb   Fedora: dnf install targetcli   Unraid: an iSCSI target plugin from Community Applications"
  exit 1
}
[ -d "$folder" ] || { say "The folder $folder does not exist on the server."; exit 1; }
case $(stat -f -c %T "$folder") in
  tmpfs|ramfs|rootfs) say "$folder is only in memory and would be gone after a restart. Choose a folder on a disk."; exit 1 ;;
esac
image=$folder/$name.img
lio=/sys/kernel/config/target
tpg=$lio/iscsi/$target/tpgt_1
new=no

# The same target again: nothing to create. The image must belong to it.
if [ -d "$tpg" ]; then
  [ -d "$tpg/acls/$initiator" ] || { say "The target $target exists, but belongs to another computer."; exit 1; }
  [ -e "$image" ] || { say "The target $target exists, but $image is missing."; exit 1; }
  echo "existing"; exit 0
fi
if [ -e "$image" ]; then
  # Left over from an earlier installation: use it again, never overwrite it
  say "Using the existing file $image. Its content is kept."
else
  # The file grows with its content, so it may be larger than the free space. Warn, because a full disk damages the drive.
  free=$(df -BG --output=avail "$folder" | tail -1 | tr -dc 0-9)
  [ "$free" -ge "$size" ] || say "Warning: only $free GB are free. The drive must never hold more than that."
  (set -o noclobber; : > "$image")
  chmod 600 "$image"
  truncate -s "${size}G" "$image"
  new=yes
fi

for f in /etc/target/saveconfig.json /etc/rtslib-fb-target/saveconfig.json; do
  [ ! -f "$f" ] || cp -L "$f" "$f.before-$name" 2>/dev/null || true
done
undo() {
  say "Creating the target failed, removing the unfinished parts."
  targetcli "/iscsi delete $target" >/dev/null 2>&1 || true
  targetcli "/backstores/fileio delete $name" >/dev/null 2>&1 || true
  [ $new = no ] || rm -f "$image"
}
if compgen -G "$lio/core/fileio_*/$name" >/dev/null; then
  say "The server already has a drive called $name. Choose another name."
  [ $new = no ] || rm -f "$image"
  exit 1
fi
trap undo ERR
targetcli /backstores/fileio create name="$name" file_or_dev="$image" write_back=true >&2
# Deleted games give their space back to the server. Large steps, or formatting under Windows takes minutes.
targetcli "/backstores/fileio/$name" set attribute emulate_tpu=1 max_unmap_lba_count=2097152 >&2 || true
targetcli /iscsi create "$target" >&2
# Only this one computer may connect. Two at the same time would destroy the file system.
targetcli "/iscsi/$target/tpg1/acls" create "$initiator" add_mapped_luns=false >&2
targetcli "/iscsi/$target/tpg1/luns" create "/backstores/fileio/$name" lun=0 add_mapped_luns=false >&2
targetcli "/iscsi/$target/tpg1/acls/$initiator" create mapped_lun=0 tpg_lun_or_backstore=0 >&2
targetcli "/iscsi/$target/tpg1/acls/$initiator" set attribute dataout_timeout=30 >&2
[ -d "$tpg/acls/$initiator" ]
[ "$(cat "$tpg/enable")" = 1 ]
targetcli saveconfig >&2
trap - ERR
# Load the settings after a restart (Debian, Ubuntu, Fedora). Unraid plugins do this themselves.
if command -v systemctl >/dev/null; then
  for unit in rtslib-fb-targetctl target; do
    if systemctl cat $unit.service >/dev/null 2>&1; then systemctl enable $unit.service >&2 || true; break; fi
  done
fi
[ $new = yes ] && echo "new" || echo "existing"
