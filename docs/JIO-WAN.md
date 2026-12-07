# Jio WAN on OpenWrt (JIDU6811)

Jio AirFiber 5G SA is **IPv6-only** on the wire. The ODU is a bridge; the
IDU is responsible for the VLAN, DHCPv6 session, and the 464XLAT/CLAT glue
that gives LAN clients IPv4.

Vanilla OpenWrt does not bring this up by itself. The stock Jio firmware
does it with `464xlat`; the community build for this target does not include
`nat46`/`kmod-464xlat`, so this repository uses userspace `tayga` for the
CLAT role.

## What the stock firmware does

Captured from a JIDU6811 on Jio firmware `JIO_JIDU6J11_R3.2.6` in `wanmode =
mod`:

| Piece | Stock value |
|---|---|
| ODU-facing port | `eth0`, 2.5G |
| Session VLAN | 802.1Q VLAN **1015** |
| WAN MAC | the unit's stock WAN MAC; Jio binds the session to it |
| IPv6 WAN | `proto dhcpv6`, `reqaddress try`, `reqprefix auto`, `ip6ifaceid eui64` |
| IPv6 result | a global `/128` plus a delegated `/64` |
| IPv4 WAN | `proto 464xlat`, NAT64 prefix `64:ff9b::/96` |
| LAN IPv6 | `ip6assign 64`, `ip6class wan6`, `ra server`, `dhcpv6 disabled`, `ndp relay` |
| Firewall | `wan` zone contains `wan` + `wan6`, `masq 1`, `mtu_fix 1` |

The important part is not the IPv6 lease alone. IPv4 only exists through
NAT64/CLAT against `64:ff9b::/96`.

## Finding the WAN MAC

Use the MAC that the stock firmware used on the ODU-facing interface. It is
usually printed on the IDU label and is present in the stock `network`
config. Do **not** use a random MAC: the Jio BNG binds the DHCPv6 session to
the stock address, and a mismatch can leave you with no lease.

If the OpenWrt `wan` interface already has the factory MAC, you can omit
`WAN_MAC`; the test script will read it from
`/sys/class/net/wan/address` and print a warning. Otherwise pass it
explicitly:

```sh
WAN_MAC=xx:xx:xx:xx:xx:xx
```

The MAC is intentionally not published in this repository.

## Packet path with tayga

```text
LAN IPv4
  └─ fw4 clat zone: masq to 192.0.0.2
       └─ clat0
            └─ tayga: IPv4 → IPv6
                 src fd64:464:464:464::2
                 dst 64:ff9b::a.b.c.d
                 └─ fw4 wan zone: masq6 to the DHCPv6 /128
                      └─ wan.1015 → ODU
```

Replies return to the `/128`, conntrack restores the ULA destination, and
the `fd64:464:464:464::/64` route hands the packet back to tayga.

## RAM test (stage 1)

Copy the scripts and run the one-shot test:

```sh
scp -O wan/ram-test-tayga.sh wan/tayga-clat.sh root@192.168.1.1:/tmp/
ssh root@192.168.1.1 \
  'WAN_MAC=xx:xx:xx:xx:xx:xx sh /tmp/ram-test-tayga.sh wan'
```

The script:

- backs up `network`, `dhcp`, and `firewall` to `/root/jio-wan-backup/`;
- creates `wan.1015` with the cloned MAC;
- creates `wan6` as DHCPv6 with `reqaddress try`, `reqprefix auto`,
  `ip6ifaceid eui64`;
- removes any explicit DUID so `odhcp6c` derives DUID-LL from the cloned MAC;
- configures LAN RA/NDP relay;
- installs `tayga` and starts the CLAT;
- tests IPv4, IPv6, DNS64, and HTTP.

Expected:

```text
ping -4 -c3 1.1.1.1                  # 3/3 replies
ping -6 -c2 2606:4700:4700::1111     # replies
wget -q -T 8 -O /dev/null http://1.1.1.1   # OK
```

Nothing is written to flash; a power cycle returns to stock.

### Gotcha 1: the initramfs clock starts at 1970

`apk` fails TLS verification until the clock is set. Set it before running
the RAM test. On a fresh initramfs:

```sh
date -s '2026-12-07 12:00:00'
```

Use the current UTC time. On an installed system NTP handles this
automatically.

### Gotcha 2: the DHCPv6 default route is source-specific

`odhcp6c` installs:

```text
default from <delegated /64> via <gateway>
```

tayga sources from the ULA `fd64:464:464:464::/64`, which does not match
that route, so translated packets fail with `Network unreachable`.
`tayga-clat.sh` adds a generic route after the lease:

```sh
ip -6 route replace default via <gateway> dev wan.1015 metric 100
```

Do not remove it.

## Persistent install

After stage 2:

```sh
scp -O wan/install-tayga-clat.sh wan/tayga-clat.sh root@192.168.1.1:/tmp/
ssh root@192.168.1.1 'sh /tmp/install-tayga-clat.sh'
```

The installer:

- installs `tayga` with `apk`;
- installs `/usr/sbin/tayga-clat`;
- creates the `clat` firewall zone on `clat0`;
- adds `lan → clat` and `clat → wan` forwardings;
- sets `masq6` on the `wan` zone;
- installs `/etc/hotplug.d/iface/95-tayga-clat` to start/stop with `wan6`.

Then configure the WAN interface itself. The RAM test script writes the UCI
configuration; on an installed system you can either run it once (it is
idempotent) or apply the same settings manually:

```sh
uci set network.wan1015=device
uci set network.wan1015.type='8021q'
uci set network.wan1015.ifname='wan'
uci set network.wan1015.vid='1015'
uci set network.wan1015.name='wan.1015'
uci set network.wan1015.macaddr='xx:xx:xx:xx:xx:xx'

uci set network.wan=interface
uci set network.wan.proto='none'
uci set network.wan.device='wan.1015'

uci set network.wan6=interface
uci set network.wan6.proto='dhcpv6'
uci set network.wan6.device='wan.1015'
uci set network.wan6.reqaddress='try'
uci set network.wan6.reqprefix='auto'
uci set network.wan6.ip6ifaceid='eui64'
uci set network.wan6.peerdns='1'
uci set network.wan6.defaultroute='1'

uci -q delete network.globals.dhcp_default_duid

uci set network.lan.delegate='1'
uci set network.lan.ip6assign='64'
uci set network.lan.ip6class='wan6'
uci set network.lan.ip6ifaceid='eui64'

uci commit network
```

Configure `dhcp.lan` as in `ram-test-tayga.sh`, then reload:

```sh
/etc/init.d/network reload
/etc/init.d/odhcpd restart
ifup wan6
/usr/sbin/tayga-clat start
fw4 reload
```

## Verify

```sh
ip -6 addr show dev wan.1015 scope global
ip -6 route show default
ip -4 route show default
/usr/sbin/tayga-clat status
ping -4 -c3 1.1.1.1
ping -6 -c2 2606:4700:4700::1111
wget -q -T 8 -O /dev/null http://1.1.1.1
```

## Firewall caveat

`masq6` on the `wan` zone also NAT66s native LAN IPv6. It works, but it is
not transparent for inbound IPv6. A narrower nft rule scoped to
`fd64:464:464:464::/64` can replace it later. The stock firmware uses a
similar CLAT masquerade, so this is functional, not ideal.

## Rollback

The RAM test backs up the original config to `/root/jio-wan-backup/`:

```sh
cp /root/jio-wan-backup/network.<stamp> /etc/config/network
cp /root/jio-wan-backup/dhcp.<stamp>    /etc/config/dhcp
cp /root/jio-wan-backup/firewall.<stamp> /etc/config/firewall
reboot
```

`install-tayga-clat.sh` does not remove packages. To undo it manually:

```sh
/etc/init.d/firewall stop
rm -f /etc/hotplug.d/iface/95-tayga-clat /usr/sbin/tayga-clat
uci delete firewall.clat
# remove the lan→clat and clat→wan forwardings, and masq6 if you added it
uci commit firewall
/etc/init.d/firewall start
```

## Why not `464xlat`?

The in-tree `464xlat` protocol needs `nat46`/`kmod-464xlat`. This community
build is kernel 6.18.44 and the target package feed is on 6.18.66; no
matching `nat46` module is published. `tayga` is userspace and only needs a
TUN device, so it works on this image.

If a matching `kmod-nat46` becomes available, the stock-style `464xlat`
protocol is the cleaner long-term option.
