#!/usr/bin/env bash
# Shared by scripts/accept-engine.sh and scripts/accept-gate.sh: the jit-test
# floors (baseline/jit-floor.txt) and an overflow-free integer compare.
#
#   jit_floor_read FILE    sets aot_floor and interpreter_floor. The file has
#                          lines `aot_verified=N` and `interpreter_verified=N`
#                          (each exactly once, N a non-negative integer); blank
#                          lines and `#` comments are allowed, anything else is
#                          refused through the caller's prereq function (which
#                          must not return).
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

# Strip leading zeros, compare length, then lexically.
jit_ge() {
  local a b
  a=$(printf '%s\n' "$1" | sed 's/^0*//') b=$(printf '%s\n' "$2" | sed 's/^0*//')
  if [ "${#a}" -lt "${#b}" ] || { [ "${#a}" -eq "${#b}" ] && [[ $a < $b ]]; }; then
    return 1
  fi
  return 0
}
