#!/usr/bin/env bash
# The verdict on sharded jit-test lanes: decide from the chunk jobs' result
# files whether the engine is accepted (release.yml, job accept-gate, and
# gate.yml, job jit-floor, whose chunks are its shards).
#
#   accept-gate.sh --results DIR --pin SHA --aot-chunks N --interpreter-chunks M [--floors FILE]
#
#   --results      DIR/<anything>/result.txt, one per chunk job (the downloaded
#                  accept-result or gate-count artifacts, one directory each)
#   --pin          the NIGHTMONKEY_PIN of this commit (40 hex)
#   --aot-chunks, --interpreter-chunks
#                  the number of chunks of each lane (the lanes differ: the aot
#                  lane's tests take far longer than the interpreter lane's)
#   --floors       default baseline/jit-floor.txt (PQ_ROOT overrides the root)
#
# Each result.txt holds exactly the lines lane=, chunk=, total_chunks=,
# verified=, pin=, engine_sha256= (each once; in a release,
# accept-engine.sh --result plus the workflow's pin and prepare's engine digest;
# in the gate, the shard's count step, with the digest of its shard inputs). The gate fails closed unless:
#   - there is exactly one result per (lane, chunk) for lane in aot, interpreter
#     and chunk 1..that lane's count, and nothing else (no extra directory or
#     file);
#   - every result parses strictly (lane, chunk <= total_chunks = its lane's N,
#     verified >= 1, pin = --pin, engine_sha256 a sha256);
#   - all results carry the same engine_sha256;
#   - each lane's sum of verified is >= its floor.
# The sum is the unsharded count because jit_test.py's chunks partition the
# sorted, excluded test list. Prints the per-lane sums and, with
# $GITHUB_OUTPUT, writes engine_sha256=, aot_verified= and interpreter_verified=.
# Exit codes: 0 accepted; 1 refused; 2 usage or a bad floor file.
set -euo pipefail
unset CDPATH
export LC_ALL=C

SELF=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
ROOT=${PQ_ROOT:-$SELF}

usage() {
  [ $# -eq 0 ] || echo "accept-gate: $*" >&2
  echo "usage: accept-gate.sh --results DIR --pin SHA --aot-chunks N --interpreter-chunks M [--floors FILE]" >&2
  exit 2
}
prereq() { echo "accept-gate: $*" >&2; exit 2; }
refuse() { echo "accept-gate: REFUSED: $*" >&2; exit 1; }

results= pin= total_aot= total_interpreter= floors=$ROOT/baseline/jit-floor.txt
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage "$1 needs a value"
  case $1 in
    --results) results=$2 ;;
    --pin) pin=$2 ;;
    --aot-chunks) total_aot=$2 ;;
    --interpreter-chunks) total_interpreter=$2 ;;
    --floors) floors=$2 ;;
    *) usage "unknown argument: $1" ;;
  esac
  shift 2
done
[ -n "$results" ] && [ -n "$pin" ] && [ -n "$total_aot" ] && [ -n "$total_interpreter" ] ||
  usage "--results, --pin, --aot-chunks and --interpreter-chunks are required"
[ -d "$results" ] || usage "no such directory: $results"
[[ $pin =~ ^[0-9a-f]{40}$ ]] || usage "--pin must be a 40-hex SHA, got '$pin'"
[[ $total_aot =~ ^[1-9][0-9]?$ ]] || usage "--aot-chunks must be an integer from 1 to 99, got '$total_aot'"
[[ $total_interpreter =~ ^[1-9][0-9]?$ ]] || usage "--interpreter-chunks must be an integer from 1 to 99, got '$total_interpreter'"
[ -f "$floors" ] || prereq "baseline/jit-floor.txt: missing ($floors)"
# shellcheck source=lib/jit-floor.sh
. "$SELF/scripts/lib/jit-floor.sh"
aot_floor= interpreter_floor=
jit_floor_read "$floors"

# Nothing but result directories, each holding exactly result.txt.
want=$((total_aot + total_interpreter))
nres=0
for d in "$results"/* "$results"/.[!.]*; do
  [ -e "$d" ] || [ -L "$d" ] || continue
  [ -d "$d" ] && [ ! -L "$d" ] || refuse "$d is not a result directory"
  [ "$(find "$d" -mindepth 1 | wc -l | tr -d ' ')" = 1 ] && [ -f "$d/result.txt" ] && [ ! -L "$d/result.txt" ] ||
    refuse "$d must hold exactly result.txt"
  nres=$((nres + 1))
done
[ "$nres" -eq "$want" ] || refuse "$nres result artifacts, want $want (aot chunks 1..$total_aot, interpreter chunks 1..$total_interpreter); re-run all jobs, not only the failed ones"

seen=" "
sum_aot=0 sum_interpreter=0
engine=
for f in "$results"/*/result.txt; do
  r_lane= r_chunk= r_total= r_verified= r_pin= r_engine=
  while IFS= read -r line || [ -n "$line" ]; do
    [[ $line =~ ^(lane|chunk|total_chunks|verified|pin|engine_sha256)=([^[:space:]]*)$ ]] ||
      refuse "$f: unexpected line '$line'"
    val=${BASH_REMATCH[2]}
    case ${BASH_REMATCH[1]} in
      lane) [ -z "$r_lane" ] || refuse "$f: duplicate key lane"; r_lane=$val ;;
      chunk) [ -z "$r_chunk" ] || refuse "$f: duplicate key chunk"; r_chunk=$val ;;
      total_chunks) [ -z "$r_total" ] || refuse "$f: duplicate key total_chunks"; r_total=$val ;;
      verified) [ -z "$r_verified" ] || refuse "$f: duplicate key verified"; r_verified=$val ;;
      pin) [ -z "$r_pin" ] || refuse "$f: duplicate key pin"; r_pin=$val ;;
      engine_sha256) [ -z "$r_engine" ] || refuse "$f: duplicate key engine_sha256"; r_engine=$val ;;
    esac
  done <"$f"
  [ -n "$r_lane" ] && [ -n "$r_chunk" ] && [ -n "$r_total" ] && [ -n "$r_verified" ] && [ -n "$r_pin" ] && [ -n "$r_engine" ] ||
    refuse "$f: a key is missing or empty"
  case $r_lane in aot | interpreter) ;; *) refuse "$f: unknown lane '$r_lane'" ;; esac
  if [ "$r_lane" = aot ]; then total=$total_aot; else total=$total_interpreter; fi
  [[ $r_chunk =~ ^[1-9][0-9]?$ ]] && [ "$r_chunk" -le "$total" ] || refuse "$f: $r_lane chunk '$r_chunk' is not in 1..$total"
  [ "$r_total" = "$total" ] || refuse "$f: $r_lane total_chunks $r_total, want $total"
  [[ $r_verified =~ ^[1-9][0-9]{0,8}$ ]] ||
    refuse "$f: verified '$r_verified' is not a positive integer (a chunk that ran no tests is not accepted)"
  [ "$r_pin" = "$pin" ] || refuse "$f: pin $r_pin is not this commit's NIGHTMONKEY_PIN $pin"
  [[ $r_engine =~ ^[0-9a-f]{64}$ ]] || refuse "$f: engine_sha256 is not a sha256"
  if [ -z "$engine" ]; then engine=$r_engine; fi
  [ "$r_engine" = "$engine" ] || refuse "$f: engine_sha256 $r_engine differs from $engine"
  case $seen in *" $r_lane/$r_chunk "*) refuse "duplicate result for $r_lane chunk $r_chunk" ;; esac
  seen="$seen$r_lane/$r_chunk "
  if [ "$r_lane" = aot ]; then sum_aot=$((sum_aot + r_verified)); else sum_interpreter=$((sum_interpreter + r_verified)); fi
done
for lane in aot interpreter; do
  if [ "$lane" = aot ]; then total=$total_aot; else total=$total_interpreter; fi
  for ((c = 1; c <= total; c++)); do
    case $seen in *" $lane/$c "*) ;; *) refuse "no result for $lane chunk $c" ;; esac
  done
done

jit_ge "$sum_aot" "$aot_floor" || refuse "aot: $sum_aot verified over $total_aot chunks is below the floor aot_verified=$aot_floor"
jit_ge "$sum_interpreter" "$interpreter_floor" ||
  refuse "interpreter: $sum_interpreter verified over $total_interpreter chunks is below the floor interpreter_verified=$interpreter_floor"
echo "accept-gate: accepted: aot: $sum_aot verified (floor $aot_floor); interpreter: $sum_interpreter verified (floor $interpreter_floor); engine $engine; NightMonkey $pin"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  printf 'engine_sha256=%s\naot_verified=%s\ninterpreter_verified=%s\n' "$engine" "$sum_aot" "$sum_interpreter" >>"$GITHUB_OUTPUT"
fi
