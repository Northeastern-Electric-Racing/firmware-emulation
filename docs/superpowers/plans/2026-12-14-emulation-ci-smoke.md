# Emulation CI Smoke Run Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A GitHub Actions workflow in firmware-emulation that builds the firmware and images, runs the whole
emulation for 30 s, fails on clear crashes, and always uploads the logs.

**Architecture:** Two bash scripts do the work so the same run happens locally and in CI: `ci/smoke-run`
starts the stack through the existing `./docker/start`, waits, captures Zenoh traffic and every container's
log into a directory, tears down, and calls `ci/smoke-check`, a pure check over that directory. The workflow
only prepares the machine (Rust, cached images, cached cargo), calls `ci/smoke-run`, and uploads the directory.

**Tech Stack:** bash, Docker Compose (existing `docker/compose.yaml`), GitHub Actions
(`actions/checkout`, `actions/cache`, `docker/setup-buildx-action`, `docker/build-push-action`,
`actions/upload-artifact`), zenohd's REST plugin (`:8000`, SSE).

**Spec:** `docs/superpowers/specs/2026-12-14-emulation-ci-design.md`

## Global Constraints

- Fail only on: a board log containing a panic (`panicked at`) or a Renode error; any container exiting before
  the run ends; no Zenoh traffic during the capture window.
- Never fail on states normal today: defmt `ERROR`/`WARN` lines from the firmware (e.g.
  `ERROR Failed to initialize ethernet: ConnectionError`, `WARN  Critical fault triggered! BMS_CAN_MONITOR_FAULT`,
  "Error handling NERO command").
- CI calls `./docker/start`; it never re-implements its steps.
- Run window 30 s after all containers are up; Zenoh capture is the last 10 s, via `curl` SSE on
  `http://localhost:8000/**`; pass needs at least one sample.
- Artifacts: `logs/<container>.log`, `logs/zenoh-capture.txt`, `logs/summary.txt` (plus `logs/containers.txt`),
  kept 14 days, uploaded pass or fail.
- `vcan`: no package install (no `linux-modules-extra` on the aws kernel); `./docker/start` already loads it.
- zenohui is not built in CI. Job timeout 30 min. Runner `ubuntu-latest`.
- Containers: boards `cerberus-3`, `shepherd-3`, `lightning` (= `./docker/sim config --services`), plus `zenohd`,
  `calypso`.

## Review Focus

1. A board that hangs or hard-faults without printing a panic (default HardFault handler loops silently) — not
   detected by any check; expected: known gap, recorded in the README, not silently claimed as covered.
2. Calypso/zenohd failing to start while boards run — the container-exit check and the empty Zenoh capture must
   both name it in `summary.txt`.
3. Running `ci/smoke-run` locally while the user's own emulation is up — must refuse instead of tearing their
   stack down (Task 2 test).
4. A missing artifact file (capture never written, a container never created) — must fail, never pass by absence
   (Task 1 tests `missing capture`, `missing container`).
5. Images/cargo caches stale or cold — the run must still be correct, only slower; images loaded into the docker
   daemon must be the ones `./docker/start --no-build` uses (exact tags from compose).

---

### Task 1: `ci/smoke-check`

**Files:**
- Create: `ci/smoke-check`
- Test: `ci/test/smoke-check.test.sh`

**Interfaces:**
- Produces: `ci/smoke-check LOGDIR` → reads `LOGDIR/containers.txt` (one line per expected container:
  `<name> <status> <exit-code>`, status `running`, `exited`, … or `missing`), `LOGDIR/<name>.log` for each,
  `LOGDIR/zenoh-capture.txt`; writes `LOGDIR/summary.txt` (one `PASS`/`FAIL <check>: <detail>` line per check,
  last line `RESULT: PASS` or `RESULT: FAIL`), prints it, exits 0 on pass, 1 on fail, 2 on usage error.
- Boards = names in `containers.txt` other than `zenohd` and `calypso`.
- Patterns: panic `panicked at`; Renode error `^\[[0-9:.]+\] \[ERROR\]`; firmware line `^\[<board>\] [0-9]+\.[0-9]+ `
  (each board needs ≥1); Zenoh sample `^data:`.

- [ ] **Step 1: Write the failing tests** in `ci/test/smoke-check.test.sh` (plain bash, builds fixture dirs in
  `mktemp -d`, one function per case, prints `ok`/`not ok` per case, exits non-zero on any failure). A `good`
  fixture has all five containers `running 0`, each board log with a few firmware lines, and a capture with one
  `data:` line. Cases (expected exit code, and a substring that must appear in `summary.txt`):
  - `good` → 0, `RESULT: PASS`
  - `normal firmware errors pass`: good + cerberus line `10.500183 ERROR Failed to initialize ethernet: ConnectionError`
    and `WARN  Critical fault triggered! BMS_CAN_MONITOR_FAULT` → 0
  - `panic`: shepherd-3 log gets `[shepherd-3] 3.2 ERROR panicked at src/main.rs:10:5:` → 1, `FAIL panic: shepherd-3`
  - `renode error`: lightning log gets `[01:27:45.0079] [ERROR] cpu: CPU abort` → 1, `FAIL renode-error: lightning`
  - `exited`: `calypso exited 101` → 1, `FAIL container: calypso exited (101)`
  - `missing container`: `zenohd missing -` → 1, `FAIL container: zenohd missing`
  - `silent board`: cerberus-3 log has only its `[cerberus-3] CAN: bridging…` header lines → 1, `FAIL boot: cerberus-3`
  - `no traffic`: capture empty → 1, `FAIL zenoh: no samples`
  - `missing capture`: no capture file → 1, `FAIL zenoh: no samples`
  - `no containers.txt` → 1
  - `usage`: no argument → 2
- [ ] **Step 2: Run** `ci/test/smoke-check.test.sh` — Expected: every case `not ok` (script missing).
- [ ] **Step 3: Implement `ci/smoke-check`** (bash, `set -euo pipefail`, executable).
- [ ] **Step 4: Run** `ci/test/smoke-check.test.sh` — Expected: all `ok`. Also run it against today's real logs
  (`docker logs` of the running stack into a dir + a real capture) — Expected: `RESULT: PASS`.
- [ ] **Step 5: Commit** `ci: smoke-check over a run's logs`.

### Task 2: `ci/smoke-run` and `./docker/start --no-build`

**Files:**
- Create: `ci/smoke-run`
- Modify: `docker/start` (new `--no-build`: skip the image build step and pass `--no-build` to `up`; add to help)
- Modify: `.gitignore` (create; `/logs/`)
- Modify: `docker/README.md` (short "CI smoke run" section: what it checks, how to run it locally, the
  hang/HardFault gap)

**Interfaces:**
- Consumes: `ci/smoke-check LOGDIR` (Task 1).
- Produces: `ci/smoke-run [--build-fw] [--no-build] [--duration SECONDS] [--out DIR]` — defaults 30 s and
  `$EMU_ROOT/logs`; capture window `min(10, duration)`. Exit code = smoke-check's; exit 3 if the stack is
  already running (any of the five containers exists), before starting anything.
- Order: refuse-if-running → `./docker/start -d [--build-fw] [--no-build]` → poll until all five containers are
  `running` (≤120 s; stop polling early if any has exited) → sleep `duration - capture` → capture
  (`curl -sN -H 'Accept: text/event-stream' --max-time <capture> 'http://localhost:8000/**'`, its timeout exit
  is expected) → write `containers.txt` from `docker inspect` (`missing -` for absent) → `docker logs` each into
  `<name>.log` → `./docker/sim down` → `ci/smoke-check`. Teardown also runs on error/interrupt (trap), but
  never when it refused at the start.

- [ ] **Step 1: Failing check (refusal).** With the current emulation up, run `ci/smoke-run` —
  Expected now: "No such file". After implementing, Expected: exit 3, message names the running containers,
  stack still up (`docker ps` shows all five).
- [ ] **Step 2: Implement `docker/start --no-build`, `ci/smoke-run`, `.gitignore`.**
- [ ] **Step 3: Run the refusal check from Step 1.** Expected: as above.
- [ ] **Step 4: Full local run.** Stop the stack (`./docker/sim --profile zenoh down`), run `ci/smoke-run --no-build`.
  Expected: exit 0, `RESULT: PASS`, `logs/` has the five logs, `containers.txt`, a capture with `data:` lines;
  afterwards `docker ps` shows none of the five.
- [ ] **Step 5: Failure path.** Run `ci/smoke-run --no-build` and `docker stop lightning` from another shell
  during the window. Expected: exit 1, `FAIL container: lightning exited`, everything torn down.
- [ ] **Step 6: README section; commit** `ci: smoke-run and start --no-build`. Restart the user's emulation
  (`./docker/start -d`) afterwards.

### Task 3: GitHub Actions workflow

**Files:**
- Create: `.github/workflows/emulation-smoke.yml`

**Interfaces:**
- Consumes: `ci/smoke-run --build-fw --no-build` (Task 2).

Decisions:
- Triggers: `schedule` (`0 7 * * *`, ~02:00/03:00 Boston), `workflow_dispatch`, `push` (all branches of this
  repo — see Ruling below). `concurrency` per ref, cancel in progress.
- Job `smoke` on `ubuntu-latest`, `timeout-minutes: 30`, `permissions: contents: read`.
- Steps: checkout (`submodules: recursive`) → `actions/cache` for `~/.cargo/registry`, `~/.cargo/git`,
  `h5-projects-rs/target`, `RulesBoards/target`, key on `runner.os` + both `Cargo.lock` hashes → setup-buildx →
  `docker/build-push-action` twice with `load: true`, `cache-from/to: type=gha,scope=<image>` (`mode=max`):
  `ner-renode:1.17.1-20261213` (context `docker`, file `docker/Dockerfile`), `ner-calypso:local` (context
  `Calypso`, file `docker/calypso.Dockerfile`); tags must equal compose's `image:` → `ci/smoke-run --build-fw
  --no-build` → `actions/upload-artifact` (`if: always()`, name `emulation-smoke-logs`, path `logs/`,
  `retention-days: 14`).
- Ruling (push trigger): the spec says push to the default branch; the plan runs on push to any branch of
  firmware-emulation — a broken emulation branch should show red before it is merged, the repo is public so runs
  are free, and it is the only way to run the workflow from a branch before it reaches `main`. Cost if wrong:
  extra runs on WIP branches; narrow to `branches: [main]` in one line.
- Rust: rustup on the runner reads each workspace's `rust-toolchain.toml` (1.97 + thumbv8m); no toolchain action.

- [ ] **Step 1: Lint.** `docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint:latest` and shellcheck
  (`koalaman/shellcheck`) on `ci/*`, `docker/start`. Expected: clean.
- [ ] **Step 2: Commit** `ci: nightly emulation smoke run`; push the branch `ci/emulation-smoke` (push trigger
  runs it). Expected: run green, artifact with five logs, capture, summary `RESULT: PASS`. Rerun once to see the
  warm-cache time.
- [ ] **Step 3:** Record cold/warm durations in the README section; commit; push.
