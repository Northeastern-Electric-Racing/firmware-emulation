#!/usr/bin/env bash
# Tests for ci/smoke-check. Run: ci/test/smoke-check.test.sh
set -uo pipefail

check="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/smoke-check"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

# A run where everything is fine.
good() {
    local d="$tmp/$1"
    mkdir -p "$d"
    printf '%s\n' "cerberus-3 running 0" "shepherd-3 running 0" "lightning running 0" \
        "zenohd running 0" "calypso running 0" > "$d/containers.txt"
    for b in cerberus-3 shepherd-3 lightning; do
        printf '%s\n' "[$b] CAN: bridging canHub <-> host vcan0" \
            "[01:27:44.9531] [INFO] Loaded monitor commands from: /opt/renode/scripts/monitor.py" \
            "[$b] defmt logs from port 3456:" \
            "[$b] 0.000000 DEBUG Status: Alive" \
            "[$b] 0.500000 INFO  something happened" > "$d/$b.log"
    done
    echo "zenohd started" > "$d/zenohd.log"
    echo "calypso 2936.979 msgs/sec" > "$d/calypso.log"
    printf '%s\n' "event: PUT" 'data: {"key":"VCU/CarState/home_mode","value":"1"}' "" > "$d/zenoh-capture.txt"
    echo "$d"
}

# expect NAME DIR EXIT [SUMMARY_SUBSTRING]
expect() {
    local name="$1" d="$2" want="$3" text="${4:-}" got
    "$check" "$d" > "$tmp/out" 2>&1
    got=$?
    if [[ $got != "$want" ]]; then
        echo "not ok - $name: exit $got, want $want"; sed 's/^/    /' "$tmp/out"; failures=$((failures + 1)); return
    fi
    if [[ -n "$text" ]] && ! grep -qF -- "$text" "$d/summary.txt" 2>/dev/null; then
        echo "not ok - $name: summary.txt lacks '$text'"; sed 's/^/    /' "$d/summary.txt" 2>/dev/null
        failures=$((failures + 1)); return
    fi
    echo "ok - $name"
}

d=$(good good); expect "good" "$d" 0 "RESULT: PASS"

d=$(good normal)
echo "[cerberus-3] 10.500183 ERROR Failed to initialize ethernet: ConnectionError" >> "$d/cerberus-3.log"
echo "[cerberus-3] 12.0 ERROR Error handling NERO command" >> "$d/cerberus-3.log"
echo "[cerberus-3] 996.000091 WARN  Critical fault triggered! BMS_CAN_MONITOR_FAULT" >> "$d/cerberus-3.log"
expect "normal firmware errors pass" "$d" 0 "RESULT: PASS"

d=$(good panic)
echo "[shepherd-3] 3.2 ERROR panicked at src/main.rs:10:5:" >> "$d/shepherd-3.log"
expect "panic" "$d" 1 "FAIL panic: shepherd-3"

d=$(good renode)
echo "[01:27:45.0079] [ERROR] cpu: CPU abort" >> "$d/lightning.log"
expect "renode error" "$d" 1 "FAIL renode-error: lightning"

d=$(good exited)
sed -i 's/^calypso running 0$/calypso exited 101/' "$d/containers.txt"
expect "exited" "$d" 1 "FAIL container: calypso exited (101)"

d=$(good missing)
sed -i 's/^zenohd running 0$/zenohd missing -/' "$d/containers.txt"
rm "$d/zenohd.log"
expect "missing container" "$d" 1 "FAIL container: zenohd missing"

d=$(good silent)
head -3 "$d/cerberus-3.log" > "$d/x" && mv "$d/x" "$d/cerberus-3.log"
expect "silent board" "$d" 1 "FAIL boot: cerberus-3"

d=$(good notraffic)
: > "$d/zenoh-capture.txt"
expect "no traffic" "$d" 1 "FAIL zenoh: no samples"

d=$(good nocapture)
rm "$d/zenoh-capture.txt"
expect "missing capture" "$d" 1 "FAIL zenoh: no samples"

d=$(good nocontainers)
rm "$d/containers.txt"
expect "no containers.txt" "$d" 1

d=$(good hardfault)
echo "[shepherd-3] 4.1 ERROR HardFault: PreciseBusFault at 0x20000000" >> "$d/shepherd-3.log"
expect "hardfault line" "$d" 1 "FAIL reset: shepherd-3"

d=$(good recovered)
echo "[shepherd-3] 0.000100 WARN  Recovered crash record from previous boot: HardFault" >> "$d/shepherd-3.log"
expect "crash record after reboot" "$d" 1 "FAIL reset: shepherd-3"

# cerberus-3 and lightning reset silently on HardFault: the uptime timestamp starts over.
d=$(good reboot)
echo "[lightning] 0.000000 DEBUG I'm not dead yet" >> "$d/lightning.log"
expect "silent reset (timestamp back to 0)" "$d" 1 "FAIL reset: lightning"

d=$(good noboards)
printf '%s\n' "zenohd running 0" "calypso running 0" > "$d/containers.txt"
expect "no boards listed" "$d" 1 "FAIL containers: no boards"

d=$(good nozenohd)
sed -i '/^zenohd /d' "$d/containers.txt"
expect "zenohd not listed" "$d" 1 "FAIL container: zenohd not listed"

"$check" > "$tmp/out" 2>&1
if [[ $? == 2 ]]; then echo "ok - usage"; else echo "not ok - usage"; failures=$((failures + 1)); fi

if [[ $failures == 0 ]]; then echo "all passed"; else echo "$failures failed"; exit 1; fi
