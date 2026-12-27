# firmware-emulation

Emulated firmware in Renode for 27A: the VCU (cerberus-3), BMS (shepherd-3) and status light (lightning)
run their real firmware in Docker on a shared virtual CAN bus (`vcan0`). Calypso decodes that bus onto Zenoh,
where zenohui and NERO read it.

Details and options: [`docker/README.md`](docker/README.md). Board monitor commands:
[`renode/README.md`](renode/README.md). Writing tests: [`robot/README.md`](robot/README.md).

## Setup (once)

You need Linux, Docker with the compose plugin (and your user in the `docker` group), and Rust through
[rustup](https://rustup.rs), which installs the right toolchain on the first build.

```bash
git clone --recurse-submodules https://github.com/Northeastern-Electric-Racing/firmware-emulation.git
cd firmware-emulation
# already cloned without submodules? git submodule update --init --recursive
```

Run every command below from this folder.

## Run the emulation with zenohui

```bash
./docker/start -d --build-fw                  # build images and firmware, create vcan0, start everything
./docker/sim run --rm zenohui                 # every topic; q quits
./docker/sim run --rm zenohui 'BMS/Cells/**'  # only some topics
./docker/sim logs -f cerberus-3               # firmware logs of one board
COMPOSE_PROFILES=zenoh ./docker/sim down      # stop everything
```

The first start takes several minutes (image builds). Leave out `--build-fw` when the firmware hasn't changed.
The emulated VCU starts faulted because the rest of the car isn't there; that is expected.

## Run it with the NERO cockpit

The cockpit is a NERO window with the car's fault, status and TSMS lights around it, plus zenohui in a second
terminal.

**1. Build NERO (once, and after changing it).** You need Qt 6.8 or newer (6.8.3 is what we use) with the Protobuf and
Serial Bus modules, CMake, Ninja and `protoc`. Clone
[Nero-2.0](https://github.com/Northeastern-Electric-Racing/Nero-2.0) next to this folder and use a branch that
has cockpit mode (`nero-renode-emulation` until it is merged):

```bash
cmake -S ../Nero-2.0/NERODevelopment -B ../Nero-2.0/NERODevelopment/build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$HOME/Qt/6.8.3/gcc_64"
cmake --build ../Nero-2.0/NERODevelopment/build
```

NERO somewhere else? `export NERO_ROOT=/path/to/Nero-2.0`.

**2. Start it.** This starts the emulation too, so don't run `./docker/start` first.

```bash
./docker/cockpit --build-fw   # builds the firmware first; leave it out when nothing changed
./docker/cockpit --keep       # leave the emulation running after you close NERO
```

Closing NERO stops the emulation, unless you passed `--keep`. Close the zenohui window yourself.

The keyboard is the steering wheel: Esc, the arrow keys, and `7` for Enter (cerberus-3 currently swaps Enter and
traction control). It can't run beside NERO's own mock stack, which uses the same ports. What each light means:
[`docker/README.md`](docker/README.md#cockpit-nero-as-the-drivers-view).

## Run the tests locally in Docker

The Robot tests run the same firmware in a separate container, so they don't need the emulation running and don't
disturb it if it is.

```bash
# 1. build the firmware (again whenever it changes)
for b in h5-projects-rs/cerberus-3 h5-projects-rs/shepherd-3 RulesBoards/lightning; do
    (cd "$b" && cargo build --release --features renode)
done

# 2. run the tests (the first run needs --build, which builds the test image)
robot/run --build --jobs 4                         # what CI runs, 4 suites at once
robot/run --with-stub --jobs 4                     # everything, including tests that inject CAN messages
robot/run --with-stub robot/rules-vcu-pedals.robot # one suite
robot/run --with-stub -- --include rule:EV9.4.1    # one rule
```

Each job is one container running Renode; use fewer on a small machine. Open `logs/robot/report.html` for the
results. A **skipped** test is a rule the firmware is known to break; its message says why.
