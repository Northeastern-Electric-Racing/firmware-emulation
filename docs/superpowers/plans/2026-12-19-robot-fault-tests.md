# Robot tests on a single-Renode car: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Run all three boards in one Renode, drive them from a Robot Framework suite, and prove
cerberus-3 pulls PG15 low when the BMS DCL message stops. Add a `car` run mode bridged to `vcan0`
and measure whether one Renode keeps real time.

**Architecture:** `cerberus-3.resc` and `lightning.resc` are split, like shepherd, into a `*-board.resc`
(creates the machine only) and a thin standalone wrapper (creates hub/switch, includes the board,
starts). A new `renode/car.resc` creates `canHub`/`ethSwitch` once and includes all three board
scripts. `renode-test` runs `robot/*.robot` in a test image layered on `ner-renode`. A TEMPORARY
C# CAN stub, attached to `canHub` and timed on cerberus-3's virtual clock, sends DCL until
shepherd-3 does.

**Tech Stack:** Renode 1.17.1 nightly (pinned), `renode-test` (Robot Framework), C# Renode
extensions, Docker compose, bash.

**Spec:** `docs/superpowers/specs/2026-12-19-robot-fault-tests-design.md`

## Global Constraints

- Work on a branch `robot-tests` (never commit on `main`).
- The per-board containers, `docker/entrypoint.sh`, `docker/start`, `ci/smoke-run`, `ci/smoke-check`
  and `.github/workflows/` must behave exactly as before. Regression check for any task touching
  `renode/`: `ci/test/smoke-check.test.sh && ci/test/smoke-run.test.sh && ci/smoke-run` -> `RESULT: PASS`.
- New compose services go under a profile (`car`, `test`) so `ci/smoke-run`'s
  `COMPOSE_PROFILES='' ./docker/sim config --services` still lists only the three boards.
- Renode image tag stays `ner-renode:1.17.1-20261213`; the test image is `ner-renode-test:1.17.1-20261213`.
- Timing is asserted in Renode virtual time only (LED tester timeouts), never host sleeps.
- `.repl` files can't use `$ORIGIN`; `.resc` files use `$ORIGIN/...` (CLAUDE.md trap).
- Every stub file starts with `TEMPORARY: remove when shepherd-3 sends DCL (user decides when).`
- PG15 is active low: high = no fault, low = fault.
- DCL = `MaxDcCurrentCommand`, standard ID `0x156`, 2 data bytes (content ignored by cerberus-3).
  Timing from firmware: BMS monitor fires 4 s after the last DCL, state machine loop 200 ms, a fault
  stays active 5 s after its last trigger.

## Review Focus

1. Several boards in one process share monitor variables: `$bin`, `$logport` (`?=` keeps the first
   value) and the global `reset` macro. Expect each board to load its own ELF and log port, and
   `machine Reset` on any board to reload **that** board's ELF. Pinned by `Each Board Resets To Its Own Firmware` (Task 2).
2. A dirty baseline (some other critical fault active) must fail the test with a message naming the
   baseline, not pass or fail on the injection step. Pinned by `Baseline Is Clean` being its own
   test case (Task 3).
3. Results written by the container must be owned by the host user, not root, so `rm -rf logs/` works.
   Pinned by Task 2 Step 5.
4. `robot/run` with a missing ELF should stop with the same "build it first" hint the entrypoint
   gives, not a Robot stack trace. Pinned by Task 2 Step 5.
5. Car mode with no `vcan0` should warn and still run (as the per-board entrypoint does). Pinned by
   Task 4 Step 3.

---

### Task 1: Board scripts split out, `car.resc` composes them

**Files:**
- Create: `renode/cerberus-3-board.resc`, `renode/lightning-board.resc`, `renode/car.resc`
- Modify: `renode/cerberus-3.resc`, `renode/lightning.resc` (become wrappers), `renode/shepherd-3-board.resc` (reset macro, see below), `renode/README.md`
- Test: regression via `ci/smoke-run`; manual car load (Step 4)

**Interfaces:**
- Produces: `renode/car.resc`. Variables (all `?=` defaults to the submodule ELFs):
  `$cerberus_bin`, `$shepherd_bin`, `$lightning_bin`; log ports `$cerberus_logport` (3456),
  `$shepherd_logport` (3457), `$lightning_logport` (3458). Creates `canHub` and `ethSwitch`, includes
  the `.cs` models once (union, incl. ADBMS), includes the three board scripts, does **not** `start`.
  Machine names: `cerberus-3`, `shepherd-3`, `lightning`.
- Produces: in `cerberus-3-board.resc`, an observer `mcuFaultPin: Miscellaneous.LED @ gpioG 15` with
  `gpioG: 15 -> mcuFaultPin@0` (via `machine LoadPlatformDescriptionFromString`), so
  `sysbus.gpioG.mcuFaultPin State` is True when PG15 is high (no fault).
- Board scripts follow `shepherd-3-board.resc`'s contract: `$name`, `$bin`, `$logport`, `$canhub`,
  `$models` ("models"/"nomodels"); cerberus also `$ethswitch` (must exist).

- [ ] **Step 1: Branch, commit the spec.** `git switch -c robot-tests`, add the spec and this plan, commit `docs: robot fault tests design and plan`.
- [ ] **Step 2: Split cerberus-3 and lightning** into `*-board.resc` + wrapper. Wrappers keep today's header comments, defaults and `start`. Fix the shared-reset problem: each board's reset macro must reload its own ELF in a multi-board process. Approach: copy `$bin` into a board-specific variable at include time (e.g. `$bin_cerberus_3`) and make the board's reset reference that; if Renode's `reset` macro is global rather than per machine, define it once in `car.resc` to dispatch per machine. Verify which one it is in Step 4 and write it down in a comment at the top of `car.resc`.
- [ ] **Step 3: Write `car.resc`** to the interface above.
- [ ] **Step 4: Load it.** Run inside the Renode image: `./docker/sim run --rm --entrypoint renode cerberus-3 --disable-gui --console -e 'include @<EMU_ROOT>/renode/car.resc; start'`. Expected: three machines in `mach` output, each board's defmt log port listening (`nc -z`), and after `mach set "cerberus-3"; machine Reset` cerberus-3 boots cerberus firmware again (`sysbus GetSymbol`-level check or the defmt stream). Same for `lightning`.
- [ ] **Step 5: Regression.** `ci/test/smoke-check.test.sh && ci/test/smoke-run.test.sh && ci/smoke-run` -> `RESULT: PASS`.
- [ ] **Step 6: Docs.** `renode/README.md`: a "Whole car in one Renode" section (car.resc variables, `mach set`). Commit `renode: board scripts composable, car.resc`.

### Task 2: Robot runner, test image, car boot test

**Files:**
- Create: `docker/renode-test.Dockerfile`, `robot/run`, `robot/car.resource`, `robot/car.robot`
- Modify: `docker/compose.yaml` (service `robot`, profile `test`), `.gitignore` (nothing: `logs/` already ignored), `docker/README.md`
- Test: `robot/car.robot`

**Interfaces:**
- Consumes: `renode/car.resc` and its variables (Task 1).
- Produces (`robot/car.resource`), keywords:
  - `Start Car` : includes `car.resc` with ELF paths from Robot variables `${H5_ROOT}`, `${RULES_ROOT}`, starts emulation.
  - `Select Board    ${name}` : `mach set "${name}"`.
  - `Create MCU Fault Pin Tester` : selects cerberus-3, `Create LED Tester  sysbus.gpioG.mcuFaultPin  defaultTimeout=0`.
  - `MCU Fault Pin Should Go    ${level}    ${within}` : `${level}` is `high` or `low`; `Assert LED State` with `timeout=${within}` (virtual seconds); failure message names PG15 and the level.
- Produces: `robot/run [robot args...]` -> runs `renode-test` over `robot/` (or given files), results in `logs/robot/` (`log.html`, `report.html`, `robot_output.xml`), exit code = renode-test's.

- [ ] **Step 1: Write `robot/car.robot`** with test cases:
  - `All Boards Boot`: `Start Car`; for each of the three machines, `Select Board` and assert the CPU's PC moved out of reset after 1 virtual second (`Execute Command  sysbus.cpu PC` differs from the vector reset value, or `cpu IsHalted` False).
  - `Each Board Resets To Its Own Firmware`: `Start Car`, run 1 s, for each board `machine Reset`, run 1 s, assert its `sysbus.cpu VectorTableOffset` matches the board (cerberus/shepherd `0x8010000`, lightning `0x8000000`) **and** the loaded ELF's entry symbol resolves (`sysbus GetSymbolAddress "main"` equals the value read before the reset).
  - `MCU Fault Pin Is Observable`: `Start Car`, `Create MCU Fault Pin Tester`, `MCU Fault Pin Should Go  low  2` (today the VCU boots faulted, no stub yet).
- [ ] **Step 2: Run it, expect failure** (`robot/run` doesn't exist).
- [ ] **Step 3: Test image.** `FROM ner-renode:1.17.1-20261213`, install `python3`, `python3-pip`/venv and `/opt/renode/tests/requirements.txt` (confirm path in the portable build; renode-test lives in `/opt/renode`). Tag `ner-renode-test:1.17.1-20261213`. Compose service `robot` (profile `test`, default network, not host, so it never clashes with a running emulation's ports), same three read-only mounts plus `${EMU_ROOT}/logs` read-write, `user: "${UID}:${GID}"`, `HOME=/tmp`, entrypoint `renode-test`.
- [ ] **Step 4: `robot/run`.** Bash, `set -euo pipefail`. Exports `UID`/`GID`, checks the three ELFs exist (same paths and "build it first" hint as `docker/entrypoint.sh`), creates `logs/robot`, then `./docker/sim --profile test run --rm robot --variable H5_ROOT:$H5_ROOT --variable RULES_ROOT:$RULES_ROOT -r $EMU_ROOT/logs/robot "${@:-$EMU_ROOT/robot}"` (adapt flag names to the pinned renode-test's `--help`). `--build` builds the image first.
- [ ] **Step 5: Run.** `robot/run robot/car.robot` -> 3 passed; `ls -ln logs/robot` shows your UID; with an ELF renamed away, `robot/run` exits non-zero printing the build hint and no Python traceback.
- [ ] **Step 6: Docs + commit.** `docker/README.md` "Robot tests" section (how to run, where results go). Commit `robot: renode-test runner and car boot tests`.

### Task 3: TEMPORARY DCL stub and the PG15 test

**Files:**
- Create: `robot/stub/CanStub.cs` (TEMPORARY), `robot/cerberus-3-faults.robot`
- Modify: `robot/car.resource`, `robot/README.md` (create; one paragraph on the stub and how to remove it)
- Test: `robot/cerberus-3-faults.robot`

**Interfaces:**
- Consumes: `Start Car`, `Create MCU Fault Pin Tester`, `MCU Fault Pin Should Go` (Task 2).
- Produces (`CanStub.cs`): extension `machine CreateCanStub "canStub"` creating an `ICAN` external
  (mirror Renode's `SocketCANBridge` for creation/registration) that `connector Connect canStub canHub`
  accepts. Monitor methods: `canStub SetPeriodic <id:uint> <extended:bool> "<hex bytes>" <periodMs:ulong>`
  (replaces any schedule for that id, first frame immediately) and `canStub StopPeriodic <id:uint>`.
  Timed with a `LimitTimer` on the owning machine's `ClockSource` (virtual time).
- Produces (`car.resource`): `Start Car With Stub` (includes `CanStub.cs`, creates it on cerberus-3,
  connects it to `canHub`, `Start BMS DCL`, then starts emulation); `Start BMS DCL` / `Stop BMS DCL`
  (TEMPORARY bodies: `SetPeriodic 0x156 false "E8 03" 100` / `StopPeriodic 0x156`). Tests call only
  these keywords, never the stub directly.

- [ ] **Step 1: Write `robot/cerberus-3-faults.robot`.** `Test Setup`: `Start Car With Stub`, `Create MCU Fault Pin Tester`. Tags `req:bms-can-monitor` on the suite.
  - `Baseline Is Clean`: `Assert And Hold LED State  true  timeoutAssert=12  timeoutHold=6` (high within 12 s of boot, stays high 6 s, longer than the 5 s fault expiry). Failure message: `Baseline not clean: PG15 not high with DCL present; another critical fault is active`.
  - `BMS DCL Loss Pulls MCU Fault Pin Low`: baseline as above, `Stop BMS DCL`, `MCU Fault Pin Should Go  low  5` (4 s monitor + 0.2 s loop + margin).
  - `MCU Fault Pin Recovers When DCL Resumes`: after the previous sequence, `Start BMS DCL`, `MCU Fault Pin Should Go  high  6` (5 s expiry + 0.2 s loop + margin).
- [ ] **Step 2: Run, expect FAIL** (`Start Car With Stub` undefined).
- [ ] **Step 3: Implement `CanStub.cs` and the keywords** to the interfaces above.
- [ ] **Step 4: Run** `robot/run robot/cerberus-3-faults.robot` -> 3 passed. Run it 5 times: same result each time (determinism).
- [ ] **Step 5: Prove the test can fail.** Temporarily change `Stop BMS DCL` to a no-op; `BMS DCL Loss ...` must FAIL with the PG15 message. Revert.
- [ ] **Step 6: Commit** `robot: PG15 fault test on BMS DCL loss (temporary DCL stub)`.

### Task 4: `car` run mode and the real-time measurement

**Files:**
- Create: `docker/car-entrypoint.sh`, `docker/car-speed`
- Modify: `docker/compose.yaml` (service `car`, profile `car`), `docker/README.md`, `CLAUDE.md`, spec (append "Measurement" results)

**Interfaces:**
- Consumes: `renode/car.resc` (Task 1).
- Produces: `COMPOSE_PROFILES=car,zenoh ./docker/sim up -d` runs zenohd + calypso + one `car`
  container (host network, monitor 1234, logs 3456-3458, `canHub` bridged to `${CAN_IF-vcan0}`),
  `./docker/sim logs -f car` shows all three boards' decoded logs prefixed `[cerberus-3]`, `[shepherd-3]`,
  `[lightning]` like today. `docker/car-speed [seconds]` (default 600) prints per-run
  `virtual_s host_s ratio` from `emulation GetTimeSourceInfo` over the monitor at start and end.

- [ ] **Step 1: `car-entrypoint.sh`.** Same env and conventions as `entrypoint.sh` (do not modify that file): Renode with `car.resc`, `start`, socketcan bridge when `CAN_IF` exists (warn and continue when not), three `defmt-print` pipes.
- [ ] **Step 2: Compose service `car`** (profile `car`, reuses the `x-board` anchor's image/mounts/caps). Check `COMPOSE_PROFILES='' ./docker/sim config --services` still prints exactly the three boards.
- [ ] **Step 3: Run it.** With vcan0: `candump vcan0` shows cerberus-3 and lightning frames; `curl -sN -H 'Accept: text/event-stream' 'http://localhost:8000/**'` shows samples within 10 s. With `CAN_IF=` it runs with the warning.
- [ ] **Step 4: Measure.** `docker/car-speed 600` with zenohd + calypso up. Append to the spec a "Measurement" section: machine, CPU, ratio, CPU use (`docker stats --no-stream car`), and whether it meets the >= 0.95 bar.
- [ ] **Step 5: Docs.** `docker/README.md` car mode; `CLAUDE.md` layout/commands rows for `robot/`, `renode/car.resc`, car mode, the stub trap (TEMPORARY, user decides removal). Commit `docker: single-Renode car mode and speed measurement`.
- [ ] **Step 6: Final regression** (Global Constraints check) and `robot/run` -> all pass.
