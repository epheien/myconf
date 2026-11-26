# tun2socks under supervisord Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `tun2socks0` come up idempotently at boot, supervised by supervisord, with the default route switching to the tunnel only once the TUN device actually has carrier, and falling back to `ens18` automatically when the process dies.

**Architecture:** One self-contained shell script owns preparation, dependency waiting, and `exec tun2socks`. Address, link state, and the default route are applied by tun2socks' own `--tun-post-up` hook, so the route never points at a carrier-less device. The TUN device is `persist off` (created by tun2socks) so the kernel removes the route when the process exits — no trap/cleanup code, no stale black-hole after a crash.

**Tech Stack:** bash, iproute2, supervisord 4.2.5, tun2socks v2.7.0

**Spec:** design agreed in session 2026-11-26 (approaches: `persist off` + `--tun-post-up`; dependency wait with 600s ceiling)

## Global Constraints

- `tun2socks` binary: `/usr/local/bin/tun2socks` (v2.7.0)
- Device `tun2socks0`, address `10.18.0.130/24`, tunnel gateway `10.18.0.130`
- Proxy `socks5://10.9.0.131:7890`, reached via `tun0` created by **easytier-core**
- Default route to tunnel must carry `metric 1`; `ens18` fallback is `default via 192.168.5.1 dev ens18 proto static metric 10`
- `--tun-post-up` values are split with `shlex.Split` and run via `exec.Command` — **no shell syntax**; only a bare executable plus args
- Script must never `pkill`/restart tun2socks itself; supervisord owns the process
- Must run as root (needs `CAP_NET_ADMIN`)

## Review Focus

- `tun-post-up` fires once per process start; a supervisord autorestart must not duplicate or corrupt routes → `replace` everywhere, never `add`.
- Proxy reachable but `tun0` absent (easytier slow at boot) → must keep waiting and leave `ens18` default route working.
- A stale `persist on` device from an earlier manual run → must be removed, not reused, or the default route survives process death.
- `tun2socks` killed with `SIGKILL` (no cleanup possible) → kernel must drop the route with the device.
- Two concurrent instances (manual run + supervisor) → script must refuse rather than fight over one device.

---

### Task 1: Idempotent launcher script

**Files:**
- Create: `scripts/tun2socks.sh`

**Interfaces:**
- Consumes: nothing from earlier tasks
- Produces: executable at `scripts/tun2socks.sh` with modes `(none)`, `--post-up`, `--status`, `--dry-run`; env overrides `DEVICE ADDR GATEWAY PROXY OUT_IFACE DEP_IFACE WAIT_TIMEOUT TUN_METRIC FALLBACK_ROUTE`

- [x] **Step 1: Write the script**

Modes:
- `--post-up` (called by tun2socks): `ip addr replace`, `ip link set up`, `ip route replace default ... metric $TUN_METRIC`
- default: refuse if device has carrier; remove stale no-carrier device; ensure fallback route; wait for `DEP_IFACE` to hold an address and proxy TCP to open; then `exec` tun2socks with `--tun-post-up "<self> --post-up"`
- `--status`: print device/route/wait-target state
- `--dry-run`: print mutations without applying

- [x] **Step 2: Verify syntax and dry-run**

Run: `bash -n scripts/tun2socks.sh && scripts/tun2socks.sh --status`
Expected: no syntax error; status block printed

- [x] **Step 3: Commit**

```bash
git add scripts/tun2socks.sh
git commit -m "feat(tun2socks): idempotent supervisord launcher"
```

### Task 2: supervisord program

**Files:**
- Create: `/etc/supervisor/conf.d/tun2socks.conf`

- [x] **Step 1: Write the conf**

`command=/home/eph/myconf/scripts/tun2socks.sh`, `priority=1000`, `autostart=true`, `autorestart=true`, `startsecs=3`, `startretries=100`, `stopsignal=TERM`, `stopwaitsecs=15`, `stopasgroup=true`, `killasgroup=true`, stdout log to `/var/log/supervisor/tun2socks.log`

- [x] **Step 2: Load it**

Run: `supervisorctl reread && supervisorctl update`
Expected: `tun2socks: added process group`

### Task 3: Migration and lifecycle verification

- [x] **Step 1: Stop the manual instance and drop the `persist on` device**

Run: `pkill -f 'tun2socks --device tun2socks0'; ip tuntap del mode tun dev tun2socks0`

- [x] **Step 2: Start under supervisor and verify tunnel path**

Run: `supervisorctl start tun2socks`
Expected: `ip -d link show tun2socks0` shows `persist off` and `UP,LOWER_UP`; `ip route show default` has `via 10.18.0.130 dev tun2socks0 metric 1` plus the ens18 fallback; `curl -m 8 -o /dev/null -w '%{http_code}' http://www.gstatic.com/generate_204` → `204`

- [x] **Step 3: Verify crash fallback**

Run: `pkill -9 -f 'tun2socks --device tun2socks0'; sleep 2; ip route show default`
Expected: no `dev tun2socks0` default route; `ens18` default still present; `ping -c1 192.168.5.1` succeeds

- [x] **Step 4: Verify dependency wait**

Run: `supervisorctl stop easytier`, delete `tun0` if it lingers, `supervisorctl restart tun2socks`, observe log, then `supervisorctl start easytier`
Expected: tun2socks process not `RUNNING`; log shows waiting on `tun0`/proxy; after easytier returns it proceeds and route appears

- [x] **Step 5: Verify stopping leaves the host online**

Run: `supervisorctl stop tun2socks; ip route show default`
Expected: only the `ens18` default remains

## Deployed supervisor config

`/etc/supervisor/conf.d/tun2socks.conf`:

```ini
[program:tun2socks]
; Idempotent launcher: prepares the TUN device, waits for easytier's tun0 and
; the SOCKS5 proxy, then execs tun2socks. Address/route are applied by the
; launcher's --tun-post-up hook, so the default route only appears once the
; device has carrier. The device is persist-off: killing this process removes
; the device and therefore the tunnel default route (host falls back to ens18).
command=/home/eph/myconf/scripts/tun2socks.sh
priority=1000
user=root
autostart=true
autorestart=true
startsecs=3
startretries=100
stopsignal=TERM
stopwaitsecs=15
stopasgroup=true
killasgroup=true
redirect_stderr=true
stdout_logfile=/var/log/supervisor/%(program_name)s.log
stdout_logfile_maxbytes=20MB
stdout_logfile_backups=3
stdout_syslog=false
```

## Verification record (2026-11-26)

| Check | Result |
|---|---|
| `supervisorctl update` → RUNNING | `[DIALER] bind to interface: tun0` logged |
| device is `persist off` | `ip -d link` → `persist off` |
| tunnel default route | `default via 10.18.0.130 dev tun2socks0 metric 1` |
| fallback kept | `default via 192.168.5.1 dev ens18 proto static metric 10` |
| egress through proxy | `http=204` 0.20s; `ifconfig.me` → proxy IP |
| `supervisorctl stop` | device gone, only ens18 default remains, gateway ping OK |
| `kill -9` (crash) | device gone, route fell back, supervisord restarted it, route returned |
| restart x2 | still exactly two default routes (no duplicates) |
| late dependency (dry-run) | waited on `t2stest0`, resumed once `10.9.99.1/24` appeared |
| missing dependency | `Error: dependencies not ready after 4s` exit 1 |
| stale `persist on` device | detected via carrier, removed before start |
