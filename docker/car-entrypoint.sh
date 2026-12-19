#!/usr/bin/env bash
# Starts the whole car (renode/car.resc: cerberus-3, shepherd-3, lightning) in ONE Renode inside
# the container. The single-Renode counterpart of entrypoint.sh (which runs one board).
#
# Environment (compose.yaml, service "car"):
#   EMU_ROOT      this checkout (renode/car.resc)
#   H5_ROOT       h5-projects-rs workspace (cerberus-3, shepherd-3 ELFs)
#   RULES_ROOT    RulesBoards workspace (lightning ELF)
#   MONITOR_PORT  TCP port for the Renode monitor, default 1234 (pick a board: mach set "shepherd-3")
#   CAN_IF        host SocketCAN interface to bridge canHub to (e.g. vcan0); empty = no bridge
#   TAP           host TAP interface to bridge ethSwitch to; empty = no bridge
#   RENODE_LOG_LEVEL  Renode's own log level (default 3, errors only)
#   DECODE_LOGS   1 (default) = decode every board's defmt to stdout, prefixed [<board>];
#                 0 = leave ports 3456/3457/3458 free for your own `nc ... | defmt-print`.
set -euo pipefail

: "${EMU_ROOT:?EMU_ROOT is not set}"
: "${H5_ROOT:?H5_ROOT is not set}"
: "${RULES_ROOT:?RULES_ROOT is not set}"
MONITOR_PORT="${MONITOR_PORT:-1234}"
CAN_IF="${CAN_IF:-}"
TAP="${TAP:-}"
DECODE_LOGS="${DECODE_LOGS:-1}"
RENODE_LOG_LEVEL="${RENODE_LOG_LEVEL:-3}"

log() { echo "[car] $*"; }

# board  log-port  ELF
boards=(
    "cerberus-3 3456 $H5_ROOT/target/thumbv8m.main-none-eabihf/release/cerberus-3"
    "shepherd-3 3457 $H5_ROOT/target/thumbv8m.main-none-eabihf/release/shepherd-3"
    "lightning 3458 $RULES_ROOT/target/thumbv8m.main-none-eabihf/release/lightning"
)
missing=0
for b in "${boards[@]}"; do
    read -r name _ elf <<< "$b"
    if [[ ! -f "$elf" ]]; then
        ws="$(dirname "$(dirname "$(dirname "$(dirname "$elf")")")")"
        log "ERROR: firmware not found: $elf"
        log "Build it on the host first, e.g.: cd $ws/$name && cargo build --release --features renode"
        missing=1
    fi
done
[[ $missing -eq 0 ]] || exit 1

cmds=(
    "logLevel $RENODE_LOG_LEVEL"
    "\$h5root=@$H5_ROOT"
    "\$rulesroot=@$RULES_ROOT"
    "include @$EMU_ROOT/renode/car.resc"
)

if [[ -n "$CAN_IF" ]]; then
    if [[ -e "/sys/class/net/$CAN_IF" ]]; then
        log "CAN: bridging canHub <-> host $CAN_IF"
        cmds+=("mach set \"cerberus-3\"" "machine CreateSocketCANBridge \"socketcan\" \"$CAN_IF\"" "connector Connect socketcan canHub")
    else
        log "WARNING: CAN interface '$CAN_IF' not found on the host, running without a CAN bridge."
        log "         Create it with: sudo modprobe vcan && sudo ip link add dev $CAN_IF type vcan && sudo ip link set up $CAN_IF"
    fi
fi

if [[ -n "$TAP" ]]; then
    if [[ -e "/sys/class/net/$TAP" ]]; then
        log "Ethernet: bridging ethSwitch <-> host $TAP"
        cmds+=("emulation CreateTap \"$TAP\" \"tap\"" "connector Connect host.tap ethSwitch")
    else
        log "WARNING: TAP interface '$TAP' not found on the host, running without an Ethernet bridge."
    fi
fi
cmds+=("start")

renode_args=(--disable-gui --plain --port "$MONITOR_PORT")
for c in "${cmds[@]}"; do renode_args+=(-e "$c"); done

log "Renode monitor: nc localhost $MONITOR_PORT (or telnet); pick a board with: mach set \"cerberus-3\""
renode "${renode_args[@]}" &
renode_pid=$!
trap 'kill $renode_pid 2>/dev/null || true' TERM INT

if [[ "$DECODE_LOGS" == "1" ]]; then
    for b in "${boards[@]}"; do
        read -r name port elf <<< "$b"
        (
            for _ in $(seq 1 120); do
                nc -z 127.0.0.1 "$port" 2>/dev/null && break
                kill -0 $renode_pid 2>/dev/null || exit 0
                sleep 0.5
            done
            echo "[$name] defmt logs from port $port:"
            defmt-print -e "$elf" tcp --host 127.0.0.1 --port "$port" 2>&1 | sed -u "s/^/[$name] /"
        ) &
    done
else
    for b in "${boards[@]}"; do
        read -r name port elf <<< "$b"
        log "$name defmt stream on port $port: nc localhost $port | defmt-print -e $elf"
    done
fi

wait $renode_pid
