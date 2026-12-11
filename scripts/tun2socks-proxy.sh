#!/usr/bin/env bash
# tun2socks-proxy.sh — generic, topology-agnostic tun2socks launcher for Linux.
#
# Give it any SOCKS5 proxy and it will:
#   1. Verify that every existing IPv4 default route has an explicit metric
#      greater than TUN_METRIC (refuses to run if any default route lacks a
#      metric, so the tunnel default route never clobbers or loses to it).
#   2. Auto-detect the outgoing interface and gateway needed to reach the proxy.
#   3. Install a /32 bypass route for remote proxies (prevents routing loops and
#      satisfies strict rp_filter=1 without changing sysctl settings).
#   4. Create a persist-off TUN device via tun2socks and apply the address, link
#      state and tunnel default route inside --tun-post-up only after the device
#      has carrier (no black-hole; automatic fallback when tun2socks exits).
#
# Usage:
#   tun2socks-proxy.sh [options] [PROXY]        start tun2socks (exec)
#   tun2socks-proxy.sh --dry-run [opts] [PROXY] print planned commands without applying
#   tun2socks-proxy.sh --status [opts] [PROXY]  show device, routes and proxy readiness
#   tun2socks-proxy.sh --cleanup [opts] [PROXY] remove stale device and bypass routes
#   tun2socks-proxy.sh --post-up                internal hook called by tun2socks
#
# Options (all also configurable via environment variables):
#   -p, --proxy URI          SOCKS5 proxy, e.g. socks5://192.168.1.10:7890
#                            or host:port or socks5://user:pass@host:port (env: PROXY)
#   -d, --device NAME        TUN interface name (default: tun2socks0, env: DEVICE)
#   -a, --addr CIDR          TUN IPv4 address/prefix (default: 198.19.255.1/30, env: ADDR)
#   -i, --interface IFACE    Outgoing interface for tun2socks; auto-detected by default,
#                            or 'none' to omit --interface (env: OUT_IFACE)
#       --metric N           Metric for the tunnel default route (default: 1, env: TUN_METRIC)
#   -b, --bypass CIDR        IPv4 CIDR to keep on the original route (repeatable;
#                            env: BYPASS_CIDRS, space/comma-separated)
#   -w, --wait SECONDS       Seconds to wait for proxy reachability (default: 60,
#                            0 = check once without waiting, env: WAIT_TIMEOUT)
#       --mtu N              Optional TUN MTU passed to tun2socks (env: MTU)
#       --loglevel LEVEL     tun2socks loglevel (default: info, env: LOGLEVEL)
#       --bin PATH           Path to tun2socks binary (env: TUN2SOCKS)
#   -h, --help               Show this help
#
# Requirements:
#   Linux, bash, iproute2, awk, /dev/net/tun, xjasonlyu/tun2socks (with --tun-post-up),
#   and root or CAP_NET_ADMIN. Works under systemd, supervisord, Docker or foreground.
#
# Notes:
#   * Existing default route(s) MUST carry an explicit metric > TUN_METRIC (e.g. metric 100);
#     otherwise the script exits with an error before modifying any route.
#   * Existing LAN / VPN / Docker specific routes (/1../32) automatically win over the
#     default route. For remote SSH management over public IP, pass --bypass <ip>/32.
#   * If the SOCKS5 proxy runs on localhost (127.0.0.1) on this same host, that local
#     proxy process itself must bypass the TUN device (via interface/fwmark) to avoid
#     a routing loop.
set -euo pipefail
export LC_ALL=C
export PATH="${PATH:+${PATH}:}/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

readonly SELF=$(readlink -f "${BASH_SOURCE[0]}")

# ── defaults (env-overridable) ───────────────────────────────────────────────
TUN2SOCKS=${TUN2SOCKS:-}
PROXY=${PROXY:-}
DEVICE=${DEVICE:-tun2socks0}
ADDR=${ADDR:-198.19.255.1/30}
OUT_IFACE=${OUT_IFACE:-}
TUN_METRIC=${TUN_METRIC:-1}
WAIT_TIMEOUT=${WAIT_TIMEOUT:-60}
BYPASS_CIDRS=${BYPASS_CIDRS:-}
MTU=${MTU:-}
LOGLEVEL=${LOGLEVEL:-info}

mode=run
dry_run=0
bypass_list=()

# Parsed/resolved proxy state
proxy_scheme=
proxy_userinfo=
proxy_host=
proxy_port=
proxy_is_ipv6=0
proxy_suffix=
proxy_ip=
proxy_family=
proxy_is_local=0
detected_iface=
detected_gw=
effective_iface=
tun2socks_proxy=
proxy_bypass_route=${PROXY_BYPASS_ROUTE:-}
extra_bypass_routes=${EXTRA_BYPASS_ROUTES:-}
last_wait_reason=

# ── helpers ──────────────────────────────────────────────────────────────────
log() { printf '%s %s\n' "$(date '+%F %T')" "$*"; }
warn() { printf '%s Warning: %s\n' "$(date '+%F %T')" "$*" >&2; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

usage() {
    awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$SELF"
}

run() {
    if (( dry_run )); then
        printf '+'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

check_base_deps() {
    [[ $(uname -s) == Linux ]] || die 'this script requires Linux'
    command -v ip >/dev/null 2>&1 || die 'missing dependency: ip (iproute2)'
    command -v awk >/dev/null 2>&1 || die 'missing dependency: awk'
}

has_net_admin() {
    [[ $(id -u) == 0 ]] && return 0
    local cap_hex
    cap_hex=$(awk '/^CapEff:/ { print $2 }' /proc/self/status 2>/dev/null) || return 1
    [[ $cap_hex =~ ^[0-9a-fA-F]+$ ]] && (( (16#$cap_hex & 0x1000) != 0 ))
}

require_net_admin() {
    has_net_admin || die 'must run as root or with CAP_NET_ADMIN'
}

require_uint() {
    local name=$1 val=$2 max=${3:-4294967295}
    [[ $val =~ ^[0-9]{1,10}$ ]] && (( 10#$val <= max )) || die "invalid $name: $val"
}

is_ipv4() {
    local ip=$1 octet
    local -a octets
    [[ $ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    IFS=. read -r -a octets <<< "$ip"
    for octet in "${octets[@]}"; do
        (( 10#$octet <= 255 )) || return 1
    done
    return 0
}

validate_ipv4_cidr() {
    local cidr=$1 ip prefix
    [[ $cidr == */* ]] || die "invalid IPv4 CIDR (missing /prefix): $cidr"
    ip=${cidr%/*}
    prefix=${cidr#*/}
    is_ipv4 "$ip" || die "invalid IPv4 address in CIDR: $cidr"
    [[ $prefix =~ ^[0-9]{1,2}$ ]] && (( 10#$prefix >= 1 && 10#$prefix <= 32 )) \
        || die "invalid prefix length in CIDR: $cidr"
}

resolve_tun2socks_bin() {
    if [[ -n $TUN2SOCKS ]]; then
        return 0
    fi
    if TUN2SOCKS=$(command -v tun2socks 2>/dev/null); then
        return 0
    fi
    TUN2SOCKS=/usr/local/bin/tun2socks
}

device_exists() { ip link show dev "$DEVICE" &>/dev/null; }

device_carrier() {
    local value
    value=$(cat "/sys/class/net/$DEVICE/carrier" 2>/dev/null) || value=0
    [[ $value == 1 ]]
}

route_field() {
    local line=$1 key=$2
    awk -v k="$key" '{ for (i = 1; i < NF; i++) if ($i == k) { print $(i + 1); exit } }' <<< "$line"
}

line_uses_device() {
    local line=$1 dev=$2
    awk -v d="$dev" '{ for (i = 1; i < NF; i++) if ($i == "dev" && $(i + 1) == d) { ok = 1; exit } } END { exit !ok }' <<< "$line"
}

# ── proxy parsing & probing ──────────────────────────────────────────────────
parse_proxy() {
    local raw=$1
    [[ -n $raw ]] || die 'missing proxy address (pass socks5://host:port or --proxy URI)'

    if [[ $raw != *://* ]]; then
        raw="socks5://${raw}"
    elif [[ $raw == socks5h://* ]]; then
        raw="socks5://${raw#socks5h://}"
    fi

    proxy_scheme=${raw%%://*}
    local rest=${raw#*://}
    local authority=${rest%%[/?#]*}
    proxy_suffix=${rest#"$authority"}

    proxy_userinfo=
    local hostport=$authority
    if [[ $authority == *@* ]]; then
        proxy_userinfo="${authority%@*}@"
        hostport=${authority##*@}
    fi

    if [[ $hostport == \[*\]* ]]; then
        proxy_host=${hostport#\[}
        proxy_host=${proxy_host%%\]*}
        local after=${hostport#*\]}
        [[ $after == :* ]] || die "missing port in proxy URI: $raw"
        proxy_port=${after#:}
        proxy_is_ipv6=1
    else
        [[ $hostport == *:* ]] || die "missing port in proxy URI: $raw"
        proxy_port=${hostport##*:}
        proxy_host=${hostport%:*}
        [[ $proxy_host != *:* ]] \
            || die "invalid host in proxy URI (wrap IPv6 addresses in brackets, e.g. [::1]:1080): $raw"
        proxy_is_ipv6=0
    fi

    [[ -n $proxy_host ]] || die "empty host in proxy URI: $raw"
    [[ $proxy_port =~ ^[0-9]{1,5}$ ]] && (( 10#$proxy_port >= 1 && 10#$proxy_port <= 65535 )) \
        || die "invalid port in proxy URI: $raw"
}

proxy_display() {
    if (( proxy_is_ipv6 )); then
        printf '%s://[%s]:%s' "$proxy_scheme" "$proxy_host" "$proxy_port"
    else
        printf '%s://%s:%s' "$proxy_scheme" "$proxy_host" "$proxy_port"
    fi
}

resolve_proxy_ip() {
    proxy_ip=
    proxy_family=
    if (( proxy_is_ipv6 )); then
        proxy_ip=$proxy_host
        proxy_family=6
    elif is_ipv4 "$proxy_host"; then
        proxy_ip=$proxy_host
        proxy_family=4
    else
        local resolved=
        if command -v getent >/dev/null 2>&1; then
            resolved=$(getent ahostsv4 "$proxy_host" 2>/dev/null | awk '$2 == "STREAM" { print $1; exit }' || true)
            if [[ -n $resolved ]]; then
                proxy_ip=$resolved
                proxy_family=4
            else
                resolved=$(getent ahostsv6 "$proxy_host" 2>/dev/null | awk '$2 == "STREAM" { print $1; exit }' || true)
                if [[ -n $resolved ]]; then
                    proxy_ip=$resolved
                    proxy_family=6
                else
                    resolved=$(getent hosts "$proxy_host" 2>/dev/null | awk 'NR == 1 { print $1 }' || true)
                    if [[ -n $resolved ]]; then
                        proxy_ip=$resolved
                        if is_ipv4 "$resolved"; then
                            proxy_family=4
                        else
                            proxy_family=6
                        fi
                    fi
                fi
            fi
        fi
        if [[ -z $proxy_ip ]]; then
            last_wait_reason="failed to resolve proxy host '${proxy_host}'"
            return 1
        fi
    fi

    # For socks5:// pass the resolved IP so tun2socks cannot deadlock on DNS
    # once the TUN device takes over default IPv4 routing.
    if [[ $proxy_scheme == socks5 ]]; then
        if [[ $proxy_family == 6 ]]; then
            tun2socks_proxy="socks5://${proxy_userinfo}[${proxy_ip}]:${proxy_port}${proxy_suffix}"
        else
            tun2socks_proxy="socks5://${proxy_userinfo}${proxy_ip}:${proxy_port}${proxy_suffix}"
        fi
    else
        if (( proxy_is_ipv6 )); then
            tun2socks_proxy="${proxy_scheme}://${proxy_userinfo}[${proxy_host}]:${proxy_port}${proxy_suffix}"
        else
            tun2socks_proxy="${proxy_scheme}://${proxy_userinfo}${proxy_host}:${proxy_port}${proxy_suffix}"
        fi
    fi
    return 0
}

proxy_open() {
    local target=${proxy_ip:-$proxy_host}
    local shell_bin=${BASH:-bash}
    if command -v timeout >/dev/null 2>&1; then
        timeout 2 "$shell_bin" -c ': > /dev/tcp/$1/$2' _ "$target" "$proxy_port" 2>/dev/null && return 0
    elif command -v nc >/dev/null 2>&1; then
        nc -z -w 2 "$target" "$proxy_port" 2>/dev/null && return 0
    else
        "$shell_bin" -c ': > /dev/tcp/$1/$2' _ "$target" "$proxy_port" 2>/dev/null && return 0
    fi
    last_wait_reason="TCP connect failed to ${target}:${proxy_port}"
    return 1
}

has_specific_main_route() {
    local ip=$1 dev=$2
    ip -4 -o route show table main dev "$dev" match "$ip" 2>/dev/null \
        | awk -v tun="$DEVICE" '
            $1 == "default" { next }
            {
                is_tun = 0
                for (i = 1; i < NF; i++) if ($i == "dev" && $(i + 1) == tun) is_tun = 1
                if (!is_tun) { found = 1; exit }
            }
            END { exit !found }
        '
}

# Require every existing non-TUN default route to carry an explicit metric > TUN_METRIC.
# Returns 0 if valid; dies with an explanation otherwise.
require_default_route_metric() {
    local line metric found=0
    while IFS= read -r line; do
        [[ -n $line ]] || continue
        line_uses_device "$line" "$DEVICE" && continue
        found=1
        metric=$(route_field "$line" metric)
        if [[ -z $metric ]]; then
            die "existing default route has no metric (implicit metric 0): ${line}
Please configure an explicit metric > ${TUN_METRIC} on the existing default route first (e.g. metric 100) so ${DEVICE} can safely take over and fall back."
        fi
        if ! [[ $metric =~ ^[0-9]{1,10}$ ]] || (( 10#$metric <= 10#$TUN_METRIC )); then
            die "existing default route metric (${metric}) must be greater than TUN_METRIC (${TUN_METRIC}): ${line}
Raise the existing default route metric or lower --metric."
        fi
    done < <(ip -4 -o route show table main default 2>/dev/null)

    if (( ! found )); then
        warn "no existing IPv4 default route found (there will be no fallback route when ${DEVICE} goes down)"
    fi
}

detect_proxy_route() {
    proxy_is_local=0
    detected_iface=
    detected_gw=
    effective_iface=
    proxy_bypass_route=

    if [[ $proxy_family == 4 && $proxy_ip == 127.* ]] || [[ $proxy_family == 6 && $proxy_ip == ::1 ]]; then
        proxy_is_local=1
    fi

    local route_line=
    if [[ -n $OUT_IFACE && $OUT_IFACE != none && $proxy_is_local == 0 ]]; then
        if ! ip link show dev "$OUT_IFACE" &>/dev/null; then
            last_wait_reason="specified --interface '${OUT_IFACE}' does not exist"
            return 1
        fi
        route_line=$(ip -"$proxy_family" -o route get "$proxy_ip" oif "$OUT_IFACE" 2>/dev/null | head -n1 || true)
        if [[ -z $route_line ]]; then
            last_wait_reason="no route to proxy ${proxy_ip} via --interface '${OUT_IFACE}'"
            return 1
        fi
    else
        route_line=$(ip -"$proxy_family" -o route get "$proxy_ip" 2>/dev/null | head -n1 || true)
        if [[ -z $route_line ]]; then
            last_wait_reason="no route to proxy ${proxy_ip}"
            return 1
        fi
    fi

    detected_iface=$(route_field "$route_line" dev)
    detected_gw=$(route_field "$route_line" via)

    if [[ $route_line == local\ * || $detected_iface == lo ]]; then
        proxy_is_local=1
    fi

    if [[ $detected_iface == "$DEVICE" ]]; then
        last_wait_reason="route to proxy ${proxy_ip} currently points to ${DEVICE}"
        return 1
    fi

    if [[ $OUT_IFACE == none ]]; then
        effective_iface=
    elif [[ -n $OUT_IFACE ]]; then
        effective_iface=$OUT_IFACE
    elif (( proxy_is_local )); then
        effective_iface=
    else
        effective_iface=$detected_iface
    fi

    # Install a /32 bypass route for remote IPv4 proxies so packets neither loop
    # into TUN nor get dropped by strict rp_filter=1 on return traffic.
    if [[ $proxy_family == 4 && $proxy_is_local == 0 && -n $detected_iface ]]; then
        if [[ -n $detected_gw ]]; then
            proxy_bypass_route="${proxy_ip}/32 via ${detected_gw} dev ${detected_iface} proto static"
        elif ! has_specific_main_route "$proxy_ip" "$detected_iface"; then
            proxy_bypass_route="${proxy_ip}/32 dev ${detected_iface} proto static"
        fi
    fi
    return 0
}

compute_extra_bypasses() {
    extra_bypass_routes=
    local cidr ip route_line dev gw line
    for cidr in "${bypass_list[@]}"; do
        validate_ipv4_cidr "$cidr"
        ip=${cidr%/*}
        route_line=$(ip -4 -o route get "$ip" 2>/dev/null | head -n1 || true)
        [[ -n $route_line ]] || die "cannot determine underlying route for --bypass $cidr"
        dev=$(route_field "$route_line" dev)
        gw=$(route_field "$route_line" via)
        [[ -n $dev && $dev != "$DEVICE" ]] \
            || die "underlying route for --bypass $cidr points to $DEVICE or is missing"
        if [[ $dev == lo || $route_line == local\ * || $route_line == broadcast\ * ]]; then
            log "skipping --bypass ${cidr}: already covered by local/connected route on ${dev}"
            continue
        fi
        if [[ -n $gw ]]; then
            line="${cidr} via ${gw} dev ${dev} proto static"
        else
            line="${cidr} dev ${dev} proto static"
        fi
        extra_bypass_routes+="${line}"$'\n'
    done
}

wait_ready() {
    local deadline=$((SECONDS + WAIT_TIMEOUT)) last=-15
    while :; do
        last_wait_reason=
        if resolve_proxy_ip && detect_proxy_route && proxy_open; then
            return 0
        fi
        (( SECONDS < deadline )) || return 1
        if (( SECONDS - last >= 10 )); then
            last=$SECONDS
            log "waiting for proxy $(proxy_display): ${last_wait_reason:-not ready} ..."
        fi
        sleep 2
    done
}

# ── modes ────────────────────────────────────────────────────────────────────
post_up() {
    check_base_deps
    (( dry_run )) || require_net_admin
    validate_ipv4_cidr "$ADDR"
    require_uint 'metric' "$TUN_METRIC"
    local route_args line

    run ip -4 addr replace "$ADDR" dev "$DEVICE"
    run ip link set dev "$DEVICE" up

    if [[ -n $proxy_bypass_route ]]; then
        read -r -a route_args <<< "$proxy_bypass_route"
        run ip -4 route replace "${route_args[@]}"
    fi

    if [[ -n $extra_bypass_routes ]]; then
        while IFS= read -r line; do
            [[ -n $line ]] || continue
            read -r -a route_args <<< "$line"
            run ip -4 route replace "${route_args[@]}"
        done <<< "$extra_bypass_routes"
    fi

    run ip -4 route replace default dev "$DEVICE" metric "$TUN_METRIC"
    log "post-up: $ADDR on $DEVICE, default route metric $TUN_METRIC"
}

do_status() {
    check_base_deps
    require_uint 'metric' "$TUN_METRIC"

    printf 'device %s:\n' "$DEVICE"
    if device_exists; then
        ip -d link show dev "$DEVICE" | sed 's/^/  /'
        ip -4 addr show dev "$DEVICE" | sed 's/^/  /'
    else
        printf '  (absent)\n'
    fi

    printf 'IPv4 default routes:\n'
    local line metric has_default=0 metric_ok=1
    while IFS= read -r line; do
        [[ -n $line ]] || continue
        printf '  %s\n' "$line"
        line_uses_device "$line" "$DEVICE" && continue
        has_default=1
        metric=$(route_field "$line" metric)
        if [[ -z $metric ]] || ! [[ $metric =~ ^[0-9]{1,10}$ ]] || (( 10#$metric <= 10#$TUN_METRIC )); then
            metric_ok=0
        fi
    done < <(ip -4 -o route show table main default 2>/dev/null)
    if (( ! has_default )); then
        printf '  fallback metric check: (no non-%s default route)\n' "$DEVICE"
    elif (( metric_ok )); then
        printf '  fallback metric check: ok (all > %s)\n' "$TUN_METRIC"
    else
        printf '  fallback metric check: FAIL (missing metric or <= %s)\n' "$TUN_METRIC"
    fi

    if [[ -n $PROXY ]]; then
        parse_proxy "$PROXY"
        printf 'proxy %s:\n' "$(proxy_display)"
        if resolve_proxy_ip; then
            printf '  resolved: %s (IPv%s)\n' "$proxy_ip" "$proxy_family"
            if detect_proxy_route; then
                printf '  outgoing iface: %s\n' "${effective_iface:-(none / local)}"
                printf '  bypass route: %s\n' "${proxy_bypass_route:-(not needed)}"
            else
                printf '  outgoing iface: (%s)\n' "${last_wait_reason:-no route}"
            fi
            if proxy_open; then
                printf '  tcp check: reachable\n'
            else
                printf '  tcp check: unreachable\n'
            fi
        else
            printf '  resolved: failed\n'
        fi
    fi
}

do_cleanup() {
    check_base_deps
    (( dry_run )) || require_net_admin

    if device_exists && device_carrier; then
        die "$DEVICE still has carrier (stop tun2socks before running --cleanup)"
    fi

    if device_exists; then
        log "removing stale device $DEVICE"
        run ip tuntap del mode tun dev "$DEVICE" || run ip link del dev "$DEVICE"
    fi

    if [[ -n $PROXY ]]; then
        parse_proxy "$PROXY"
        if resolve_proxy_ip && [[ $proxy_family == 4 && $proxy_ip != 127.* ]]; then
            if ip -4 -o route show table main "${proxy_ip}/32" proto static 2>/dev/null | grep -q .; then
                run ip -4 route del "${proxy_ip}/32" proto static
            fi
        fi
    fi

    local cidr
    for cidr in "${bypass_list[@]}"; do
        validate_ipv4_cidr "$cidr"
        if ip -4 -o route show table main "$cidr" proto static 2>/dev/null | grep -q .; then
            run ip -4 route del "$cidr" proto static
        fi
    done
}

do_run() {
    check_base_deps
    (( dry_run )) || require_net_admin

    parse_proxy "$PROXY"
    validate_ipv4_cidr "$ADDR"
    require_uint 'metric' "$TUN_METRIC"
    require_uint 'wait timeout' "$WAIT_TIMEOUT"
    if [[ -n $MTU ]]; then
        require_uint 'mtu' "$MTU" 65535
    fi

    resolve_tun2socks_bin
    if (( ! dry_run )); then
        [[ -x $TUN2SOCKS ]] || die "missing or non-executable tun2socks binary: $TUN2SOCKS"
        [[ -c /dev/net/tun ]] || die 'missing /dev/net/tun (load tun module or grant device access)'
    elif [[ ! -x $TUN2SOCKS ]]; then
        warn "tun2socks binary not found or not executable at: $TUN2SOCKS"
    fi

    if device_exists && device_carrier; then
        die "$DEVICE already has carrier (another tun2socks instance is running)"
    fi

    if device_exists; then
        log "removing stale device $DEVICE (no carrier)"
        run ip tuntap del mode tun dev "$DEVICE" || run ip link del dev "$DEVICE"
    fi

    # Fail fast if an existing default route lacks a metric or has metric <= TUN_METRIC.
    require_default_route_metric

    if (( dry_run )); then
        if ! resolve_proxy_ip; then
            die "${last_wait_reason:-failed to resolve proxy host: $proxy_host}"
        fi
        if ! detect_proxy_route; then
            die "${last_wait_reason:-no route to proxy $proxy_ip}"
        fi
        if proxy_open; then
            log "dry-run: proxy $(proxy_display) ($proxy_ip) is reachable"
        else
            warn "dry-run: proxy $(proxy_display) ($proxy_ip) is currently unreachable"
        fi
    else
        if ! wait_ready; then
            die "proxy $(proxy_display) not ready after ${WAIT_TIMEOUT}s (${last_wait_reason:-unknown error})"
        fi
        # Re-check in case DHCP installed a default route while waiting.
        require_default_route_metric
    fi

    if (( proxy_is_local )); then
        warn "proxy ${proxy_ip}:${proxy_port} is local; ensure the local proxy process itself bypasses ${DEVICE} to avoid a routing loop"
    fi

    compute_extra_bypasses

    local post_up_cmd
    printf -v post_up_cmd '%q --post-up' "$SELF"

    local cmd=("$TUN2SOCKS" --device "$DEVICE" --proxy "$tun2socks_proxy" --loglevel "$LOGLEVEL")
    if [[ -n $effective_iface ]]; then
        cmd+=(--interface "$effective_iface")
    fi
    if [[ -n $MTU ]]; then
        cmd+=(--mtu "$MTU")
    fi
    cmd+=(--tun-post-up "$post_up_cmd")

    export DEVICE ADDR TUN_METRIC
    export PROXY_BYPASS_ROUTE=$proxy_bypass_route
    export EXTRA_BYPASS_ROUTES=$extra_bypass_routes

    log "starting tun2socks: device=$DEVICE proxy=$(proxy_display) resolved=$proxy_ip iface=${effective_iface:-none} metric=$TUN_METRIC"
    if (( dry_run )); then
        printf '# tun2socks command:\n'
        printf '+'
        printf ' %q' "${cmd[@]}"
        printf '\n# --post-up commands:\n'
        post_up
        return 0
    fi

    exec "${cmd[@]}"
}

# ── argument parsing ─────────────────────────────────────────────────────────
if [[ -n $BYPASS_CIDRS ]]; then
    IFS=$', \t' read -r -a _env_bypasses <<< "$BYPASS_CIDRS"
    for _c in "${_env_bypasses[@]}"; do
        [[ -n $_c ]] && bypass_list+=("$_c")
    done
fi

while (( $# )); do
    case $1 in
        --post-up) mode=post_up; shift ;;
        --status)  mode=status; shift ;;
        --cleanup) mode=cleanup; shift ;;
        --dry-run) dry_run=1; shift ;;
        -h|--help) usage; exit 0 ;;
        -p|--proxy|-d|--device|-a|--addr|-i|--interface|--metric|-b|--bypass|-w|--wait|--mtu|--loglevel|--bin)
            (( $# >= 2 )) && [[ -n $2 ]] || die "missing value for $1"
            case $1 in
                -p|--proxy)     PROXY=$2 ;;
                -d|--device)    DEVICE=$2 ;;
                -a|--addr)      ADDR=$2 ;;
                -i|--interface) OUT_IFACE=$2 ;;
                --metric)       TUN_METRIC=$2 ;;
                -b|--bypass)    bypass_list+=("$2") ;;
                -w|--wait)      WAIT_TIMEOUT=$2 ;;
                --mtu)          MTU=$2 ;;
                --loglevel)     LOGLEVEL=$2 ;;
                --bin)          TUN2SOCKS=$2 ;;
            esac
            shift 2 ;;
        --) shift; break ;;
        -*) die "unknown option: $1 (try --help)" ;;
        *)
            if [[ -z $PROXY ]]; then
                PROXY=$1
                shift
            else
                die "unexpected extra argument: $1 (try --help)"
            fi ;;
    esac
done

if (( $# )) && [[ -z $PROXY ]]; then
    PROXY=$1
    shift
fi
(( $# == 0 )) || die "unexpected extra argument: $1 (try --help)"

case $mode in
    post_up) post_up ;;
    status)  do_status ;;
    cleanup) do_cleanup ;;
    run)     do_run ;;
esac
