#!/usr/bin/env bash
# Tests for ci/smoke-run that need no running emulation. Run: ci/test/smoke-run.test.sh
# (Doesn't start any container; it does run `./docker/sim down`, which only removes this project's
# stopped containers. Refuses, like smoke-run, if the emulation is running.)
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

# docker/start fails before any container starts (no firmware built in an empty H5_ROOT).
mkdir -p "$tmp/empty-h5" "$tmp/out"
H5_ROOT="$tmp/empty-h5" "$root/ci/smoke-run" --no-build --duration 1 --out "$tmp/out" > "$tmp/log" 2>&1
rc=$?
if [[ $rc == 3 ]]; then
    echo "skip - start failure: the emulation is running"
elif [[ $rc != 0 && -f "$tmp/out/summary.txt" ]] && grep -q 'FAIL container: cerberus-3 missing' "$tmp/out/summary.txt" \
        && grep -q 'FAIL start:' "$tmp/out/summary.txt"; then
    echo "ok - start failure still writes a summary"
else
    echo "not ok - start failure still writes a summary (exit $rc)"; sed 's/^/    /' "$tmp/log" | tail -5
    failures=$((failures + 1))
fi

if [[ $failures == 0 ]]; then echo "all passed"; else echo "$failures failed"; exit 1; fi
