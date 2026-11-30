#!/usr/bin/env bash
# Tests for scripts/accept-engine.sh with stubbed cmake, NightMonkey
# scripts/ci-suite.sh and scripts/snapshot-roundtrip.sh in a tempdir (the
# execute-with-stubs style of t_gate_lanes in tests/test-workflows.sh). No
# build, no wasmtime, no network.
set -euo pipefail

unset PQ_YURT_REPO PQ_YURT_REF PQ_DOM_COUNT PQ_LISTS_DIR PQ_DIFF_REPO GITHUB_WORKSPACE NM_REPO
unset WASMTIME WASMTIME_FLAGS NIGHT_FIREFOX_TESTS

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# The repository's own floors (baseline/jit-floor.txt): these tests follow a floor
# update instead of pinning one Firefox version's numbers.
AOT_F=$(sed -n 's/^aot_verified=//p' "$ROOT/baseline/jit-floor.txt")
INT_F=$(sed -n 's/^interpreter_verified=//p' "$ROOT/baseline/jit-floor.txt")
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

ACCEPT="$ROOT/scripts/accept-engine.sh"

BASE=$(mktemp -d)
BASE=$(cd "$BASE" && pwd -P)
trap 'rm -rf "$BASE"' EXIT

# setup: a case directory D with
#   pkg/spidermonkey/          the extracted engine package
#   testsrc/js/src/...         the extracted test sources
#   tc/bin/clang{,++}, sysroot the toolchain
#   nm/                        NightMonkey: CMakeLists.txt and stub scripts
#   stubs/cmake                a cmake that "builds" nm/build/bin/*
#   root/baseline/jit-floor.txt (the real floors) as PQ_ROOT
#   home/                      $HOME (no .mozbuild)
#   runner/                    $RUNNER_TEMP
# Every stub appends one line to $D/calls. Stub behaviour is set with
# environment variables: STUB_CONFIGURE_RC, STUB_BUILD_RC, STUB_NO_SHELL, STUB_NO_INPROC,
# STUB_SNAP_RC, and per lane (AOT, INTERPRETER) STUB_<L>_RC, STUB_<L>_COUNT
# (default 20000), STUB_<L>_LINE=none|twice|nolog|nul|trailing (nolog: no log
# written; nul: a NUL byte before the line; trailing: text after "verified").
# NIGHT_*/SPIDERMONKEY_* variables seen by cmake and the lanes go to $D/envlog.
# write_upstream <tag>: a valid UPSTREAM (url, tag, 40-hex commit and tree) in the fixture root.
write_upstream() {
  printf 'url=https://h.test/r\ntag=%s\ncommit=%s\ntree=%s\n' "$1" \
    0123456789abcdef0123456789abcdef01234567 89abcdef0123456789abcdef0123456789abcdef >"$D/root/UPSTREAM"
}

setup() {
  D=$(mktemp -d "$BASE/case.XXXXXX")
  mkdir -p "$D/pkg/spidermonkey/include-private" "$D/testsrc/js/src/jit-test" "$D/tc/bin" "$D/sysroot" \
    "$D/nm/scripts" "$D/stubs" "$D/root/baseline" "$D/home" "$D/runner"
  echo '{}' >"$D/pkg/spidermonkey/include-private/js-build-config.json"
  echo '# jit_test.py' >"$D/testsrc/js/src/jit-test/jit_test.py"
  printf '#!/bin/sh\nexit 0\n' >"$D/tc/bin/clang"
  cp "$D/tc/bin/clang" "$D/tc/bin/clang++"
  chmod +x "$D/tc/bin/clang" "$D/tc/bin/clang++"
  echo 'project(nightmonkey)' >"$D/nm/CMakeLists.txt"
  cp "$ROOT/baseline/jit-floor.txt" "$D/root/baseline/jit-floor.txt"
  # A fixed UPSTREAM (not the repository's): the engine version the script
  # derives from it is part of the expected cmake call below.
  write_upstream FIREFOX_159_0_RELEASE
  : >"$D/calls"

  cat >"$D/stubs/cmake" <<'SH'
#!/bin/bash
# Like cmake for what matters here: a -D value wins over the build dir's
# CMakeCache.txt, which wins over the default (NIGHT_INPROCESS ON); the
# in-process lane binaries are built only when it is ON.
echo "cmake $* | cwd=$PWD" >>"$CALLS"
env | grep -E '^(NIGHT_|SPIDERMONKEY_)' | sort | sed 's/^/cmake-env: /' >>"$ENVLOG"
if [ "$1" = --build ]; then
  [ "${STUB_BUILD_RC:-0}" = 0 ] || exit "$STUB_BUILD_RC"
  mkdir -p "$2/bin"
  inproc=$(sed -n 's/^NIGHT_INPROCESS:BOOL=//p' "$2/CMakeCache.txt" 2>/dev/null)
  for f in nightmonkey js js-inproc wasm-jit-runner inproc-shell.sh; do
    case $f in js-inproc | wasm-jit-runner | inproc-shell.sh) [ "$inproc" = ON ] || continue ;; esac
    [ "$f" = inproc-shell.sh ] && [ -n "${STUB_NO_SHELL:-}" ] && continue
    [ "$f" = js-inproc ] && [ -n "${STUB_NO_INPROC:-}" ] && continue
    printf '#!/bin/sh\n# fresh\n' >"$2/bin/$f"; chmod +x "$2/bin/$f"
  done
  exit 0
fi
[ "${STUB_CONFIGURE_RC:-0}" = 0 ] || exit "$STUB_CONFIGURE_RC"
b= inproc=
while [ $# -gt 0 ]; do
  case $1 in -B) b=$2; shift ;; -DNIGHT_INPROCESS=*) inproc=${1#-DNIGHT_INPROCESS=} ;; esac
  shift
done
mkdir -p "$b"
[ -n "$inproc" ] || inproc=$(sed -n 's/^NIGHT_INPROCESS:BOOL=//p' "$b/CMakeCache.txt" 2>/dev/null)
echo "NIGHT_INPROCESS:BOOL=${inproc:-ON}" >"$b/CMakeCache.txt"
SH
  cat >"$D/nm/scripts/ci-suite.sh" <<'SH'
#!/bin/bash
# Stub of NightMonkey's ci-suite.sh <suite> <lane>: writes the lane log as the
# real one does (tee into $RUNNER_TEMP/nightmonkey-logs/<suite>-<lane>.log).
echo "ci-suite.sh $* | NIGHT_FIREFOX_TESTS=${NIGHT_FIREFOX_TESTS:-} | cwd=$PWD" >>"$CALLS"
env | grep -E '^(NIGHT_|SPIDERMONKEY_)' | grep -v '^NIGHT_FIREFOX_TESTS=' | sort | sed 's/^/lane-env: /' >>"$ENVLOG"
# The lane runs build/bin/inproc-shell.sh -> js-inproc under wasm-jit-runner.
for f in js-inproc wasm-jit-runner inproc-shell.sh; do
  grep -q fresh "build/bin/$f" 2>/dev/null || { echo "lane would run a stale build/bin/$f" >&2; exit 1; }
done
L=$(echo "$2" | tr '[:lower:]' '[:upper:]')
eval "rc=\${STUB_${L}_RC:-0} count=\${STUB_${L}_COUNT:-20000} line=\${STUB_${L}_LINE:-once}"
logs=${RUNNER_TEMP:?}/nightmonkey-logs
mkdir -p "$logs"
[ "$line" != nolog ] || exit "$rc"
{
  echo "TEST-PASS | basic/simple.js | Success"
  case $line in
    once) echo "night: jit: $count passing execution results verified" ;;
    twice) echo "night: jit: $count passing execution results verified"
      echo "night: jit: $count passing execution results verified" ;;
    nul) printf 'binary\0junk\n'; echo "night: jit: $count passing execution results verified" ;;
    trailing) echo "night: jit: $count passing execution results verified (partial)" ;;
  esac
} | tee "$logs/$1-$2.log"
exit "$rc"
SH
  cat >"$D/nm/scripts/snapshot-roundtrip.sh" <<'SH'
#!/bin/bash
echo "snapshot-roundtrip.sh $* | WASMTIME_FLAGS=${WASMTIME_FLAGS:-} | cwd=$PWD" >>"$CALLS"
exit "${STUB_SNAP_RC:-0}"
SH
  chmod +x "$D/stubs/cmake" "$D/nm/scripts/ci-suite.sh" "$D/nm/scripts/snapshot-roundtrip.sh"
}

# run_accept [VAR=value...] [-- args...]: run accept-engine.sh with the stubs
# (default arguments unless args follow --); sets OUT and RC.
run_accept() {
  local envs=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do envs+=("$1"); shift; done
  [ $# -eq 0 ] || shift
  if [ $# -eq 0 ]; then
    set -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" --nightmonkey "$D/nm"
  fi
  RC=0
  OUT=$(cd "$BASE" && env PATH="$D/stubs:$PATH" HOME="$D/home" RUNNER_TEMP="$D/runner" CALLS="$D/calls" \
    ENVLOG="$D/envlog" PQ_ROOT="$D/root" ${envs[@]+"${envs[@]}"} "$ACCEPT" "$@" 2>&1) || RC=$?
}

# expect_fail <rc> <text>: exit <rc> and the output contains <text>.
expect_fail() {
  assert_eq "$1" "$RC" "$OUT"
  case $OUT in *"$2"*) ;; *) echo "output lacks '$2': $OUT" >&2; return 1 ;; esac
}

# called <pattern>: some recorded call matches the grep -E pattern.
called() { grep -Eq "$1" "$D/calls"; }

all_green_runs_every_step_in_order() {
  setup
  run_accept
  assert_eq 0 "$RC" "$OUT"
  local want
  want="cmake -S $D/nm -B $D/nm/build -DSPIDERMONKEY_DIST=$D/pkg/spidermonkey -DNIGHT_TOOLCHAIN_ROOT=$D/tc -DNIGHT_SYSROOT=$D/sysroot -DNIGHT_INPROCESS=ON -DNIGHT_INPROC_HOST=runner -DNIGHT_DEBUG=OFF -DNIGHT_ENGINE_VERSION=ff159 | cwd=$D/nm
cmake --build $D/nm/build | cwd=$D/nm
snapshot-roundtrip.sh $D/nm/build | WASMTIME_FLAGS= | cwd=$D/nm
ci-suite.sh jit aot | NIGHT_FIREFOX_TESTS=$D/testsrc | cwd=$D/nm
ci-suite.sh jit interpreter | NIGHT_FIREFOX_TESTS=$D/testsrc | cwd=$D/nm"
  assert_eq "$want" "$(cat "$D/calls")" "calls"
  case $OUT in *"aot: 20000 verified (floor $AOT_F)"*"interpreter: 20000 verified (floor $INT_F)"*) ;;
    *) echo "counts not reported: $OUT" >&2; return 1 ;; esac
  [ -f "$D/runner/nightmonkey-logs/jit-aot.log" ] && [ -f "$D/runner/nightmonkey-logs/jit-interpreter.log" ]
}

configure_failure_fails() {
  setup
  run_accept STUB_CONFIGURE_RC=1
  expect_fail 1 "FAIL at build: cmake configure"
  ! called '^(ci-suite|snapshot)' || { echo "ran past a failed configure" >&2; return 1; }
}

build_failure_fails() {
  setup
  run_accept STUB_BUILD_RC=2
  expect_fail 1 "FAIL at build: cmake --build"
  ! called '^(ci-suite|snapshot)' || { echo "ran past a failed build" >&2; return 1; }
  setup
  run_accept STUB_NO_SHELL=1
  expect_fail 1 "FAIL at build: missing $D/nm/build/bin/inproc-shell.sh"
  setup
  run_accept STUB_NO_INPROC=1
  expect_fail 1 "FAIL at build: missing $D/nm/build/bin/js-inproc"
}

aot_lane_failure_fails() {
  setup
  run_accept STUB_AOT_RC=1
  expect_fail 1 "FAIL at jit aot"
  ! called '^ci-suite.sh jit interpreter' || { echo "ran interpreter after aot failed" >&2; return 1; }
}

interpreter_lane_failure_fails() {
  setup
  run_accept STUB_INTERPRETER_RC=1
  expect_fail 1 "FAIL at jit interpreter"
}

# Exactly at the floor passes; one below fails, for each lane.
floor_comparison() {
  setup
  run_accept STUB_AOT_COUNT=$AOT_F STUB_INTERPRETER_COUNT=$INT_F
  assert_eq 0 "$RC" "$OUT"
  setup
  run_accept STUB_AOT_COUNT=$((AOT_F - 1))
  expect_fail 1 "FAIL at jit aot: $((AOT_F - 1)) verified is below the floor aot_verified=$AOT_F"
  setup
  run_accept STUB_INTERPRETER_COUNT=$((INT_F - 1))
  expect_fail 1 "FAIL at jit interpreter: $((INT_F - 1)) verified is below the floor interpreter_verified=$INT_F"
  # Counts with fewer and more digits than the floor.
  setup
  run_accept STUB_AOT_COUNT=9999
  expect_fail 1 "FAIL at jit aot: 9999 verified is below the floor aot_verified=$AOT_F"
  setup
  run_accept STUB_AOT_COUNT=100000 STUB_INTERPRETER_COUNT=100000
  assert_eq 0 "$RC" "$OUT"
}

# A lane log without the verified line, or with two, never passes, even when
# the lane exits 0; a stale log from an earlier run is not read.
verified_line_required() {
  setup
  run_accept STUB_AOT_LINE=none
  expect_fail 1 "FAIL at jit aot: no 'night: jit: N passing execution results verified' line"
  setup
  run_accept STUB_INTERPRETER_LINE=twice
  expect_fail 1 "FAIL at jit interpreter: 2 'night: jit: N passing execution results verified' lines"
  setup
  run_accept STUB_AOT_LINE=trailing
  expect_fail 1 "FAIL at jit aot: no 'night: jit: N passing execution results verified' line"
  setup
  run_accept STUB_AOT_COUNT=12x
  expect_fail 1 "FAIL at jit aot: no 'night: jit: N passing execution results verified' line"
  setup
  run_accept STUB_AOT_LINE=nul
  expect_fail 1 "FAIL at jit aot: $D/runner/nightmonkey-logs/jit-aot.log contains NUL bytes"
  setup
  mkdir -p "$D/runner/nightmonkey-logs"
  echo "night: jit: 99999 passing execution results verified" >"$D/runner/nightmonkey-logs/jit-aot.log"
  run_accept STUB_AOT_LINE=nolog
  expect_fail 1 "FAIL at jit aot: no lane log $D/runner/nightmonkey-logs/jit-aot.log"
}

snapshot_failure_fails() {
  local rc
  for rc in 1 2; do
    setup
    run_accept STUB_SNAP_RC=$rc
    expect_fail 1 "FAIL at snapshot: scripts/snapshot-roundtrip.sh exited $rc"
    ! called '^ci-suite' || { echo "ran lanes after the snapshot failed" >&2; return 1; }
  done
  # Exit 2 is snapshot-roundtrip.sh's missing prerequisite (e.g. no wasmtime).
  case $OUT in *"missing prerequisite"*) ;; *) echo "exit 2 not reported as a prerequisite: $OUT" >&2; return 1 ;; esac
}

snapshot_gets_wasmtime_flags() {
  setup
  run_accept "WASMTIME_FLAGS=-W unknown-imports-trap"
  assert_eq 0 "$RC" "$OUT"
  called "^snapshot-roundtrip.sh $D/nm/build \\| WASMTIME_FLAGS=-W unknown-imports-trap "
}

clean_runner_required_when_asked() {
  setup
  mkdir -p "$D/home/.mozbuild"
  run_accept -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" --require-clean-runner
  expect_fail 1 "FAIL at clean-runner: $D/home/.mozbuild exists"
  [ ! -s "$D/calls" ] || { echo "ran steps on an unclean runner" >&2; return 1; }
  setup
  ln -s "$D/nowhere" "$D/home/.mozbuild"
  run_accept -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" --require-clean-runner
  expect_fail 1 "FAIL at clean-runner: $D/home/.mozbuild exists"
  # Without the flag a developer's ~/.mozbuild is fine.
  setup
  mkdir -p "$D/home/.mozbuild"
  run_accept
  assert_eq 0 "$RC" "$OUT"
  # With the flag and no ~/.mozbuild it passes.
  setup
  run_accept -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" --require-clean-runner
  assert_eq 0 "$RC" "$OUT"
}

# floor_case <file content> <message>: the floor file is refused (exit 2)
# before anything runs.
floor_case() {
  setup
  printf '%b' "$1" >"$D/root/baseline/jit-floor.txt"
  run_accept
  expect_fail 2 "$2"
  [ ! -s "$D/calls" ] || { echo "ran steps with a bad floor file" >&2; return 1; }
}

floor_file_checked() {
  setup
  rm "$D/root/baseline/jit-floor.txt"
  run_accept
  expect_fail 2 "baseline/jit-floor.txt: missing"
  [ ! -s "$D/calls" ]
  floor_case 'aot_verified=12307\n' "baseline/jit-floor.txt: interpreter_verified is not set"
  floor_case 'aot_verified=12307\ninterpreter_verified=12494\nextra=1\n' "baseline/jit-floor.txt: line 3: unknown key extra"
  floor_case 'aot_verified=12307\naot_verified=1\ninterpreter_verified=12494\n' "baseline/jit-floor.txt: line 2: duplicate key aot_verified"
  floor_case 'aot_verified=12307\ninterpreter_verified=lots\n' "baseline/jit-floor.txt: line 2: interpreter_verified must be a non-negative integer"
  floor_case 'aot_verified=12307\ninterpreter_verified=\n' "baseline/jit-floor.txt: line 2: interpreter_verified must be a non-negative integer"
  floor_case 'aot_verified 12307\ninterpreter_verified=12494\n' "baseline/jit-floor.txt: line 1: not key=value"
  # Comments (also indented) and blank lines are fine.
  setup
  printf '# c\n\naot_verified=12307\n  # d\ninterpreter_verified=12494\n' >"$D/root/baseline/jit-floor.txt"
  run_accept
  assert_eq 0 "$RC" "$OUT"
}

usage_and_prerequisites() {
  local good
  setup
  RC=0; OUT=$("$ACCEPT" 2>&1) || RC=$?
  assert_eq 2 "$RC" "no args: $OUT"
  run_accept -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot"
  expect_fail 2 "--nightmonkey"
  run_accept -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" --bogus
  expect_fail 2 "unknown argument: --bogus"
  run_accept -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" --nightmonkey
  expect_fail 2 "--nightmonkey needs a value"
  good="--testsrc $D/testsrc --toolchain $D/tc --sysroot $D/sysroot --nightmonkey $D/nm"
  # shellcheck disable=SC2086 # $good is word-split on purpose (no spaces in BASE)
  {
    run_accept -- --package "$D/testsrc" $good; expect_fail 2 "spidermonkey/include-private/js-build-config.json"
  }
  run_accept -- --package "$D/pkg" --testsrc "$D/pkg" --toolchain "$D/tc" --sysroot "$D/sysroot" --nightmonkey "$D/nm"
  expect_fail 2 "js/src/jit-test/jit_test.py"
  run_accept -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/sysroot" --sysroot "$D/sysroot" --nightmonkey "$D/nm"
  expect_fail 2 "bin/clang"
  run_accept -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/none" --nightmonkey "$D/nm"
  expect_fail 2 "$D/none"
  rm "$D/nm/scripts/snapshot-roundtrip.sh"
  run_accept
  expect_fail 2 "scripts/snapshot-roundtrip.sh"
  [ ! -s "$D/calls" ] || { echo "ran steps with a missing prerequisite" >&2; return 1; }
}

missing_cmake_is_a_prerequisite() {
  setup
  local d=$BASE/nocmake.$$ t
  mkdir -p "$d"
  for t in bash env dirname mktemp rm mkdir cat grep sed tr tee python3; do
    ln -s "$(command -v "$t")" "$d/$t" 2>/dev/null || true
  done
  RC=0
  OUT=$(cd "$BASE" && env PATH="$d" HOME="$D/home" RUNNER_TEMP="$D/runner" CALLS="$D/calls" PQ_ROOT="$D/root" \
    "$d/bash" "$ACCEPT" --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" 2>&1) || RC=$?
  expect_fail 2 "cmake not found"
}

# Without RUNNER_TEMP (a developer machine) the lanes still get one, and its
# logs are the ones parsed.
runner_temp_defaulted() {
  setup
  RC=0
  OUT=$(cd "$BASE" && env -u RUNNER_TEMP PATH="$D/stubs:$PATH" HOME="$D/home" CALLS="$D/calls" ENVLOG="$D/envlog" PQ_ROOT="$D/root" \
    "$ACCEPT" --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" 2>&1) || RC=$?
  assert_eq 0 "$RC" "$OUT"
  case $OUT in *"aot: 20000 verified"*) ;; *) echo "no count: $OUT" >&2; return 1 ;; esac
}

# Inherited overrides that redirect what is built or run (NightMonkey's
# inproc-shell.sh honours NIGHT_WASM_SHELL, NIGHT_RUNNER, NIGHT_CACHE_DIR,
# NIGHT_INPROCESS_OFF, NIGHT_OPTIONS) never reach cmake or the lanes; the
# lanes get a fresh NIGHT_CACHE_DIR under RUNNER_TEMP. WASMTIME* pass through.
inherited_overrides_cleared() {
  setup
  run_accept NIGHT_WASM_SHELL=/old/js-inproc NIGHT_RUNNER=/old/wasm-jit-runner NIGHT_CACHE_DIR=/old/cache \
    NIGHT_INPROCESS_OFF=1 NIGHT_OPTIONS=--pipeline NIGHT_PAD_SEED=7 NIGHT_TEST_DUMP=/old/dump \
    NIGHT_INPROC_STRICT=0 SPIDERMONKEY_DIST=/old/dist NIGHT_FIREFOX_TESTS=/old/tests WASMTIME_FLAGS=-Wx
  assert_eq 0 "$RC" "$OUT"
  if grep -E '^(cmake-env|lane-env): ' "$D/envlog" | grep -v "^lane-env: NIGHT_CACHE_DIR=$D/runner/nightmonkey-wjr-cache$"; then
    echo "an inherited override reached cmake or a lane" >&2; return 1
  fi
  [ "$(grep -c "^lane-env: NIGHT_CACHE_DIR=$D/runner/nightmonkey-wjr-cache$" "$D/envlog")" = 2 ] ||
    { echo "lanes did not get the fresh cache dir: $(cat "$D/envlog")" >&2; return 1; }
  called "^ci-suite.sh jit aot \\| NIGHT_FIREFOX_TESTS=$D/testsrc "
  called "^snapshot-roundtrip.sh $D/nm/build \\| WASMTIME_FLAGS=-Wx "
}

# A reused build dir whose cache turned the in-process lane off (and holds old
# lane binaries) is reconfigured with it on, so the lanes run fresh binaries.
stale_build_dir_reconfigured() {
  setup
  mkdir -p "$D/nm/build/bin"
  echo "NIGHT_INPROCESS:BOOL=OFF" >"$D/nm/build/CMakeCache.txt"
  local f
  for f in js-inproc wasm-jit-runner inproc-shell.sh; do
    printf '#!/bin/sh\n# old\n' >"$D/nm/build/bin/$f"; chmod +x "$D/nm/build/bin/$f"
  done
  run_accept
  assert_eq 0 "$RC" "$OUT"
}

# A relative RUNNER_TEMP is resolved before the lanes (they run inside the
# NightMonkey checkout).
relative_runner_temp() {
  setup
  run_accept RUNNER_TEMP=rel-runner.$$
  assert_eq 0 "$RC" "$OUT"
  [ -f "$BASE/rel-runner.$$/nightmonkey-logs/jit-aot.log" ]
  [ ! -e "$D/nm/rel-runner.$$" ] || { echo "logs written relative to the checkout" >&2; return 1; }
}

# Without RUNNER_TEMP, a failing run keeps its temporary logs and says where.
default_runner_temp_kept_on_failure() {
  setup
  RC=0
  OUT=$(cd "$BASE" && env -u RUNNER_TEMP PATH="$D/stubs:$PATH" HOME="$D/home" CALLS="$D/calls" ENVLOG="$D/envlog" \
    PQ_ROOT="$D/root" STUB_AOT_RC=1 "$ACCEPT" --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" \
    --sysroot "$D/sysroot" --nightmonkey "$D/nm" 2>&1) || RC=$?
  assert_eq 1 "$RC" "$OUT"
  local kept
  kept=$(printf '%s\n' "$OUT" | sed -n 's/^accept-engine: logs kept in \(.*\)$/\1/p')
  [ -n "$kept" ] && [ -f "$kept/nightmonkey-logs/jit-aot.log" ] || { echo "logs not kept: $OUT" >&2; return 1; }
  rm -rf "$kept"
}

# The NightMonkey engine version comes from UPSTREAM's tag and is forced with -D;
# a tag it cannot read stops the run before any cmake call.
engine_version_from_upstream() {
  local pair tag want
  for pair in FIREFOX_147_0_4_RELEASE:ff147 FIREFOX_160_0_RELEASE:ff160 FIREFOX_159_0_BUILD1:ff159; do
    tag=${pair%%:*}; want=${pair#*:}
    setup
    write_upstream "$tag"
    run_accept
    assert_eq 0 "$RC" "$tag: $OUT"
    called "^cmake -S .* -DNIGHT_ENGINE_VERSION=$want \\| cwd=" || { echo "$tag: no -DNIGHT_ENGINE_VERSION=$want" >&2; return 1; }
  done
  local bad
  # Tags the derivation refuses (a valid file, an unusable tag) ...
  for bad in V1 FIREFOX__RELEASE FIREFOX_x_RELEASE nightly; do
    setup
    write_upstream "$bad"
    run_accept
    expect_fail 1 "FAIL at build: cannot derive NightMonkey's engine version"
    ! called '^cmake ' || { echo "cmake ran for tag '$bad'" >&2; return 1; }
  done
  # ... and files with no tag at all.
  for bad in 'url=only' 'tag=' ''; do
    setup
    printf '%s\n' "$bad" >"$D/root/UPSTREAM"
    run_accept
    expect_fail 1 "FAIL at build: cannot derive NightMonkey's engine version"
    ! called '^cmake ' || { echo "cmake ran for UPSTREAM '$bad'" >&2; return 1; }
  done
  # A CRLF file and a last line without a newline are read like pq_read_pin does.
  setup
  printf 'url=x\r\ntag=FIREFOX_159_0_RELEASE' >"$D/root/UPSTREAM"
  run_accept
  assert_eq 0 "$RC" "$OUT"
  called "^cmake -S .* -DNIGHT_ENGINE_VERSION=ff159 \\| cwd=" || { echo "CRLF/no-newline file not read" >&2; return 1; }
  # A CRLF tag line with no suffix after the major is read like pq_read_pin does.
  setup
  printf 'url=x\r\ntag=FIREFOX_159\r\n' >"$D/root/UPSTREAM"
  run_accept
  assert_eq 0 "$RC" "$OUT"
  called "^cmake -S .* -DNIGHT_ENGINE_VERSION=ff159 \\| cwd=" || { echo "CRLF tag without suffix not read" >&2; return 1; }
  # The effective (last) tag is the one validated: a good tag followed by a bad or empty one is refused.
  for bad in V1 ''; do
    setup
    printf 'url=https://h.test/r\ntag=FIREFOX_159_0_RELEASE\ntag=%s\ncommit=%s\ntree=%s\n' "$bad" \
      0123456789abcdef0123456789abcdef01234567 89abcdef0123456789abcdef0123456789abcdef >"$D/root/UPSTREAM"
    run_accept
    expect_fail 1 "FAIL at build: cannot derive NightMonkey's engine version"
    ! called '^cmake ' || { echo "cmake ran for a later bad tag '$bad'" >&2; return 1; }
  done
  # The last tag= line wins, as for pq_read_pin everywhere else.
  setup
  printf 'url=https://h.test/r\ntag=FIREFOX_147_0_4_RELEASE\ntag=FIREFOX_159_0_RELEASE\ncommit=%s\ntree=%s\n' \
    0123456789abcdef0123456789abcdef01234567 89abcdef0123456789abcdef0123456789abcdef >"$D/root/UPSTREAM"
  run_accept
  assert_eq 0 "$RC" "$OUT"
  called "^cmake -S .* -DNIGHT_ENGINE_VERSION=ff159 \\| cwd=" || { echo "last tag line did not win" >&2; return 1; }
  setup; rm "$D/root/UPSTREAM"
  run_accept
  expect_fail 1 "FAIL at build: cannot derive NightMonkey's engine version"
}

# One lane and one chunk: only that lane runs, with the chunk arguments after
# --; a chunk is far below the lane's floor and passes; the result file holds
# the chunk.
chunked_lane_run() {
  setup
  run_accept STUB_AOT_COUNT=3100 -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" --lane aot --total-chunks 4 --this-chunk 1 --result "$D/result.txt"
  assert_eq 0 "$RC" "$OUT"
  assert_eq "ci-suite.sh jit aot -- --total-chunks=4 --this-chunk=1 | NIGHT_FIREFOX_TESTS=$D/testsrc | cwd=$D/nm" \
    "$(grep '^ci-suite' "$D/calls")" "ci-suite call"
  called '^snapshot-roundtrip.sh' || { echo "no snapshot in a chunk" >&2; return 1; }
  assert_eq "lane=aot
chunk=1
total_chunks=4
verified=3100" "$(cat "$D/result.txt")" "result file"
  # Unchunked, one lane: chunk=1 of 1, the floor applies.
  setup
  run_accept -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" --lane interpreter --result "$D/result.txt"
  assert_eq 0 "$RC" "$OUT"
  assert_eq "ci-suite.sh jit interpreter | NIGHT_FIREFOX_TESTS=$D/testsrc | cwd=$D/nm" "$(grep '^ci-suite' "$D/calls")" "ci-suite call"
  assert_eq "lane=interpreter
chunk=1
total_chunks=1
verified=20000" "$(cat "$D/result.txt")" "result file"
  setup
  run_accept STUB_AOT_COUNT=$((AOT_F - 1)) -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" --lane aot
  expect_fail 1 "below the floor aot_verified=$AOT_F"
  # Both lanes, chunked: each lane's chunk, in order.
  setup
  run_accept -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" --total-chunks 2 --this-chunk 2
  assert_eq 0 "$RC" "$OUT"
  assert_eq "ci-suite.sh jit aot -- --total-chunks=2 --this-chunk=2 | NIGHT_FIREFOX_TESTS=$D/testsrc | cwd=$D/nm
ci-suite.sh jit interpreter -- --total-chunks=2 --this-chunk=2 | NIGHT_FIREFOX_TESTS=$D/testsrc | cwd=$D/nm" "$(grep '^ci-suite' "$D/calls")" "calls"
}

# A chunk that ran no tests fails (the suite's own check refuses it too, and no
# result is written).
chunk_with_no_tests_fails() {
  setup
  run_accept STUB_AOT_COUNT=0 -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" --lane aot --total-chunks 4 --this-chunk 4 --result "$D/result.txt"
  expect_fail 1 "FAIL at jit aot: chunk 4/4 verified 0 tests"
  [ ! -e "$D/result.txt" ] || { echo "result written for a 0-test chunk" >&2; return 1; }
  setup
  run_accept STUB_AOT_RC=1 -- --package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" \
    --nightmonkey "$D/nm" --lane aot --total-chunks 4 --this-chunk 4 --result "$D/result.txt"
  expect_fail 1 "FAIL at jit aot"
  [ ! -e "$D/result.txt" ] || { echo "result written for a failed chunk" >&2; return 1; }
}

# The lane and chunk arguments are validated before anything runs.
chunk_arguments_validated() {
  local base a
  setup
  base=(--package "$D/pkg" --testsrc "$D/testsrc" --toolchain "$D/tc" --sysroot "$D/sysroot" --nightmonkey "$D/nm")
  for a in "--lane both" "--lane" "--total-chunks 4" "--this-chunk 1" "--total-chunks 4 --this-chunk 5" \
    "--total-chunks 4 --this-chunk 0" "--total-chunks 0 --this-chunk 1" "--total-chunks x --this-chunk 1" \
    "--total-chunks 4 --this-chunk 01" "--result $D/r.txt" "--lane aot --result $D/nodir/r.txt" "--lane all --result $D/r.txt"; do
    # shellcheck disable=SC2086
    run_accept -- "${base[@]}" $a
    assert_eq 2 "$RC" "'$a': $OUT"
    [ ! -s "$D/calls" ] || { echo "'$a' ran something" >&2; return 1; }
  done
  run_accept -- "${base[@]}" --lane all --total-chunks 4 --this-chunk 4
  assert_eq 0 "$RC" "$OUT"
}


run_test "all green runs every step in order" all_green_runs_every_step_in_order
run_test "configure failure fails" configure_failure_fails
run_test "build failure fails" build_failure_fails
run_test "aot lane failure fails" aot_lane_failure_fails
run_test "interpreter lane failure fails" interpreter_lane_failure_fails
run_test "floor comparison (>=)" floor_comparison
run_test "engine version comes from UPSTREAM's tag" engine_version_from_upstream
run_test "verified line required" verified_line_required
run_test "snapshot failure fails" snapshot_failure_fails
run_test "snapshot gets WASMTIME_FLAGS" snapshot_gets_wasmtime_flags
run_test "clean runner required when asked" clean_runner_required_when_asked
run_test "floor file checked" floor_file_checked
run_test "usage and prerequisites" usage_and_prerequisites
run_test "missing cmake is a prerequisite" missing_cmake_is_a_prerequisite
run_test "one lane, one chunk" chunked_lane_run
run_test "a chunk with no tests fails" chunk_with_no_tests_fails
run_test "lane and chunk arguments validated" chunk_arguments_validated
run_test "RUNNER_TEMP defaulted" runner_temp_defaulted
run_test "inherited overrides cleared" inherited_overrides_cleared
run_test "stale build dir reconfigured" stale_build_dir_reconfigured
run_test "relative RUNNER_TEMP" relative_runner_temp
run_test "default RUNNER_TEMP kept on failure" default_runner_temp_kept_on_failure
finish
