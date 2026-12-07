#!/bin/sh
# tayga-clat.sh - userspace 464XLAT CLAT for the Jio AirFiber IDU (JIDU6811)
#
# The community OpenWrt snapshot for this target has NO nat46/kmod-464xlat,
# so the in-tree "464xlat" protocol cannot work.  tayga (userspace, TUN only)
# fills the same role: it translates IPv4 <-> IPv6 against Jio's NAT64 prefix.
#
# Topology / packet path:
#   LAN IPv4 --(fw4 clat zone: masq to 192.0.0.2)--> clat0
#     --tayga--> IPv6 src fd64:464:464:464::2, dst 64:ff9b::a.b.c.d
#     --(fw4 wan zone: masq6 to the DHCPv6 /128)--> wan.1015 --> ODU
#   Replies return to the /128, conntrack restores the ULA destination,
#   the fd64:464:464:464::/64 route hands the packet back to tayga.
#
# Usage: tayga-clat.sh start|stop|status
# Requires: apk add tayga ; firewall zone "clat" (see install-tayga-clat.sh)

DEV=clat0
CONF=/var/run/tayga-clat.conf
PID=/var/run/tayga-clat.pid
DATA=/var/run/tayga-clat
V4_HOST=192.0.0.2
V4_TAYGA=192.0.0.1
NET6=fd64:464:464:464
CLAT6=$NET6::2
TAYGA6=$NET6::1
WAN_DEV=${WAN_DEV:-wan.1015}
NAT64_PREFIX=${NAT64_PREFIX:-64:ff9b::/96}

log() { logger -t tayga-clat "$*" 2>/dev/null; echo "$*"; }

wan6_addr() {
	ip -6 -o addr show dev "$WAN_DEV" scope global 2>/dev/null |
		awk '{split($4, a, "/"); print a[1]; exit}'
}

pref64() {
	local p
	p=$(nslookup -type=AAAA ipv4only.arpa 2>/dev/null |
		awk '/^Address: .*:/ {print $2}' |
		grep -E ':c000:aa$|:c000:ab$' | head -n1 |
		sed -E 's/c000:a[ab]$//')
	[ -n "$p" ] && echo "$p/96" || echo "$NAT64_PREFIX"
}

stop() {
	[ -s "$PID" ] && kill "$(cat "$PID")" 2>/dev/null
	rm -f "$PID"
	ip route del default dev "$DEV" 2>/dev/null
	ip -6 route del "$NET6::/64" dev "$DEV" 2>/dev/null
	sleep 1
	ip link show "$DEV" >/dev/null 2>&1 && ip link del "$DEV" 2>/dev/null
	log "stopped"
}

start() {
	local addr mtu p n=0
	addr=$(wan6_addr)
	[ -n "$addr" ] || { log "no global IPv6 on $WAN_DEV - is wan6 up?"; return 1; }
	command -v tayga >/dev/null || { log "tayga is not installed"; return 1; }
	# odhcp6c installs the default route with "from <delegated /64>"; tayga
	# sources from the ULA fd64::/64, which that route does not match, so add a
	# generic default via the same gateway for the translated traffic.
	gw=$(ip -6 route show default | sed -n 's/.*via \([^ ]*\).*/\1/p' | head -n1)
	w=0
	while [ -z "$gw" ] && [ "$w" -lt 10 ]; do
		w=$((w + 1)); sleep 1
		gw=$(ip -6 route show default | sed -n 's/.*via \([^ ]*\).*/\1/p' | head -n1)
	done
	[ -n "$gw" ] && ip -6 route replace default via "$gw" dev "$WAN_DEV" metric 100 2>/dev/null
	stop >/dev/null 2>&1

	mtu=$(cat "/sys/class/net/$WAN_DEV/mtu" 2>/dev/null || echo 1500)
	p=$(pref64)
	mkdir -p "$DATA"
	cat > "$CONF" <<EOF
tun-device $DEV
ipv4-addr $V4_TAYGA
ipv6-addr $TAYGA6
prefix $p
data-dir $DATA
map $V4_HOST $CLAT6
EOF
	tayga -c "$CONF" -p "$PID" || { log "tayga failed to start"; return 1; }
	while ! ip link show "$DEV" >/dev/null 2>&1; do
		n=$((n + 1))
		[ "$n" -gt 10 ] && { log "$DEV did not appear"; return 1; }
		sleep 1
	done
	ip link set "$DEV" up mtu "$mtu"
	ip addr replace "$V4_HOST/32" dev "$DEV"
	ip route replace "$V4_TAYGA/32" dev "$DEV"
	ip -6 route replace "$NET6::/64" dev "$DEV"
	# IPv4 route MTU = WAN MTU - 20 (v4->v6 header growth); link MTU stays full size
	ip route replace default dev "$DEV" mtu "$((mtu - 20))"
	log "started: $V4_HOST <-> $CLAT6, prefix $p, mtu $((mtu - 20))/$mtu, via $WAN_DEV ($addr)"
}

status() {
	if [ -s "$PID" ] && kill -0 "$(cat "$PID")" 2>/dev/null; then
		echo "tayga: running (pid $(cat "$PID"))"
	else
		echo "tayga: not running"
	fi
	ip -br addr show "$DEV" 2>/dev/null || echo "$DEV: absent"
	ip route show default
	[ -s "$CONF" ] && sed -n 's/^prefix /pref64: /p' "$CONF"
}

case "${1:-}" in
	start) start ;;
	stop) stop ;;
	status) status ;;
	*) echo "usage: $0 start|stop|status" >&2; exit 2 ;;
esac
