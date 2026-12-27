# firmware-emulation

Runs NER's real board firmware in Renode (Docker, one container per board) on a shared virtual CAN bus, with
Calypso decoding that bus into a Zenoh router. Used for local development (e.g. NERO against an emulated car)
and a CI smoke run. Human docs: `docker/README.md` (running, options, smoke run) and `renode/README.md`
(per-board monitor commands). Read those before changing behaviour; this file is the map and the traps.

## Layout

| Path | What |
|---|---|
| `h5-projects-rs/`, `RulesBoards/`, `firmware-rs/` | Submodules on their **`renode`** branches (`.gitmodules` `branch = renode`). Boards: `cerberus-3` (VCU), `shepherd-3` (BMS) in h5-projects-rs; `lightning` in RulesBoards. firmware-rs holds shared crates (`defmt-uart`). |
| `Calypso/`, `mqttui/` | Submodules on their default branches: CAN→Zenoh decoder, and the TUI built as `zenohui`. |
| `renode/` | `.resc` board scripts (`<board>-board.resc` = machine only, `<board>.resc` = standalone wrapper, `car.resc` = all three in one Renode), `.repl` platforms, custom peripheral models (`*.cs`). |
| `docker/` | `compose.yaml`, `sim` (compose wrapper), `start` (bring-up), `cockpit` (emulation + zenohui + NERO cockpit window), `entrypoint.sh` (per-board Renode launch), `car-entrypoint.sh` + `car-speed` (single-Renode car mode: 0.34x real time, so per-board containers stay the live setup), Dockerfiles (`renode-test.Dockerfile` for robot), `zenoh/*.json5`. |
| `robot/` | Robot Framework suites run by `renode-test` against `car.resc` (`robot/run`, results in `logs/robot/`). `stub/CanStub.cs` is TEMPORARY. |
| `ci/` | `smoke-run` (one full run → `logs/`), `smoke-check` (pure check over `logs/`), `test/*.test.sh`. |
| `.github/workflows/emulation-smoke.yml` | Nightly (07:00 UTC), every push, and manual: builds, runs `ci/smoke-run --build-fw --no-build`, then `robot/run` (no stub tests), uploads `logs/` (incl. `logs/robot/`). |

Submodule URLs are HTTPS and all five repos are public: no token needed anywhere.

## Commands

```bash
./docker/start -d                    # build images, create vcan0, start zenohd + calypso + all boards
./docker/start -d --build-fw         # also cargo-build each board (--release --features renode) first
./docker/start -d --no-zenoh         # boards only;  --no-build: use images already in Docker
./docker/cockpit                     # emulation + zenohui + NERO cockpit window (--keep: leave it up)
./docker/sim logs -f cerberus-3      # decoded defmt logs ("[cerberus-3] 0.500244 INFO  ...")
./docker/sim run --rm zenohui 'VCU/**'
COMPOSE_PROFILES=zenoh ./docker/sim down
ci/smoke-run                         # refuses (exit 3) if the emulation is already running
ci/test/smoke-check.test.sh && ci/test/smoke-run.test.sh
robot/run [--build] [--with-stub] [--jobs N] [robot/<suite>.robot]   # Robot tests, whole car in one Renode; stub tests only with --with-stub
COMPOSE_PROFILES=car,zenoh ./docker/sim up -d car zenohd calypso   # car mode: name the services
```

Always go through `./docker/sim` (it exports `EMU_ROOT`, `H5_ROOT`, `RULES_ROOT`; compose fails without them).
`H5_ROOT=/abs/path` / `RULES_ROOT=...` point the emulation at another firmware checkout.

## Ports and buses (all host networking)

| | log (defmt) | Renode monitor |
|---|---|---|
| cerberus-3 | 3456 | 1234 |
| shepherd-3 | 3457 | 1235 |
| lightning | 3458 | 1236 |

- CAN: every board's `canHub` is bridged to host `vcan0`; use `candump`/`cansend vcan0` on the host.
- Zenoh: zenohd on `tcp/7447` (+ udp), REST plugin on `:8000` (`curl -sN -H 'Accept: text/event-stream' 'http://localhost:8000/**'` streams samples). Calypso publishes decoded CAN as `ServerData` protobufs; commands back to the car only via `Calypso/Bidir/Command/**`.
- Monitor from a script: `(printf 'mach set "shepherd-3"\nsysbus.spi1.segA SetCellVoltage 3 5 3.42\n'; sleep 1) | timeout 5 nc localhost 1235`. Plain `nc -q1` can hang.
- NERO's mock stack (`Nero-2.0/compose.nero-dev.yml`) uses the same 7447/8000: only one can run.

## Traps (each cost real debugging time)

- **`.resc` vs `.repl` paths.** `.resc` scripts use `$ORIGIN/...` (their own folder), so they work from anywhere. `.repl` files do **not** expand `$ORIGIN`, and a relative Python `filename:` doesn't resolve, so Python peripheral models are inlined with `script: '''...'''` (see `stm32h563.repl` rcc/flashController). Don't move them back to `.py` files.
- **Renode is pinned** (`docker/Dockerfile`, image `ner-renode:1.17.1-20261213`, a dated nightly). The custom `.cs` models were built against it; bump deliberately and re-test. The image tag appears in `docker/compose.yaml` (boards, `car`, and `robot`'s `ner-renode-test` tag), `docker/renode-test.Dockerfile` (`BASE`), `docker/start` and the workflow: change them together.
- **Firmware needs `--features renode`** (defmt over USART1 through `defmt-uart`). `defmt-uart` is a git dependency on firmware-rs `branch = "renode"` in both workspaces' `Cargo.toml`; never a `../firmware-rs` path dependency.
- **Normal-looking errors are normal.** The emulated VCU boots FAULTED (`CAN_INCOMING_FAULT`, `BMS_CAN_MONITOR_FAULT`: no rest-of-car traffic), refuses NERO page selects ("Error handling NERO command"), and logs `ERROR Failed to initialize ethernet` without a TAP. None of this is a regression; `smoke-check` deliberately ignores firmware `ERROR`/`WARN` lines.
- **Boards crash by resetting, not hanging.** cerberus-3 and lightning `SCB::sys_reset()` silently on HardFault; shepherd-3 logs `HardFault:` then resets and logs `Recovered crash record` on the next boot. Detect crashes by those lines or the uptime timestamp going backwards (as `smoke-check` does), not by container exit.
- **Wheel buttons**: CAN `0x680`, standard ID, 1 byte ordinal. cerberus-3's `buttons.rs` swaps ENTER and traction control relative to NERO/the CAN definitions (it treats 7 as Enter, 5 as TC). Known, not yet fixed in firmware.
- **vcan in CI**: GitHub's `ubuntu-latest` boots azure or aws kernels; `vcan` is in the base modules of both. Don't install `linux-modules-extra-*` (doesn't exist for aws, breaks the job). `./docker/start` creates `vcan0` from a privileged container.
- **CI images**: the workflow builds the Renode and Calypso images with buildx (gha cache) and `load: true` under compose's exact tags, then runs with `--no-build`. If you add an image to compose, add it there too.
- **Several boards in one Renode** (`car.resc`). Variables set while a machine is selected belong to
  that machine (`mach clear` = global); `$x=$y` makes an alias (fails as a path/number), `$x=$y/z`
  expands. Each board's `macro reset` reloads `$bin` when it runs, so `car.resc` re-sets `$bin` while
  each machine is selected. `car.robot`'s `Each Board Resets To Its Own Firmware` guards this.
- **Robot tests assert hardware, not logs** (defmt is binary). PG15 = `sysbus.gpioG.mcuFaultPin`
  (LED observer; True = high = no fault, the pin is active low). Timeouts are virtual seconds.
- **Rule tests** (`robot/rules-*.robot`, tags `rule:EV...`) report firmware that breaks a rule as skipped
  via `Known Gap`; fixing the firmware makes that test fail until the wrapper is removed. Injecting CAN
  means tag `stub`. Robot variables are case-insensitive. See `robot/README.md`.
- **The DCL stub is TEMPORARY** (`robot/stub/CanStub.cs`, `Start Car With Stub`): shepherd-3 doesn't
  send DCL (0x156) yet. Its tests are tagged `stub`; `robot/run` skips them unless `--with-stub` (user: no stub by default, never in CI). The user
  decides when to delete it (drop the tag too); then `Stop BMS DCL` should block only
  shepherd's 0x156, not pause shepherd. See `robot/README.md`.
- **Profiles don't exclude unprofiled services**: `COMPOSE_PROFILES=car ./docker/sim up -d` also starts
  the three board containers. Name the services. `ci/smoke-run` lists boards with
  `COMPOSE_PROFILES=''`, so profiled services (`car`, `robot`) never count as boards.

## Smoke run contract

`ci/smoke-run` writes `logs/`: `<container>.log`, `containers.txt` (`<name> <status> <exit>`; `missing -`),
`zenoh-capture.txt` (last 10 s of SSE), `start.txt` (only if `docker/start` failed), `summary.txt`
(`PASS`/`FAIL <check>: ...`, last line `RESULT: PASS|FAIL`). Fails only on: panic, reset, Renode `[ERROR]`,
container not running at the end, a board with no firmware lines, no Zenoh samples, start failure.
Known gap: a board that hangs without resetting passes. Change checks test-first in `ci/test/smoke-check.test.sh`
(fixtures must keep timestamps increasing, or they read as resets).

## Adding a board

Copy a board service in `docker/compose.yaml` with its own `BOARD`, `RESC`, `ELF`, `LOG_PORT`, `MONITOR_PORT`;
its `.resc` must name the CAN hub `canHub` and the Ethernet switch `ethSwitch` (the entrypoint bridges those).
`ci/smoke-run` picks boards up from `./docker/sim config --services` automatically. Firmware for a new workspace
also needs a branch in `docker/start`'s ELF lookup and a mount in compose's `x-board` volumes.

## Planned

- When `renode` merges into `develop` in h5-projects-rs, RulesBoards and firmware-rs: switch `.gitmodules`
  branches and the `defmt-uart` dependency to `develop`, and make nightly runs `git submodule update --remote`
  (schedule only) so they test the latest code.
- A Slack report of each nightly run (a `workflow_run` workflow reading the `emulation-smoke-logs` artifact;
  pass/fail from `summary.txt`, explanation from Claude).
