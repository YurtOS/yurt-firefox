#!/usr/bin/env bash
# Shared by scripts/accept-engine.sh, scripts/accept-gate.sh and gate.yml's
# shards: the jit-test floors (baseline/jit-floor.txt), a lane log's verified
# count and an overflow-free integer compare.
#
#   jit_floor_read FILE    sets aot_floor and interpreter_floor. The file has
#                          lines `aot_verified=N` and `interpreter_verified=N`
#                          (each exactly once, N a non-negative integer); blank
#                          lines and `#` comments are allowed, anything else is
#                          refused through the caller's prereq function (which
#                          must not return).
#   jit_verified LOG       sets jit_count to N of LOG's one "night: jit: N
#                          passing execution results verified" line, or returns
#                          1 with the reason in jit_reason (call it directly,
#                          not in a command substitution)
#   jit_ge A B             true when the integer A >= B (decimal strings).
#
# Sourced, never run: it sets no shell options.

jit_floor_read() {
  local floor_file=$1 line n=0 trimmed key value
  aot_floor= interpreter_floor=
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    trimmed=$(printf '%s' "$line" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    case $trimmed in '' | '#'*) continue ;; esac
    case $trimmed in *=*) ;; *) prereq "baseline/jit-floor.txt: line $n: not key=value: $line" ;; esac
    key=${trimmed%%=*} value=${trimmed#*=}
    case $value in '' | *[!0-9]*) prereq "baseline/jit-floor.txt: line $n: $key must be a non-negative integer, got '$value'" ;; esac
    case $key in
      aot_verified)
        [ -z "$aot_floor" ] || prereq "baseline/jit-floor.txt: line $n: duplicate key $key"
        aot_floor=$value ;;
      interpreter_verified)
        [ -z "$interpreter_floor" ] || prereq "baseline/jit-floor.txt: line $n: duplicate key $key"
        interpreter_floor=$value ;;
      *) prereq "baseline/jit-floor.txt: line $n: unknown key $key" ;;
    esac
  done <"$floor_file"
  [ -n "$aot_floor" ] || prereq "baseline/jit-floor.txt: aot_verified is not set"
  [ -n "$interpreter_floor" ] || prereq "baseline/jit-floor.txt: interpreter_verified is not set"
}

# shellcheck disable=SC2034 # the caller reads jit_count and jit_reason
jit_verified() {
  local log=$1 matches count=0
  jit_count= jit_reason=
  [ -f "$log" ] || { jit_reason="no lane log $log"; return 1; }
  # A log is text: a NUL byte makes grep treat it as binary (BSD grep then
  # prints "Binary file ... matches"), so it is refused outright.
  [ "$(tr -d '\000' <"$log" | wc -c | tr -d ' ')" = "$(wc -c <"$log" | tr -d ' ')" ] ||
    { jit_reason="$log contains NUL bytes"; return 1; }
  matches=$(grep -a -E '^night: jit: [0-9]+ passing execution results verified$' "$log" || true)
  [ -z "$matches" ] || count=$(printf '%s\n' "$matches" | grep -c .)
  case $count in
    0) jit_reason="no 'night: jit: N passing execution results verified' line in $log"; return 1 ;;
    1) ;;
    *) jit_reason="$count 'night: jit: N passing execution results verified' lines in $log; want one"; return 1 ;;
  esac
  jit_count=$(printf '%s\n' "$matches" | sed 's/^night: jit: \([0-9]*\) .*/\1/')
}

# Strip leading zeros, compare length, then lexically.
jit_ge() {
  local a b
  a=$(printf '%s\n' "$1" | sed 's/^0*//') b=$(printf '%s\n' "$2" | sed 's/^0*//')
  if [ "${#a}" -lt "${#b}" ] || { [ "${#a}" -eq "${#b}" ] && [[ $a < $b ]]; }; then
    return 1
  fi
  return 0
}
