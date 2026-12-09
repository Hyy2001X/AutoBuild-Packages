#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
#
# Collect currently known IPv4/IPv6 neighbours and print one record per
# address as tab separated values:
#
#   <mac> <TAB> <interface> <TAB> <address> <TAB> <hostname>
#
# The output is intentionally line based instead of JSON: it avoids any
# quoting/escaping problems with DHCP hostnames and is trivial to consume
# from the LuCI JavaScript view.
#
# IPv4 data comes from /proc/net/arp, IPv6 data from `ip -6 neigh show`.
# Hostnames come from the dnsmasq lease file; the LuCI view additionally
# merges host hints obtained through luci-rpc.
#
# Static IP clients which never talked to the router would not appear in the
# neighbour table at all.  To discover them, a rate limited ping sweep of the
# directly connected LAN subnets is started in the background.  The sweep
# triggers ARP resolution for every address, so devices show up even when
# they filter ICMP.

PATH="/usr/sbin:/usr/bin:/sbin:/bin"
export PATH
LC_ALL=C
export LC_ALL

SCAN_INTERVAL=60
SCAN_STAMP=/var/run/onliner.scan
SCAN_LOCK=/var/run/onliner.scan.lock

# Sweep directly connected private IPv4 networks.  The ping payload is not
# important: the kernel performs ARP resolution before sending the echo
# request, so even ICMP-filtering devices create a neighbour entry.
scan_lan() {
	trap 'rm -rf "$SCAN_LOCK"' EXIT INT TERM

	default_dev=$(ip route show default 2>/dev/null | awk '
		{
			for (i = 1; i <= NF; i++)
				if ($i == "dev") {
					print $(i + 1)
					exit
				}
		}')

	routes=$(ip -4 route show 2>/dev/null | awk -v def="$default_dev" '
		function is_private(ip, a) {
			split(ip, a, ".")
			return (a[1] == 10 ||
			        (a[1] == 172 && a[2] >= 16 && a[2] <= 31) ||
			        (a[1] == 192 && a[2] == 168))
		}

		{
			dev = ""
			src = ""

			for (i = 1; i <= NF; i++) {
				if ($i == "dev")
					dev = $(i + 1)
				else if ($i == "src")
					src = $(i + 1)
			}

			if (dev == "" || dev == "lo" || dev == def)
				next

			# Never sweep WAN, tunnel or container interfaces.
			if (dev ~ /^(wan|ppp|wwan|tun|tap|wg|docker|veth|br-wan)/)
				next

			if ($1 !~ /\//)
				next

			split($1, n, "/")

			if (!is_private(n[1]))
				next

			print n[1] "|" n[2] "|" src "|" dev
		}')

	[ -n "$routes" ] || return 0

	total=0

	while IFS='|' read -r net prefix src dev; do
		[ -n "$net" ] || continue

		# For subnets larger than /22, only sweep the /24 containing the
		# router address instead of flooding the whole network.
		for address in $(awk -v net="$net" -v prefix="$prefix" -v src="$src" '
			function ip2int(s, a) {
				split(s, a, ".")
				return ((a[1] * 256 + a[2]) * 256 + a[3]) * 256 + a[4]
			}

			function int2ip(n) {
				return sprintf("%d.%d.%d.%d",
					int(n / 16777216) % 256,
					int(n / 65536) % 256,
					int(n / 256) % 256,
					n % 256)
			}

			BEGIN {
				if (prefix < 22 || prefix > 32) {
					if (src != "") {
						split(src, a, ".")
						net = a[1] "." a[2] "." a[3] ".0"
					}
					else {
						split(net, a, ".")
						net = a[1] "." a[2] "." a[3] ".0"
					}

					prefix = 24
				}

				base = ip2int(net)
				size = 2 ^ (32 - prefix)
				first = base + 1
				last = base + size - 2

				if (prefix >= 31) {
					first = base
					last = base + size - 1
				}

				for (i = first; i <= last; i++) {
					ip = int2ip(i)

					if (src != "" && ip == src)
						continue

					print ip
				}
			}'); do
			[ "$total" -ge 1024 ] && break 2

			ping -q -c 1 -W 1 "$address" >/dev/null 2>&1 &
			total=$((total + 1))

			[ $((total % 32)) -eq 0 ] && wait
		done
	done <<EOF
$routes
EOF

	wait
}

maybe_scan() {
	now=$(date +%s 2>/dev/null) || return 0
	last=$(cat "$SCAN_STAMP" 2>/dev/null) || last=0

	case "$last" in
		''|*[!0-9]*) last=0 ;;
	esac

	[ $((now - last)) -lt "$SCAN_INTERVAL" ] && return 0

	if [ -d "$SCAN_LOCK" ]; then
		mtime=$(stat -c %Y "$SCAN_LOCK" 2>/dev/null) || mtime=0
		age=$((now - mtime))

		# Stale lock from a killed scan; clear it and start over.
		if [ "$age" -lt 300 ]; then
			return 0
		fi

		rm -rf "$SCAN_LOCK"
	fi

	mkdir "$SCAN_LOCK" 2>/dev/null || return 0
	echo "$now" > "$SCAN_STAMP"

	scan_lan >/dev/null 2>&1 &
}

maybe_scan

exec awk '
function clean(value) {
	gsub(/[\t\r\n]/, " ", value)
	return value
}

# Emit one address for a MAC. Duplicate MAC/address pairs are ignored.
function emit(mac, device, address) {
	if (mac == "" || address == "")
		return
	if (mac == "00:00:00:00:00:00")
		return
	if (address == "0.0.0.0")
		return
	if (tolower(address) ~ /^fe80:/)
		return
	if (seen[mac SUBSEP address]++)
		return

	# Refresh the neighbour entry in the background.  This mirrors the
	# behaviour of the old Lua implementation: entries are shown at once and
	# the next poll benefits from the refreshed ARP/NDP state.
	if (!probed[address]++)
		system("ping -q -c 1 -W 1 " address " >/dev/null 2>&1 &")

	printf "%s\t%s\t%s\t%s\n", mac, clean(device), clean(address), clean(name[mac])
}

BEGIN {
	# dnsmasq DHCP leases: <expiry> <mac> <ip> <hostname> <client-id>
	while ((getline line < "/tmp/dhcp.leases") > 0) {
		count = split(line, field, /[ \t]+/)
		if (count >= 4) {
			mac = tolower(field[2])
			if (field[4] != "" && field[4] != "*")
				name[mac] = field[4]
		}
	}
	close("/tmp/dhcp.leases")

	# IPv4 neighbours: IP address, HW type, Flags, HW address, Mask, Device
	while ((getline line < "/proc/net/arp") > 0) {
		count = split(line, field, /[ \t]+/)
		if (count >= 6 && field[1] != "IP" &&
		    (field[3] == "0x2" || field[3] == "0x6")) {
			emit(tolower(field[4]), field[6], field[1])
		}
	}
	close("/proc/net/arp")

	# IPv6 neighbours: <address> dev <iface> lladdr <mac> <state>
	command = "ip -6 neigh show 2>/dev/null"
	while ((command | getline line) > 0) {
		count = split(line, field, /[ \t]+/)
		address = field[1]
		device = ""
		linkaddr = ""

		for (i = 2; i <= count; i++) {
			if (field[i] == "dev" && i < count) {
				device = field[i + 1]
				i++
			}
			else if (field[i] == "lladdr" && i < count) {
				linkaddr = tolower(field[i + 1])
				i++
			}
		}

		if (linkaddr != "" && field[count] != "FAILED" &&
		    field[count] != "INCOMPLETE")
			emit(linkaddr, device, address)
	}
	close(command)
}
'
