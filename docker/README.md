# Boards in Docker (Renode)

Each board runs in its own container from one shared image (`ner-renode`), which holds Renode plus `defmt-print`.
The containers mount this repo (the `renode/*.resc` scripts and `.cs` models) and the firmware workspaces, so the
ELFs come from your checkouts. Rebuilding firmware or editing a model never needs an image rebuild; just restart
the board. All commands below run from the firmware-emulation root.

## Firmware checkouts

| Variable | Default | Holds |
|---|---|---|
| `H5_ROOT` | `h5-projects-rs` (submodule) | cerberus-3, shepherd-3 |
| `RULES_ROOT` | `RulesBoards` (submodule) | lightning |

The boards need firmware built with the `renode` feature, so the submodule has to be on a commit that has it.
To use a checkout elsewhere instead, e.g. one you are developing in:
`export H5_ROOT=~/NER/h5-projects-rs RULES_ROOT=~/NER/RulesBoards` before `./docker/sim` / `./docker/start`.

## Quick start (cerberus-3)

```bash
./docker/sim build                                                      # once (or after changing the Dockerfile)
(cd h5-projects-rs/cerberus-3 && cargo build --release --features renode)   # firmware, built on the host
./docker/sim up cerberus-3                                              # decoded defmt logs in the foreground; Ctrl-C stops it
```

Background instead: `./docker/sim up -d cerberus-3`, then `./docker/sim logs -f cerberus-3`, and `./docker/sim down`.
After rebuilding firmware: `./docker/sim restart cerberus-3`.

## Lightning (RulesBoards repo)

Lightning's firmware is in RulesBoards (STM32H523), found through `RULES_ROOT`:

```bash
(cd RulesBoards/lightning && cargo build --release --features renode)      # defmt over USART2 instead of RTT
./docker/sim up lightning                                                   # logs 3458, monitor 1236
```

LED changes are printed in the container log (`gpioA.redLed: LED state changed to True`). See
`renode/README.md` for the CAN frames that drive it and the monitor commands.

## Talking to a running board

| What | How |
|---|---|
| Renode monitor | `nc localhost 1234` (or `telnet localhost 1234`), e.g. `sysbus.adc2 SetChannelVoltage 12 1.65` |
| defmt logs | in `docker logs`; or start with `DECODE_LOGS=0` and run `nc localhost 3456 \| defmt-print -e h5-projects-rs/target/thumbv8m.main-none-eabihf/release/cerberus-3` yourself |
| CAN | the board's `canHub` is bridged to host `vcan0`, so use `candump vcan0` / `cansend vcan0 ...` on the host |
| Ethernet / Zenoh | `CERBERUS_TAP=renode-tap0 ./docker/sim up cerberus-3` bridges `ethSwitch` to a host TAP (setup in `renode/cerberus-3-tap.resc`) |

## Options (environment variables)

| Variable | Default | Meaning |
|---|---|---|
| `CAN_IF` | `vcan0` | Host CAN interface to bridge to. `CAN_IF=` disables the bridge. If it doesn't exist the board runs without it (with a warning). |
| `CERBERUS_TAP` | empty | Host TAP interface for cerberus-3 Ethernet. |
| `DECODE_LOGS` | `1` | `0` leaves the log port free for your own decoder. |
| `RENODE_LOG_LEVEL` | `3` | Renode's own messages: `2` shows peripheral warnings, `1` info, `0` debug. |

One-time host setup for CAN (lost on reboot):

```bash
sudo modprobe vcan && sudo ip link add dev vcan0 type vcan && sudo ip link set up vcan0
```

## How it fits together

- **Host networking.** Every board container uses `network_mode: host`. All boards bridged to the same `vcan0`
  share one CAN bus with each other and with host tools. Log and monitor ports are plain localhost ports, so each
  board needs its own (cerberus-3: logs 3456, monitor 1234; shepherd-3: 3457/1235; lightning: 3458/1236).
- **Same path inside and outside.** This repo (`EMU_ROOT`), `H5_ROOT` and `RULES_ROOT` are mounted read-only at
  their host paths (set by `./docker/sim`), so paths in logs and errors match the host. The `.resc` scripts
  themselves have no absolute paths: they include their models with `$ORIGIN/...` (the script's own folder), so
  `renode/` also works from any location with a host Renode.
- **What each board's script must provide.** `entrypoint.sh` sets `$bin` and `$logport`, includes the board's
  `RESC`, then bridges the CAN hub named `canHub` and the Ethernet switch named `ethSwitch`. Keep those names when
  writing a new board script.

## Zenoh: decoded data from the emulated car

`./docker/start` also runs two more containers on the host network (unless `--no-zenoh`):

- **zenohd** (`eclipse/zenoh:1.9.0`, config `zenoh/zenohd.json5`). Listens on tcp/7447 for tools,
  udp/7447 for board Ethernet, and serves its REST API on :8000.
- **calypso**, built from the `Calypso` submodule (`calypso.Dockerfile`), so it decodes with your local
  Odyssey-Definitions JSON. It reads `vcan0`, which every board is bridged to, and publishes `ServerData` protobufs
  to zenohd. Use another checkout with `CALYPSO_DIR=/path/to/Calypso`. After changing definitions, rebuild with
  `COMPOSE_PROFILES=zenoh ./docker/sim build calypso` (incremental, about a minute).

Watch the decoded topics with zenohui (the Zenoh TUI in the NER `mqttui` repo, built from the `mqttui` submodule;
use another checkout with `MQTTUI_DIR=/path/to/mqttui`):

```bash
./docker/sim run --rm zenohui                  # every topic (q to quit)
./docker/sim run --rm zenohui 'BMS/Cells/**'   # only some topics (Zenoh key expression)
```

Or run a zenohui you installed on the host: `zenohui --config docker/zenoh/client.json5`.

End-to-end example: set a cell on the emulated BMS chip, and `BMS/Cells/Volts_Low_Value` becomes 3.42 in zenohui:

```bash
printf 'mach set "shepherd-3"\nsysbus.spi1.segA SetCellVoltage 3 5 3.42\n' | nc -q1 localhost 1235
```

Tools on the host (e.g. a dashboard) connect with any Zenoh client to `tcp/127.0.0.1:7447`; `zenoh/client.json5`
is a ready config. Scouting is off everywhere, so the emulated car never mixes with a real car on the LAN.

Calypso's own logs (`./docker/sim logs -f calypso`) print the decode rate every 3 s; `CALYPSO_LOG=debug` for more.

## Cockpit (NERO as the driver's view)

```bash
./docker/cockpit             # emulation + zenohui terminal + NERO window; closing NERO stops the emulation
./docker/cockpit --keep      # leave the emulation running afterwards
./docker/cockpit --build-fw  # other options go to ./docker/start -d
```

Needs NERO built from `Nero-2.0` (`$NERO_ROOT`, default `../Nero-2.0`; binary `NERODevelopment/build/NEROApp`).
It runs NERO with `NERO_COCKPIT=1 NERO_CAN_IF=vcan0` and no `HOST`/`ZENOH_CONFIG`: one window with NERO in the
middle (keyboard = steering wheel) and the lights around it. See `./docker/cockpit -h` for the test seams.
Refuses while NERO's mock stack (`nero-siren-dev`) runs: same Zenoh ports.

| Light | Reads |
|---|---|
| CAN | cerberus-3 GPIOG ODR bit 15 (PG15, MCU fault, active low); lit at boot (`CAN_INCOMING_FAULT`) |
| BMS | shepherd-3 PG15 (active low); lit at boot too: the emulated BMS boots Faulted. The off state hasn't been seen live |
| Lightning green / red | lightning PA3 / PA4 (`sysbus.gpioA.greenLed` / `redLed`), high = on; green solid, red blinks at 2 Hz |
| TSMS (amber) | `VCU/CarState/tsms` over Zenoh, blinks while non-zero |

The pins are read over the Renode monitors (`NERO_RENODE_MONITORS`, default
`cerberus-3=localhost:1234,shepherd-3=localhost:1235,lightning=localhost:1236`): the cockpit runs on the per-board
containers. Only to point it at the slower single-Renode car mode (see below), set, before launching:

```bash
export NERO_RENODE_MONITORS=cerberus-3=localhost:1234,shepherd-3=localhost:1234,lightning=localhost:1234
```

NERO holds one connection per monitor port while it runs. Renode serves one monitor client at a time: `nc` to
1234-1236 gets no reply until NERO closes (use `--keep` and close NERO first, or run without cockpit mode).

Lightning stays dark until it has seen a BMS frame and an IMD frame, and nothing sends the IMD frame yet. Until
the IMD mock exists, make it move by hand (wait more than 5 s after it boots):

```bash
cansend vcan0 037#0000000000000000; cansend vcan0 0000001E#00   # 3 green LEDs, solid
cansend vcan0 0000001E#80                                       # BMS fault: 3 red LEDs, blinking (latched)
```

NERO's cockpit unit tests: `cmake -DNERO_BUILD_TESTS=ON` in `Nero-2.0/NERODevelopment`, build, then `ctest`.
The launcher's own tests: `ci/test/cockpit.test.sh`.

## Smoke run (CI)

`ci/smoke-run` starts everything, lets it run for 30 s, saves every container's log and 10 s of Zenoh traffic
to `logs/`, stops everything, and checks the result with `ci/smoke-check`. CI runs the same script
(`.github/workflows/emulation-smoke.yml`: nightly, on every push, and by hand from the Actions tab).

```bash
COMPOSE_PROFILES=zenoh,car ./docker/sim down    # it refuses to run while the emulation is already up
ci/smoke-run                          # or --build-fw to build the firmware first, --duration 60, --out DIR
ci/smoke-check logs/                  # re-check a saved run (e.g. a CI artifact)
ci/test/smoke-check.test.sh           # tests for the check itself
ci/test/smoke-run.test.sh             # tests for smoke-run that need no running emulation
```

A run fails on a panic in a board log, a board that reset (these boards crash by resetting: a `HardFault:`
or `Recovered crash record` line, or the firmware's uptime timestamp starting over), a Renode error, a
container that stopped early, a board that never printed a firmware line, no Zenoh samples, or
`./docker/start` failing. Firmware `ERROR`/`WARN` lines don't fail it: the emulated VCU is FAULTED and
ethernet init fails today, and that is expected. Known gap: a board that hangs (stops logging without
resetting) still passes. `logs/summary.txt` lists every check.

In CI the logs are the run's `emulation-smoke-logs` artifact (kept 14 days). A run takes about 3 minutes with
warm caches and about 13 minutes cold (mostly the Calypso image and the firmware builds).

## Whole car in one Renode (car mode)

The `car` service runs `renode/car.resc`: all three boards in **one** Renode, on one virtual clock,
instead of one container per board. From outside it looks the same: CAN on `vcan0` (so Calypso,
zenohui and NERO work as before), decoded logs prefixed `[cerberus-3]` / `[shepherd-3]` /
`[lightning]`, defmt ports 3456 / 3457 / 3458. The difference is **one** Renode monitor on 1234:
pick a board first, e.g. `mach set "shepherd-3"`.

```bash
COMPOSE_PROFILES=car,zenoh ./docker/sim up -d car zenohd calypso   # name the services: a bare `up`
                                                                   # would start the board containers too
./docker/sim logs -f car
(printf 'mach set "shepherd-3"\nsysbus.spi1.segA SetCellVoltage 3 5 3.42\n'; sleep 1) | timeout 5 nc localhost 1234
docker/car-speed 600        # virtual vs. host time per board (1.00 = real time)
COMPOSE_PROFILES=car,zenoh ./docker/sim down
```

Don't run it beside the board containers (same ports and bus). It **runs slower than real time** (0.34x measured; the boards share one clock and shepherd-3 is the slowest, see
"Measurement" in `docs/superpowers/specs/2026-12-19-robot-fault-tests-design.md`), so NERO sees a
slow car. The per-board containers stay the live setup;
car mode is mainly what the Robot tests use.
`./docker/start` and `ci/smoke-run` still use the per-board containers.

## Robot tests

`robot/` holds Robot Framework suites run by Renode's `renode-test`, with the whole car
(`renode/car.resc`: cerberus-3, shepherd-3, lightning) in **one** Renode, on one CAN hub and one
virtual clock, so timing asserts are exact and repeatable. Nothing touches vcan0 or the host ports,
so tests can run while the emulation is up.

```bash
robot/run --build                        # first time: build ner-renode-test (layered on ner-renode)
robot/run                                # every suite in robot/, no stub (what CI runs)
robot/run --with-stub                    # also the tests that need a stub (robot/README.md)
robot/run --with-stub robot/cerberus-3-faults.robot   # one suite
robot/run --with-stub --jobs 8              # one container per suite, up to 8 at once; results merged
robot/run -- --include req:bms-can-monitor   # extra renode-test arguments after --
```

Firmware must be built first (`./docker/start --build-fw` or cargo); `H5_ROOT` / `RULES_ROOT` work as
for `./docker/sim`. Results go to `logs/robot/` (`report.html`, `log.html`, `robot_output.xml`, and a
Renode log per failed test in `logs/robot/logs/`). See `robot/README.md` for writing tests.

## Adding a board

Copy a board service in `compose.yaml` (e.g. `shepherd-3`) and give it its own
`BOARD`, `RESC`, `ELF`, `LOG_PORT` and `MONITOR_PORT`.

Renode version: pinned in the `Dockerfile` (`RENODE_BUILD`) to the build the custom models were developed
against. Bump it deliberately and re-test the models.
