#!/bin/bash
# Removes endless-steam-storage from this computer. The drive on the server and the games on it are kept.
set -euo pipefail
[ -e /etc/endless-steam-storage.conf ] || { echo "endless-steam-storage is not installed."; exit 0; }
. /etc/endless-steam-storage.conf
sudo /usr/local/sbin/endless-steam-storage-mount disconnect || { echo "Please close Steam first." >&2; exit 1; }
sudo iscsiadm -m node -T "$TARGET" -p "$PORTAL" -o delete || true
sudo rm -f /etc/sudoers.d/endless-steam-storage /usr/local/sbin/endless-steam-storage-mount /usr/local/bin/endless-steam-storage /etc/endless-steam-storage.conf
sudo rmdir "$MOUNT" 2>/dev/null || true
menu=${XDG_DATA_HOME:-$HOME/.local/share}/applications
for f in "$menu/steam.desktop" "$menu/com.valvesoftware.Steam.desktop"; do
  if [ -e "$f" ] && grep -q /usr/local/bin/endless-steam-storage "$f"; then
    rm "$f"; [ ! -e "$f.before-endless-steam-storage" ] || mv "$f.before-endless-steam-storage" "$f"
  fi
done
case $TARGET in
  *endless-steam-storage:*) ;;
  *) echo "Removed. Your games are still on the server: $TARGET"; exit 0 ;;
esac
echo "Removed. The drive is still on the server. To delete it there, including all games on it, run these commands as root:"
echo "  targetcli /iscsi delete $TARGET"
echo "  targetcli /backstores/fileio delete $NAME"
echo "  targetcli saveconfig"
echo "and delete the file $NAME.img."
