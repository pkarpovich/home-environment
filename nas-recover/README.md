# NAS recover: remount after a power cut

Brings the NAS share and the containers that live on it back after a power cut, whichever came up first. Runs on alpha (`/mnt/nas`) and bravo (`/mnt/nas/media`).

## Why

On 2026-11-27 a power cut took down alpha and the NAS. alpha booted on its own, the NAS did not. At boot the NFS automount (`x-systemd.automount` in fstab) could not reach the NAS, so `mnt-nas.automount` and `mnt-nas.mount` ended up `failed` and stayed that way after the NAS was back. Docker tried to start the containers with binds under `/mnt/nas` (BookOrbit, the stream recorder), they exited with 255, and their `unless-stopped` policy never fired again. Everything else was green, so nothing pointed at it.

On bravo the same power cut left `/mnt/nas/media` unmounted for four days. The fstab entry was a plain `bg` mount: at boot it failed with `Network is unreachable` before the Wi-Fi came up, and `bg` does not retry after that error. Docker bound the empty directory into every tuclaw agent without an error, so the agents ran with an empty `/nas/media` and `/health` stayed green.

## How

A systemd timer runs every 2 minutes:

- the share is mounted -> only the container pass below
- not mounted and the NAS does not answer on the NFS port -> nothing, try again next run
- not mounted and the NAS answers -> `reset-failed` both units, restart the automount, touch the mount point, then the container pass

The container pass starts every container that has a bind under the mount point, an `always` or `unless-stopped` policy, and either exit code 255 or a start error. A container stopped by hand exits with 0 or 143 and is left alone.

The NAS address comes from the fstab entry, so the script holds no host names.

## Install

The mount must be an automount (`x-systemd.automount` in fstab). With a plain mount, Docker binds the empty mount point when the NAS is down; with an automount, binding it triggers the mount, and the container start fails until the NAS answers.

alpha:

```
192.168.198.2:/volume2/media  /mnt/nas  nfs4  rw,sec=sys,soft,timeo=150,_netdev,x-systemd.automount,x-systemd.mount-timeout=30  0  0
```

```
cd ~/home-environment && git pull
sudo ./nas-recover/install.sh
```

bravo:

```
192.168.198.2:/volume2/media  /mnt/nas/media  nfs4  ro,noatime,soft,timeo=15,retrans=3,_netdev,x-systemd.automount,x-systemd.mount-timeout=30  0  0
```

```
cd ~/home-environment && git pull
sudo ./nas-recover/install.sh /mnt/nas/media
```

The argument goes to a drop-in, `nas-recover.service.d/mount-point.conf`. `install.sh` is idempotent: re-running refreshes the units, the drop-in and the `/usr/local/bin/nas-recover` symlink.

## Check

```
sudo systemctl start nas-recover.service && journalctl -u nas-recover.service -n 20
```
