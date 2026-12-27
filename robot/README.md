# Robot tests

Emulated tests of what the firmware must do (eventually one per competition rule), run by Renode's
`renode-test` with the whole car in one Renode (`renode/car.resc`). Run them with `robot/run`
(see `docker/README.md`, "Robot tests"); results land in `logs/robot/`.

| File | What |
|---|---|
| `car.resource` | Shared keywords: `Start Car`, `Select Board`, `Create MCU Fault Pin Tester`, `MCU Fault Pin Should Go`, and the temporary DCL stub keywords. |
| `car.robot` | The car itself: all boards boot, each reset reloads its own firmware, PG15 is observable. |
| `cerberus-3-faults.robot` | cerberus-3 fault handling: BMS DCL loss pulls PG15 (MCU fault, active low) low, and it recovers. |
| `rules-bms-cells.robot`, `rules-bms-temperature.robot`, `rules-bms-faults.robot` | AMS faults (EV2.11), watchdog, what the BMS must report. |
| `rules-bms-precharge.robot` | Precharge, second AIR, welded AIR (EV2.8, EV2.10). |
| `rules-charging.robot` | Charger control (EV12.2). |
| `rules-vcu-pedals.robot` | Accelerator sensor faults (EV3.5.4, IC1.6). |
| `rules-vcu-drive.robot` | Start sequence, ready-to-drive sound, shutdown, loss of CAN (EV7.7, EV7.8, EV9.4, EV8.1.6). |
| `rules-status-light.robot` | TSSI and lamp check (EV9.1, EV9.3). |
| `rules.resource`, `bms.resource`, `vcu.resource` | Keywords for the rule suites. |
| `probe/` | `RuleProbe.cs` records CAN frames and pin edges with virtual timestamps and injects frames; `*-pins.repl` attach LEDs to the watched pins. |
| `stub/CanStub.cs` | **TEMPORARY** CAN stub, see below. |

## Writing tests

- Assert on hardware state through Renode (GPIOs via LED testers, CAN), not on log text: the boards
  log defmt, which is binary, so Renode's UART tester can't read it.
- Timeouts (`timeout=`, `MCU Fault Pin Should Go ... ${within}`) are **virtual** seconds. All boards
  share one virtual clock, so timing asserts are exact; derive each margin from the firmware's own
  periods and say where it comes from in the test's `[Documentation]`.
- Tag each test with the rule or requirement it checks (`[Tags]` / `Test Tags`, e.g.
  `req:bms-can-monitor`) so reports can say which rule failed.
- Start from a clean baseline and fail on it explicitly (see `Baseline Should Be Clean`), so a
  failure names the real cause.
- Inject faults through one keyword per fault (`Stop BMS DCL`), never through the stub directly.
- Tag every test that needs a stub `stub`. `robot/run` (and CI) skip them unless given
  `--with-stub`, so by default only real firmware traffic is tested.

## Rule tests (`rules-*.robot`)

2027 Formula Hybrid + Electric rules, tagged `rule:EV2.10.1` etc. They load only the board they need
(`Create Board`) and advance time only with `Run For`, so results don't depend on the host.

```bash
robot/run --jobs 4 --with-stub                      # everything, 4 suites at once
robot/run --with-stub -- --include rule:EV9.4.1     # one rule
robot/run -- --variable STRICT:True                 # known gaps fail instead of being skipped
```

- **Known gaps.** `Known Gap  <reason>  <assertion>` marks a rule the firmware breaks today: the test is
  reported as skipped with the reason. When the firmware is fixed the test *fails*, telling you to remove
  the wrapper. It only excuses messages starting with `RULE`, so a broken test still fails.
- **Injected frames.** Tests that use `Inject` (IMD, inverter, steering wheel, charger, or another board's
  traffic) are tagged `stub`, so CI doesn't run them.
- **BMS trips.** shepherd-3 boots with its fault pin asserted and never releases it, so trip tests first use
  `Start BMS With Fault Pin Released`.
- **Limits.** Where the rules give no number, the limit is the firmware's own period plus a margin, and the
  test says so. Passing then means "it trips", not "it trips fast enough".
- **Not covered**, because it is hardware: the shutdown loop, fault latches, RTML, lamps, horn loudness, the
  independent CAN watchdog relay, and what the inverter does when the VCU goes silent.

## The DCL stub (TEMPORARY)

shepherd-3 doesn't send the DCL message (`MaxDcCurrentCommand`, 0x156) yet, so cerberus-3 always
boots with `BMS_CAN_MONITOR_FAULT`. `stub/CanStub.cs` sends DCL every 100 ms on cerberus-3's
virtual clock (`Start Car With Stub`, `Start BMS DCL`, `Stop BMS DCL` in `car.resource`).

Its tests are tagged `stub`: run them with `robot/run --with-stub` (never in CI). Remove it when shepherd-3 sends DCL (the team decides
when): delete `stub/` and the `stub` tag (the tests then run in CI), replace
`Start Car With Stub` with `Start Car`, and make `Stop BMS DCL` / `Start BMS DCL` block and unblock
only shepherd's 0x156 frames. Don't pause or unplug shepherd for that: cutting all its traffic
can raise other faults and hide which one fired.
