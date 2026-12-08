# Checksums and partition reference

## Community OpenWrt build

Release: `v1.0.0` from
[themayankraut/JIO-AX6000-6J11-OpenWRT-SSH](https://github.com/themayankraut/JIO-AX6000-6J11-OpenWRT-SSH).
The same files are mirrored in the `fw-2026.10` release of
[wpfyorg/idu-unlock](https://github.com/wpfyorg/idu-unlock).

| File | Size | SHA-256 |
|---|---:|---|
| `openwrt-qualcommbe-ipq95xx-jiorouter_ax6000-jidu6j11-initramfs-factory.ubi` | 20,709,376 | `f4afd832b096d6abdc79a01b9a03607f5c79868b5711ff5b455f4fbfed072aa5` |
| `openwrt-qualcommbe-ipq95xx-jiorouter_ax6000-jidu6j11-squashfs-sysupgrade.bin` | 17,193,258 | `fe4c799cf7f772c7686a28ab93aec380665458eab814b4be450fe4329da42069` |
| `openwrt-qualcommbe-ipq95xx-jiorouter_ax6000-jidu6j11-initramfs-uImage.itb` | 17,757,936 | `7f5c2a9a6f87552d48964197cfc1a8a3a0673618a47fc8e4f51e59cba0bbe729` |

Verify:

```sh
sha256sum -c checksums/community-build.sha256
```

Windows:

```powershell
Get-FileHash -Algorithm SHA256 `
  .\openwrt-qualcommbe-ipq95xx-jiorouter_ax6000-jidu6j11-initramfs-factory.ubi, `
  .\openwrt-qualcommbe-ipq95xx-jiorouter_ax6000-jidu6j11-squashfs-sysupgrade.bin, `
  .\openwrt-qualcommbe-ipq95xx-jiorouter_ax6000-jidu6j11-initramfs-uImage.itb
```

## Recovery image

The recovery volume (156 eraseblocks, 18.9 MiB) uses the kernel volume extracted from the
**factory UBI**, not the sysupgrade image and not the UART `uImage.itb`.

| Property | Value |
|---|---|
| File | `recovery.itb` |
| Size | 19,808,256 bytes |
| MD5 | `646b17b7e07c8230966b8aa911a27cbe` |
| Magic | `d0 0d fe ed` (FIT) |

Extract it with `ubi_reader`:

```sh
pip install ubi_reader
ubireader_extract_images -o extracted \
  openwrt-qualcommbe-ipq95xx-jiorouter_ax6000-jidu6j11-initramfs-factory.ubi
```

The kernel volume is the extracted file that starts with `d0 0d fe ed` and
is 19,808,256 bytes. Rename it to `recovery.itb` and verify:

```sh
md5sum recovery.itb
# 646b17b7e07c8230966b8aa911a27cbe  recovery.itb
```

If you use a different community build, the hash will differ. Pass your
value to `setup-recovery.sh` with `RECOVERY_MD5=...`; do not reuse this hash
for a different image.

## Stock partition layout

The stock Jio layout is three 80/80/65 MiB regions that the permanent
OpenWrt install merges into one 225 MiB UBI:

| Region | Stock name | Offset in `stock.img` | Size |
|---|---|---:|---:|
| `mtd23` | `rootfs` | 0 | 83,886,080 |
| `mtd24` | `rootfs_1` | 80 MiB | 83,886,080 |
| `mtd25` | `customfs` | 160 MiB | 68,157,440 |
| **total** | | | **235,929,600** |

The stock UBI volumes inside those regions are:

- `mtd23` / `mtd24`: `wifi_fw`, `kernel`, `ubi_rootfs`, `rootfs_data`
- `mtd25`: `misc`, `usr_partitions`

## Reference unit hashes

These values come from the JIDU6811 used to develop this repository. They
are **examples**, not universal constants. Your unit's calibration,
identity, and rootfs data will produce different hashes.

| File | Size | MD5 |
|---|---:|---|
| `mtd23_rootfs.bin` | 83,886,080 | `263b4b964bdb8e8c4c4369bf1049ca47` |
| `mtd24_rootfs_1.bin` | 83,886,080 | `2bf676ec31cec3c62408d21d193717a2` |
| `mtd25_customfs.bin` | 68,157,440 | `608eb3587192149ea086a746ce42ec9b` |
| `stock.img` | 235,929,600 | `a5ba9051c15366c01447adf14dc76df2` |
| `recovery.itb` | 19,808,256 | `646b17b7e07c8230966b8aa911a27cbe` |

Verify your own backup sizes first, then build your own `stock.img` and
record its hash:

```sh
md5sum mtd23_rootfs.bin mtd24_rootfs_1.bin mtd25_customfs.bin stock.img
```

## What not to publish

Do not commit or share:

- raw partition dumps;
- `stock.img`;
- `recovery.itb`;
- Wi-Fi passwords;
- WAN MAC addresses or serial numbers;
- ODU WebUI/UART credentials;
- U-Boot environment dumps that contain credentials.

The repository `.gitignore` excludes the common file names, but check
`git status` before every push.
