#!/usr/bin/env bash
# The external-compiler hook table (js/public/ExternalCompilerHooks.h) only
# grows at its end: a patch that adds a member to struct ExternalCompilerHooks
# adds it last, so a table an embedder initialises by position (NightMonkey's,
# built against an earlier engine release) still names every hook it knows and
# leaves the new ones null (patches 0013, 0015, 0019). 0009 and 0010 built the
# table, before any engine release; for each patch from 0013 on, every run of
# added lines in the struct that declares a member (on one line or several)
# must end at the struct's closing `};`.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

HEADER=js/public/ExternalCompilerHooks.h
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# misplaced <patch>: print each member added to the hook struct anywhere but
# at its end (nothing when the patch only appends, or does not touch it). A
# member declaration may span lines: it runs from an added line that starts
# one ("  type ...", not a comment) to the added line ending in ";".
misplaced() {
  awk -v header="b/$HEADER" '
    /^diff --git / { infile = ($4 == header); instruct = 0; run = ""; decl = ""; next }
    !infile { next }
    /^--- \/dev\/null/ { infile = 0; next }   # the patch that creates it
    /^@@ / { instruct = ($0 ~ /struct ExternalCompilerHooks/); run = ""; decl = ""; next }
    {
      line = substr($0, 2)
      if (line ~ /^struct ExternalCompilerHooks \{/) { instruct = 1; run = ""; decl = ""; next }
      if (!instruct) next
      if (substr($0, 1, 1) == "+") {
        if (decl == "" && line ~ /^  [A-Za-z]/) decl = line
        else if (decl != "") decl = decl " " line
        if (decl != "" && line ~ /;$/) { run = run decl "\n"; decl = "" }
        next
      }
      if (run != "" && line != "};") printf "%s", run
      run = ""; decl = ""
      if (line == "};") instruct = 0
    }
  ' "$1"
}

queue_only_appends() {
  local p bad touched=0
  while IFS= read -r p; do
    case $(basename "$p") in 000* | 001[012]-*) continue ;; esac
    grep -q "^diff --git a/$HEADER b/$HEADER" "$p" || continue
    touched=$((touched + 1))
    bad=$(misplaced "$p")
    assert_eq "" "$bad" "$(basename "$p") adds hook members before the end of the table"
  done < <(ls "$ROOT"/patches/*.patch)
  [ "$touched" -ge 3 ] || { echo "only $touched patches touch $HEADER" >&2; return 1; }
}

# The check must catch a member inserted before an existing one, on one line
# or on several: patch 0019 with a member added above innermostFrame's
# declaration (a context line there).
mutate() { # <patch> <lines to insert, as a printf format> <out>
  awk -v ins="$2" '
    !done && /^ +JSScript\* \(\*innermostFrame\)/ { printf "%s", ins; done = 1 }
    { print }
  ' "$1" >"$3"
}
catches_an_insertion() {
  local p
  p=$(ls "$ROOT"/patches/0019-*.patch)
  mutate "$p" '+  void (*inserted)(JSContext* cx);\n' "$WORK/one.patch"
  assert_eq "  void (*inserted)(JSContext* cx);" "$(misplaced "$WORK/one.patch")" "one-line insertion not caught"
  mutate "$p" '+  void (*inserted)(JSContext* cx,\n+                   uint32_t n);\n' "$WORK/two.patch"
  assert_eq "  void (*inserted)(JSContext* cx,                    uint32_t n);" \
    "$(misplaced "$WORK/two.patch")" "multi-line insertion not caught"
}

run_test queue_only_appends_hooks queue_only_appends
run_test catches_an_insertion catches_an_insertion
finish
