# Robot tests

Emulated tests of what the firmware must do (eventually one per competition rule), run by Renode's
`renode-test` with the whole car in one Renode (`renode/car.resc`). Run them with `robot/run`
(see `docker/README.md`, "Robot tests"); results land in `logs/robot/`.

| File | What |
|---|---|
| `car.resource` | Shared keywords: `Start Car`, `Select Board`, `Create MCU Fault Pin Tester`, `MCU Fault Pin Should Go`, and the temporary DCL stub keywords. |
| `car.robot` | The car itself: all boards boot, each reset reloads its own firmware, PG15 is observable. |
| `cerberus-3-faults.robot` | cerberus-3 fault handling: BMS DCL loss pulls PG15 (MCU fault, active low) low, and it recovers. |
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

## The DCL stub (TEMPORARY)

shepherd-3 doesn't send the DCL message (`MaxDcCurrentCommand`, 0x156) yet, so cerberus-3 always
boots with `BMS_CAN_MONITOR_FAULT`. `stub/CanStub.cs` sends DCL every 100 ms on cerberus-3's
virtual clock (`Start Car With Stub`, `Start BMS DCL`, `Stop BMS DCL` in `car.resource`).

Its tests are tagged `stub`: run them with `robot/run --with-stub` (never in CI). Remove it when shepherd-3 sends DCL (the team decides
when): delete `stub/` and the `stub` tag (the tests then run in CI), replace
`Start Car With Stub` with `Start Car`, and make `Stop BMS DCL` / `Start BMS DCL` block and unblock
only shepherd's 0x156 frames. Don't pause or unplug shepherd for that: cutting all its traffic
can raise other faults and hide which one fired.
