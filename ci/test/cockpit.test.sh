#!/usr/bin/env bash
# Tests for docker/cockpit with every external command stubbed (no containers, no NERO). Run: ci/test/cockpit.test.sh
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

# Each stub appends its argv, then the env it was given, to $CALLS. Exit codes come from STUB_<NAME>_RC.
for s in docker start sim terminal nero; do
    cat > "$tmp/$s" <<STUB
#!/usr/bin/env bash
echo "$s \$*" >> "\$CALLS"
echo "$s-env COMPOSE_PROFILES=\${COMPOSE_PROFILES-} NERO_COCKPIT=\${NERO_COCKPIT-} NERO_CAN_IF=\${NERO_CAN_IF-} HOST=\${HOST-unset} ZENOH_CONFIG=\${ZENOH_CONFIG-unset}" >> "\$CALLS"
if [[ "$s" == docker && "\${1-}" == ps && -n "\${STUB_MOCK-}" ]]; then echo nero-siren-dev; fi
exit "\${STUB_${s^^}_RC-0}"
STUB
    chmod +x "$tmp/$s"
done

rc=0
run() {  # launcher args...; sets rc, fresh calls/out
    : > "$tmp/calls"
    CALLS="$tmp/calls" COCKPIT_DOCKER="$tmp/docker" COCKPIT_START="$tmp/start" COCKPIT_SIM="$tmp/sim" \
        COCKPIT_TERMINAL="${COCKPIT_TERMINAL:-$tmp/terminal}" COCKPIT_WAIT_URL="${COCKPIT_WAIT_URL:-skip}" COCKPIT_CURL="${COCKPIT_CURL:-curl}" COCKPIT_NERO="${COCKPIT_NERO:-$tmp/nero}" \
        "$root/docker/cockpit" "$@" > "$tmp/out" 2>&1
    rc=$?
    for _ in $(seq 30); do   # the terminal is started in the background
        [[ -n "${COCKPIT_NO_TERM_WAIT-}" ]] || grep -q '^terminal ' "$tmp/calls" && break
        sleep 0.1
    done
}
called() { grep -q -- "$1" "$tmp/calls"; }
t() {  # description, then a command (a function) that succeeds when the behaviour is right
    local d="$1"; shift
    if "$@"; then echo "ok - $d"; else
        echo "not ok - $d (exit $rc)"; sed 's/^/    /' "$tmp/out" "$tmp/calls" | tail -15; failures=$((failures + 1))
    fi
}

t_mock() { [[ $rc != 0 ]] && grep -q compose.nero-dev.yml "$tmp/out" && ! called '^start '; }
STUB_MOCK=1 run; t "refuses mock stack" t_mock

t_args() { [[ $rc == 0 ]] && called '^start -d --build-fw$' && ! called 'keep'; }
run --keep --build-fw; t "passes args" t_args

t_env() { called '^nero-env .*NERO_COCKPIT=1 NERO_CAN_IF=vcan0 HOST=unset ZENOH_CONFIG=unset'; }
HOST=x ZENOH_CONFIG=y run; t "nero env" t_env

t_zui() { called "^terminal -e $tmp/sim run --rm zenohui \*\*\$"; }
run; t "zenohui (-e terminal)" t_zui
cp "$tmp/terminal" "$tmp/ptyxis"
t_zui2() { called "^terminal -- $tmp/sim run --rm zenohui \*\*\$"; }
COCKPIT_TERMINAL="$tmp/ptyxis" run; t "zenohui (ptyxis uses --)" t_zui2

cp "$tmp/terminal" "$tmp/gnome-terminal.wrapper"
COCKPIT_TERMINAL="$tmp/gnome-terminal.wrapper" run; t "zenohui (gnome-terminal.wrapper uses --)" t_zui2

t_noterm() { [[ $rc == 0 ]] && grep -q "terminal '.*nonexistent-term' not found" "$tmp/out" && called '^nero '; }
COCKPIT_NO_TERM_WAIT=1 COCKPIT_TERMINAL=/nonexistent-term run; t "missing terminal: warns, NERO still runs" t_noterm

t_nocan() { [[ $rc != 0 ]] && grep -q 'needs Zenoh' "$tmp/out" && ! called '^start ' && ! called '^sim ' && ! called '^nero '; }
run --no-can; t "--no-can refused before starting anything" t_nocan
run --no-zenoh; t "--no-zenoh refused before starting anything" t_nocan

t_down() { called '^sim down$' && called '^sim-env COMPOSE_PROFILES=zenoh'; }
run; t "down on exit" t_down
t_nodown() { ! called '^sim down'; }
run --keep; t "no down with --keep" t_nodown

t_sf() { [[ $rc != 0 ]] && ! called '^nero ' && ! called '^terminal ' && called '^sim down$'; }
STUB_START_RC=1 run; t "start failure: no NERO, still stops what it started" t_sf
t_sfk() { [[ $rc != 0 ]] && ! called '^sim down'; }
STUB_START_RC=1 run --keep; t "start failure with --keep: no down" t_sfk

t_rc() { [[ $rc == 7 ]] && called '^sim down$'; }
STUB_NERO_RC=7 run; t "nero exit code is the launcher's, down still runs" t_rc

t_missing() { [[ $rc != 0 ]] && grep -q 'cmake --build' "$tmp/out" && ! called '^start ' && ! called '^sim '; }
COCKPIT_NERO=/nonexistent run; t "nero missing" t_missing

# Wait: any HTTP code but 000 means up.
printf '#!/usr/bin/env bash\necho "${STUB_CODE-404}"\n' > "$tmp/curl"; chmod +x "$tmp/curl"
t_w404() { [[ $rc == 0 ]] && called '^nero '; }
COCKPIT_WAIT_URL=http://x COCKPIT_CURL="$tmp/curl" STUB_CODE=404 run; t "wait: 404 counts as up" t_w404
t_w000() { [[ $rc != 0 ]] && ! called '^nero ' && ! called '^terminal ' && called '^sim down$'; }
COCKPIT_NO_TERM_WAIT=1 COCKPIT_WAIT_URL=http://x COCKPIT_CURL="$tmp/curl" STUB_CODE=000 COCKPIT_WAIT_SECS=1 run
t "wait: 000 times out, no NERO, down" t_w000

if [[ $failures == 0 ]]; then echo "all passed"; else echo "$failures failed"; exit 1; fi
