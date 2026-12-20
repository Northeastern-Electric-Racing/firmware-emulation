# Robot tests on a single-Renode car: first test (cerberus-3 fault pin)

Date: 2026-12-19. Status: design, awaiting approval.

## Intent

Write emulated tests of what the competition rules require the firmware to do, so each run says
whether our logic is intact and, if not, which rule broke and what to fix next. Later these results
will gate CI and feed a Slack report (out of scope here). The rules list comes from the user later;
this design builds the foundation and **one** test:

> cerberus-3 drives its MCU fault pin (PG15) **low** when the BMS DCL message stops arriving.

PG15 is active low: `faults::set_mcu_fault` (`cerberus-3/src/faults.rs`) sets it low when the state
machine is `Faulted` and high otherwise; it starts high.

Alongside, build a single-Renode "whole car" setup (all three boards in one Renode process) designed
to be able to replace the current one-container-per-board setup, and measure whether it can. The
decision to delete the old setup is made after the measurement, in a separate change.

## Goals

1. A Robot Framework suite run by Renode's `renode-test`, with all three boards (cerberus-3,
   shepherd-3, lightning) as machines in one Renode emulation on one shared `canHub`.
2. The first test passes deterministically on the current firmware (with the stub, below).
3. A Docker image to run the suite (no local Renode install needed), and one command to run it.
4. A single-Renode "car" run mode with `canHub` bridged to host `vcan0`, so Calypso, zenohui and NERO
   attach exactly as today (Zenoh 7447/8000, CAN on vcan0, defmt logs still on 3456/3457/3458).
5. A measured answer to: does one Renode keep all three boards at real-time speed while bridged?

## Non-goals

- The rules list and any test beyond the PG15 one.
- CI gating, Slack, AI reports.
- Deleting or changing the current per-board containers (`docker/compose.yaml` board services,
  `docker/start`, `ci/smoke-run`). They must keep working unchanged.
- Tests that go through Calypso/Zenoh.

## Anti-goals (failure even if it "works")

- Timing-flaky tests. Timing must be asserted in Renode virtual time, not host wall-clock.
- The stub hiding real faults: it sends only what is needed for a clean baseline, and the test
  fails if the baseline isn't clean (PG15 must be high before injection).
- A stub that outlives its purpose (see Stub).

## Context the builder needs

- cerberus-3 critical faults (`Fault::CRITICAL_MASK`): `CAN_OUTGOING`, `CAN_INCOMING`,
  `BMS_CAN_MONITOR`, `LIGHTNING_CAN_MONITOR`, `PRECHARGE_FLOATING`, `MOTOR_TEMP_SENSOR`. Any active one
  puts the state machine in `Faulted` -> PG15 low. Each trigger keeps a fault active 5 s.
- `BMS_CAN_MONITOR_FAULT`: raised every 4 s while no `MaxDcCurrentCommand` (DCL) frame arrives
  (`bms.rs`, `BMS_CAN_TIMEOUT`); handled in `can.rs` `can_inbox_task`.
- `CAN_INCOMING_FAULT`: no frame at all received for 3 s. `LIGHTNING_CAN_MONITOR_FAULT`: no
  `LightningPulseMessage` for 4 s (lightning is emulated and should send it; verify).
- **shepherd-3 does not send DCL yet** (known; it will). This is why the emulated VCU boots with
  `BMS_CAN_MONITOR_FAULT`. The test uses it: the stub supplies DCL, then stops.
- Board scripts: `renode/shepherd-3-board.resc` is already includable with `$name`, `$logport`,
  `$canhub` (hub must exist). `renode/cerberus-3.resc` and `renode/lightning.resc` create their own
  hub unconditionally, and `cerberus-3.resc` also creates `ethSwitch`; they need splitting (board
  part vs. standalone wrapper, like shepherd) so one script can create the hub once and include all
  three. The existing standalone scripts must behave exactly as before.
- Renode is pinned (`ner-renode:1.17.1-20261213`); `renode-test` ships in the portable build but
  needs Python + Renode's robot requirements.

## Approaches considered

- **A. Replace the multi-container setup now** with one single-Renode image. Rejected for now: large
  rework (start, compose, smoke-run, CI, docs) before knowing if one Renode keeps real time.
- **B. Keep both permanently** (test-only image, dev unchanged). Rejected: two ways to boot the car
  to keep in sync forever.
- **C. (chosen by the user) Build the single-Renode setup for the test first, built so it can
  become the only setup, measure real-time performance, then decide** on deleting the old setup in
  a follow-up.

## Design

### Whole-car script

`renode/car.resc` (name is builder's call): creates `canHub` (and `ethSwitch` for cerberus) once,
includes the three board scripts with their existing ports (logs 3456/3457/3458), applies each
board's resets/defaults as today. Machine names stay `cerberus-3`, `shepherd-3`, `lightning`. One
Renode monitor port (1234) for all; select a board with `mach set "<name>"`.

### Car run mode (for NERO/zenohui and the measurement)

A compose service (e.g. `car`, under its own profile so it never starts alongside the per-board
services) running the existing Renode image with `car.resc` + socketcan bridge of `canHub` to
`vcan0`, and per-board defmt decoding equivalent to today's logs. zenohd + calypso unchanged.

### Robot suite

- Location: `robot/` (builder may pick another top-level name). One suite file for cerberus-3
  faults; shared keywords in a resource file (start car, select machine, set/stop stub, read PG15).
- Each test carries `[Tags]` naming the rule or requirement it covers, so later reports can say
  "rule X: FAIL". For this test, a placeholder tag (e.g. `req:bms-can-monitor`) until the rules list.
- Read PG15 via Renode, not logs: e.g. attach an LED/observer to `gpioG@15` in the test setup and
  use Renode's LED tester, or query the GPIO state. Builder's call. (defmt logs are binary; Renode's
  UART tester can't read them. Don't depend on log text for assertions.)
- Run with no host CAN bridge: deterministic, all machines on one virtual clock.

### The test

1. Start the car with the stub sending.
2. Baseline: PG15 is high (allow boot settle time in virtual seconds; fault timeouts are 5 s). If
   not high, fail with a message naming that the baseline isn't clean.
3. Stop the stub's DCL.
4. Assert PG15 goes low within 4 s + margin (virtual time; builder sets margin from the firmware's
   ticker/state-machine periods and states it in the test).
5. (Should) Resume DCL and assert PG15 returns high within the 5 s fault expiry + margin.

### Stub (temporary)

Sends, on virtual time inside the emulation, the minimum CAN traffic needed for PG15 to be high at
baseline: DCL (`MaxDcCurrentCommand`) at least, plus whatever else turns out to be required
(builder determines from the firmware; e.g. lightning's pulse if the emulated lightning doesn't
provide it). It can stop DCL independently. It lives in `robot/` (not `renode/`), every file marked
`TEMPORARY: remove when shepherd-3 sends DCL`, and the README says the same.
Decided by the user: the stub is committed and stays until the user says to delete it (expected
when shepherd-3 sends DCL). Then it is deleted and the test runs against real shepherd traffic.

Fault injection goes through one keyword (e.g. `Stop BMS DCL` / `Resume BMS DCL`), so tests never
know where DCL comes from. *My call:* once shepherd-3 sends DCL, that keyword should drop only the
DCL CAN ID coming from shepherd (filter between shepherd's `fdcan2` and `canHub`), not pause or
unplug shepherd, because cutting all its traffic could raise other faults and hide which one
caused the failure. Only the keyword's body changes then.

### Running it

- Docker: an image layered on `ner-renode` adding Python + Renode robot requirements (tag following
  the pinned-tag convention). Firmware ELFs and `renode/`, `robot/` mounted as today.
- One command, e.g. `./docker/sim run --rm robot` or `robot/run`; results (Robot `log.html`,
  `report.html`, `robot_output.xml`) written to a host folder (e.g. `logs/robot/`).
- Same firmware lookup/env as today (`H5_ROOT`, `RULES_ROOT`).

### Measurement

Run the car mode bridged to vcan0 with zenohd + calypso for >= 10 min on a dev machine and record
the ratio of virtual time (defmt uptime) to wall-clock per board, plus CPU use. Write the result in
the design follow-up. Proposed bar for replacing the old setup: sustained >= 0.95x real time.

## Docs

Update `docker/README.md`, `renode/README.md` and `CLAUDE.md` (layout, commands, the stub, the
single monitor port in car mode).

## Left to the builder

File/service/image names, how PG15 is observed, how the stub is implemented inside Renode, timing
margins (stated in the test), defmt log handling in car mode.

## Measurement (2026-12-19)

Machine: Intel Core Ultra 7 255H, 16 threads, 30 GiB. Car mode (`car` + zenohd + calypso, bridged to
vcan0), `docker/car-speed` (Renode's own elapsed virtual / host time):

| Setup | Virtual / real time | CPU |
|---|---|---|
| Car mode, default 100 µs quantum, 600 s | **0.34** | car 315 % |
| Car mode, 1 ms quantum, 60 s | 0.49 | |
| Car mode, 10 ms quantum, 60 s | 0.68 | |
| Per-board containers, 60 s each | cerberus-3 1.00, shepherd-3 **0.87**, lightning 1.00 | 123 % / 224 % / 142 % |

**Result: below the 0.95 bar.** In one Renode the boards share one clock, so the slowest board sets
the pace for all; shepherd-3 (10 ADBMS6830B + HV plate models) doesn't keep real time even on its
own, and synchronising three machines costs more on top (a larger quantum helps but trades CAN
timing accuracy across boards). Car mode would show NERO and Calypso a car running at 1/3 speed.

Implication: keep the per-board containers for development, NERO and the smoke run. Robot tests are
unaffected (they assert in virtual time, so speed only changes how long a run takes). Deleting the
old setup should wait until shepherd-3's models are faster, or car mode is accepted as slower than
real time. Decision is the user's.

**Decision (user, 2026-12-19):** keep the per-board containers for live use (NERO, zenohui, the
smoke run and CI). The single-Renode car stays for the Robot tests. Revisit only if shepherd-3's
models get fast enough (re-measure with `docker/car-speed`).
