# JIDU6811 OpenWrt modifications

Community add-ons for running **OpenWrt on the Jio AirFiber IDU
(JIDU6811 / JIDU6J11)** and getting Jio 5G internet working through the
stock ODU.

This is **not** an OpenWrt fork and **not** an official OpenWrt device port.
The firmware itself comes from the community build by
[themayankraut/JIO-AX6000-6J11-OpenWRT-SSH](https://github.com/themayankraut/JIO-AX6000-6J11-OpenWRT-SSH).
This repository contains the extra pieces developed and tested on a
JIDU6811: a no-UART stock restore path, the Jio WAN/CLAT configuration, and
the notes needed to reproduce both.

> **Warning**
> Installing OpenWrt permanently erases the stock Jio firmware. The stock
> restore path in this repository depends on OpenWrt booting far enough to
> run one command. If OpenWrt or U-Boot cannot boot, UART/TFTP is the only
> way back. Back up every partition before flashing and keep a copy off the
> router.

## What this adds

| Area | Stock Jio | This repository |
|---|---|---|
| Boot layout | Jio dual-slot `rootfs` / `rootfs_1` | One 225 MiB UBI with `kernel`, `rootfs`, `rootfs_data` |
| Recovery | Jio recovery slot | `recovery` UBI volume (156 eraseblocks, 18.9 MiB) holding an OpenWrt initramfs |
| Stock restore | Jio service tool | `restore-stock` → recovery → write a locally built `stock.img` |
| WAN | Jio vendor `464xlat` | VLAN 1015 + cloned MAC + DHCPv6 + userspace `tayga` CLAT |
| IPv4 | NAT64/464XLAT | `tayga` against Jio's `64:ff9b::/96` NAT64 prefix |
| Wi-Fi | Jio vendor driver | OpenWrt driver; SSID/password are yours to configure |
| Management | Jio WebUI/OTA | OpenWrt SSH/LuCI; updates are manual |

The permanent install reserves 64 MiB for `rootfs_data` so the recovery volume
still fits in the merged UBI:

```sh
fw_setenv rootfs_data_max 0x4000000
sysupgrade -n openwrt-...-squashfs-sysupgrade.bin
```

## Recovery layout

![JIDU6811 UBI and recovery layout](docs/images/recovery-layout.png)

The recovery volume is not a second firmware slot. It is an OpenWrt
initramfs kernel inside the same 225 MiB UBI, and it runs entirely from RAM.
Normal OpenWrt boots from the `kernel` volume; `restore-stock` changes the
boot command to the `recovery` volume only when you want to write stock back.

## Repository layout

```
docs/
  INSTALL.md          stage 1 → stage 2, recovery volume, post-install checks
  RESTORE-STOCK.md    build stock.img, serve it, restore, cancel, warnings
  JIO-WAN.md          VLAN 1015, DHCPv6, tayga CLAT, firewall, gotchas
  CHANGES.md          exact boot, file, UCI, firewall, and CLAT changes
  CHECKSUMS.md        upstream image hashes and stock partition reference
restore/
  common.ps1          build/verify stock.img from your own backup
  restore-auto.ps1    one-click Windows restore
  serve-stock.ps1     HTTP server for manual restore
  restore.sh          runs in the RAM recovery, writes and verifies stock
  restore-stock       runs on installed OpenWrt, boots the recovery volume
  setup-recovery.sh   creates the exact-size recovery volume
wan/
  ram-test-tayga.sh   one-shot RAM test for Jio WAN + CLAT
  install-tayga-clat.sh  persistent tayga/firewall/hotplug setup
  tayga-clat.sh       userspace CLAT start/stop/status
checksums/
  community-build.sha256  hashes of the three community images
  reference-jidu6811.md5  example hashes from the development unit
tools/
  build-stock-image.sh    concatenate a backup into stock.img (Linux/macOS)
```

## Quick start

1. Read [`docs/INSTALL.md`](docs/INSTALL.md) and take a full backup first.
2. Boot the community initramfs and prove IPv6 + IPv4 with
   [`wan/ram-test-tayga.sh`](wan/ram-test-tayga.sh). Nothing is written to
   flash in this stage.
3. Install permanently with `rootfs_data_max=0x4000000` and `sysupgrade -n`.
4. Create the recovery volume with
   [`restore/setup-recovery.sh`](restore/setup-recovery.sh) and install
   [`restore/restore-stock`](restore/restore-stock) to `/usr/sbin/`.
5. Test the recovery boot, then cancel back to OpenWrt **without writing
   stock**. Only after that should you rely on the restore path.
6. Apply the Jio WAN configuration with
   [`wan/install-tayga-clat.sh`](wan/install-tayga-clat.sh).

## What is not in this repository

- No OpenWrt firmware, factory UBI, sysupgrade image, or stock image.
- No Jio partition dumps, serial numbers, MAC addresses, Wi-Fi passwords,
  ODU credentials, or U-Boot credentials.
- No prebuilt `recovery.itb`. It is extracted from the community factory
  UBI; see [`docs/CHECKSUMS.md`](docs/CHECKSUMS.md).

Build files are intentionally left out because they are large, device-specific,
and in the case of Jio firmware likely proprietary. Use your own backup.

## Compatibility

Tested on:

- Jio AirFiber IDU **JIDU6811** (board `jiorouter_ax6000-jidu6j11`)
- Community OpenWrt `v1.0.0` (October build), snapshot
  `r35553+327-fdb162fb81`, kernel 6.18.44 in the initramfs
- The permanent sysupgrade image from the same release (kernel 6.18.55)
- Jio ODU JODU52140 in bridge/`mod` mode

The 225 MiB merged UBI layout is specific to the 6j11 family. Do not use
these scripts on a different Jio model or a different flash layout.

## Credits

- Community OpenWrt build and the SSH install method:
  [themayankraut/JIO-AX6000-6J11-OpenWRT-SSH](https://github.com/themayankraut/JIO-AX6000-6J11-OpenWRT-SSH)
- Jio IDU research, backup tooling, and model notes:
  [wpfyorg/idu-unlock](https://github.com/wpfyorg/idu-unlock)
- OpenWrt: [openwrt.org](https://openwrt.org/)
- `tayga`: [github.com/apalrd/tayga](https://github.com/apalrd/tayga)

## License

MIT. See [`LICENSE`](LICENSE). The upstream OpenWrt and community build
remain under their own licenses.
