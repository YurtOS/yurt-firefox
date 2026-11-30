#!/usr/bin/env bash
# Tests for scripts/accept-gate.sh: the sum and parse logic over fixture result
# files (missing, duplicate, extra, mismatched, malformed and 0-test chunks, a
# sum under the floor). No build, no network.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

GATE="$ROOT/scripts/accept-gate.sh"
PIN=0123456789abcdef0123456789abcdef01234567
ENG=$(printf 'e%.0s' $(seq 64))
BASE=$(mktemp -d)
BASE=$(cd "$BASE" && pwd -P)
trap 'rm -rf "$BASE"' EXIT

# The lanes have different chunk counts (the aot lane's tests take far longer).
# The floors of the repository, split into those chunks, sum to the floor.
NA=6
NI=2
AOT_F=$(sed -n 's/^aot_verified=//p' "$ROOT/baseline/jit-floor.txt")
INT_F=$(sed -n 's/^interpreter_verified=//p' "$ROOT/baseline/jit-floor.txt")

# split <total> <n> <i>: the i-th of n parts of total (the last takes the rest).
part() {
  local q=$(($1 / $2))
  if [ "$3" -eq "$2" ]; then echo $(($1 - q * ($2 - 1))); else echo "$q"; fi
}

# put <lane> <chunk> <verified> [key=value overrides...]: result dir R/<lane>-<chunk>.
put() {
  local lane=$1 c=$2 v=$3 dir n=$NA
  shift 3
  [ "$lane" = aot ] || n=$NI
  dir=$R/accept-result-1-$lane-$c
  mkdir -p "$dir"
  printf 'lane=%s\nchunk=%s\ntotal_chunks=%s\nverified=%s\npin=%s\nengine_sha256=%s\n' "$lane" "$c" "$n" "$v" "$PIN" "$ENG" >"$dir/result.txt"
  local kv
  for kv in "$@"; do
    # key=value replaces the line; key= deletes it; +line appends one.
    case $kv in
      +*) printf '%s\n' "${kv#+}" >>"$dir/result.txt" ;;
      *=) sed -i.bak "/^${kv%=}=/d" "$dir/result.txt"; rm -f "$dir/result.txt.bak" ;;
      *) sed -i.bak "s/^${kv%%=*}=.*/$kv/" "$dir/result.txt"; rm -f "$dir/result.txt.bak" ;;
    esac
  done
}

# good: all results (NA aot, NI interpreter), summing exactly to the floors.
good() {
  R=$(mktemp -d "$BASE/r.XXXXXX")
  local c
  for ((c = 1; c <= NA; c++)); do put aot "$c" "$(part "$AOT_F" "$NA" "$c")"; done
  for ((c = 1; c <= NI; c++)); do put interpreter "$c" "$(part "$INT_F" "$NI" "$c")"; done
}

run_gate() {
  RC=0
  OUT=$(env -u GITHUB_OUTPUT "$GATE" --results "$R" --pin "$PIN" --aot-chunks "$NA" --interpreter-chunks "$NI" "$@" 2>&1) || RC=$?
}

# refused <text>: exit 1 and the message names <text>.
refused() {
  assert_eq 1 "$RC" "$OUT"
  case $OUT in *"$1"*) ;; *) echo "output lacks '$1': $OUT" >&2; return 1 ;; esac
}

accepts_a_complete_set() {
  good
  run_gate
  assert_eq 0 "$RC" "$OUT"
  case $OUT in *"aot: $AOT_F verified (floor $AOT_F); interpreter: $INT_F verified (floor $INT_F)"*) ;; *) echo "sums not reported: $OUT" >&2; return 1 ;; esac
  # More than the floor passes; the outputs carry the digest and the sums.
  put aot "$NA" "$(($(part "$AOT_F" "$NA" "$NA") + 7))"
  RC=0
  OUT=$(GITHUB_OUTPUT="$R.out" "$GATE" --results "$R" --pin "$PIN" --aot-chunks "$NA" --interpreter-chunks "$NI" 2>&1) || RC=$?
  assert_eq 0 "$RC" "$OUT"
  assert_eq "engine_sha256=$ENG
aot_verified=$((AOT_F + 7))
interpreter_verified=$INT_F" "$(cat "$R.out")" "outputs"
}

sum_under_the_floor_fails() {
  good
  put aot 2 "$(($(part "$AOT_F" "$NA" 2) - 1))"
  run_gate
  refused "aot: $((AOT_F - 1)) verified over $NA chunks is below the floor aot_verified=$AOT_F"
  good
  put interpreter "$NI" "$(($(part "$INT_F" "$NI" "$NI") - 1))"
  run_gate
  refused "interpreter: $((INT_F - 1)) verified"
}

missing_or_extra_chunk_fails() {
  good
  rm -rf "$R/accept-result-1-aot-3"
  run_gate
  refused "$((NA + NI - 1)) result artifacts, want $((NA + NI))"
  # A missing chunk made up by a duplicate of another keeps the count.
  put aot 1 "$(part "$AOT_F" "$NA" 3)" chunk=1
  mkdir -p "$R/accept-result-1-aot-3"
  cp "$R/accept-result-1-aot-1/result.txt" "$R/accept-result-1-aot-3/result.txt"
  run_gate
  refused "duplicate result for aot chunk 1"
  # One result more than the matrix has.
  good
  put aot "$((NA + 1))" 100
  run_gate
  refused "$((NA + NI + 1)) result artifacts, want $((NA + NI))"
  # Interpreter chunk 3 is one past that lane's count although aot has 6.
  good
  put interpreter 3 100
  run_gate
  refused "$((NA + NI + 1)) result artifacts, want $((NA + NI))"
  # An interpreter chunk 3 standing in for a missing aot chunk (count right,
  # lane count wrong): refused for its own lane's count.
  good
  rm -rf "$R/accept-result-1-aot-3"
  put interpreter 3 100 total_chunks=$NA
  run_gate
  refused "interpreter chunk '3' is not in 1..$NI"
  # One lane's chunk reported under the other lane's name: aot 1 twice, no interpreter 1.
  good
  put interpreter 1 "$(part "$INT_F" "$NI" 1)" lane=aot
  run_gate
  refused "aot total_chunks $NI, want $NA"
  # The same with the right total: the duplicate is what is caught.
  good
  put interpreter 1 "$(part "$INT_F" "$NI" 1)" lane=aot total_chunks=$NA
  run_gate
  refused "duplicate result for aot chunk 1"
  # No results at all.
  R=$(mktemp -d "$BASE/r.XXXXXX")
  run_gate
  refused "0 result artifacts"
}

stray_files_fail() {
  good
  echo x >"$R/stray.txt"
  run_gate
  refused "is not a result directory"
  good
  echo x >"$R/accept-result-1-aot-1/extra.log"
  run_gate
  refused "must hold exactly result.txt"
  good
  rm "$R/accept-result-1-aot-1/result.txt"
  mkdir "$R/accept-result-1-aot-1/result.txt"
  run_gate
  refused "must hold exactly result.txt"
}

mismatched_pin_or_digest_fails() {
  good
  put aot 3 "$(part "$AOT_F" "$NA" 3)" pin=1111111111111111111111111111111111111111
  run_gate
  refused "is not this commit's NIGHTMONKEY_PIN"
  good
  put interpreter 2 "$(part "$INT_F" "$NI" 2)" "engine_sha256=$(printf 'f%.0s' $(seq 64))"
  run_gate
  refused "differs from $ENG"
  good
  put interpreter 2 "$(part "$INT_F" "$NI" 2)" engine_sha256=abc
  run_gate
  refused "engine_sha256 is not a sha256"
}

zero_test_chunk_fails() {
  local v
  for v in 0 00 ''; do
    good
    put aot 2 "$v"
    run_gate
    [ "$RC" = 1 ] || { echo "verified '$v' accepted: $OUT" >&2; return 1; }
  done
  good
  put aot 2 0
  run_gate
  refused "ran no tests"
}

malformed_result_fails() {
  local kv
  for kv in "verified=12x" "verified=-5" "verified=1000000000" "lane=jit" "chunk=7" "chunk=0" "chunk=01" "total_chunks=8" "total_chunks=2" "+extra=1" "+verified=5" "+# note" "lane=" "pin=" "verified="; do
    good
    put aot 2 "$(part "$AOT_F" "$NA" 2)" "$kv"
    run_gate
    [ "$RC" = 1 ] || { echo "result with '$kv' accepted: $OUT" >&2; return 1; }
  done
  # A CRLF line is not a number.
  good
  printf 'lane=aot\r\nchunk=2\r\ntotal_chunks=6\r\nverified=5\r\npin=%s\r\nengine_sha256=%s\r\n' "$PIN" "$ENG" >"$R/accept-result-1-aot-2/result.txt"
  run_gate
  assert_eq 1 "$RC" "$OUT"
}

usage_and_floor_file() {
  good
  RC=0; OUT=$("$GATE" --results "$R" 2>&1) || RC=$?
  assert_eq 2 "$RC" "$OUT"
  RC=0; OUT=$("$GATE" --results "$R" --pin abc --aot-chunks "$NA" --interpreter-chunks "$NI" 2>&1) || RC=$?
  assert_eq 2 "$RC" "$OUT"
  RC=0; OUT=$("$GATE" --results "$R" --pin "$PIN" --aot-chunks 0 --interpreter-chunks "$NI" 2>&1) || RC=$?
  assert_eq 2 "$RC" "$OUT"
  RC=0; OUT=$("$GATE" --results "$R" --pin "$PIN" --aot-chunks "$NA" 2>&1) || RC=$?
  assert_eq 2 "$RC" "$OUT"
  RC=0; OUT=$("$GATE" --results "$BASE/none" --pin "$PIN" --aot-chunks "$NA" --interpreter-chunks "$NI" 2>&1) || RC=$?
  assert_eq 2 "$RC" "$OUT"
  printf 'aot_verified=1\n' >"$BASE/floor1"
  run_gate --floors "$BASE/floor1"
  assert_eq 2 "$RC" "$OUT"
  printf 'aot_verified=1\ninterpreter_verified=x\n' >"$BASE/floor2"
  run_gate --floors "$BASE/floor2"
  assert_eq 2 "$RC" "$OUT"
  printf 'aot_verified=1\ninterpreter_verified=1\n' >"$BASE/floor3"
  run_gate --floors "$BASE/floor3"
  assert_eq 0 "$RC" "$OUT"
}

# Leading zeros in a floor do not change its value.
floor_with_leading_zeros() {
  good
  printf 'aot_verified=0%s\ninterpreter_verified=%s\n' "$AOT_F" "$INT_F" >"$BASE/floor4"
  run_gate --floors "$BASE/floor4"
  assert_eq 0 "$RC" "$OUT"
  printf 'aot_verified=%s\ninterpreter_verified=%s\n' "$((AOT_F + 1))" "$INT_F" >"$BASE/floor5"
  run_gate --floors "$BASE/floor5"
  refused "below the floor aot_verified=$((AOT_F + 1))"
}

run_test "a complete set passes" accepts_a_complete_set
run_test "a sum under the floor fails" sum_under_the_floor_fails
run_test "missing, duplicate and extra chunks fail" missing_or_extra_chunk_fails
run_test "stray files fail" stray_files_fail
run_test "a different pin or engine digest fails" mismatched_pin_or_digest_fails
run_test "a chunk with no tests fails" zero_test_chunk_fails
run_test "malformed results fail" malformed_result_fails
run_test "usage and the floor file" usage_and_floor_file
run_test "floors compare as integers" floor_with_leading_zeros
finish
