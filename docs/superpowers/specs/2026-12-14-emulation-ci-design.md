# Emulation smoke run in CI — design

## Intent

Run the whole emulation (cerberus-3, shepherd-3, lightning in Renode, Calypso, zenohd) in GitHub Actions and
prove it comes up and keeps running. This is the foundation for later work: real tests against the running
emulation, triggers from every project's `develop`, and an AI-written report of each run posted to Slack.

## Goals

- One workflow in `firmware-emulation` that builds the firmware, starts the stack exactly as
  `./docker/start -d` does locally, lets it run, checks it, and tears it down.
- Fail only on clear crashes:
  - a board log contains a panic (`panicked at`, from panic-probe's defmt output) or a Renode error;
  - any container exits before the run ends;
  - no Zenoh traffic during the capture window.
- Always (pass or fail) upload every container's log and the Zenoh capture as artifacts, so a later report
  step has everything it needs.

## Non-goals (for now)

- Functional tests (button presses, cell voltages, ...).
- Triggers from other repos (`repository_dispatch` from h5-projects-rs, RulesBoards, firmware-rs, Calypso).
- The AI report and Slack.
- Prebuilt firmware/images published by each project (approach C below); a later speed-up.

## Anti-goals

- Failing on states that are normal for the emulation today, e.g. the VCU being FAULTED
  (`CAN_INCOMING_FAULT`, `BMS_CAN_MONITOR_FAULT`) or "Error handling NERO command".
- A CI path that differs from the local one: CI calls `./docker/start`, not its own copy of the steps.

## Approaches

- **A. GitHub-hosted runner does everything** — chosen. `ubuntu-latest`, same scripts as local, nothing to
  maintain; NER's other CI (Argos) already runs only on GitHub-hosted runners. Costs ~5–10 min a run warm.
- B. Self-hosted runner on a team machine — fast, but someone maintains it, and a self-hosted runner on a public
  repo runs code from anyone's pull request. NER has no team runner today.
- C. Each project publishes its firmware/Calypso image; the emulation job only pulls and runs — fastest, but
  needs CI changes in four repos before anything works. Natural follow-up to A once cross-repo triggers land.

## Decided

- Submodules use HTTPS URLs (`.gitmodules`); all five repos are public, so checkout needs no token.
- `vcan` needs no install: it ships in the base `linux-modules-*` package of both kernels GitHub's
  `ubuntu-latest` runners boot (`7.0.0-*-azure` and `7.0.0-*-aws`; there is no `linux-modules-extra` for the aws
  one, so don't install it). Proven by a probe on 6 runners (5 azure, 1 aws): the existing privileged-container
  path in `./docker/start` created `vcan0` and a frame round-tripped through `cansend`/`candump` on every one.
  Install `can-utils` only if the checks need it.
- Triggers for now: nightly `schedule`, `workflow_dispatch`, and push to `firmware-emulation`'s default branch.

## My calls (correct me)

- Run window: 30 s after all containers are up; Zenoh capture is the last 10 s of it, via zenohd's REST
  server (`curl` SSE on `:8000/**`, already proven to work here). Pass needs at least one sample.
- Checks live in a script (`ci/smoke-check`) the workflow calls, so the same check runs locally.
- Caching: cargo (`~/.cargo` + both `target/` dirs) via `actions/cache`; Docker layers (Renode, Calypso,
  zenohd images) via buildx's GitHub Actions cache. zenohui isn't built in CI.
- Artifacts: `logs/<container>.log`, `logs/zenoh-capture.txt`, `logs/summary.txt` (which checks passed),
  kept 14 days.

## Left to the builder

- Exact Rust toolchain setup. Both workspaces pin 1.97 with the `thumbv8m.main-none-eabihf` target in
  `rust-toolchain.toml`, so rustup on the runner picks it up; probe-rs (only the cargo `runner`) isn't needed.
- How the workflow passes buildx cache to `./docker/start`'s `docker compose build` (env or a pre-build step).
- Timeout for the whole job (suggest 30 min).
