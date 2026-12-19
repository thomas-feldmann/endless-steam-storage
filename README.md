# Endless Steam Storage

*For all your game data hoarding needs.*

**Your Steam library is too big for your computer? Put it on your home server.** Endless Steam Storage creates a network drive on your server, connects it when you start Steam and disconnects it when Steam ends. For Steam and your games it looks like a normal disk inside your computer.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/how-it-works-dark.svg">
  <img src="images/how-it-works-light.svg" width="960" alt="Steam on your computer uses a drive that is stored on your home server. Start Steam, the drive connects by itself, play, close Steam, the drive disconnects by itself.">
</picture>

Bash and iSCSI, for Linux. Nothing runs in the background while Steam is closed.

> [!IMPORTANT]
> **A network cable is very much recommended.** Games load over the network, so the cable decides how fast that is: 1 Gbit/s is about as fast as a hard disk, 2.5 Gbit/s is clearly better.
>
> **If you use Wi-Fi, it must be stable.** When the connection drops for more than a short moment, the game freezes or crashes, and data that was just being written can be lost.

## Why not just a network share?

Steam and Proton expect a Linux file system. On SMB shares, games often fail because of links, permissions and upper and lower case. An iSCSI drive has a real Linux file system (XFS), so these problems do not come up.

## What you need

| | |
|---|---|
| **Computer** | Linux with systemd and Steam, as a package or from Flathub |
| **Server** | Linux with `targetcli` (Debian and Ubuntu: `targetcli-fb`), or Unraid with an iSCSI target plugin |
| **Access** | `ssh root@SERVER` must work from your computer |
| **Network** | your home network, best with a cable |

## Install

```sh
git clone https://github.com/thomas-feldmann/endless-steam-storage
cd endless-steam-storage
./install.sh
```

The script looks for computers in your home network that accept SSH logins, shows them and asks where the drive should go. It only logs in to the one you choose, checks whether it can hold the drive and suggests folders with their free space. Computers that are switched off or have no SSH server are not found.

If you know the answers already: `./install.sh root@192.0.2.10 /srv/iscsi 2000` (server, existing folder, size in gigabytes).

Then start Steam from the menu and add the folder shown at the end once, under **Settings > Storage**. That's it.

The drive is a file that grows with your games. It can be larger than the free space on the server, but **the server must never run full**, because that can damage the drive.

## What it does

- **Creates the drive** on the server, formats it and allows only your computer to connect. Each further computer gets its own drive.
- **Replaces the Steam icon** in your menu. Links such as `steam://` work as before.
- **Starts Steam anyway** if the server is off. Only the games on the drive are missing then.
- **Waits for updates:** when Steam restarts itself, the drive stays connected.
- **Limits the write cache,** so a large download does not freeze the computer when the server is slow.

## Good to know

- **Never connect one drive to two computers at the same time.** That destroys the file system. The setup prevents it, so please do not work around it.
- **It is not a backup.** Games can be downloaded again, but save games without Steam Cloud are only on this drive.
- **Only for your home network.** iSCSI is not encrypted, and there is no password. The server only checks the name of your computer.
- The server confirms written data before it is on the disk, which makes it much faster. If the server loses power, the last seconds can be missing.
- Steam started from a terminal with `steam` does not connect the drive. Use the menu or `endless-steam-storage`.

## Remove

`./uninstall.sh` removes everything from your computer. The drive and your games stay on the server, and the script shows you how to delete them there.

## How it was tested

- **Debian 13 as the server, Ubuntu 24.04 as the computer,** with a stand-in program instead of Steam: creating, connecting, writing, disconnecting, restarting both machines, a server that does not answer, finding the server in the network, installing twice and removing.
- **Unraid 7.4.1 as the server, Ubuntu 24.04 with the real Steam package:** setup, Steam's first start with its own updates and restarts, a `steam://` link, closing Steam, a download with Valve's SteamCMD onto the drive, comparing the files after reconnecting, and removing.

Both computers were virtual machines, and Steam was not signed in, so no game was installed or played in these tests. The author plays with an earlier version of the same idea, with the Flathub version of Steam and an 8 TB drive on Unraid.

This project is not connected to Valve. Steam is a trademark of Valve Corporation.

I decided what it should do. Claude Code wrote the code.

## License

[MIT](LICENSE)
