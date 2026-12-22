#!/bin/bash
# Creates a network drive on your server and connects it whenever Steam starts.
# Usage: ./install.sh                                        asks what you have
#        ./install.sh root@SERVER FOLDER SIZE-IN-GB          creates an iSCSI drive over SSH
#        ./install.sh iscsi SERVER [TARGET] [--user USER]    uses an iSCSI drive that exists already, for example on a NAS
# Option for all: --name NAME
set -euo pipefail
cd "$(dirname "$0")"
fail() { echo "Error: $*" >&2; exit 1; }
usage() { sed -n '2,6s/^# \{0,1\}//p' install.sh >&2; exit 2; }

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

list_targets() { # SERVER: names of the iSCSI drives it offers, without saving anything
  sudo iscsiadm -m discovery -t sendtargets -o nonpersistent -p "$1" | awk '{print $2}' | sort -u
}

name=steam-$(uname -n | tr 'A-Z_.' 'a-z--')
[ "$(id -u)" != 0 ] || fail "Run this as your normal user. It asks for your password when it needs it."
login='' folder='' size='' server='' target='' chap=''
if [ $# -eq 0 ]; then
  echo "What do you have?
  1) A Linux or Unraid server that I can log in to with SSH. The drive is created for you.
  2) An iSCSI drive that exists already, for example on a Synology, QNAP or TrueNAS"
  read -rp "Number: " reply
  case $reply in
    1) mode=ssh; choose_server ;;
    2) mode=iscsi; read -rp "Address of the server: " server; read -rp "CHAP user (empty if there is none): " chap ;;
    *) fail "That number is not in the list." ;;
  esac
else
  case $1 in
    iscsi) mode=iscsi; [ $# -ge 2 ] || usage; server=$2; shift 2
           if [ $# -gt 0 ] && [[ $1 != --* ]]; then target=$1; shift; fi ;;
    *) mode=ssh; [ $# -ge 3 ] || usage; login=$1 folder=${2%/} size=$3; shift 3 ;;
  esac
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || usage
    case $1 in --name) name=$2 ;; --user) [ $mode = iscsi ] || usage; chap=$2 ;; *) usage ;; esac
    shift 2
  done
fi
case $mode in
ssh)
  [[ $login =~ ^root@[A-Za-z0-9.-]+$ ]] || fail "The server must look like root@192.0.2.10"
  [[ $folder =~ ^/[A-Za-z0-9._/-]+$ ]] || fail "The folder may only contain letters, digits and . _ - /"
  [[ $size =~ ^[1-9][0-9]{1,5}$ ]] || fail "The size must be a number of gigabytes, at least 10"
  server=${login#root@} ;;
iscsi)
  [[ $server =~ ^[A-Za-z0-9.-]+$ ]] || fail "The server must be a name or an address like 192.0.2.10"
  [[ $chap =~ ^[A-Za-z0-9._:@-]*$ ]] || fail "The CHAP user contains characters that are not supported." ;;
esac
[[ $name =~ ^[a-z0-9][a-z0-9-]{0,40}$ ]] || fail "The name may only contain small letters, digits and -"
[ ! -e /etc/endless-steam-storage.conf ] || grep -qx "NAME=$name" /etc/endless-steam-storage.conf || fail "There is already another drive. Run ./uninstall.sh first."

if [ -x "$(command -v flatpak)" ] && flatpak info com.valvesoftware.Steam >/dev/null 2>&1; then
  steam=flatpak; desktop=com.valvesoftware.Steam.desktop
elif steam=$(command -v steam); then desktop=steam.desktop
else fail "Steam is not installed."; fi

address=$(getent ahostsv4 "$server" | awk 'NR==1{print $1}')
[ -n "$address" ] || fail "The address of $server was not found."
[ $mode != ssh ] || ssh -n -o ConnectTimeout=10 "$login" true || fail "Logging in with ssh $login does not work."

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
portal=$address:3260
if [ $mode = ssh ]; then
  target=iqn.2026-12.io.github.endless-steam-storage:$name
  state=$(ssh "$login" bash -s -- "$folder" "$name" "$size" "$target" "$initiator" < server-create.sh) || fail "The drive was not created."
else
  state=existing
  echo "The name of this computer, if the server asks for it: $initiator"
  if [ -z "$target" ]; then
    mapfile -t targets < <(list_targets "$portal")
    case ${#targets[@]} in
      0) fail "$server offers no iSCSI drive to this computer. Allow the name above on the server." ;;
      1) target=${targets[0]} ;;
      *) for n in "${!targets[@]}"; do printf '%3d) %s\n' $((n+1)) "${targets[n]}"; done
         read -rp "Which one is for Steam? Number: " reply
         [[ $reply =~ ^[1-9][0-9]{0,2}$ ]] && [ "$reply" -le ${#targets[@]} ] || fail "That number is not in the list."
         target=${targets[reply-1]} ;;
    esac
  fi
  [[ $target =~ ^(iqn|eui|naa)\.[A-Za-z0-9.:_-]+$ ]] || fail "$target is not a valid name of an iSCSI target."
  echo "Using $target"
fi

echo "== Connection"
sudo iscsiadm -m node -T "$target" -p "$portal" >/dev/null 2>&1 || sudo iscsiadm -m node -T "$target" -p "$portal" -o new >/dev/null
# Never connect at boot. Ask for signs of life less often, because home servers can be slow while writing.
for setting in node.startup=manual 'node.conn[0].timeo.noop_out_interval=15' 'node.conn[0].timeo.noop_out_timeout=15'; do
  sudo iscsiadm -m node -T "$target" -p "$portal" -o update -n "${setting%=*}" -v "${setting##*=}"
done
if [ -n "$chap" ]; then
  read -rsp "CHAP password for $chap: " secret; echo
  for setting in node.session.auth.authmethod=CHAP "node.session.auth.username=$chap" "node.session.auth.password=$secret"; do
    sudo iscsiadm -m node -T "$target" -p "$portal" -o update -n "${setting%%=*}" -v "${setting#*=}"
  done
  secret=''
fi
logout() { # after a failure; a first setup leaves no entry behind
  sudo iscsiadm -m node -T "$target" -p "$portal" --logout >/dev/null 2>&1 || true
  [ -e /etc/endless-steam-storage.conf ] || sudo iscsiadm -m node -T "$target" -p "$portal" -o delete >/dev/null 2>&1 || true
}
sessions=$(sudo iscsiadm -m session 2>/dev/null || true)
grep -qF " $target " <<< "$sessions" || sudo iscsiadm -m node -T "$target" -p "$portal" --login || { logout; fail "The server refused the connection."; }
# The number of the drive (LUN) differs: 0 on most servers, 1 on a Synology
devices=()
for _ in $(seq 40); do
  mapfile -t devices < <(compgen -G "/dev/disk/by-path/ip-$portal-iscsi-$target-lun-*" | grep -v -- '-part[0-9]*$')
  [ ${#devices[@]} -eq 0 ] || break
  sleep 0.5
done
[ ${#devices[@]} -gt 0 ] || { logout; fail "The drive did not appear."; }
[ ${#devices[@]} -eq 1 ] || { logout; fail "$target has several drives. Give Steam a target of its own."; }
device=${devices[0]}
type=$(sudo blkid -p -s TYPE -o value "$device" || true)
if [ -z "$type" ]; then
  # Only a drive that is completely empty at the beginning is formatted
  if [ -n "$(sudo blkid -p "$device" || true)" ] || ! sudo cmp -s -n 67108864 "$device" /dev/zero; then
    logout; fail "The drive is not empty, but no file system was found on it. It was not changed."
  fi
  if [ "$state" != new ]; then
    echo "The drive is empty: $(lsblk -dno SIZE,VENDOR,MODEL "$(readlink -f "$device")")"
    read -rp "Format it with XFS? Type yes: " reply
    [ "$reply" = yes ] || { logout; fail "Nothing was changed."; }
  fi
  sudo mkfs.xfs -q -K -L "${name:0:12}" "$device"
  type=xfs
elif [ "$type" != xfs ] && [ "$type" != ext4 ]; then
  logout
  fail "The drive contains $type, not XFS or ext4. It was not changed."
fi
uuid=$(sudo blkid -p -s UUID -o value "$device")
mountpoint=/mnt/$name

echo "== Programs"
conf=$(mktemp); trap 'rm -f "$conf"' EXIT
printf '%s\n' "NAME=$name" "TYPE=$type" "TARGET=$target" "PORTAL=$portal" "UUID=$uuid" "MOUNT=$mountpoint" "OWNER=$(id -un)" "STEAM=$steam" > "$conf"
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
