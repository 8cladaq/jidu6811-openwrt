#!/bin/sh
# ram-test-tayga.sh - one-shot Jio WAN + userspace CLAT test for the OpenWrt
# initramfs on the JIDU6811.  Nothing is written to flash; a power-cycle
# returns to stock.
#
# Run ON the OpenWrt initramfs as root, with tayga-clat.sh in the same dir:
#   scp ram-test-tayga.sh tayga-clat.sh root@192.168.1.1:/tmp/
#   ssh root@192.168.1.1 'sh /tmp/ram-test-tayga.sh wan'
#
# The ODU-facing port in the community image is named "wan" (2.5G, blue port).

set -eu

WAN_DEV="${1:-wan}"
WAN_MAC="${WAN_MAC:-}"
VLAN_ID="${VLAN_ID:-1015}"
NAT64_PREFIX="${NAT64_PREFIX:-64:ff9b::/96}"
VLAN_DEV="$WAN_DEV.$VLAN_ID"
HERE=$(cd "$(dirname "$0")" 2>/dev/null && pwd || echo /tmp)

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" = "0" ] || die "run as root"
ip link show "$WAN_DEV" >/dev/null 2>&1 || die "no such device: $WAN_DEV"
[ -f "$HERE/tayga-clat.sh" ] || die "tayga-clat.sh not found next to this script"

if [ -z "$WAN_MAC" ]; then
	WAN_MAC=$(cat "/sys/class/net/$WAN_DEV/address" 2>/dev/null || true)
	[ -n "$WAN_MAC" ] || die "WAN_MAC not set and cannot read the $WAN_DEV address"
	say "WARNING: WAN_MAC not set; using $WAN_MAC"
	say "         This is only correct if it matches the stock Jio WAN MAC."
fi

say "== Jio WAN + tayga CLAT (RAM test) =="
say "port $WAN_DEV -> $VLAN_DEV, MAC $WAN_MAC, NAT64 $NAT64_PREFIX"

# ---- backup -------------------------------------------------------------- #
mkdir -p /root/jio-wan-backup
STAMP=$(date +%Y%m%d-%H%M%S)
for f in network dhcp firewall; do
	[ -f "/etc/config/$f" ] && cp "/etc/config/$f" "/root/jio-wan-backup/$f.$STAMP"
done

# ---- VLAN 1015 + DHCPv6 -------------------------------------------------- #
uci -q delete network.wan1015 || true
uci set network.wan1015=device
uci set network.wan1015.type='8021q'
uci set network.wan1015.ifname="$WAN_DEV"
uci set network.wan1015.vid="$VLAN_ID"
uci set network.wan1015.name="$VLAN_DEV"
uci set network.wan1015.macaddr="$WAN_MAC"

# no 464xlat interface: this build has no nat46; tayga fills the CLAT role
uci -q delete network.wan || true
uci set network.wan=interface
uci set network.wan.proto='none'
uci set network.wan.device="$VLAN_DEV"

uci -q delete network.wan6 || true
uci set network.wan6=interface
uci set network.wan6.proto='dhcpv6'
uci set network.wan6.device="$VLAN_DEV"
uci set network.wan6.reqaddress='try'
uci set network.wan6.reqprefix='auto'
uci set network.wan6.ip6ifaceid='eui64'
uci set network.wan6.peerdns='1'
uci set network.wan6.defaultroute='1'
uci set network.wan6.metric='0'

# stock had no explicit DUID: odhcp6c must derive DUID-LL from the cloned MAC,
# otherwise the Jio BNG ignores the SOLICIT.
uci -q delete network.globals.dhcp_default_duid || true

uci set network.lan.delegate='1'
uci set network.lan.ip6assign='64'
uci set network.lan.ip6class='wan6'
uci set network.lan.ip6ifaceid='eui64'

uci set dhcp.lan=dhcp
uci set dhcp.lan.interface='lan'
uci set dhcp.lan.ra='server'
uci set dhcp.lan.dhcpv6='disabled'
uci set dhcp.lan.ndp='relay'
uci set dhcp.lan.ndproxy_routing='1'
uci set dhcp.lan.ra_useleasetime='0'
uci set dhcp.lan.ra_dns='1'
uci set dhcp.lan.ra_slaac='1'
uci set dhcp.lan.ra_lifetime='1800'
uci set dhcp.lan.ra_maxinterval='30'
uci set dhcp.lan.dns_service='1'

uci commit network
uci commit dhcp

say "[*] reloading network"
/etc/init.d/network reload >/dev/null 2>&1 || /etc/init.d/network restart
/etc/init.d/odhcpd restart >/dev/null 2>&1 || true
# the first SOLICIT can race the link-local address; a clean ifup retries it
sleep 5
ifup wan6 >/dev/null 2>&1 || true

say "[*] waiting for the DHCPv6 lease (up to 60 s)"
i=0
while [ "$i" -lt 60 ]; do
	if ip -6 route show default | grep -q . && ip -6 addr show dev "$VLAN_DEV" scope global | grep -q inet6; then
		break
	fi
	i=$((i + 1)); sleep 1
done
if ! ip -6 route show default | grep -q .; then
	say "[-] no IPv6 default route. log:"
	logread | grep -iE 'odhcp6c|wan6' | tail -15
	die "DHCPv6 did not come up"
fi
say "[+] IPv6 up:"
ip -6 addr show dev "$VLAN_DEV" scope global | grep inet6 || true
ip -6 route show default

# ---- tayga --------------------------------------------------------------- #
say "[*] installing tayga"
apk update >/dev/null 2>&1 || true
apk add tayga || die "apk add tayga failed"
cp "$HERE/tayga-clat.sh" /usr/sbin/tayga-clat
chmod +x /usr/sbin/tayga-clat

# ---- firewall ------------------------------------------------------------ #
say "[*] configuring firewall"
uci -q delete firewall.clat || true
uci set firewall.clat=zone
uci set firewall.clat.name='clat'
uci set firewall.clat.device='clat0'
uci set firewall.clat.input='REJECT'
uci set firewall.clat.output='ACCEPT'
uci set firewall.clat.forward='REJECT'
uci set firewall.clat.masq='1'
uci set firewall.clat.mtu_fix='1'

WAN_IDX=$(uci show firewall | sed -n "s/^firewall\.@zone\[\([0-9]*\)\]\.name='wan'$/\1/p" | head -n1)
[ -n "$WAN_IDX" ] || die "no firewall wan zone"
uci -q delete "firewall.@zone[$WAN_IDX].network" || true
uci add_list "firewall.@zone[$WAN_IDX].network=wan"
uci add_list "firewall.@zone[$WAN_IDX].network=wan6"
uci set "firewall.@zone[$WAN_IDX].masq=1"
uci set "firewall.@zone[$WAN_IDX].masq6=1"
uci set "firewall.@zone[$WAN_IDX].mtu_fix=1"

has_fwd() {
	uci show firewall | awk -F= -v s="$1" -v d="$2" '
		/\.src=/ { sec=$1; sub(/\.src$/,"",sec); v=$2; gsub(/'\''/,"",v); if (v==s) src[sec]=1 }
		/\.dest=/ { sec=$1; sub(/\.dest$/,"",sec); v=$2; gsub(/'\''/,"",v); if (v==d && src[sec]) f=1 }
		END { exit !f }'
}
has_fwd lan clat || { uci add firewall forwarding >/dev/null; uci set "firewall.@forwarding[-1].src=lan"; uci set "firewall.@forwarding[-1].dest=clat"; }
has_fwd clat wan || { uci add firewall forwarding >/dev/null; uci set "firewall.@forwarding[-1].src=clat"; uci set "firewall.@forwarding[-1].dest=wan"; }
uci commit firewall
fw4 reload || /etc/init.d/firewall reload || true

# ---- start CLAT ---------------------------------------------------------- #
say "[*] starting tayga CLAT"
/usr/sbin/tayga-clat start || die "tayga-clat start failed"
# reload again now that clat0 exists, so the clat zone is definitely populated
fw4 reload || /etc/init.d/firewall reload || true

# ---- test ---------------------------------------------------------------- #
sleep 2
say ""
say "== result =="
/usr/sbin/tayga-clat status || true
say "-- IPv4 default --"
ip -4 route show default
say "-- ping 1.1.1.1 --"
ping -4 -c3 -W4 1.1.1.1 2>&1 | tail -4 || true
say "-- ping IPv6 --"
ping -6 -c2 -W4 2606:4700:4700::1111 2>&1 | tail -3 || true
say "-- DNS64 prefix --"
nslookup -type=AAAA ipv4only.arpa 2>&1 | grep -E 'Address: .*:' | head -2 || true
say "-- HTTPS over CLAT --"
wget -q -T 8 -O /dev/null http://1.1.1.1 && say "[+] http://1.1.1.1 OK" || say "[-] http fetch failed"
say ""
say "Config backup: /root/jio-wan-backup/"
