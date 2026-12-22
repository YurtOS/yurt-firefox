#!/usr/bin/env bash
# Tests for .github/workflows/{queue,engine,gate}.yml: structure, actionlint, action
# pinning, the smoke command and the pinned wasmtime digest.
# No pipefail: nearly every check here is `producer | grep -q ...`, and grep -q
# exits at its first match, so a producer that flushes per line (BSD grep on
# macOS does) dies of SIGPIPE and pipefail would fail a passing check. Every
# pipeline ends in a content check, so the last command's status is the one
# that matters. (exec_step still runs step scripts with -eo pipefail.)
set -eu

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"
# shellcheck source=workflow-lib.sh
. "$ROOT/tests/workflow-lib.sh"

WF="$ROOT/.github/workflows"
SMOKE="wasmtime run --dir=. dist/bin/js -e 'print(6*7)'"
WASMTIME_SHA=77c19ee0437991f9ac7837b9c269d9c7076744f85dad263fea5214cc2723c7ff

# check_pin_step <file> <step name>: the step accepts a 40-hex pin and writes
# sha=<pin>; it fails, writing no sha=, on a branch name, an empty file, upper
# case, 39 hex digits and a pin with a trailing space-separated word.
check_pin_step() {
  local f=$1 name=$2 d out rc pin good=0123456789abcdef0123456789abcdef01234567
  d=$(mktemp -d)
  printf 'url=https://h.test/r\ntag=V1\ncommit=%s\ntree=%s\n' "$good" "$good" >"$d/UPSTREAM"
  printf '%s\n' "$good" >"$d/NIGHTMONKEY_PIN"
  : >"$d/out"
  exec_step "$f" "$name" "$d" GITHUB_OUTPUT="$d/out" >/dev/null 2>&1 ||
    { echo "${f##*/} '$name' rejected a valid pin" >&2; rm -rf "$d"; return 1; }
  grep -qx "sha=$good" "$d/out" || { echo "${f##*/} '$name' did not write sha=<pin>: $(cat "$d/out")" >&2; rm -rf "$d"; return 1; }
  for pin in main '' "$(printf '%s' "$good" | tr a-f A-F)" "${good%?}" "$good extra"; do
    printf '%s\n' "$pin" >"$d/NIGHTMONKEY_PIN"
    : >"$d/out"
    rc=0
    out=$(exec_step "$f" "$name" "$d" GITHUB_OUTPUT="$d/out" 2>&1) || rc=$?
    [ "$rc" -ne 0 ] || { echo "${f##*/} '$name' accepted pin '$pin'" >&2; rm -rf "$d"; return 1; }
    ! grep -q '^sha=' "$d/out" || { echo "${f##*/} '$name' wrote sha= for pin '$pin'" >&2; rm -rf "$d"; return 1; }
    case $out in *"40-hex"*) ;; *) echo "${f##*/} '$name' gave no reason for pin '$pin': $out" >&2; rm -rf "$d"; return 1 ;; esac
  done
  rm -rf "$d"
}

t_exist() {
  [ -f "$WF/queue.yml" ] || { echo "missing queue.yml" >&2; return 1; }
  [ -f "$WF/engine.yml" ] || { echo "missing engine.yml" >&2; return 1; }
  [ -f "$WF/gate.yml" ] || { echo "missing gate.yml" >&2; return 1; }
  [ -f "$WF/release.yml" ] || { echo "missing release.yml" >&2; return 1; }
}

t_actionlint() {
  if ! command -v actionlint >/dev/null 2>&1; then
    if [ "${CI:-}" = true ]; then
      echo "actionlint is required when CI=true" >&2
      return 1
    fi
    echo "SKIP: actionlint not installed" >&2
    return 0
  fi
  actionlint "$WF/queue.yml" "$WF/engine.yml" "$WF/gate.yml" "$WF/release.yml"
}

# pinned_ok <workflow> <allow-local-engine 0|1>: every `uses:` names a remote
# action or workflow by a full 40-hex SHA. With 1, the one exception is a
# job-level call of exactly ./.github/workflows/engine.yml (release.yml's
# build job); any other local or unpinned `uses:` fails.
pinned_ok() {
  local f=$1 local_ok=$2 bad
  [ -f "$f" ] || { echo "missing $f" >&2; return 1; }
  bad=$(body "$f" | grep -E '^[[:space:]-]*uses:' | grep -Ev 'uses:[[:space:]]+[^@[:space:]./][^@[:space:]]*@[0-9a-f]{40}([[:space:]]+#.*)?$' || true)
  if [ "$local_ok" = 1 ]; then
    bad=$(printf '%s\n' "$bad" | grep -vx '    uses: ./.github/workflows/engine.yml' || true)
  fi
  [ -z "$bad" ] || { printf '%s: unpinned or local uses:\n%s\n' "${f##*/}" "$bad" >&2; return 1; }
  body "$f" | grep -Eq '^[[:space:]-]*uses:' || { echo "${f##*/} has no uses:" >&2; return 1; }
}

t_pinned() {
  local f d
  for f in queue.yml engine.yml gate.yml; do
    pinned_ok "$WF/$f" 0 || return 1
  done
  pinned_ok "$WF/release.yml" 1 || return 1
  has_line "$WF/release.yml" 'uses: ./.github/workflows/engine.yml' || { echo "release.yml does not call engine.yml" >&2; return 1; }
  # The exception is that exact call in release.yml only: an unpinned remote
  # action, a tag-pinned one, another local workflow, and the engine call in
  # another workflow all still fail.
  d=$(mktemp -d)
  for bad in '      - uses: actions/checkout@v4' '      - uses: actions/checkout@3d3c42e5' \
    '    uses: ./.github/workflows/gate.yml' '    uses: ./.github/workflows/engine.yml@main' \
    '    uses: YurtOS/yurt-firefox/.github/workflows/engine.yml@main'; do
    { cat "$WF/release.yml"; printf '%s\n' "$bad"; } >"$d/w.yml"
    if pinned_ok "$d/w.yml" 1 2>/dev/null; then echo "accepted: $bad" >&2; rm -rf "$d"; return 1; fi
  done
  if pinned_ok "$WF/release.yml" 0 2>/dev/null; then echo "the local engine call passes without the exception" >&2; rm -rf "$d"; return 1; fi
  rm -rf "$d"
}

t_credentials() {
  local f n p
  for f in queue.yml engine.yml gate.yml release.yml; do
    n=$(body "$WF/$f" | grep -cE 'uses: actions/checkout@')
    p=$(body "$WF/$f" | grep -cE '^[[:space:]]+persist-credentials: false$')
    [ "$n" -gt 0 ] && [ "$n" = "$p" ] ||
      { echo "$f: $n checkouts, $p with persist-credentials: false" >&2; return 1; }
  done
}

t_permissions() {
  local f top block
  for f in queue.yml engine.yml gate.yml release.yml; do
    # The top-level block is exactly `permissions:` + `contents: read`, and no job
    # or step widens it with its own permissions.
    top=$(body "$WF/$f" | grep -E '^permissions:' || true)
    assert_eq "permissions:" "$top" "$f top-level permissions line"
    block=$(body "$WF/$f" | awk '/^permissions:/{f=1; next} f && /^[^[:space:]]/{exit} f && NF{print}')
    assert_eq "  contents: read" "$block" "$f top-level permissions block"
    if [ "$f" = gate.yml ]; then
      # One exception: gate.yml's tier job reads the PR's labels and files,
      # and the last nightly run.
      assert_eq 1 "$(body "$WF/$f" | grep -cE '^[[:space:]]+permissions:')" "gate.yml job-level permissions blocks"
      block=$(body "$WF/$f" | awk '/^    permissions:/{f=1; next} f && !/^      /{exit} f{print}' | sed 's/^[[:space:]]*//')
      assert_eq "contents: read
pull-requests: read
actions: read" "$block" "gate.yml tier job permissions"
    elif [ "$f" = release.yml ]; then
      # One exception: release.yml's publish job, and only it, may write.
      assert_eq 1 "$(body "$WF/$f" | grep -cE '^[[:space:]]+permissions:')" "release.yml job-level permissions blocks"
      block=$(body "$WF/$f" | awk '/^  publish:$/{j=1} j && /^    permissions:/{f=1; next} f && !/^      /{exit} f{print}' | sed 's/^[[:space:]]*//')
      assert_eq "contents: write" "$block" "release.yml publish job permissions"
    else
      ! body "$WF/$f" | grep -Eq '^[[:space:]]+permissions:' || { echo "$f has job-level permissions" >&2; return 1; }
    fi
    ! body "$WF/$f" | grep -q 'secrets\.' || { echo "$f uses secrets" >&2; return 1; }
    ! body "$WF/$f" | grep -Eqw 'pull_request_target|workflow_run' || { echo "$f runs on pull_request_target or workflow_run" >&2; return 1; }
  done
}

t_engine() {
  local f="$WF/engine.yml"
  [ -f "$f" ] || { echo "missing engine.yml" >&2; return 1; }
  body "$f" | grep -qF -- "$SMOKE" || { echo "engine.yml lacks the smoke command" >&2; return 1; }
  body "$f" | grep -qF "$WASMTIME_SHA" || { echo "engine.yml lacks the wasmtime sha256" >&2; return 1; }
  # The smoke compares both outputs with 42, and the download is checked against
  # the pinned digest by a verify that cannot be swallowed.
  assert_eq 2 "$(body "$f" | grep -cF '[ "$out" = 42 ]')" "smoke comparisons with 42"
  assert_eq 2 "$(body "$f" | grep -cF 'echo "smoke ok: $out"')" "smoke prints its result"
  has_line "$f" "WASMTIME_SHA256: $WASMTIME_SHA" || { echo "engine.yml WASMTIME_SHA256 is not the pinned digest" >&2; return 1; }
  has_line "$f" 'echo "${WASMTIME_SHA256}  $RUNNER_TEMP/wasmtime.tar.xz" | sha256sum -c -' ||
    { echo "engine.yml does not verify wasmtime against WASMTIME_SHA256" >&2; return 1; }
  no_or_on "$f" 'sha256sum'
  body "$f" | grep -q 'scripts/build-engine.sh' || { echo "engine.yml does not run build-engine.sh" >&2; return 1; }
  body "$f" | grep -q 'build-manifest.json' || { echo "engine.yml does not upload build-manifest.json" >&2; return 1; }
  body "$f" | grep -Eq '^  pull_request:' || { echo "engine.yml lacks pull_request" >&2; return 1; }
  body "$f" | grep -Eq '^  push:' || { echo "engine.yml lacks push" >&2; return 1; }
  body "$f" | grep -Eq '^      - main$' || { echo "engine.yml push is not limited to main" >&2; return 1; }
  body "$f" | grep -Eq 'timeout-minutes: 120' || { echo "engine.yml lacks timeout-minutes: 120" >&2; return 1; }
  body "$f" | grep -Eq 'uses: actions/cache/restore@[0-9a-f]{40}' || { echo "engine.yml lacks cache restore" >&2; return 1; }
  body "$f" | grep -Eq 'uses: actions/cache/save@[0-9a-f]{40}' || { echo "engine.yml lacks cache save" >&2; return 1; }
  # the save step runs after a failed build too, but not after a cancellation or
  # timeout (a partial ~/.mozbuild would be cached under the exact key), and only
  # on main pushes or dispatch
  body "$f" | awk '/actions\/cache\/save@/{f=1} f&&/if:/{print; exit}' | grep -q '!cancelled()' ||
    { echo "cache save lacks if: !cancelled()" >&2; return 1; }
  ! body "$f" | awk '/actions\/cache\/save@/{f=1} f&&/if:/{print; exit}' | grep -q 'always()' ||
    { echo "cache save still runs on cancellation (always())" >&2; return 1; }
  body "$f" | awk '/actions\/cache\/save@/{f=1} f&&/if:/{print; exit}' | grep -q "refs/heads/main" ||
    { echo "cache save is not limited to main" >&2; return 1; }
  body "$f" | grep -q 'workflow_dispatch' || { echo "engine.yml lacks workflow_dispatch" >&2; return 1; }
  body "$f" | grep -q 'Free disk space' || { echo "engine.yml lacks the free-disk step" >&2; return 1; }
  body "$f" | grep -q 'scripts/lib/patch-queue.sh' || { echo "cache key lacks patch-queue.sh" >&2; return 1; }
  body "$f" | grep -q 'curl --retry 3' || { echo "wasmtime download lacks --retry 3" >&2; return 1; }
  # wasmtime is installed (and verified) before the build: fail fast
  [ "$(body "$f" | grep -n 'sha256sum -c' | head -1 | cut -d: -f1)" -lt "$(body "$f" | grep -n 'run: scripts/build-engine.sh\|^          scripts/build-engine.sh' | head -1 | cut -d: -f1)" ] ||
    { echo "wasmtime is not verified before the build" >&2; return 1; }
}

t_queue() {
  local f="$WF/queue.yml"
  [ -f "$f" ] || { echo "missing queue.yml" >&2; return 1; }
  body "$f" | grep -Eq 'scripts/check-queue\.sh --fixtures' || { echo "queue.yml lacks fixtures run" >&2; return 1; }
  body "$f" | grep -Eq 'scripts/check-queue\.sh$' || { echo "queue.yml lacks the real check-queue run" >&2; return 1; }
  body "$f" | grep -Eq '^  pull_request:' || { echo "queue.yml lacks pull_request" >&2; return 1; }
  # The mozconfig drift check against NightMonkey is gone: this repository's
  # mozconfig is the only copy (NightMonkey builds against the engine
  # release). It, its NightMonkey checkout and pin read must not come back.
  ! body "$f" | grep -Eq 'check-mozconfig-drift|NM_REPO|repository: YurtOS/nightmonkey|NIGHTMONKEY_PIN|steps\.pin' ||
    { echo "queue.yml still checks the mozconfig against NightMonkey" >&2; return 1; }
  [ ! -e "$ROOT/scripts/check-mozconfig-drift.sh" ] || { echo "scripts/check-mozconfig-drift.sh still exists" >&2; return 1; }
  ! grep -q 'nightmonkey/spidermonkey/mozconfig' "$ROOT/mozconfig" ||
    { echo "mozconfig still points at NightMonkey's copy" >&2; return 1; }
  grep -q 'only copy' "$ROOT/mozconfig" || { echo "mozconfig does not say it is the only copy" >&2; return 1; }
  body "$f" | grep -q 'rhysd/actionlint/releases/download' || { echo "queue.yml does not install actionlint" >&2; return 1; }
  body "$f" | grep -q 'sha256sum -c' || { echo "queue.yml does not verify actionlint" >&2; return 1; }
  has_line "$f" 'echo "${ACTIONLINT_SHA256}  $tgz" | sha256sum -c -' ||
    { echo "queue.yml does not verify actionlint against ACTIONLINT_SHA256" >&2; return 1; }
  body "$f" | grep -Eq '^ +ACTIONLINT_SHA256: [0-9a-f]{64}$' || { echo "queue.yml lacks a full actionlint digest" >&2; return 1; }
  no_or_on "$f" 'sha256sum'
}

# gate.yml: the semantic gate. The engine tree built from the queue is the
# test-source tree; it is never the bare tag or the YurtOS/firefox fork.
COUNT_STEP='Write the shard counts'
FLOOR_STEP='Check the floors'
PIN_STEP='Require NIGHTMONKEY_PIN on yurt'
SUBSET_STEP='jit-tests (subset, both lanes)'
SHARD_STEP='jit-tests (shard ${{ matrix.shard }}, both lanes)'
TIER_STEP='Pick the tier'
BUILD_STEP='Build the engine from the queue'

t_gate() {
  local f="$WF/gate.yml"
  [ -f "$f" ] || { echo "missing gate.yml" >&2; return 1; }
  body "$f" | grep -Eq '^  workflow_dispatch:' || { echo "gate.yml lacks workflow_dispatch" >&2; return 1; }
  body "$f" | grep -Eq '^  schedule:' || { echo "gate.yml lacks schedule" >&2; return 1; }
  body "$f" | grep -Eq "cron: '17 3 \* \* \*'" || { echo "gate.yml lacks the 03:17 UTC nightly cron" >&2; return 1; }
  body "$f" | grep -Eq '^  pull_request:' || { echo "gate.yml lacks pull_request" >&2; return 1; }
  body "$f" | grep -Eq 'types: \[opened, synchronize, reopened, labeled\]' || { echo "gate.yml pull_request lacks the label types" >&2; return 1; }
  # The tier comes from the tier job's API reads, never from the event's labels
  ! body "$f" | grep -q 'github.event.pull_request.labels' || { echo "gate.yml reads labels from the event" >&2; return 1; }
  has_line "$f" "if: needs.tier.outputs.mode != 'none'" || { echo "the build job is not gated on the tier" >&2; return 1; }
  local j
  for j in pin jit-test jit-floor; do
    assert_eq "    if: needs.tier.outputs.mode == 'full'" "$(job_text "$f" "$j" | grep -E '^    if:')" "the $j job runs on the full tier only"
  done
  # The two checking jobs have no other condition (a skipped check is green) and
  # check out this repository, whose scripts they run.
  for j in pin jit-floor; do
    assert_eq 1 "$(job_text "$f" "$j" | grep -cE '^[[:space:]]+(- )?if:')" "if: lines in the $j job"
    step <(job_text "$f" "$j") "Check out this repository" | grep -q 'uses: actions/checkout@' || { echo "$j does not check out this repository" >&2; return 1; }
  done
  body "$f" | grep -q 'steps.pin.outputs.sha' || { echo "gate.yml checkout does not use the pin" >&2; return 1; }
  body "$f" | grep -q 'repository: YurtOS/nightmonkey' || { echo "gate.yml does not check out YurtOS/nightmonkey" >&2; return 1; }
  has_line "$f" 'test ! -e nightmonkey/firefox' || { echo "gate.yml does not check the link target is free" >&2; return 1; }
  has_line "$f" 'ln -s "$GITHUB_WORKSPACE/firefox" nightmonkey/firefox' ||
    { echo "gate.yml does not link the engine tree at nightmonkey/firefox" >&2; return 1; }
  has_line "$f" 'cmake -S . -B build -DSPIDERMONKEY_DIST="$GITHUB_WORKSPACE/firefox/obj-nightmonkey-sm/dist" \' ||
    { echo "gate.yml does not build NightMonkey against the queue dist" >&2; return 1; }
  has_line "$f" '-DNIGHT_ENGINE_VERSION="${{ steps.engine.outputs.version }}"' ||
    { echo "gate.yml does not pass the engine version to NightMonkey" >&2; return 1; }
  # The shards pick the engine version's exclude lists from the build's
  # CMakeCache.txt; a shard without it silently runs the unscoped lists.
  has_line "$f" 'tar -C nightmonkey -cf "$RUNNER_TEMP/shard-inputs.tar" build/bin build/CMakeCache.txt' ||
    { echo "gate.yml shard inputs do not carry build/CMakeCache.txt" >&2; return 1; }
  body "$f" | grep -Eq 'timeout-minutes: 125' || { echo "gate.yml lacks the 125 minute jit-test timeout" >&2; return 1; }
  body "$f" | grep -q 'Free disk space' || { echo "gate.yml lacks the free-disk step" >&2; return 1; }
  # the test tree is never the fork or a bare tag checkout
  ! body "$f" | grep -Eiq 'YurtOS/firefox|mozilla-firefox|FIREFOX_RELEASE|git (clone|fetch).*(firefox|--branch)' ||
    { echo "gate.yml references the fork or a bare tag as the test tree" >&2; return 1; }
  # NightMonkey, once each in the pin, build and shard jobs
  [ "$(body "$f" | grep -c 'repository:')" = 3 ] || { echo "gate.yml checks out more than NightMonkey" >&2; return 1; }
  [ "$(body "$f" | grep -c 'repository: YurtOS/nightmonkey')" = 3 ] || { echo "gate.yml checks out something besides NightMonkey" >&2; return 1; }
  # nothing may let a failing step pass
  ! body "$f" | grep -q 'continue-on-error' || { echo "gate.yml uses continue-on-error" >&2; return 1; }
  no_or_on "$f" 'ci-suite.sh'
  no_or_on "$f" 'build-engine.sh'
  has_line "$f" 'run: scripts/build-engine.sh' || { echo "the engine step is not exactly build-engine.sh" >&2; return 1; }
  # ~/.mozbuild is restore-only (engine.yml seeds it from main); the ccache is
  # the one cache gate.yml saves, only on main; rust-cache saves only on main,
  # so gated PRs do not fill the repository's cache quota
  ! body "$f" | grep -Eq 'actions/cache@' || { echo "gate.yml uses actions/cache (restore and save)" >&2; return 1; }
  assert_eq 1 "$(body "$f" | grep -cE 'actions/cache/save@')" "gate.yml cache saves"
  [ "$(step "$f" "Save the SpiderMonkey ccache" | grep -cxF '          path: ~/.ccache')" = 1 ] || { echo "gate.yml saves something besides the ccache" >&2; return 1; }
  has_line "$f" "if: \${{ !cancelled() && github.ref == 'refs/heads/main' }}" || { echo "the ccache save is not main-only" >&2; return 1; }
  has_line "$f" "save-if: \${{ github.ref == 'refs/heads/main' }}" || { echo "rust-cache saves on PRs" >&2; return 1; }
  # the gate uses wasmtime only as NightMonkey's crate; no CLI download
  ! body "$f" | grep -q 'bytecodealliance/wasmtime/releases' || { echo "gate.yml downloads an unused wasmtime CLI" >&2; return 1; }
  # logs survive a failing lane
  step "$f" "Upload execution logs" | grep -qE '^[[:space:]]+if: always\(\)$' || { echo "log upload is not if: always()" >&2; return 1; }
  has_line "$f" 'path: ${{ runner.temp }}/nightmonkey-logs' || { echo "log upload path is not the logs dir" >&2; return 1; }
}

# The subset and each shard reach the harness as `ci-suite.sh jit both -- ...`
# from nightmonkey/, the engine step runs build-engine.sh, and a failing
# harness or build fails the step.
t_gate_lanes() {
  local f="$WF/gate.yml" d shard rc s
  has_line "$f" 'shard: [1, 2, 3, 4]' || { echo "gate.yml shards are not [1, 2, 3, 4]" >&2; return 1; }
  has_line "$f" 'SHARDS: 4' || { echo "SHARDS is not 4 (the matrix)" >&2; return 1; }
  ! body "$f" | grep -Eq '^[[:space:]]+(exclude|include):' || { echo "gate.yml matrix has exclude/include" >&2; return 1; }
  for s in "$SUBSET_STEP" "$SHARD_STEP"; do
    [ "$(step "$f" "$s" | grep -cE '^[[:space:]]+working-directory: nightmonkey$')" = 1 ] ||
      { echo "step '$s' does not run in nightmonkey/" >&2; return 1; }
  done
  d=$(mktemp -d)
  mkdir -p "$d/nightmonkey/scripts" "$d/scripts" "$d/tmp"
  printf '#!/bin/sh\necho "$*" >>"$CALLS"\nexit "${STUB_RC:-0}"\n' >"$d/nightmonkey/scripts/ci-suite.sh"
  cp "$d/nightmonkey/scripts/ci-suite.sh" "$d/scripts/build-engine.sh"
  chmod +x "$d/nightmonkey/scripts/ci-suite.sh" "$d/scripts/build-engine.sh"
  : >"$d/calls"
  exec_step "$f" "$SUBSET_STEP" "$d/nightmonkey" JIT_SUBSET="warp/ baseline/" CALLS="$d/calls" >/dev/null 2>&1 ||
    { echo "subset step failed" >&2; rm -rf "$d"; return 1; }
  assert_eq "jit both -- warp/ baseline/" "$(cat "$d/calls")" "subset harness call"
  rc=0
  exec_step "$f" "$SUBSET_STEP" "$d/nightmonkey" JIT_SUBSET="warp/" CALLS="$d/calls" STUB_RC=3 >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || { echo "a failing harness passes the subset" >&2; rm -rf "$d"; return 1; }
  for shard in 1 2 3 4; do
    : >"$d/calls"
    exec_step "$f" "$SHARD_STEP" "$d/nightmonkey" SHARD="$shard" SHARDS=4 RUNNER_TEMP="$d/tmp" CALLS="$d/calls" >/dev/null 2>&1 ||
      { echo "shard step failed for shard $shard" >&2; rm -rf "$d"; return 1; }
    assert_eq "jit both -- --total-chunks=4 --this-chunk=$shard" "$(cat "$d/calls")" "harness call for shard $shard"
    rc=0
    exec_step "$f" "$SHARD_STEP" "$d/nightmonkey" SHARD="$shard" SHARDS=4 RUNNER_TEMP="$d/tmp" CALLS="$d/calls" STUB_RC=3 >/dev/null 2>&1 || rc=$?
    [ "$rc" -ne 0 ] || { echo "a failing harness passes shard $shard" >&2; rm -rf "$d"; return 1; }
  done
  rc=0
  exec_step "$f" "$SHARD_STEP" "$d/nightmonkey" SHARD=5 SHARDS=4 RUNNER_TEMP="$d/tmp" CALLS="$d/calls" >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || { echo "a shard outside 1..SHARDS passes" >&2; rm -rf "$d"; return 1; }
  : >"$d/calls"
  exec_step "$f" "$BUILD_STEP" "$d" CALLS="$d/calls" >/dev/null 2>&1 || { echo "engine step failed" >&2; rm -rf "$d"; return 1; }
  assert_eq "" "$(cat "$d/calls")" "build-engine.sh called once with no arguments"
  [ "$(wc -l <"$d/calls" | tr -d ' ')" = 1 ] || { echo "build-engine.sh not called exactly once" >&2; rm -rf "$d"; return 1; }
  rc=0
  exec_step "$f" "$BUILD_STEP" "$d" CALLS="$d/calls" STUB_RC=3 >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || { echo "a failing engine build passes" >&2; rm -rf "$d"; return 1; }
  rm -rf "$d"
}

# The tier step, executed with a stub gh: a `ci:full` or `gate` label runs
# everything; otherwise a changed engine input runs the subset and anything
# else nothing; non-PR events run everything; an API error fails the step.
t_gate_tier() {
  local f="$WF/gate.yml" d inputs c ev labels files want rc
  inputs=$(body "$f" | sed -n "s/^  ENGINE_INPUTS: '\(.*\)'$/\1/p")
  [ -n "$inputs" ] || { echo "gate.yml lacks ENGINE_INPUTS" >&2; return 1; }
  d=$(mktemp -d)
  mkdir -p "$d/bin"
  printf '%s\n' '#!/bin/sh' '[ -z "${GH_FAIL:-}" ] || exit 1' 'case "$*" in' \
    '  *"/labels"*) printf "%b" "$LABELS" ;;' '  *"/files"*) printf "%b" "$FILES" ;;' \
    '  *) exit 1 ;;' 'esac' >"$d/bin/gh"
  chmod +x "$d/bin/gh"
  for c in \
    'pull_request|ci:full\n|docs/x.md\n|full' \
    'pull_request|gate\n|README.md\n|full' \
    'pull_request|ready\n|patches/0001-x.patch\n|subset' \
    'pull_request||NIGHTMONKEY_PIN\n|full' \
    'pull_request|ready\n|README.md\nNIGHTMONKEY_PIN\n|full' \
    'pull_request||docs/NIGHTMONKEY_PIN.md\n|none' \
    'pull_request||README.md\nmozconfig\n|subset' \
    'pull_request||scripts/lib/patch-queue.sh\n|subset' \
    'pull_request||.github/workflows/gate.yml\n|subset' \
    'pull_request||baseline/jit-floor.txt\n|subset' \
    'pull_request||scripts/accept-gate.sh\n|subset' \
    'pull_request||scripts/release-check.sh\n|subset' \
    'pull_request||RELEASE_REQUIRES_NIGHTMONKEY\n|subset' \
    'pull_request||docs/RELEASE_REQUIRES_NIGHTMONKEY.md\n|none' \
    'pull_request||RELEASE_REQUIRES_NIGHTMONKEY.md\n|none' \
    'pull_request||baseline/jit-floor_txt\n|none' \
    'pull_request||baseline/jit-floor.txt.orig\n|none' \
    'pull_request||scripts/accept-gate_sh\n|none' \
    'pull_request||scripts/release-check.sh.md\n|none' \
    'pull_request||x/scripts/accept-gate.sh\n|none' \
    'pull_request|ci:fuller\n|scripts/check-queue.sh\ndocs/mozconfig.md\n|none' \
    'schedule|||full' \
    'workflow_dispatch|||full'; do
    IFS='|' read -r ev labels files want <<<"$c"
    : >"$d/out"
    exec_step "$f" "$TIER_STEP" "$d" PATH="$d/bin:$PATH" GITHUB_EVENT_NAME="$ev" GITHUB_REPOSITORY=o/r PR=7 \
      LABELS="$labels" FILES="$files" ENGINE_INPUTS="$inputs" SHARDS=4 JIT_SUBSET=warp/ \
      GITHUB_OUTPUT="$d/out" GITHUB_STEP_SUMMARY="$d/summary" >/dev/null 2>&1 ||
      { echo "tier step failed for $c" >&2; rm -rf "$d"; return 1; }
    assert_eq "mode=$want" "$(cat "$d/out")" "tier for $c"
  done
  : >"$d/out"
  rc=0
  exec_step "$f" "$TIER_STEP" "$d" PATH="$d/bin:$PATH" GITHUB_EVENT_NAME=pull_request GITHUB_REPOSITORY=o/r PR=7 GH_FAIL=1 \
    ENGINE_INPUTS="$inputs" GITHUB_OUTPUT="$d/out" GITHUB_STEP_SUMMARY="$d/summary" >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || { echo "an API error picks a tier" >&2; rm -rf "$d"; return 1; }
  assert_eq "" "$(cat "$d/out")" "no tier on an API error"
  rm -rf "$d"
}

# The base is the newest completed run on main that was a nightly or a
# dispatch (a green dispatch clears a carried red; a pull request's run, or a
# dispatch on another branch, is not a base). When no engine input changed
# since it (the same head, or a compare against its head that lists no
# ENGINE_INPUTS path), the nightly does not rebuild: after a green base it
# skips (mode=none), after a red one the tier step fails in seconds, writing
# no mode and linking the red run it carries forward. Any other conclusion
# (cancelled, skipped) and any doubt runs it: no base, an API error, a compare
# that is not a fast-forward or may be truncated (300 files). A dispatch never
# asks. The stub gh answers the runs listing from RUNS (newest first,
# `event,branch,sha,conclusion,url;...`), applying the URL's event=, branch=
# and per_page= as the API does, then the step's own --jq. want=fail: the
# step fails.
t_gate_nightly_skip() {
  local f="$WF/gate.yml" d inputs c ev runs cmp fail want rc head=1111111111111111111111111111111111111111
  local old=2222222222222222222222222222222222222222
  inputs=$(body "$f" | sed -n "s/^  ENGINE_INPUTS: '\(.*\)'$/\1/p")
  [ -n "$inputs" ] || { echo "gate.yml lacks ENGINE_INPUTS" >&2; return 1; }
  d=$(mktemp -d)
  mkdir -p "$d/bin"
  cat >"$d/bin/gh" <<STUB
#!/usr/bin/env bash
set -euo pipefail
case "\$*" in
  *"/compare/$old...$head"*) [ -z "\${COMPARE_FAIL:-}" ] || exit 1; printf "%b" "\$COMPARE"; exit ;;
  *"actions/workflows/gate.yml/runs?"*"status=completed"*) [ -z "\${RUNS_FAIL:-}" ] || exit 1 ;;
  *) exit 1 ;;
esac
url=\$2 q=
while [ \$# -gt 0 ]; do [ "\$1" = --jq ] && q=\$2; shift; done
param() { sed -n "s/.*[?&]\$1=\\([^&]*\\).*/\\1/p" <<<"\$url"; }
tr ';' '\\n' <<<"\$RUNS" | jq -Rn --arg ev "\$(param event)" --arg br "\$(param branch)" --arg n "\$(param per_page)" '
  [inputs | select(. != "") | split(",")
   | {event: .[0], head_branch: .[1], head_sha: .[2], conclusion: .[3], html_url: .[4]}
   | select((\$ev == "" or .event == \$ev) and (\$br == "" or .head_branch == \$br))]
  | {workflow_runs: .[:(if \$n == "" then 30 else (\$n | tonumber) end)]}' | jq -r "\$q"
STUB
  chmod +x "$d/bin/gh"
  for c in \
    "schedule||||full" \
    "schedule|schedule,main,$head,success,https://h.test/1|||none" \
    "schedule|schedule,main,$head,failure,https://h.test/1|||fail" \
    "schedule|schedule,main,$head,cancelled,https://h.test/1|||full" \
    "schedule|schedule,main,$head,skipped,https://h.test/1|||full" \
    "schedule|schedule,main,$old,success,https://h.test/1|ahead\n2\nREADME.md\nscripts/check-queue.sh\n||none" \
    "schedule|schedule,main,$old,cancelled,https://h.test/1|ahead\n0\n||full" \
    "schedule|schedule,main,$old,failure,https://h.test/1|ahead\n1\nREADME.md\n||fail" \
    "schedule|schedule,main,$old,failure,https://h.test/1|ahead\n1\npatches/0001-x.patch\n||full" \
    "schedule|schedule,main,$old,failure,https://h.test/1|diverged\n1\nREADME.md\n||full" \
    "schedule|schedule,main,$old,success,https://h.test/1|ahead\n2\nREADME.md\npatches/0001-x.patch\n||full" \
    "schedule|schedule,main,$old,success,https://h.test/1|ahead\n1\nNIGHTMONKEY_PIN\n||full" \
    "schedule|schedule,main,$old,success,https://h.test/1|ahead\n1\n.github/workflows/gate.yml\n||full" \
    "schedule|schedule,main,$old,success,https://h.test/1|diverged\n1\nREADME.md\n||full" \
    "schedule|schedule,main,$old,success,https://h.test/1|ahead\n1\nbaseline/jit-floor.txt\n||full" \
    "schedule|schedule,main,$old,success,https://h.test/1|ahead\n1\nscripts/accept-gate.sh\n||full" \
    "schedule|schedule,main,$old,success,https://h.test/1|ahead\n1\nscripts/release-check.sh\n||full" \
    "schedule|schedule,main,$old,success,https://h.test/1|ahead\n1\nRELEASE_REQUIRES_NIGHTMONKEY\n||full" \
    "schedule|schedule,main,$old,failure,https://h.test/1|ahead\n1\nbaseline/jit-floor.txt\n||full" \
    "schedule|schedule,main,$old,failure,https://h.test/1|ahead\n1\nscripts/accept-gate.sh\n||full" \
    "schedule|schedule,main,$old,failure,https://h.test/1|ahead\n1\nscripts/release-check.sh\n||full" \
    "schedule|schedule,main,$old,failure,https://h.test/1|ahead\n1\nRELEASE_REQUIRES_NIGHTMONKEY\n||full" \
    "schedule|schedule,main,$old,success,https://h.test/1|ahead\n1\nbaseline/ci-run.md\n||none" \
    "schedule|schedule,main,$old,failure,https://h.test/1|ahead\n1\nbaseline/ci-run.md\n||fail" \
    "schedule|schedule,main,$old,success,https://h.test/1|ahead\n300\nREADME.md\n||full" \
    "schedule|schedule,main,$old,success,https://h.test/1|ahead\n1\nREADME.md\n|COMPARE_FAIL|full" \
    "schedule|schedule,main,$head,success,https://h.test/1||RUNS_FAIL|full" \
    "schedule|schedule,main,main,success,https://h.test/1|||full" \
    "workflow_dispatch|schedule,main,$head,success,https://h.test/1|||full" \
    "schedule|workflow_dispatch,main,$head,success,https://h.test/1;schedule,main,$head,failure,https://h.test/2|||none" \
    "schedule|workflow_dispatch,main,$old,success,https://h.test/1;schedule,main,$old,failure,https://h.test/2|ahead\n1\nREADME.md\n||none" \
    "schedule|workflow_dispatch,main,$head,failure,https://h.test/1;schedule,main,$head,success,https://h.test/2|||fail" \
    "schedule|workflow_dispatch,feat/x,$head,success,https://h.test/2;schedule,main,$head,failure,https://h.test/1|||fail" \
    "schedule|pull_request,main,$head,success,https://h.test/2;schedule,main,$head,failure,https://h.test/1|||fail" \
    "schedule|workflow_dispatch,feat/x,$head,success,https://h.test/2|||full"; do
    IFS='|' read -r ev runs cmp fail want <<<"$c"
    : >"$d/out"
    : >"$d/summary"
    rc=0
    exec_step "$f" "$TIER_STEP" "$d" PATH="$d/bin:$PATH" GITHUB_EVENT_NAME="$ev" GITHUB_REPOSITORY=o/r \
      GITHUB_SHA="$head" RUNS="$runs" COMPARE="$cmp" ${fail:+"$fail=1"} ENGINE_INPUTS="$inputs" SHARDS=4 \
      JIT_SUBSET=warp/ GITHUB_OUTPUT="$d/out" GITHUB_STEP_SUMMARY="$d/summary" >"$d/log" 2>&1 || rc=$?
    if [ "$want" = fail ]; then
      [ "$rc" -ne 0 ] || { echo "a red nightly with unchanged inputs was not carried forward: $c" >&2; rm -rf "$d"; return 1; }
      assert_eq "" "$(cat "$d/out")" "no tier when carrying a red nightly: $c"
      grep -q 'https://h.test/1' "$d/summary" && grep -q 'https://h.test/1' "$d/log" ||
        { echo "the carried red run is not linked in the summary and the log: $c" >&2; rm -rf "$d"; return 1; }
      continue
    fi
    [ "$rc" -eq 0 ] || { echo "tier step failed for $c: $(cat "$d/log")" >&2; rm -rf "$d"; return 1; }
    assert_eq "mode=$want" "$(cat "$d/out")" "tier for $c"
    if [ "$want" = none ]; then
      grep -q 'https://h.test/1' "$d/summary" ||
        { echo "a skipped nightly does not name the run it skips against: $(cat "$d/summary")" >&2; rm -rf "$d"; return 1; }
    fi
  done
  rm -rf "$d"
}

# The gate's concurrency group: a push, a `ci:full` or a `gate` label on a PR
# replaces the run in flight. A run started by any other label gets a group
# of its own (its run id), so it cancels nothing, and the tier job's `if:`
# skips it (every other job needs the tier). Nightly and dispatch runs on main
# share one group and are never cancelled.
t_gate_concurrency() {
  local f="$WF/gate.yml" group cancel cond a b b2 c c2 d e ev
  group=$(concurrency_value "$f" group)
  cancel=$(concurrency_value "$f" cancel-in-progress)
  [ -n "$group" ] && [ -n "$cancel" ] || { echo "gate.yml lacks concurrency group / cancel-in-progress" >&2; return 1; }
  a=$(gh_eval "$group" '{"event_name":"pull_request","ref":"refs/pull/7/merge","run_id":101,"event":{"action":"synchronize"}}')
  b=$(gh_eval "$group" '{"event_name":"pull_request","ref":"refs/pull/7/merge","run_id":102,"event":{"action":"labeled","label":{"name":"ci:full"}}}')
  b2=$(gh_eval "$group" '{"event_name":"pull_request","ref":"refs/pull/7/merge","run_id":107,"event":{"action":"labeled","label":{"name":"gate"}}}')
  c=$(gh_eval "$group" '{"event_name":"pull_request","ref":"refs/pull/7/merge","run_id":103,"event":{"action":"labeled","label":{"name":"ready"}}}')
  c2=$(gh_eval "$group" '{"event_name":"pull_request","ref":"refs/pull/7/merge","run_id":104,"event":{"action":"labeled","label":{"name":"docs"}}}')
  d=$(gh_eval "$group" '{"event_name":"schedule","ref":"refs/heads/main","run_id":105,"event":{}}')
  e=$(gh_eval "$group" '{"event_name":"workflow_dispatch","ref":"refs/heads/main","run_id":106,"event":{}}')
  [ -n "$a" ] && [ -n "$c" ] && [ -n "$d" ] || { echo "group did not evaluate" >&2; return 1; }
  assert_eq "$a" "$b" "synchronize and a ci:full label share the PR's group"
  assert_eq "$a" "$b2" "synchronize and a gate label share the PR's group"
  [ "$c" != "$a" ] || { echo "an unrelated label joins the PR's group ($c) and would cancel its run" >&2; return 1; }
  [ "$c" != "$c2" ] || { echo "unrelated-label runs share a group ($c)" >&2; return 1; }
  assert_eq "$d" "$e" "nightly and dispatch on main share a group"
  [ "$d" != "$a" ] || { echo "main runs share the PR's group" >&2; return 1; }
  assert_eq true "$(gh_eval "$cancel" '{"event_name":"pull_request"}')" "PR runs cancel in progress"
  assert_eq false "$(gh_eval "$cancel" '{"event_name":"schedule"}')" "nightly runs are not cancelled"
  assert_eq false "$(gh_eval "$cancel" '{"event_name":"workflow_dispatch"}')" "dispatch runs are not cancelled"
  # The tier job runs on everything but an unrelated-label run.
  cond=$(body "$f" | awk '/^  tier:$/{f=1; next} f && /^  [^ ]/{exit} f && /^    if: /{sub(/^    if: /, ""); print; exit}')
  [ -n "$cond" ] || { echo "the tier job has no if:" >&2; return 1; }
  for ev in '{"event_name":"pull_request","event":{"action":"synchronize"}}:true' \
            '{"event_name":"pull_request","event":{"action":"opened"}}:true' \
            '{"event_name":"pull_request","event":{"action":"labeled","label":{"name":"ci:full"}}}:true' \
            '{"event_name":"pull_request","event":{"action":"labeled","label":{"name":"gate"}}}:true' \
            '{"event_name":"pull_request","event":{"action":"labeled","label":{"name":"ready"}}}:false' \
            '{"event_name":"schedule","event":{}}:true'; do
    assert_eq "${ev##*:}" "$(gh_eval "\${{ $cond }}" "${ev%:*}")" "tier job runs for ${ev%:*}"
  done
  # Every other job needs the tier, so skipping it skips them.
  assert_eq "needs: tier
needs: tier
needs: [tier, build]
needs: [tier, jit-test]" "$(body "$f" | grep -E '^    needs:' | sed 's/^[[:space:]]*//')" "jobs need the tier"
}

# "Re-run failed jobs" reruns a failed shard but not the build job that
# uploaded its inputs: the artifact's name must not depend on the attempt,
# and a rerun build replaces it.
t_gate_shard_inputs() {
  local f="$WF/gate.yml" up down
  up=$(step "$f" "Upload the shard inputs" | sed -n 's/^[[:space:]]*name: //p')
  down=$(step "$f" "Download the shard inputs" | sed -n 's/^[[:space:]]*name: //p')
  [ -n "$up" ] || { echo "no shard-inputs upload name" >&2; return 1; }
  assert_eq "$up" "$down" "the shards download the build job's artifact"
  case $up in *run_attempt*) echo "the shard-inputs name depends on the attempt: $up" >&2; return 1 ;; esac
  [ "$(step "$f" "Upload the shard inputs" | grep -cxE '[[:space:]]+overwrite: true')" = 1 ] ||
    { echo "the shard-inputs upload does not overwrite" >&2; return 1; }
}

# The pin job: release-check.sh's ancestry check over NightMonkey's full yurt
# history (its logic is tested in test-release-workflow.sh), on its own, so an
# unmerged pin still gets its jit lanes. A refusal fails the step.
t_gate_pin_on_yurt() {
  local f="$WF/gate.yml" d rc=0 co
  co=$(step <(job_text "$f" pin) "Check out NightMonkey yurt (full history)")
  assert_eq "          repository: YurtOS/nightmonkey
          ref: yurt
          path: nightmonkey-history
          fetch-depth: 0
          persist-credentials: false" "$(printf '%s\n' "$co" | grep -E '^          [^ ]')" "the pin job's NightMonkey checkout"
  d=$(mktemp -d)
  mkdir "$d/scripts"
  printf '#!/bin/sh\necho "$*" >>"$CALLS"\nexit "${STUB_RC:-0}"\n' >"$d/scripts/release-check.sh"
  chmod +x "$d/scripts/release-check.sh"
  exec_step <(job_text "$f" pin) "$PIN_STEP" "$d" CALLS="$d/calls"
  assert_eq "nightmonkey nightmonkey-history" "$(cat "$d/calls")" "release-check.sh call"
  exec_step <(job_text "$f" pin) "$PIN_STEP" "$d" CALLS="$d/calls" STUB_RC=1 || rc=$?
  assert_eq 1 "$rc" "a refused pin fails the step"
  rm -rf "$d"
}

# Fixture for the floor tests: a repository root $R with the real scripts, a
# pin and floors of its own (so a floor change does not touch these tests), and
# the counts per shard of nightly run 47602803051, which sum to those floors.
floor_fixture() {
  R=$(mktemp -d)
  mkdir -p "$R/baseline"
  cp -R "$ROOT/scripts" "$R/scripts"
  printf '%040d\n' 7 >"$R/NIGHTMONKEY_PIN"
  printf 'aot_verified=13655\ninterpreter_verified=13809\n' >"$R/baseline/jit-floor.txt"
  AOT=(2231 2232 2194 6998)
  INTERPRETER=(2269 2270 2233 7037)
  local s
  for s in 1 2 3 4; do
    mkdir -p "$R/t$s/nightmonkey-logs" "$R/t$s/shard-inputs"
    echo build-1 >"$R/t$s/shard-inputs/shard-inputs.tar.zst"
    lane_log "$s" aot "${AOT[s - 1]}"
    lane_log "$s" interpreter "${INTERPRETER[s - 1]}"
  done
}

# lane_log <shard> <lane> <count>...: the lane's log, with one verified line per count.
lane_log() {
  local log=$R/t$1/nightmonkey-logs/jit-$2.log n
  shift 2
  echo 'TEST-PASS | js/src/jit-test/tests/a.js | Success (code 0, args "") [0.1 s]' >"$log"
  for n in "$@"; do echo "night: jit: $n passing execution results verified" >>"$log"; done
}

# count_step <shard>: run the shard job's count step.
count_step() {
  exec_step <(job_text "$WF/gate.yml" jit-test) "$COUNT_STEP" "$R" RUNNER_TEMP="$R/t$1" SHARD="$1" SHARDS=4 \
    PIN="$(cat "$R/NIGHTMONKEY_PIN")"
}

# transfer: move the results as the artifacts do, with the names, paths and
# pattern gate.yml gives: each upload's one file goes to <download path>/<artifact
# name>/ when the name matches the download pattern.
transfer() {
  local s lane up name path pattern dest dl
  dl=$(step <(job_text "$WF/gate.yml" jit-floor) "Download the shard counts")
  pattern=$(printf '%s\n' "$dl" | sed -n 's/^          pattern: //p')
  dest=$(printf '%s\n' "$dl" | sed -n 's/^          path: //p')
  [ -n "$pattern" ] && [ -n "$dest" ] || { echo "no download pattern or path" >&2; return 1; }
  dest=${dest//'${{ runner.temp }}'/$R/floor}
  rm -rf "$R/floor"
  mkdir -p "$R/floor"
  for s in 1 2 3 4; do
    for lane in aot interpreter; do
      up=$(step <(job_text "$WF/gate.yml" jit-test) "Upload the $lane count")
      name=$(printf '%s\n' "$up" | sed -n 's/^          name: //p')
      path=$(printf '%s\n' "$up" | sed -n 's/^          path: //p')
      name=${name//'${{ matrix.shard }}'/$s}
      path=${path//'${{ runner.temp }}'/$R/t$s}
      [ -f "$path" ] || { echo "the $lane count upload of shard $s names no file: '$path'" >&2; return 1; }
      # shellcheck disable=SC2053 # the pattern is a glob
      [[ $name == $pattern ]] || { echo "artifact '$name' does not match the download pattern '$pattern'" >&2; return 1; }
      [ ! -e "$dest/$name" ] || { echo "two uploads are named '$name'" >&2; return 1; }
      mkdir -p "$dest/$name"
      cp "$path" "$dest/$name/"
    done
  done
}

# floor_step: run the floor job's check; sets RC, OUT and SUMMARY.
floor_step() {
  RC=0
  : >"$R/summary"
  OUT=$(exec_step <(job_text "$WF/gate.yml" jit-floor) "$FLOOR_STEP" "$R" RUNNER_TEMP="$R/floor" SHARDS=4 \
    GITHUB_STEP_SUMMARY="$R/summary" 2>&1) || RC=$?
  SUMMARY=$(cat "$R/summary")
}

# floor_refused <text>: the floor step failed, naming <text> in the log and in
# the step summary.
floor_refused() {
  assert_eq 1 "$RC" "$OUT"
  case $OUT in *"REFUSED: "*"$1"*) ;; *) echo "log lacks '$1': $OUT" >&2; return 1 ;; esac
  case $SUMMARY in *"REFUSED: "*"$1"*) ;; *) echo "step summary lacks '$1': $SUMMARY" >&2; return 1 ;; esac
}

# The full tier's floor, from the lane logs to the verdict: the shard's count
# step, the artifacts, and accept-gate.sh over all of them.
t_gate_floor() {
  local s
  step "$WF/gate.yml" "$COUNT_STEP" | grep -qxF '          PIN: ${{ steps.pin.outputs.sha }}' || { echo "the count step does not get the pin" >&2; return 1; }
  floor_fixture
  for s in 1 2 3 4; do count_step "$s" >"$R/out"; done
  assert_eq "$(cat "$R"/t4/gate-count/*/result.txt)" "$(cat "$R/out")" "the job log shows the shard's results"
  transfer
  floor_step
  assert_eq 0 "$RC" "$OUT"
  case $SUMMARY in *"aot: 13655 verified (floor 13655); interpreter: 13809 verified (floor 13809)"*) ;;
    *) echo "sums not in the step summary: $SUMMARY" >&2; return 1 ;; esac
  # One test fewer in either lane.
  lane_log 3 aot 2193
  count_step 3
  transfer
  floor_step
  floor_refused "aot: 13654 verified over 4 chunks is below the floor aot_verified=13655"
  lane_log 3 aot 2194
  lane_log 4 interpreter 7036
  count_step 3
  count_step 4
  transfer
  floor_step
  floor_refused "interpreter: 13808 verified"
  lane_log 4 interpreter 7037
  count_step 4
  # A missing result.
  transfer
  rm -rf "$R/floor/"*/*aot-2
  floor_step
  floor_refused "7 result artifacts, want 8"
  # A shard that tested another build.
  echo build-2 >"$R/t2/shard-inputs/shard-inputs.tar.zst"
  count_step 2
  transfer
  floor_step
  floor_refused "engine_sha256"
  rm -rf "$R"
}

# A lane log without exactly one verified line fails the shard, with the
# reason, and leaves no result for that lane.
t_gate_count_bad_log() {
  local c rc out log
  for c in missing none prefixed two nul; do
    floor_fixture
    log=$R/t1/nightmonkey-logs/jit-interpreter.log
    case $c in
      missing) rm "$log"; set -- "no lane log $log" ;;
      none) lane_log 1 interpreter; set -- "no 'night: jit: N passing execution results verified' line in $log" ;;
      prefixed) lane_log 1 interpreter; echo "x night: jit: 5 passing execution results verified" >>"$log"; set -- "no 'night: jit: N passing execution results verified' line in $log" ;;
      two) lane_log 1 interpreter 5 6; set -- "2 'night: jit: N passing execution results verified' lines in $log; want one" ;;
      nul) printf '\000\n' >>"$log"; set -- "$log contains NUL bytes" ;;
    esac
    rc=0
    out=$(count_step 1 2>&1) || rc=$?
    assert_eq 1 "$rc" "$c: $out"
    assert_eq "jit interpreter: $1" "$out" "$c"
    [ -z "$(find "$R/t1" -path '*interpreter*' -name result.txt)" ] || { echo "$c: a result was written" >&2; return 1; }
    rm -rf "$R"
  done
}

# "Re-run failed jobs" keeps the green shards' results: the count artifacts do
# not depend on the attempt, and a rerun shard replaces its own.
t_gate_count_artifacts() {
  local lane up
  for lane in aot interpreter; do
    up=$(step <(job_text "$WF/gate.yml" jit-test) "Upload the $lane count")
    [ -n "$up" ] || { echo "no upload of the $lane count" >&2; return 1; }
    case $up in *run_attempt*) echo "the $lane count's name depends on the attempt" >&2; return 1 ;; esac
    printf '%s\n' "$up" | grep -qx '          overwrite: true' || { echo "the $lane count upload does not overwrite" >&2; return 1; }
    printf '%s\n' "$up" | grep -qx '          if-no-files-found: error' || { echo "a missing $lane count passes" >&2; return 1; }
  done
  # The floor step pipes its verdict into tee: Actions sets pipefail only for
  # an explicit `shell: bash`.
  assert_eq "defaults:
  run:
    shell: bash" "$(body "$WF/gate.yml" | grep -A2 '^defaults:')" "gate.yml's default shell"
  ! job_text "$WF/gate.yml" jit-floor | grep -q 'shell:' || { echo "jit-floor overrides the shell" >&2; return 1; }
}

# engine.yml as a reusable workflow (release.yml calls it with package: true).
ENGINE_PKG_STEP='Package the engine and test sources'
ENGINE_UPLOAD_PKG_STEP='Upload the package'
ENGINE_CHECK_STEP='Check the package contract'
ENGINE_SAVE_STEP='Save ~/.mozbuild'

# Contexts: an engine PR run, a main push, an engine dispatch, release.yml's
# tag push calling engine.yml, and release.yml's dry-run dispatch on main.
CTX_PR='{"event_name":"pull_request","ref":"refs/pull/7/merge"}'
CTX_PR2='{"event_name":"pull_request","ref":"refs/pull/8/merge"}'
CTX_MAIN='{"event_name":"push","ref":"refs/heads/main"}'
CTX_DISPATCH='{"event_name":"workflow_dispatch","ref":"refs/heads/main"}'
CTX_TAG='{"event_name":"push","ref":"refs/tags/engine-v147.0.4-1"}'
CTX_DRY='{"event_name":"workflow_dispatch","ref":"refs/heads/main"}'
IN_CALL='{"package":true,"version":"147.0.4","revision":"1"}'

t_engine_call_inputs() {
  local f="$WF/engine.yml" block
  block=$(body "$f" | awk '/^  workflow_call:/{f=1; print; next} f && /^  [^ ]/{exit} f{print}')
  [ -n "$block" ] || { echo "engine.yml lacks on: workflow_call" >&2; return 1; }
  printf '%s\n' "$block" | python3 -c '
import re, sys
text = sys.stdin.read()
def inp(name):
    m = re.search(r"^      %s:\n((?:        .*\n?)+)" % name, text, re.M)
    assert m, "no input " + name
    return m.group(1)
p = inp("package")
assert re.search(r"^        type: boolean$", p, re.M), p
assert re.search(r"^        default: false$", p, re.M), p
assert re.search(r"^        required: false$", p, re.M), p
for n in ("version", "revision"):
    b = inp(n)
    assert re.search(r"^        type: string$", b, re.M), (n, b)
    assert re.search(r"^        required: false$", b, re.M), (n, b)
o = re.search(r"^    outputs:\n      package-artifact:\n((?:        .*\n?)+)", text, re.M)
assert o and "value: ${{ jobs.engine.outputs.package-artifact }}" in o.group(1), "no package-artifact output"
'
  has_line "$f" 'package-artifact: ${{ steps.package.outputs.artifact }}' ||
    { echo "job output package-artifact is not the package step's artifact" >&2; return 1; }
  # The other triggers stay.
  body "$f" | grep -Eq '^  pull_request:$' && body "$f" | grep -Eq '^  push:$' && body "$f" | grep -Eq '^  workflow_dispatch:$'
}

# Packaging runs after the smoke test, only when called with package: true;
# PR, push and dispatch runs never package.
t_engine_package_steps() {
  local f="$WF/engine.yml" s n_smoke n_pkg n_up ctx
  s=$(step "$f" "$ENGINE_PKG_STEP")
  [ -n "$s" ] || { echo "no '$ENGINE_PKG_STEP' step" >&2; return 1; }
  printf '%s\n' "$s" | grep -qE '^[[:space:]]+id: package$' || { echo "package step has no id: package" >&2; return 1; }
  n_smoke=$(body "$f" | grep -n -- '- name: Smoke$' | cut -d: -f1)
  n_pkg=$(body "$f" | grep -n -- "- name: $ENGINE_PKG_STEP\$" | cut -d: -f1)
  n_up=$(body "$f" | grep -n -- "- name: $ENGINE_UPLOAD_PKG_STEP\$" | cut -d: -f1)
  [ -n "$n_smoke" ] && [ -n "$n_pkg" ] && [ -n "$n_up" ] && [ "$n_smoke" -lt "$n_pkg" ] && [ "$n_pkg" -lt "$n_up" ] ||
    { echo "order is not smoke < package < upload ($n_smoke $n_pkg $n_up)" >&2; return 1; }
  # Inputs reach the script through env:, never interpolated into run:.
  ! step_run "$f" "$ENGINE_PKG_STEP" | grep -q '\${{' || { echo "package run: interpolates an expression" >&2; return 1; }
  printf '%s\n' "$s" | grep -qE '^[[:space:]]+PACKAGE_VERSION: \$\{\{ inputs\.version \}\}$' &&
    printf '%s\n' "$s" | grep -qE '^[[:space:]]+PACKAGE_REVISION: \$\{\{ inputs\.revision \}\}$' ||
    { echo "package step env does not bind inputs.version/revision" >&2; return 1; }
  # The upload: package-out/ as engine-package-<run attempt> (a re-run never
  # collides with an earlier attempt's upload), uncompressed (the archives
  # are zstd), failing when empty.
  s=$(step "$f" "$ENGINE_UPLOAD_PKG_STEP")
  printf '%s\n' "$s" | grep -qE 'uses: actions/upload-artifact@[0-9a-f]{40}' || { echo "package upload is not upload-artifact" >&2; return 1; }
  printf '%s\n' "$s" | grep -qxF '          name: engine-package-${{ github.run_attempt }}' || { echo "package artifact is not engine-package-<attempt>" >&2; return 1; }
  printf '%s\n' "$s" | grep -qx '          compression-level: 0' || { echo "package upload recompresses" >&2; return 1; }
  printf '%s\n' "$s" | grep -qE '^[[:space:]]+path: package-out/$' || { echo "package upload path is not package-out/" >&2; return 1; }
  printf '%s\n' "$s" | grep -qE '^[[:space:]]+if-no-files-found: error$' || { echo "package upload tolerates no files" >&2; return 1; }
  # Both run only for a call with package: true.
  for s in "$ENGINE_PKG_STEP" "$ENGINE_UPLOAD_PKG_STEP"; do
    [ -n "$(step_if "$f" "$s")" ] || { echo "'$s' has no if:" >&2; return 1; }
    for ctx in "$CTX_PR" "$CTX_MAIN" "$CTX_DISPATCH" "$CTX_TAG"; do
      assert_eq false "$(gh_eval "$(step_if "$f" "$s")" "$ctx")" "'$s' without package input ($ctx)"
    done
    assert_eq false "$(gh_eval "$(step_if "$f" "$s")" "$CTX_TAG" '{"package":false}')" "'$s' with package: false"
    assert_eq true "$(gh_eval "$(step_if "$f" "$s")" "$CTX_TAG" "$IN_CALL")" "'$s' with package: true"
  done
  # zstd is installed for the packagers.
  step_run "$f" "Build prerequisites" | grep -qE 'apt-get install -y .*\bzstd\b' || { echo "zstd not installed" >&2; return 1; }
}

# The package step, executed with stub packagers: exact arguments, refuses
# missing inputs, and a failing packager fails the step.
t_engine_package_exec() {
  local f="$WF/engine.yml" d rc
  d=$(mktemp -d)
  mkdir -p "$d/scripts"
  # Each stub has its own failure control: STUB_TESTSRC_RC, STUB_ENGINE_RC.
  printf '#!/bin/sh\necho "${0##*/} $*" >>"$CALLS"\nexit "${STUB_TESTSRC_RC:-0}"\n' >"$d/scripts/package-test-sources.sh"
  printf '#!/bin/sh\necho "${0##*/} $*" >>"$CALLS"\nexit "${STUB_ENGINE_RC:-0}"\n' >"$d/scripts/package-engine.sh"
  chmod +x "$d/scripts/"*.sh
  : >"$d/calls"; : >"$d/out"
  exec_step "$f" "$ENGINE_PKG_STEP" "$d" CALLS="$d/calls" GITHUB_OUTPUT="$d/out" PACKAGE_VERSION=147.0.4 \
    PACKAGE_REVISION=1 GITHUB_RUN_ATTEMPT=3 >/dev/null 2>&1 || { echo "package step failed" >&2; rm -rf "$d"; return 1; }
  assert_eq "package-test-sources.sh --tree firefox --out package-out --version 147.0.4 --revision 1 --jstests
package-engine.sh --dist firefox/obj-nightmonkey-sm/dist --manifest build-manifest.json --out package-out --version 147.0.4 --revision 1 --test-sources package-out" \
    "$(cat "$d/calls")" "packager calls" || { rm -rf "$d"; return 1; }
  grep -qx 'artifact=engine-package-3' "$d/out" || { echo "no artifact=engine-package-<attempt> output: $(cat "$d/out")" >&2; rm -rf "$d"; return 1; }
  for env in "PACKAGE_VERSION= PACKAGE_REVISION=1" "PACKAGE_VERSION=147.0.4 PACKAGE_REVISION="; do
    : >"$d/calls"
    rc=0
    # shellcheck disable=SC2086 # two name=value words
    exec_step "$f" "$ENGINE_PKG_STEP" "$d" CALLS="$d/calls" GITHUB_OUTPUT="$d/out" $env >/dev/null 2>&1 || rc=$?
    [ "$rc" -ne 0 ] && [ ! -s "$d/calls" ] || { echo "package step ran with $env" >&2; rm -rf "$d"; return 1; }
  done
  # Each packager failing alone fails the step; after a failing bundler the
  # engine packager does not run.
  : >"$d/calls"; : >"$d/out"
  rc=0
  exec_step "$f" "$ENGINE_PKG_STEP" "$d" CALLS="$d/calls" GITHUB_OUTPUT="$d/out" PACKAGE_VERSION=147.0.4 \
    PACKAGE_REVISION=1 STUB_TESTSRC_RC=1 >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || { echo "a failing test-source bundler passes the step" >&2; rm -rf "$d"; return 1; }
  ! grep -q '^package-engine.sh' "$d/calls" || { echo "package-engine.sh ran after the bundler failed" >&2; rm -rf "$d"; return 1; }
  ! grep -q '^artifact=' "$d/out" || { echo "artifact output written after a failure" >&2; rm -rf "$d"; return 1; }
  : >"$d/calls"; : >"$d/out"
  rc=0
  exec_step "$f" "$ENGINE_PKG_STEP" "$d" CALLS="$d/calls" GITHUB_OUTPUT="$d/out" PACKAGE_VERSION=147.0.4 \
    PACKAGE_REVISION=1 STUB_ENGINE_RC=1 >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || { echo "a failing engine packager passes the step" >&2; rm -rf "$d"; return 1; }
  ! grep -q '^artifact=' "$d/out" || { echo "artifact output written after a failure" >&2; rm -rf "$d"; return 1; }
  rm -rf "$d"
}

# Every engine build that does not package checks the package contract (the
# producer-path scan of scripts/lib/package-contract.sh) on what it built, so a
# path leaking into include/ or include-private/ fails the pull request instead
# of the release dry run after the merge. A release call packages (and
# checks) itself, so it skips this step.
t_engine_package_check_steps() {
  local f="$WF/engine.yml" s n_smoke n_chk n_pkg ctx
  s=$(step "$f" "$ENGINE_CHECK_STEP")
  [ -n "$s" ] || { echo "no '$ENGINE_CHECK_STEP' step" >&2; return 1; }
  n_smoke=$(body "$f" | grep -n -- '- name: Smoke$' | cut -d: -f1)
  n_chk=$(body "$f" | grep -n -- "- name: $ENGINE_CHECK_STEP\$" | cut -d: -f1)
  n_pkg=$(body "$f" | grep -n -- "- name: $ENGINE_PKG_STEP\$" | cut -d: -f1)
  [ -n "$n_smoke" ] && [ -n "$n_chk" ] && [ -n "$n_pkg" ] && [ "$n_smoke" -lt "$n_chk" ] && [ "$n_chk" -lt "$n_pkg" ] ||
    { echo "order is not smoke < check < package ($n_smoke $n_chk $n_pkg)" >&2; return 1; }
  ! step_run "$f" "$ENGINE_CHECK_STEP" | grep -q '\${{' || { echo "check run: interpolates an expression" >&2; return 1; }
  # It also runs after the Smoke step only: a failed smoke test stops the job.
  [ -n "$(step_if "$f" "$ENGINE_CHECK_STEP")" ] || { echo "'$ENGINE_CHECK_STEP' has no if:" >&2; return 1; }
  for ctx in "$CTX_PR" "$CTX_MAIN" "$CTX_DISPATCH"; do
    assert_eq true "$(gh_eval "$(step_if "$f" "$ENGINE_CHECK_STEP")" "$ctx")" "check without package input ($ctx)"
    assert_eq true "$(gh_eval "$(step_if "$f" "$ENGINE_CHECK_STEP")" "$ctx" '{"package":false}')" "check with package: false ($ctx)"
  done
  for ctx in "$CTX_TAG" "$CTX_DRY"; do
    assert_eq false "$(gh_eval "$(step_if "$f" "$ENGINE_CHECK_STEP")" "$ctx" "$IN_CALL")" "check in a release call ($ctx)"
  done
}

# The check step, executed with stub scripts: it packages the build's dist
# with UPSTREAM's version (from release-check.sh, never a literal), a dummy
# revision, a fresh output directory and no test sources, and uploads nothing.
# A failing packager fails the step, and so does a failing version lookup,
# which must stop the step before the packager runs (a failed $(...) inside an
# argument does not stop a shell script).
t_engine_package_check_exec() {
  local f="$WF/engine.yml" d rc
  d=$(mktemp -d)
  mkdir -p "$d/scripts" "$d/tmp"
  printf '#!/bin/sh\necho "${0##*/} $*" >>"$CALLS"\nexit "${STUB_ENGINE_RC:-0}"\n' >"$d/scripts/package-engine.sh"
  printf '#!/bin/sh\necho "${0##*/} $*" >>"$CALLS"\n[ "${STUB_CHECK_RC:-0}" = 0 ] || exit "$STUB_CHECK_RC"\necho 161.0\n' >"$d/scripts/release-check.sh"
  chmod +x "$d/scripts/"*.sh
  : >"$d/calls"
  exec_step "$f" "$ENGINE_CHECK_STEP" "$d" CALLS="$d/calls" RUNNER_TEMP="$d/tmp" >/dev/null 2>&1 ||
    { echo "check step failed" >&2; rm -rf "$d"; return 1; }
  assert_eq "release-check.sh version
package-engine.sh --dist firefox/obj-nightmonkey-sm/dist --manifest build-manifest.json --out $d/tmp/package-check --version 161.0 --revision 1" \
    "$(cat "$d/calls")" "check calls" || { rm -rf "$d"; return 1; }
  : >"$d/calls"
  rc=0
  exec_step "$f" "$ENGINE_CHECK_STEP" "$d" CALLS="$d/calls" RUNNER_TEMP="$d/tmp" STUB_ENGINE_RC=1 >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || { echo "a failing packager passes the check step" >&2; rm -rf "$d"; return 1; }
  : >"$d/calls"
  rc=0
  exec_step "$f" "$ENGINE_CHECK_STEP" "$d" CALLS="$d/calls" RUNNER_TEMP="$d/tmp" STUB_CHECK_RC=1 >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || { echo "a failing version lookup passes the check step" >&2; rm -rf "$d"; return 1; }
  ! grep -q '^package-engine.sh' "$d/calls" || { echo "the packager ran without a version" >&2; rm -rf "$d"; return 1; }
  rm -rf "$d"
}

# Cache save, evaluated in the caller's context: a release call (tag push or
# dry-run dispatch) never saves; main pushes and engine dispatches still do;
# PRs never do. (!cancelled() is checked by t_engine and taken as true here.)
t_engine_call_cache() {
  local f="$WF/engine.yml" cond
  cond=$(step_if "$f" "$ENGINE_SAVE_STEP" | sed 's/!cancelled() && //')
  [ -n "$cond" ] || { echo "no save condition" >&2; return 1; }
  assert_eq false "$(gh_eval "$cond" "$CTX_TAG" "$IN_CALL")" "tag-called release saves the cache"
  assert_eq false "$(gh_eval "$cond" "$CTX_DRY" "$IN_CALL")" "release dry run saves the cache"
  assert_eq false "$(gh_eval "$cond" "$CTX_PR")" "PR saves the cache"
  assert_eq true "$(gh_eval "$cond" "$CTX_MAIN")" "main push does not save the cache"
  assert_eq true "$(gh_eval "$cond" "$CTX_DISPATCH")" "engine dispatch does not save the cache"
}

# Concurrency, evaluated in the caller's context: PR and main groups are what
# they were; a release call has its own group (also when dispatched on main),
# so it neither cancels nor displaces a PR or main run, and is not cancelled.
t_engine_call_concurrency() {
  local f="$WF/engine.yml" group cancel pr pr2 main tag dry
  group=$(concurrency_value "$f" group)
  cancel=$(concurrency_value "$f" cancel-in-progress)
  [ -n "$group" ] && [ -n "$cancel" ] || { echo "engine.yml lacks concurrency" >&2; return 1; }
  pr=$(gh_eval "$group" "$CTX_PR"); pr2=$(gh_eval "$group" "$CTX_PR2"); main=$(gh_eval "$group" "$CTX_MAIN")
  tag=$(gh_eval "$group" "$CTX_TAG" "$IN_CALL"); dry=$(gh_eval "$group" "$CTX_DRY" "$IN_CALL")
  assert_eq "engine-refs/pull/7/merge" "$pr" "PR group unchanged"
  assert_eq "engine-refs/heads/main" "$main" "main group unchanged"
  [ "$pr" != "$pr2" ] || { echo "two PRs share a group" >&2; return 1; }
  for g in "$pr" "$pr2" "$main"; do
    [ "$tag" != "$g" ] || { echo "the tag-called run shares group $g" >&2; return 1; }
    [ "$dry" != "$g" ] || { echo "the release dry run shares group $g" >&2; return 1; }
  done
  assert_eq true "$(gh_eval "$cancel" "$CTX_PR")" "PR runs cancel in progress"
  assert_eq false "$(gh_eval "$cancel" "$CTX_MAIN")" "main runs are not cancelled"
  assert_eq false "$(gh_eval "$cancel" "$CTX_TAG" "$IN_CALL")" "the tag-called run cancels in progress"
  assert_eq false "$(gh_eval "$cancel" "$CTX_DRY" "$IN_CALL")" "the release dry run cancels in progress"
}

t_run_scripts_lint() {
  local f d n
  for f in queue.yml engine.yml gate.yml release.yml; do
    lint_runs "$WF/$f" || return 1
  done
  d=$(mktemp -d)
  n=$(run_scripts "$WF/engine.yml" "$d")
  rm -rf "$d"
  [ "$n" -ge 5 ] || { echo "only $n run: scripts found in engine.yml" >&2; return 1; }
  # The shape check is a conservative backstop for CI's shellcheck 0.9 (the
  # hosted actionlint is the real gate): any joined logical line holding both
  # && and || is flagged, quotes, heredocs, `;` and [[ ]] included. A flagged
  # line is rewritten as an explicit if/then, the repo style.
  d=$(mktemp -d)
  local body
  for body in \
    '[ -n "$A" ] && [ -n "$B" ] ||\n  { echo no >&2; exit 1; }' \
    'test -n "$A" && echo yes || echo no' \
    '[ -n "$A" ] &&\n  [ -n "$B" ] || exit 1' \
    '[ -n "$A" ] &&\n  # B must be set too\n  [ -n "$B" ] || exit 1' \
    '[ -n "$A" ] && # A first\n  [ -n "$B" ] || exit 1' \
    '[ -n "$A" ] &&\n\n  [ -n "$B" ] || exit 1' \
    'printf x |\n\n  grep -q x && echo y || echo n' \
    '[ -n "$A" ] && { [ -n "$B" ]; } || exit 1' \
    'echo "<<EOF"\n[ -n "$A" ] && [ -n "$B" ] || exit 1' \
    'echo hi # <<EOF\n[ -n "$A" ] && [ -n "$B" ] || exit 1' \
    'cat <<EOF\n$([ -n "$A" ] && [ -n "$B" ] || exit 1)\nEOF' \
    'cat <<<EOF\n[ -n "$A" ] && [ -n "$B" ] || exit 1' \
    'echo $((a<<b))\n[ -n "$A" ] && [ -n "$B" ] || exit 1' \
    'a && x=$(y; z) || c' \
    'echo "$(a && b || c)"'; do
    printf 'jobs:\n  j:\n    steps:\n      - name: case\n        run: |\n' >"$d/w.yml"
    printf '%b\n' "$body" | sed 's/^/          /' >>"$d/w.yml"
    lint_flags_shape "$d/w.yml" || { printf 'not flagged:\n%b\n' "$body" >&2; rm -rf "$d"; return 1; }
  done
  # Intentionally over-flagged (not SC2015, but && and || share a joined
  # line): && inside [[ ]], a quoted heredoc body, `a && b; c || d`, a
  # quoted string, and || before && (`a || b && c`, the order SC2015 does not
  # name). Rewrite them as if/then or split the lines.
  for body in \
    '[[ -n "$A" && -n "$B" ]] || exit 1' \
    'test -n "$A" || test -n "$B" && echo one' \
    "cat <<'EOF'\na && b || c\nEOF" \
    'test -n "$A" && echo a; test -n "$B" || exit 1' \
    'echo "a && b || c"'; do
    printf 'jobs:\n  j:\n    steps:\n      - name: case\n        run: |\n' >"$d/w.yml"
    printf '%b\n' "$body" | sed 's/^/          /' >>"$d/w.yml"
    lint_flags_shape "$d/w.yml" || { printf 'expected to be over-flagged:\n%b\n' "$body" >&2; rm -rf "$d"; return 1; }
  done
  # Every YAML block scalar header is a multi-line script (|+, >-, |2, ...).
  for hdr in '|+' '>-' '|2' '|2-' '|-2' '>+'; do
    printf 'jobs:\n  j:\n    steps:\n      - name: bad\n        run: %s\n          [ -n "$A" ] && [ -n "$B" ] || exit 1\n' "$hdr" >"$d/bad5.yml"
    lint_flags_shape "$d/bad5.yml" || { echo "block scalar run: $hdr is not read as a script" >&2; rm -rf "$d"; return 1; }
  done
  # Accepted: the if/then form, and || alone or && alone on a line.
  printf 'jobs:\n  j:\n    steps:\n      - name: good\n        run: |\n          if [ -z "$A" ] || [ -z "$B" ]; then exit 1; fi\n          cmd || { echo no >&2; exit 1; }\n          test -n "$A" && echo a\n' >"$d/good.yml"
  # An info-level shellcheck finding (SC2086, unquoted expansion) fails too.
  if command -v shellcheck >/dev/null 2>&1; then
    printf 'jobs:
  j:
    steps:
      - run: echo $A
' >"$d/info.yml"
    if lint_runs "$d/info.yml" 2>/dev/null; then echo "an info-level shellcheck finding was accepted" >&2; rm -rf "$d"; return 1; fi
  fi
  lint_runs "$d/good.yml" || { echo "a clean script was rejected" >&2; rm -rf "$d"; return 1; }
  rm -rf "$d"
}

# Without shellcheck the run: lint is FATAL under CI (CI or GITHUB_ACTIONS
# set) and an explicit SKIP of the shellcheck part on a developer machine.
t_run_scripts_lint_needs_shellcheck() {
  local d t rc out
  d=$(mktemp -d)
  mkdir -p "$d/bin"
  for t in python3 mktemp rm basename cat; do ln -s "$(command -v "$t")" "$d/bin/$t"; done
  printf 'jobs:\n  j:\n    steps:\n      - run: echo ok\n' >"$d/w.yml"
  rc=0
  out=$( (PATH="$d/bin"; unset CI GITHUB_ACTIONS; lint_runs "$d/w.yml") 2>&1) || rc=$?
  assert_eq 0 "$rc" "local: $out" || { rm -rf "$d"; return 1; }
  case $out in *"SKIP: shellcheck not installed"*) ;; *) echo "no SKIP locally: $out" >&2; rm -rf "$d"; return 1 ;; esac
  for t in CI GITHUB_ACTIONS; do
    rc=0
    out=$( (PATH="$d/bin"; unset CI GITHUB_ACTIONS; export "$t=true"; lint_runs "$d/w.yml") 2>&1) || rc=$?
    [ "$rc" -ne 0 ] || { echo "no failure under $t without shellcheck" >&2; rm -rf "$d"; return 1; }
    case $out in *"FATAL: shellcheck is required"*) ;; *) echo "no FATAL under $t: $out" >&2; rm -rf "$d"; return 1 ;; esac
  done
  rm -rf "$d"
}

# The build manifest is uploaded whenever it exists and the run was not
# cancelled, so a failed packaging step still leaves it for diagnosis.
t_engine_manifest_upload() {
  local f="$WF/engine.yml" n_pkg n_man
  step "$f" "Upload build manifest" | grep -qxF "        if: \${{ !cancelled() && hashFiles('build-manifest.json') != '' }}" ||
    { echo "manifest upload is not if: !cancelled() && the manifest exists" >&2; return 1; }
  n_pkg=$(body "$f" | grep -n -- "- name: $ENGINE_PKG_STEP\$" | cut -d: -f1)
  n_man=$(body "$f" | grep -n -- '- name: Upload build manifest$' | cut -d: -f1)
  [ "$n_pkg" -lt "$n_man" ] || { echo "manifest upload is not after packaging" >&2; return 1; }
}

# The pin is validated where it is read: executed with good and bad pins.
t_gate_pin() {
  check_pin_step "$WF/gate.yml" "Read the pins"
  check_pin_step "$WF/gate.yml" "Read the shard pin"
}

# The NightMonkey engine version is UPSTREAM's Firefox major: executed with
# release tags (the version) and with tags it cannot read (fails, no output).
t_gate_engine_version() {
  local f="$WF/gate.yml" d tag want out
  d=$(mktemp -d)
  for tag_want in FIREFOX_159_0_RELEASE:ff159 FIREFOX_147_0_4_RELEASE:ff147 FIREFOX_160_0b1_RELEASE:ff160; do
    tag=${tag_want%%:*}; want=${tag_want#*:}
    printf 'url=https://h.test/r\ntag=%s\n' "$tag" >"$d/UPSTREAM"
    : >"$d/out"
    exec_step "$f" "Select the NightMonkey engine version" "$d" GITHUB_OUTPUT="$d/out" >/dev/null 2>&1 ||
      { echo "engine version step rejected tag $tag" >&2; rm -rf "$d"; return 1; }
    out=$(cat "$d/out")
    [ "$out" = "version=$want" ] || { echo "tag $tag: wanted version=$want, got '$out'" >&2; rm -rf "$d"; return 1; }
  done
  # Same effective tag as accept-engine.sh and pq_read_pin: the last tag= line wins
  # (a good tag followed by a bad one is refused, a bad one followed by a good one is
  # accepted) and a CRLF file is read like an LF one.
  printf 'url=https://h.test/r\ntag=FIREFOX_147_0_4_RELEASE\ntag=FIREFOX_159_0_RELEASE\n' >"$d/UPSTREAM"
  : >"$d/out"
  exec_step "$f" "Select the NightMonkey engine version" "$d" GITHUB_OUTPUT="$d/out" >/dev/null 2>&1 &&
    [ "$(cat "$d/out")" = "version=ff159" ] ||
    { echo "engine version step: the last tag= line did not win" >&2; rm -rf "$d"; return 1; }
  printf 'url=https://h.test/r\r\ntag=FIREFOX_159\r\n' >"$d/UPSTREAM"
  : >"$d/out"
  exec_step "$f" "Select the NightMonkey engine version" "$d" GITHUB_OUTPUT="$d/out" >/dev/null 2>&1 &&
    [ "$(cat "$d/out")" = "version=ff159" ] ||
    { echo "engine version step: a CRLF tag line was not read" >&2; rm -rf "$d"; return 1; }
  printf 'url=https://h.test/r\ntag=FIREFOX_159_0_RELEASE\ntag=V1\n' >"$d/UPSTREAM"
  : >"$d/out"
  if exec_step "$f" "Select the NightMonkey engine version" "$d" GITHUB_OUTPUT="$d/out" >/dev/null 2>&1; then
    echo "engine version step accepted a later bad tag" >&2; rm -rf "$d"; return 1
  fi
  for tag in V1 '' FIREFOX__RELEASE FIREFOX_x_RELEASE nightly; do
    printf 'url=https://h.test/r\ntag=%s\n' "$tag" >"$d/UPSTREAM"
    : >"$d/out"
    if exec_step "$f" "Select the NightMonkey engine version" "$d" GITHUB_OUTPUT="$d/out" >/dev/null 2>&1; then
      echo "engine version step accepted tag '$tag'" >&2; rm -rf "$d"; return 1
    fi
    [ ! -s "$d/out" ] || { echo "output written for tag '$tag'" >&2; rm -rf "$d"; return 1; }
  done
  rm -rf "$d"
}

# The logs artifact carries provenance: the logs dir is created (with the pin)
# before anything can fail, and the engine's build-manifest.json is copied in
# and shown in the step summary after the build.
t_gate_provenance() {
  local f="$WF/gate.yml" d pin=0123456789abcdef0123456789abcdef01234567 prep build rec
  prep=$(body "$f" | grep -n -- '- name: Prepare logs$' | head -1 | cut -d: -f1 || true)
  build=$(body "$f" | grep -nF -- "- name: $BUILD_STEP" | cut -d: -f1 || true)
  rec=$(body "$f" | grep -n -- '- name: Record provenance$' | cut -d: -f1 || true)
  [ -n "$prep" ] && [ -n "$build" ] && [ -n "$rec" ] || { echo "missing Prepare logs / build / Record provenance steps" >&2; return 1; }
  [ "$prep" -lt "$build" ] && [ "$build" -lt "$rec" ] || { echo "provenance steps are out of order" >&2; return 1; }
  d=$(mktemp -d)
  mkdir -p "$d/ws" "$d/tmp"
  printf '%s\n' "$pin" >"$d/ws/NIGHTMONKEY_PIN"
  : >"$d/summary"
  exec_step "$f" "Prepare logs" "$d/ws" RUNNER_TEMP="$d/tmp" GITHUB_WORKSPACE="$d/ws" GITHUB_STEP_SUMMARY="$d/summary" >/dev/null 2>&1 ||
    { echo "Prepare logs failed" >&2; rm -rf "$d"; return 1; }
  cmp -s "$d/ws/NIGHTMONKEY_PIN" "$d/tmp/nightmonkey-logs/NIGHTMONKEY_PIN" || { echo "pin not in the logs dir" >&2; rm -rf "$d"; return 1; }
  grep -qF "$pin" "$d/summary" || { echo "pin not in the step summary" >&2; rm -rf "$d"; return 1; }
  printf '{\n  "tree": "feedface"\n}\n' >"$d/ws/build-manifest.json"
  exec_step "$f" "Record provenance" "$d/ws" RUNNER_TEMP="$d/tmp" GITHUB_WORKSPACE="$d/ws" GITHUB_STEP_SUMMARY="$d/summary" >/dev/null 2>&1 ||
    { echo "Record provenance failed" >&2; rm -rf "$d"; return 1; }
  cmp -s "$d/ws/build-manifest.json" "$d/tmp/nightmonkey-logs/build-manifest.json" || { echo "manifest not in the logs dir" >&2; rm -rf "$d"; return 1; }
  grep -qF feedface "$d/summary" || { echo "manifest not in the step summary" >&2; rm -rf "$d"; return 1; }
  rm -rf "$d"
}

# on_block <file> <event>: the lines of the workflow's `on.<event>` block, the
# event line itself excluded.
on_block() { body "$1" | awk -v e="  $2:" 'f && /^  [^ ]/{exit} f{print} $0 == e{f=1}'; }

# A Markdown-only pull request skips engine.yml and queue.yml (only the
# jit-test gate's tier job, which already skips, runs; yurt-sandbox#367). The
# filter is `paths:`, not `paths-ignore:`, so `data/**` can be put back:
# data/ics/README.md is copied into the engine tree (build-engine.sh,
# check-queue.sh) and is an engine input. Pushes to main and dispatches
# carry no filter and run everything.
t_docs_only() {
  local f want got
  want=$(printf '%s\n' "paths:" "- '**'" "- '!**/*.md'" "- 'data/**'")
  for f in engine.yml queue.yml; do
    got=$(on_block "$WF/$f" pull_request | sed 's/^[[:space:]]*//')
    [ "$got" = "$want" ] ||
      { printf '%s: pull_request filter is not the Markdown-only one:\n%s\n' "$f" "$got" >&2; return 1; }
    ! on_block "$WF/$f" push | grep -q 'paths' || { echo "$f: push has a path filter" >&2; return 1; }
    ! body "$WF/$f" | grep -q 'paths-ignore' || { echo "$f: uses paths-ignore" >&2; return 1; }
  done
  ! on_block "$WF/engine.yml" workflow_dispatch | grep -q 'paths' || { echo "engine.yml: workflow_dispatch has a path filter" >&2; return 1; }
}

run_test "workflows exist" t_exist
run_test "workflows pass actionlint" t_actionlint
run_test "every uses: is pinned by 40-hex SHA" t_pinned
run_test "read-only permissions, no secrets" t_permissions
run_test "checkouts do not persist credentials" t_credentials
run_test "engine.yml: smoke, wasmtime digest, triggers" t_engine
run_test "engine.yml: workflow_call inputs and output" t_engine_call_inputs
run_test "engine.yml: packaging only when called with package: true" t_engine_package_steps
run_test "engine.yml: the package step runs both packagers" t_engine_package_exec
run_test "engine.yml: a build that does not package checks the package contract" t_engine_package_check_steps
run_test "engine.yml: the check step packages with UPSTREAM's version" t_engine_package_check_exec
run_test "engine.yml: a release call never saves the cache" t_engine_call_cache
run_test "engine.yml: a release call has its own concurrency group" t_engine_call_concurrency
run_test "engine.yml: the manifest is uploaded after a failed packaging" t_engine_manifest_upload
run_test "run: scripts have no SC2015 shape and pass shellcheck -S info" t_run_scripts_lint
run_test "run: lint is FATAL without shellcheck under CI" t_run_scripts_lint_needs_shellcheck
run_test "queue.yml: fixtures, real check, no mozconfig drift check" t_queue
run_test "engine.yml, queue.yml: a Markdown-only pull request skips them" t_docs_only
run_test "gate.yml: triggers, tiers, linked test tree, caches" t_gate
run_test "gate.yml: the subset and each shard reach the harness and failures fail" t_gate_lanes
run_test "gate.yml: the tier comes from the labels and the changed files" t_gate_tier
run_test "gate.yml: a nightly with no engine input changed since the last one skips" t_gate_nightly_skip
run_test "gate.yml: the pin step rejects bad pins" t_gate_pin
run_test "gate.yml: the engine version comes from UPSTREAM's tag" t_gate_engine_version
run_test "gate.yml: an unrelated label does not cancel the gate" t_gate_concurrency
run_test "gate.yml: shard inputs survive a rerun of failed shards" t_gate_shard_inputs
run_test "gate.yml: the pin job checks the pin against yurt" t_gate_pin_on_yurt
run_test "gate.yml: the shards' counts must sum to the floors" t_gate_floor
run_test "gate.yml: a lane log without one verified line fails its shard" t_gate_count_bad_log
run_test "gate.yml: count artifacts survive a rerun of failed shards" t_gate_count_artifacts
run_test "gate.yml: logs carry the pin and the build manifest" t_gate_provenance
finish
