# What is modified, exactly

This is the diff between a stock JIDU6811 and the setup described in this
repository. It is split into boot/flash changes, files added to OpenWrt, and
runtime configuration.

## Boot and flash layout

| Item | Stock Jio | Modified |
|---|---|---|
| Bootloader command | `bootcmd=bootipq` | `bootcmd=ubi part ubi; ubi read 0x44000000 kernel; bootm 0x44000000` |
| Boot arguments | `console=ttyMSM0,115200n8 cnss2.bdf_pci1=0xb7 cnss2.bdf_integrated=0x30` | `console=ttyMSM0,115200n8 ubi.mtd=ubi root=/dev/ubiblock0_1 rootfstype=squashfs` |
| `mtdparts` | stock dual-slot layout | `nand0:0xe100000@0x1700000(ubi)` |
| Root filesystem | Jio vendor rootfs | OpenWrt squashfs in UBI |
| Writable data | Jio `rootfs_data` | OpenWrt `rootfs_data`, max 64 MiB |
| Recovery | Jio recovery slot | `recovery` UBI volume with an OpenWrt initramfs (156 eraseblocks) |
| Stock restore | Jio service tool | `restore-stock` + `restore.sh` + a locally built `stock.img` |

The merged UBI is 225 MiB:

```text
0x0000000  mtd23 rootfs     80 MiB
0x0500000  mtd24 rootfs_1   80 MiB
0x0A00000  mtd25 customfs   65 MiB
```

The permanent install sets `rootfs_data_max=0x4000000` before `sysupgrade
-n`. That reserves 64 MiB for the overlay and leaves room for the recovery
volume in the remaining UBI space.

## Files added to OpenWrt

| Path | Purpose |
|---|---|
| `/usr/sbin/restore-stock` | Verifies the recovery volume, saves the normal boot env, reboots into recovery |
| `/etc/recovery.md5` | Expected MD5 of the recovery volume, written by `setup-recovery.sh` |
| `/usr/sbin/tayga-clat` | Userspace CLAT start/stop/status |
| `/etc/hotplug.d/iface/95-tayga-clat` | Starts/stops the CLAT with `wan6` |
| `/etc/fw_env.config` | Points `fw_setenv`/`fw_printenv` at `0:APPSBLENV` |

The restore scripts are not part of the community OpenWrt image. They are
copied to the router after the permanent install.

## UCI configuration

### WAN

```text
network.wan1015      device, 8021q, ifname wan, vid 1015, macaddr <stock WAN MAC>
network.wan          interface, proto none, device wan.1015
network.wan6         interface, proto dhcpv6, device wan.1015,
                     reqaddress try, reqprefix auto, ip6ifaceid eui64,
                     peerdns 1, defaultroute 1
network.globals      no explicit dhcp_default_duid
network.lan          delegate 1, ip6assign 64, ip6class wan6, ip6ifaceid eui64
```

### DHCP/RA

```text
dhcp.lan.ra=server
dhcp.lan.dhcpv6=disabled
dhcp.lan.ndp=relay
dhcp.lan.ndproxy_routing=1
dhcp.lan.ra_useleasetime=0
dhcp.lan.ra_dns=1
dhcp.lan.ra_slaac=1
dhcp.lan.ra_lifetime=1800
dhcp.lan.ra_maxinterval=30
dhcp.lan.dns_service=1
```

### Firewall

```text
firewall.clat        zone, device clat0, input REJECT, output ACCEPT,
                     forward REJECT, masq 1, mtu_fix 1
firewall wan zone    masq 1, masq6 1, mtu_fix 1, network wan + wan6
forwarding           lan -> clat
forwarding           clat -> wan
```

`masq6` also NAT66s native LAN IPv6. It is functional but not transparent;
a narrower nft rule scoped to `fd64:464:464:464::/64` can replace it later.

### CLAT

`tayga` is configured with:

```text
tun-device clat0
ipv4-addr 192.0.0.1
ipv6-addr fd64:464:464:464::1
prefix 64:ff9b::/96
map 192.0.0.2 fd64:464:464:464::2
```

Packet path:

```text
LAN IPv4 -> fw4 clat zone (masq to 192.0.0.2) -> clat0 -> tayga
  -> IPv6 src fd64:464:464:464::2, dst 64:ff9b::a.b.c.d
  -> fw4 wan zone (masq6 to the DHCPv6 /128) -> wan.1015 -> ODU
```

## What is not modified

- ODU firmware, ODU WebUI, ODU cell lock, and ODU bridge/`mod` mode.
- IDU hardware, bootloader binaries, ART/calibration partitions.
- The stock backup itself; it stays on the laptop/USB drive.
- Jio's network-side configuration.

## Reverting the bootloader without flashing

While still in the stage-1 RAM initramfs, stock can be restored with three
environment commands and a reboot:

```sh
fw_setenv bootcmd bootipq
fw_setenv -u mtdids
fw_setenv -u mtdparts
reboot
```

After the permanent install, use the recovery volume and
[`RESTORE-STOCK.md`](RESTORE-STOCK.md). If OpenWrt cannot boot, UART/TFTP is
the only path.
