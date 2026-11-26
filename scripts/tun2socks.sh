#!/usr/bin/env bash
# tun2socks.sh — idempotent tun2socks lifecycle for supervisord.
#
# Design (persist-off):
#   * tun2socks creates the TUN device itself, so it is `persist off`.
#     When the process dies the device disappears and the kernel drops every
#     route bound to it — the host falls back to the ens18 default route
#     without any trap or cleanup code.
#   * Address, link state and the tunnel default route are applied from the
#     --tun-post-up hook, i.e. only after the device has carrier. The default
#     route never points at a carrier-less TUN, so there is no black-hole
#     window during start, restart or crash.
#   * supervisord owns the process. This script never restarts or kills
#     tun2socks; it only prepares the ground and execs it.
#
# Usage:
#   tun2socks.sh              prepare and exec tun2socks (supervisord command)
#   tun2socks.sh --post-up    called by tun2socks after the TUN device is set up
#   tun2socks.sh --dry-run    print the mutations without applying them
#   tun2socks.sh --status     show device, routes and dependency readiness
#
# Requires root (CAP_NET_ADMIN). Everything is idempotent: safe to run again
# after a crash, a reboot, or a manual abort.
set -euo pipefail
export LC_ALL=C
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

readonly SELF=$(readlink -f "${BASH_SOURCE[0]}")

# ── tunables (env-overridable, supervisor inherits the environment) ───────────
TUN2SOCKS=${TUN2SOCKS:-/usr/local/bin/tun2socks}
DEVICE=${DEVICE:-tun2socks0}
ADDR=${ADDR:-10.18.0.130/24}
GATEWAY=${GATEWAY:-10.18.0.130}
PROXY=${PROXY:-socks5://10.9.0.131:7890}
OUT_IFACE=${OUT_IFACE:-tun0}        # interface used to reach the proxy
DEP_IFACE=${DEP_IFACE:-tun0}        # interface that must exist first (easytier)
DEP_PREFIX=${DEP_PREFIX:-10.9.}     # address prefix proving DEP_IFACE is ready
WAIT_TIMEOUT=${WAIT_TIMEOUT:-600}   # seconds to wait for dependencies
TUN_METRIC=${TUN_METRIC:-1}         # metric of the tunnel default route
FALLBACK_ROUTE=${FALLBACK_ROUTE:-default via 192.168.5.1 dev ens18 proto static metric 10}

dry_run=0

# ── helpers ──────────────────────────────────────────────────────────────────
log() { printf '%s %s\n' "$(date '+%F %T')" "$*"; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
run() {
    if (( dry_run )); then
        printf '+'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

usage() {
    sed -n '2,22p' "$SELF" | sed 's/^# \{0,1\}//'
}

require_root() {
    [[ $(id -u) == 0 ]] || die 'must run as root (needs CAP_NET_ADMIN)'
}

device_exists() { ip link show dev "$DEVICE" &>/dev/null; }

device_carrier() {
    local value
    value=$(cat "/sys/class/net/$DEVICE/carrier" 2>/dev/null) || value=0
    [[ $value == 1 ]]
}

dep_ready() {
    ip -4 addr show dev "$DEP_IFACE" 2>/dev/null | grep -q "inet ${DEP_PREFIX}"
}

proxy_host=${PROXY#*://}
proxy_host=${proxy_host%%/*}
proxy_port=${proxy_host##*:}
proxy_host=${proxy_host%:*}

proxy_open() {
    timeout 2 bash -c ": > /dev/tcp/${proxy_host}/${proxy_port}" 2>/dev/null
}

# ── modes ────────────────────────────────────────────────────────────────────
post_up() {
    require_root
    run ip addr replace "$ADDR" dev "$DEVICE"
    run ip link set dev "$DEVICE" up
    run ip route replace default via "$GATEWAY" dev "$DEVICE" metric "$TUN_METRIC"
    log "post-up: $ADDR on $DEVICE, default via $GATEWAY metric $TUN_METRIC"
}

status() {
    local fallback_args
    read -r -a fallback_args <<< "$FALLBACK_ROUTE"

    printf 'device %s:\n' "$DEVICE"
    if device_exists; then
        ip -d link show dev "$DEVICE" | sed 's/^/  /'
    else
        printf '  (absent)\n'
    fi

    printf 'default routes:\n'
    ip route show table main | awk '$1 == "default" { print "  " $0 }'

    printf 'dependency %s (addr %s*):\n' "$DEP_IFACE" "$DEP_PREFIX"
    if dep_ready; then printf '  ready\n'; else printf '  not ready\n'; fi

    printf 'proxy %s:%s:\n' "$proxy_host" "$proxy_port"
    if proxy_open; then printf '  reachable\n'; else printf '  unreachable\n'; fi

    printf 'fallback route: %s\n' "$FALLBACK_ROUTE"
}

wait_ready() {
    local deadline=$((SECONDS + WAIT_TIMEOUT)) last=-15
    while :; do
        dep_ready && proxy_open && return 0
        (( SECONDS < deadline )) || return 1
        if (( SECONDS - last >= 15 )); then
            last=$SECONDS
            log "waiting for ${DEP_IFACE} (${DEP_PREFIX}*) and ${proxy_host}:${proxy_port} ..."
        fi
        sleep 2
    done
}

main() {
    require_root
    command -v ip >/dev/null || die 'missing iproute2'
    [[ -x $TUN2SOCKS ]] || die "missing or non-executable: $TUN2SOCKS"

    # Refuse to fight over a live device: carrier means someone is attached.
    if device_exists && device_carrier; then
        die "$DEVICE already has carrier (another tun2socks instance is running)"
    fi

    # A stale persist-on device from an earlier manual run would keep the
    # default route alive after our process exits. Remove it; tun2socks
    # recreates the device as persist-off.
    if device_exists; then
        log "removing stale device $DEVICE (no carrier)"
        run ip tuntap del mode tun dev "$DEVICE" || run ip link del dev "$DEVICE"
    fi

    # Keep the fallback default route in place so the host stays reachable
    # while the tunnel is down. Idempotent.
    local fallback_args
    read -r -a fallback_args <<< "$FALLBACK_ROUTE"
    # Tolerate a missing ens18 (e.g. DHCP still running early in boot): the
    # fallback is a safety net, not a prerequisite.
    if ! run ip route replace "${fallback_args[@]}"; then
        log "warning: could not install fallback route yet (${FALLBACK_ROUTE})"
    fi

    if ! wait_ready; then
        die "dependencies not ready after ${WAIT_TIMEOUT}s: ${DEP_IFACE}/${DEP_PREFIX}* and proxy ${proxy_host}:${proxy_port}"
    fi

    log "starting $TUN2SOCKS device=$DEVICE proxy=$PROXY interface=$OUT_IFACE"
    if (( dry_run )); then
        printf '+ %q --device %q --proxy %q --interface %q --tun-post-up %q\n' \
            "$TUN2SOCKS" "$DEVICE" "$PROXY" "$OUT_IFACE" "$SELF --post-up"
        return 0
    fi
    exec "$TUN2SOCKS" \
        --device "$DEVICE" \
        --proxy "$PROXY" \
        --interface "$OUT_IFACE" \
        --tun-post-up "$SELF --post-up"
}

case ${1:-} in
    --post-up) post_up ;;
    --status)  status ;;
    --dry-run) dry_run=1; main ;;
    -h | --help) usage ;;
    '')        main ;;
    *)         die "unknown option: $1 (try --help)" ;;
esac
