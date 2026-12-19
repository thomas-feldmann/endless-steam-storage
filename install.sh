#!/bin/bash
# Creates a network drive on your server and connects it whenever Steam starts.
# Usage: ./install.sh                                              finds servers in the home network and asks
#        ./install.sh root@SERVER FOLDER SIZE-IN-GB [--name NAME]
set -euo pipefail
cd "$(dirname "$0")"
fail() { echo "Error: $*" >&2; exit 1; }
usage() { echo "Usage: ./install.sh    or    ./install.sh root@SERVER FOLDER SIZE-IN-GB [--name NAME]
Example: ./install.sh root@192.0.2.10 /mnt/user/iscsi 2000" >&2; exit 2; }

open_ssh() { timeout 1 bash -c "</dev/tcp/$1/22" 2>/dev/null && echo "$1" || true; }
find_servers() { # addresses in the own network that accept SSH connections
  local device own network
  device=$(ip -4 route show default | awk '{for (i=1; i<NF; i++) if ($i == "dev") {print $(i+1); exit}}')
  own=$(ip -4 -o addr show dev "$device" scope global | awk 'NR==1 {sub("/.*", "", $4); print $4}')
  [ -n "$own" ] || fail "No network found."
  network=${own%.*}      # the 254 addresses around the own one, which is the whole network in nearly every home
  for i in $(seq 254); do [ "$network.$i" = "$own" ] || open_ssh "$network.$i" & done | sort -t. -k4n
}
choose_server() { # sets login, folder, size
  local list=() a n reply
  echo "Looking for computers in your home network ..."
  mapfile -t list < <(find_servers)
  [ ${#list[@]} -gt 0 ] || fail "No computer with an SSH server was found. You can still give the address yourself, see --help."
  for n in "${!list[@]}"; do
    a=$(getent hosts "${list[n]}" | awk '{print $2}' || true)
    printf '%3d) %-15s %s\n' $((n+1)) "${list[n]}" "$a"
  done
  read -rp "Where should the drive go? Number: " reply
  [[ $reply =~ ^[1-9][0-9]{0,2}$ ]] && [ "$reply" -le ${#list[@]} ] || fail "That number is not in the list."
  login=root@${list[reply-1]}
  echo "Checking $login ..."
  ssh -n -o ConnectTimeout=10 "$login" true || fail "Logging in with ssh $login does not work, so this computer cannot be used."
  ssh -n "$login" 'command -v targetcli >/dev/null' || fail "targetcli is missing there. Debian/Ubuntu: apt install targetcli-fb   Fedora: dnf install targetcli   Unraid: an iSCSI target plugin"
  echo "Free space there:"
  ssh -n "$login" 'df -h --output=avail,target -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs 2>/dev/null | grep -vE " /(boot|etc|usr|var/lib/docker)(/|$)"'
  read -rp "Folder for the drive (is created if it is missing): " folder
  folder=${folder%/}
  [[ $folder =~ ^/[A-Za-z0-9._/-]+$ ]] || fail "The folder may only contain letters, digits and . _ - /"
  ssh -n "$login" "mkdir -p '$folder'" || fail "The folder could not be created."
  read -rp "Size in GB: " size
}

name=steam-$(uname -n | tr 'A-Z_.' 'a-z--')
if [ $# -eq 0 ]; then
  [ "$(id -u)" != 0 ] || fail "Run this as your normal user. It asks for your password when it needs it."
  choose_server
else
[ $# -ge 3 ] || usage
login=$1 folder=${2%/} size=$3; shift 3
while [ $# -gt 0 ]; do case $1 in --name) [ $# -ge 2 ] || usage; name=$2; shift 2 ;; *) usage ;; esac; done
fi
[ "$(id -u)" != 0 ] || fail "Run this as your normal user. It asks for your password when it needs it."
[[ $login =~ ^root@[A-Za-z0-9.-]+$ ]] || fail "The server must look like root@192.0.2.10"
[[ $folder =~ ^/[A-Za-z0-9._/-]+$ ]] || fail "The folder may only contain letters, digits and . _ - /"
[[ $size =~ ^[1-9][0-9]{1,5}$ ]] || fail "The size must be a number of gigabytes, at least 10"
[[ $name =~ ^[a-z0-9][a-z0-9-]{0,40}$ ]] || fail "The name may only contain small letters, digits and -"
[ ! -e /etc/endless-steam-storage.conf ] || grep -qx "NAME=$name" /etc/endless-steam-storage.conf || fail "There is already another drive. Run ./uninstall.sh first."

if [ -x "$(command -v flatpak)" ] && flatpak info com.valvesoftware.Steam >/dev/null 2>&1; then
  steam=flatpak; desktop=com.valvesoftware.Steam.desktop
elif steam=$(command -v steam); then desktop=steam.desktop
else fail "Steam is not installed."; fi

host=${login#root@}
address=$(getent ahostsv4 "$host" | awk 'NR==1{print $1}')
[ -n "$address" ] || fail "The address of $host was not found."
ssh -n -o ConnectTimeout=10 "$login" true || fail "Logging in with ssh $login does not work."

echo "== Software on this computer"
if ! command -v iscsiadm >/dev/null || ! command -v mkfs.xfs >/dev/null; then
  if command -v apt-get >/dev/null; then sudo apt-get install -y open-iscsi xfsprogs
  elif command -v dnf >/dev/null; then sudo dnf install -y iscsi-initiator-utils xfsprogs
  elif command -v zypper >/dev/null; then sudo zypper install -y open-iscsi xfsprogs
  elif command -v pacman >/dev/null; then sudo pacman -S --needed --noconfirm open-iscsi xfsprogs
  else fail "Please install open-iscsi and xfsprogs."; fi
fi
sudo systemctl start iscsid
initiator=$(sudo sed -n 's/^InitiatorName=//p' /etc/iscsi/initiatorname.iscsi)
[[ $initiator =~ ^(iqn|eui|naa)\.[A-Za-z0-9.:-]+$ ]] || fail "This computer has no valid iSCSI name in /etc/iscsi/initiatorname.iscsi"

echo "== Drive on the server"
target=iqn.2026-12.io.github.endless-steam-storage:$name
state=$(ssh "$login" bash -s -- "$folder" "$name" "$size" "$target" "$initiator" < server-create.sh) || fail "The drive was not created."

echo "== Connection"
portal=$address:3260
sudo iscsiadm -m node -T "$target" -p "$portal" >/dev/null 2>&1 || sudo iscsiadm -m node -T "$target" -p "$portal" -o new >/dev/null
# Never connect at boot. Ask for signs of life less often, because home servers can be slow while writing.
for setting in node.startup=manual 'node.conn[0].timeo.noop_out_interval=15' 'node.conn[0].timeo.noop_out_timeout=15'; do
  sudo iscsiadm -m node -T "$target" -p "$portal" -o update -n "${setting%=*}" -v "${setting##*=}"
done
device=/dev/disk/by-path/ip-$portal-iscsi-$target-lun-0
sessions=$(sudo iscsiadm -m session 2>/dev/null || true)
grep -qF " $target " <<< "$sessions" || sudo iscsiadm -m node -T "$target" -p "$portal" --login
for _ in $(seq 40); do [ -e "$device" ] && break; sleep 0.5; done
[ -b "$device" ] || fail "The drive did not appear."
type=$(sudo blkid -p -s TYPE -o value "$device" || true)
if [ -z "$type" ] && [ "$state" = new ]; then
  # Only a drive that was created a moment ago and is empty is formatted
  [ -z "$(sudo blkid -p "$device" || true)" ] || fail "The new drive is not empty, so it is not formatted."
  sudo mkfs.xfs -q -K -L "${name:0:12}" "$device"
elif [ "$type" != xfs ]; then
  sudo iscsiadm -m node -T "$target" -p "$portal" --logout >/dev/null || true
  fail "The existing drive has no XFS file system. It was not changed."
fi
uuid=$(sudo blkid -p -s UUID -o value "$device")
mountpoint=/mnt/$name

echo "== Programs"
conf=$(mktemp); trap 'rm -f "$conf"' EXIT
printf '%s\n' "NAME=$name" "TARGET=$target" "PORTAL=$portal" "UUID=$uuid" "MOUNT=$mountpoint" "OWNER=$(id -un)" "STEAM=$steam" > "$conf"
sudo install -o root -g root -m 644 "$conf" /etc/endless-steam-storage.conf
sudo install -o root -g root -m 755 endless-steam-storage-mount /usr/local/sbin/endless-steam-storage-mount
sudo install -o root -g root -m 755 endless-steam-storage /usr/local/bin/endless-steam-storage
# Only these two commands without a password, so the drive can be disconnected when Steam ends
echo "$(id -un) ALL=(root) NOPASSWD: /usr/local/sbin/endless-steam-storage-mount connect, /usr/local/sbin/endless-steam-storage-mount disconnect" > "$conf"
sudo visudo -cqf "$conf" || fail "The sudo rule is not valid."
sudo install -o root -g root -m 440 "$conf" /etc/sudoers.d/endless-steam-storage
sudo -n /usr/local/sbin/endless-steam-storage-mount connect || fail "Mounting did not work."
mkdir -p "$mountpoint/SteamLibrary"
sudo -n /usr/local/sbin/endless-steam-storage-mount disconnect || fail "Disconnecting did not work."
[ $steam != flatpak ] || flatpak override --user --filesystem="$mountpoint" com.valvesoftware.Steam

# The normal Steam icon now uses the new starter. The copy in the home folder wins over the one from the system.
menu=${XDG_DATA_HOME:-$HOME/.local/share}/applications
for d in "$HOME/.local/share/flatpak/exports/share" /var/lib/flatpak/exports/share /usr/local/share /usr/share; do
  [ -f "$d/applications/$desktop" ] || continue
  mkdir -p "$menu"
  if [ -e "$menu/$desktop" ] && ! grep -q /usr/local/bin/endless-steam-storage "$menu/$desktop"; then cp -n "$menu/$desktop" "$menu/$desktop.before-endless-steam-storage"; fi
  # Replaces the program, keeps arguments such as steam://open/games and %U
  if [ $steam = flatpak ]; then
    sed -E -e 's#^Exec=.*com\.valvesoftware\.Steam#Exec=/usr/local/bin/endless-steam-storage#' -e '/^Exec=/s/ @@u?//g' -e '/^DBusActivatable=/d' "$d/applications/$desktop"
  else
    sed -E -e 's#^Exec=[^ ]+#Exec=/usr/local/bin/endless-steam-storage#' -e '/^DBusActivatable=/d' "$d/applications/$desktop"
  fi > "$menu/$desktop"
  echo "Menu entry: $menu/$desktop"
  break
done
echo
echo "Done. Start Steam from the menu, then add the folder once under Settings > Storage:"
echo "  $mountpoint/SteamLibrary"
