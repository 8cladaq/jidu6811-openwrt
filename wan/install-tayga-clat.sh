#!/bin/sh
# install-tayga-clat.sh - install and wire up the userspace CLAT on an
# installed OpenWrt system (run after stage 2, or manually in initramfs for a test).
#
# Run as root on the router:
#   sh /tmp/install-tayga-clat.sh
#
# It expects tayga-clat.sh next to it (same directory) or in /tmp.

set -e
HERE=$(cd "$(dirname "$0")" 2>/dev/null && pwd || echo /tmp)
SRC="$HERE/tayga-clat.sh"
[ -f "$SRC" ] || SRC=/tmp/tayga-clat.sh
[ -f "$SRC" ] || { echo "tayga-clat.sh not found"; exit 1; }

echo "[*] installing tayga"
apk update >/dev/null 2>&1 || true
apk add tayga || { echo "[-] apk add tayga failed (offline?)"; exit 1; }

echo "[*] installing /usr/sbin/tayga-clat"
cp "$SRC" /usr/sbin/tayga-clat
chmod +x /usr/sbin/tayga-clat

echo "[*] firewall: clat zone + forwardings + masq6 on wan"
# fw4 zone bound directly to the tayga device
uci -q delete firewall.clat || true
uci set firewall.clat=zone
uci set firewall.clat.name='clat'
uci set firewall.clat.device='clat0'
uci set firewall.clat.input='REJECT'
uci set firewall.clat.output='ACCEPT'
uci set firewall.clat.forward='REJECT'
uci set firewall.clat.masq='1'
uci set firewall.clat.mtu_fix='1'

# wan zone: masq6 rewrites the CLAT's ULA source to the DHCPv6 /128 that Jio
# routes back.  NOTE: this also NAT66s native LAN IPv6 (functional, but not
# transparent).  Can be narrowed to a single nft rule later.
WAN_IDX=$(uci show firewall | sed -n "s/^firewall\.@zone\[\([0-9]*\)\]\.name='wan'$/\1/p" | head -n1)
[ -n "$WAN_IDX" ] || { echo "[-] no wan firewall zone"; exit 1; }
uci set "firewall.@zone[$WAN_IDX].masq6=1"

# forwardings (skip if already present); uci show prints src/dest on separate lines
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

echo "[*] hotplug: start/stop with wan6"
cat > /etc/hotplug.d/iface/95-tayga-clat <<'EOF'
#!/bin/sh
[ "$INTERFACE" = "wan6" ] || exit 0
case "$ACTION" in
	ifup) /usr/sbin/tayga-clat start ;;
	ifdown) /usr/sbin/tayga-clat stop ;;
esac
EOF
chmod +x /etc/hotplug.d/iface/95-tayga-clat

echo "[*] starting CLAT now (safe to re-run after wan6 is up)"
/usr/sbin/tayga-clat start || echo "[-] not up yet; run: /usr/sbin/tayga-clat start"
fw4 reload || /etc/init.d/firewall reload || true

echo "[*] test:"
echo "    ping -4 -c2 1.1.1.1"
echo "    ping -6 -c2 2606:4700:4700::1111"
