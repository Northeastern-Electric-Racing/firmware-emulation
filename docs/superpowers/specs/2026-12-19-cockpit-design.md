# Cockpit: an emulated driver's view

## Intent

When testing new firmware away from the car, the team needs an accurate picture of what the driver
would see. The emulation already runs the real cerberus-3, shepherd-3 and lightning firmware, and NERO can
already drive it. What's missing is the rest of the cockpit: the CAN and BMS fault lights, the overhead
Lightning lights and the TSMS light, plus one command that brings the whole thing up.

Success: one command starts the emulation, zenohui and a cockpit window. The user drives NERO with the
keyboard as the steering wheel, and every light follows the emulated car's real state.

## Goals

- `./docker/cockpit` (in firmware-emulation) starts the emulation containers and zenohui in a terminal
  window, then opens NERO in cockpit mode.
- Cockpit mode (in Nero-2.0, `NERO_COCKPIT=1`) is one window laid out as below. NERO's normal 800×480 screen
  sits unscaled in the middle, and keyboard-as-wheel (`NERO_CAN_IF=vcan0`) works exactly as it does today.
- Each light mirrors firmware state:
  - **CAN light** (red LED with a washer ring, left of NERO): on while cerberus-3's MCU fault pin (PG15,
    active low) is low. It's on at boot (`CAN_INCOMING_FAULT` is critical), which is expected.
  - **BMS light** (same style, below CAN): on while shepherd-3's MCU fault pin (PG15, active low) is low.
    The user decided both indicators read the MCU fault pins directly, as the real dash LEDs do.
  - **Lightning green**: a vertical column of 3 green LEDs, solid while lightning's green LED pin (PA3,
    `sysbus.gpioA.greenLed`) is high.
  - **Lightning red**: a vertical column of 3 red LEDs, blinking while lightning's red LED pin (PA4,
    `sysbus.gpioA.redLed`) is high.
  - **TSMS**: a rectangular amber light, blinking while `VCU/CarState/tsms` is non-zero (cerberus-3's CAN
    report of TSMS).

```
┌──────────────── LIGHTNING (overhead) ────────────────┐
│     GREEN            AMBER (TSMS)          RED       │
│      ( )          ┌─────────────┐          ( )       │
│      ( )          │             │          ( )       │
│      ( )          └─────────────┘          ( )       │
└──────────────────────────────────────────────────────┘
┌──────────────────── STEERING WHEEL ──────────────────┐
│  ◎ CAN    ┌────────────────────────────┐             │
│           │                            │             │
│  ◎ BMS    │     NERO screen 800×480    │             │
│           │                            │             │
│           └────────────────────────────┘             │
└──────────────────────────────────────────────────────┘
```

The user approved this layout. The overhead strip is a separate panel sitting above the wheel section,
standing in for the light over the driver's head.

## Non-goals

- Making shepherd-3 send `BmsCriticallyFaulted`. That comes later in firmware.

- Mocking the IMD message. Lightning stays in Startup with both LEDs off until it has seen a BMS frame and
  an IMD frame (`statemachine.rs`, `awaiting_contact`), so in the emulation as it is today the Lightning
  LEDs stay dark. That's correct behaviour. The IMD mock comes later and needs no cockpit change.
- Running or interfering with the Robot tests. The cockpit isn't used while they run.
- Any change to the car build's behaviour, or to the WASM/Playwright build.
- Moving to the single-Renode container (another agent's work in progress). The design only keeps that
  switch down to configuration (see Lightning source).

## Anti-goals

- A light that shows something the firmware didn't do. Every light reads firmware output: the Zenoh topics
  Calypso decodes from the boards' CAN frames, or the emulated GPIO pins. Nothing is inferred from NERO's own
  state.
- Cockpit code getting into the car's runtime path. It must be opt-in by environment variable, and its
  Renode-specific part must be desktop-only.

## Constraints and facts

- The desktop runs Wayland, so one app can't position or embed another app's window. That's why the
  frame lives inside NERO rather than in a separate app.
- NERO (Qt 6 / QML, `Nero-2.0/NERODevelopment`) already subscribes to Zenoh through `RaspberryModel`/
  `ZenohClient`, and already has `getVcuFault()`/`getBmsFault()`. The builder checks whether those cover the
  exact topics above, or adds getters.
- The pin-driven lights (CAN, BMS, Lightning) are only visible in Renode. Lightning doesn't report its LEDs
  over CAN (it only sends `Lightning/Pulse/Count`). shepherd-3 doesn't send `BmsCriticallyFaulted` (0x01E) yet:
  the user knows, and it doesn't matter here because the BMS light reads the pin.
- MCU fault pins: cerberus-3 `set_mcu_fault` (`faults.rs`) drives PG15 low on a critical fault. shepherd-3
  `faults::set_fault(FaultPin::Active)` drives its `mcu_fault_pin` = PG15 low, and the pin starts low at init.
- GPIO in Renode: `STM32_GPIOPort`, GPIOA at `0x42020000`, GPIOG at `0x42021800`; ODR is at offset `0x14`.
- Renode monitors today: one per board container: cerberus-3 `localhost:1234`, shepherd-3 `1235`, lightning
  `1236`. Machine names are `cerberus-3`, `shepherd-3`, `lightning` in both setups.
- The other agent is restructuring the `.resc` files (uncommitted, on `robot-tests`), and has an uncommitted
  PG15 LED observer for cerberus-3. To avoid conflicts, this work changes no `renode/` file.
- Planned single-Renode setup (`docs/superpowers/specs/2026-12-19-robot-fault-tests-design.md` on
  `robot-tests`): one monitor on `localhost:1234` for all boards, where you select a board with
  `mach set "lightning"`. It's a separate compose service. The per-board containers stay.
- NERO's mock stack (`compose.nero-dev.yml`) uses the same ports 7447/8000. Only one stack can run.
- Base branches: Nero-2.0 work branches from `nero-renode-emulation` (it has `NERO_CAN_IF`).
  firmware-emulation work is on `cockpit` from `main`, in the worktree `../firmware-emulation-cockpit`, because
  another agent has uncommitted work in the main checkout.

## Approaches considered

- **A. Cockpit mode inside NERO (chosen).** One window, exact layout, reliable keyboard focus, lights read
  through NERO's existing Zenoh client. Cost: code in the Nero-2.0 repo, gated off by default.
- **B. Separate dashboard app holding NERO's window.** Keeps NERO untouched, but only works through
  XWayland, and keyboard focus in a window embedded that way is unreliable. That's bad when the keyboard is
  the steering wheel. Rejected.
- **C. Web page around NERO's WASM build.** That build has no Zenoh connection and can't send button
  frames to `vcan0`, so it isn't the real NERO. Rejected: defeats the accuracy goal.

The user picked A.

## Design

### Nero-2.0: cockpit mode

- `NERO_COCKPIT=1` makes `App.qml` show the cockpit layout: a larger window containing the overhead
  Lightning panel, and the wheel section with the CAN/BMS lights and the existing `NavigationController` at
  800×480 in the middle. Unset, NERO is byte-for-byte the same window as today.
- Cockpit state is exposed to QML by a small controller (e.g. `CockpitController`, context property
  `cockpit`) with boolean properties `canFault`, `bmsFault`, `tsms`, `lightningGreen`, `lightningRed`, plus a
  per-board "connected" flag. QML does the blinking. The controller only reports raw on/off.
- TSMS comes from the model (Zenoh, `VCU/CarState/tsms`: a new key in `RaspberryModel::connectToZenoh`'s
  subscribe list plus a getter). CAN, BMS and Lightning come from a Renode pin reader.

### Pin source: Renode pin reader

- Reads each pin straight from the GPIO port's output data register, so no Renode platform change is needed
  and it works the same in both setups: `sysbus ReadDoubleWord <ODR address>`, then it tests the bit.
  | Light | Board | Address | Bit | On when |
  |---|---|---|---|---|
  | CAN | cerberus-3 | `0x42021814` (GPIOG ODR) | 15 | bit = 0 |
  | BMS | shepherd-3 | `0x42021814` (GPIOG ODR) | 15 | bit = 0 |
  | Lightning green | lightning | `0x42020014` (GPIOA ODR) | 3 | bit = 1 |
  | Lightning red | lightning | `0x42020014` (GPIOA ODR) | 4 | bit = 1 |
  First check during the build: confirm by hand that Renode's `STM32_GPIOPort` reflects BSRR writes in ODR
  (compare against `sysbus.gpioA.redLed State` on lightning). If it doesn't, fall back to LED observers in the
  `.repl`s and agree on the file with the other agent.
- Every 100 ms, for each board: `mach set "<board>"`, then the read(s). Sending `mach set` every time keeps it
  correct when one monitor serves all boards, and when the user is also typing into the monitor.
- One persistent TCP connection per distinct monitor address (Qt Network, already linked). The reply contains
  a prompt and possibly an echo, so the parser has to tolerate both and pick out the hex value.
- Configuration by environment, so the single-container switch needs no code:
  `NERO_RENODE_MONITORS` = `cerberus-3=localhost:1234,shepherd-3=localhost:1235,lightning=localhost:1236`
  (the default). Single-container: all three `=localhost:1234`.
- When a board's monitor can't be reached, its lights show off, its connected flag is false (a small
  "Renode monitor not connected" note), and it retries every second.
- Monitor sharing is not a concern: the user confirmed the cockpit never runs alongside the Robot tests.
- Compiled only in the desktop (non-`EMSCRIPTEN`) build, like `CanButtonSender`.

### firmware-emulation: `docker/cockpit`

1. Refuses with a clear message if NERO's mock stack (`nero-siren-dev`) is running.
2. Runs `./docker/start -d`, passing its own unrecognised arguments through (`--build-fw`, `--no-build`).
3. Waits until the Zenoh REST plugin on `:8000` answers.
4. Opens zenohui in a terminal window: `x-terminal-emulator -e ./docker/sim run --rm zenohui '**'`.
5. Runs NERO in the foreground: `NERO_COCKPIT=1 NERO_CAN_IF=vcan0 env -u HOST -u ZENOH_CONFIG
   "$NERO_ROOT/NERODevelopment/build/NEROApp"`, where `NERO_ROOT` defaults to `../Nero-2.0` next to the repo
   checkout (the main checkout's parent). If the binary is missing, it exits with the build command.
6. When NERO exits, it stops the emulation (`COMPOSE_PROFILES=zenoh ./docker/sim down`), unless `--keep` is
   given.

Docs: a "Cockpit" section in `docker/README.md`, a row in `CLAUDE.md`'s commands, and a "Cockpit mode" section in
Nero-2.0's `readme.md` (env vars, layout, the single-container settings).

## Calls I made (the user can check these)

- Blink rate 2 Hz, 50 % duty, for both red Lightning and amber TSMS (one constant in QML). The firmware
  holds red solid. The blink is a display choice the user asked for.
- Until the first sample or pin read arrives, a light is off.
- Pins are read from ODR, not through new LED observers, so no `renode/` file changes (the other agent is
  editing those).
- The launcher brings the emulation down when NERO closes (`--keep` to leave it running).
- zenohui opens on `'**'` (all keys).
- `NERO_COCKPIT` turns on the layout only. It doesn't imply `NERO_CAN_IF`. The launcher sets both.

## Left to the builder

- Exact sizes, colours and the washer/bezel look, within the sketch.
- Monitor reply parsing details, and how the two queries are sequenced on one connection.
- Tests: a parser unit test if NERO's build makes that cheap, and a `ci/test`-style test of the launcher's
  argument handling with stubbed commands. End-to-end check by hand: run `./docker/cockpit` and confirm the
  CAN light is on at boot. Push a shepherd-3 cell out of range with `SetCellVoltage` to see BMS change. Send
  `BmsCriticallyFaulted` (0x01E) and IMD frames with `cansend` to see Lightning go green/red. Watch TSMS against
  `curl` on the REST stream.
