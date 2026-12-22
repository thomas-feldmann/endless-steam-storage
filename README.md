# Endless Steam Storage

*For all your game data hoarding needs.*

**Your Steam library is too big for your computer? Put it on your home server.** Endless Steam Storage creates a network drive on your server, connects it when you start Steam and disconnects it when Steam ends. For Steam and your games it looks like a normal disk inside your computer.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/how-it-works-dark.svg">
  <img src="images/how-it-works-light.svg" width="960" alt="Steam on your computer uses a drive that is stored on your home server. Start Steam, the drive connects by itself, play, close Steam, the drive disconnects by itself.">
</picture>

For Linux and Windows 11, with iSCSI. Nothing runs in the background while Steam is closed.

> [!IMPORTANT]
> **A network cable is very much recommended.** Games load over the network, so the cable decides how fast that is: 1 Gbit/s is about as fast as a hard disk, 2.5 Gbit/s is clearly better.
>
> **If you use Wi-Fi, it must be stable.** When the connection drops for more than a short moment, the game freezes or crashes, and data that was just being written can be lost.

## Why not just a network share?

Steam expects a real disk. On SMB and NFS shares, games often fail because of links, permissions or file locks. An iSCSI drive looks like a disk inside your computer and has its own file system, so these problems do not come up.

## What you need

| | |
|---|---|
| **Computer** | Linux with systemd and Steam (package or Flathub), or Windows 11 with Steam |
| **Server** | either a NAS or server that offers **iSCSI drives**, for example Synology, QNAP or TrueNAS; SSH is not needed |
| | or Linux with `targetcli` (Debian and Ubuntu: `targetcli-fb`), or Unraid with an iSCSI target plugin. If `ssh root@SERVER` works, the drive is **created for you** |
| **Network** | your home network, best with a cable |

> [!IMPORTANT]
> **The file system depends on the computer: Windows needs NTFS, Linux needs XFS or ext4.** The setup formats an empty drive the right way, as NTFS on Windows and as XFS on Linux. A drive that is already used by Linux does not work in Windows and the other way round, so give each computer its own drive.

## Install on Linux

```sh
git clone https://github.com/thomas-feldmann/endless-steam-storage
cd endless-steam-storage
./install.sh
```

The script asks what you have:

- **A server with SSH:** it looks for computers in your home network, asks where the drive should go and creates it. It only logs in to the one you choose. Computers that are switched off or have no SSH server are not found.
- **An iSCSI drive that exists already:** create a target with one drive on your NAS first and allow only this computer. The script lists what the server offers and asks before it formats an empty drive.

If you know the answers already:

```sh
./install.sh root@192.0.2.10 /srv/iscsi 2000      # server, existing folder, size in gigabytes
./install.sh iscsi 192.0.2.20                     # existing drive, add --user NAME for a CHAP login
```

Then start Steam from the menu and add the folder shown at the end once, under **Settings > Storage**. That's it.

## Install on Windows

Install Steam first. Download this repository (**Code > Download ZIP**), unpack it, open PowerShell **as administrator** in the folder and run one of these:

```powershell
Set-ExecutionPolicy -Scope Process Bypass

# Create the drive on a server with SSH: server, existing folder, size in gigabytes
.\windows\install.ps1 -Ssh root@192.0.2.10 -Folder /srv/iscsi -Size 2000

# Or use an iSCSI drive that exists already. Add -ChapUser NAME for a CHAP login
.\windows\install.ps1 -Server 192.0.2.20
```

The drive must be formatted with **NTFS**. The script does this for an empty drive and asks first if it did not create the drive itself. It gets the letter `S:`, another one can be chosen with `-Letter`.

Then start Steam with its icon and add `S:\SteamLibrary` once under **Settings > Storage**.

## The size of the drive

If the script creates the drive, it is a file that grows with your games. An empty drive needs almost no space. It can be larger than the free space on the server, but **the server must never run full**, because that can damage the drive. On Windows, deleted games give their space back to the server by themselves. On Linux, run `sudo fstrim /mnt/NAME` while Steam is running.

## What it does

- **Creates the drive** on a server with SSH, formats it and allows only your computer to connect. Each further computer gets its own drive.
- **Replaces the Steam icon** in your menu. On Linux, links such as `steam://` use it too. On Windows, they start Steam without the drive if Steam is not running yet.
- **Starts Steam anyway** if the server is off. Only the games on the drive are missing then.
- **Waits for updates:** when Steam restarts itself, the drive stays connected.
- **Limits the write cache** on Linux, so a large download does not freeze the computer when the server is slow.

## Good to know

- **Never connect one drive to two computers at the same time.** That destroys the file system. A drive created by the setup accepts only one computer. On a NAS, set this up yourself.
- **It is not a backup.** Games can be downloaded again, but save games without Steam Cloud are only on this drive.
- **Only for your home network.** iSCSI is not encrypted. A drive created by the setup has no password, the server only checks the name of your computer. With a NAS you can use a CHAP login.
- A server set up over SSH confirms written data before it is on the disk, which makes it much faster. If the server loses power, the last seconds can be missing.
- On Linux, Steam started from a terminal with `steam` does not connect the drive. Use the menu or `endless-steam-storage`.

## Remove

`./uninstall.sh` on Linux or `.\windows\uninstall.ps1` on Windows (as administrator) removes everything from your computer. The drive and your games stay on the server.

## How it was tested

- **Debian 13 as the server, Ubuntu 24.04 as the computer,** with a stand-in program instead of Steam: creating, connecting, writing, disconnecting, restarting both machines, a server that does not answer, finding the server in the network, installing twice and removing.
- **Unraid 7.4.1 as the server, Ubuntu 24.04 with the real Steam package:** setup, Steam's first start with its own updates and restarts, a `steam://` link, closing Steam, a download with Valve's SteamCMD onto the drive, comparing the files after reconnecting, and removing.

- **Version 1.2, Windows 11 with the real Steam client,** Proxmox as the server: starting and closing Steam, and starting it again while the drive is still being disconnected.
- **Version 1.1, Debian 13 as the server and as the computer:** an existing iSCSI drive with a CHAP login, a wrong password, a drive with other data (refused), an update from version 1.0, with a stand-in program instead of Steam.
- **Version 1.1, Windows 11 with the real Steam client,** Debian 13 and Proxmox as servers: creating the drive over SSH, an existing drive with a CHAP login, formatting, starting and closing Steam, a file that is still open while disconnecting, space given back after deleting, and removing.

The existing drives came from the Linux iSCSI server. Synology, QNAP and TrueNAS were not tested themselves.

All computers were virtual machines, and Steam was not signed in, so no game was installed or played in these tests. The author plays with an earlier version of the same idea, with the Flathub version of Steam and an 8 TB drive on Unraid.

This project is not connected to Valve. Steam is a trademark of Valve Corporation.

I decided what it should do. Claude Code wrote the code.

## License

[MIT](LICENSE)
