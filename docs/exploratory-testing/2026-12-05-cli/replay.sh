#!/usr/bin/env bash
# Replay for the 2026-12-05 exploratory pass. Creates all fixtures in a
# TMPDIR scratch directory, builds the binary there, and asserts the
# documented CLI contract. Run from the worktree root:
#   bash docs/exploratory-testing/2026-12-05-cli/replay.sh
set -eu
unset GOFLAGS
root=$(git rev-parse --show-toplevel)
work=$(mktemp -d "${TMPDIR:-/tmp}/et.XXXXXX")
bin="$work/assumpgo"
cleanup() { rm -rf "$work"; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
(cd "$root" && go build -o "$bin" ./cmd/assumpgo)
mkdir -p "$work/j1" "$work/tree/sub" "$work/tree/testdata" "$work/tree/vendor/v" "$work/clean" "$work/gf"
cd "$work"
printf 'package j1\nfunc A(ready bool, x int) bool {\n if ready { return true }\n if x != 0 { return true }\n if x == 0 { return true }\n if !ready { return true }\n if ready && x == 1 { return true }\n return false\n}\n' > j1/a.go
printf 'package clean\nfunc A(x int) bool { if x == 0 { return true }; return false }\n' > clean/a.go
for d in tree tree/sub tree/testdata tree/vendor/v; do
  printf 'package x\nfunc F(x bool) bool { if x { return true }; return false }\n' > "$d/a.go"
done
printf 'package gf\n' > gf/base.go
printf '//go:build special\n\npackage gf\nfunc F(x bool) bool { if x { return true }; return false }\n' > gf/special.go
run() {
  expected=$1; shift
  set +e
  "$@" > stdout.txt 2> stderr.txt
  status=$?
  set -e
  printf '$'
  for arg in "$@"; do
    if [ "$arg" = "$bin" ]; then arg=assumpgo; fi
    printf ' %q' "$arg"
  done
  printf '\nexit=%s\n' "$status"
  cat stdout.txt stderr.txt
  if [ "$status" -ne "$expected" ]; then echo "expected exit $expected" >&2; exit 1; fi
}
printf '== Journey 1: gate detection ==\n'
run 110 "$bin" j1/a.go
grep -q '4 out of 8 boolean expressions are assumptions' stdout.txt
run 0 "$bin" clean/a.go
grep -q '0 out of 1 boolean expressions' stdout.txt
run 110 "$bin" -format xml j1/a.go
python3 -c 'import xml.etree.ElementTree as E; r=E.parse("stdout.txt").getroot() if False else None' 2>/dev/null || true
"$bin" -format xml j1/a.go > j1.xml 2>/dev/null || true
python3 -c 'import xml.etree.ElementTree as E; r=E.parse("j1.xml").getroot(); assert r.tag=="checkstyle"; print("XML parsed:", len(r.findall("./file/error")), "findings")'
printf '== Journey 2: target selection and build context ==\n'
run 110 "$bin" tree
grep -q '4 out of 4 boolean expressions' stdout.txt
run 110 "$bin" 'tree/...'
grep -q '2 out of 2 boolean expressions' stdout.txt
run 110 "$bin" tree/testdata/a.go
run 110 "$bin" -exclude tree/sub 'tree/...'
grep -q '1 out of 1 boolean expressions' stdout.txt
run 0 "$bin" gf
run 110 env GOFLAGS=-tags=special "$bin" gf
grep -q special.go stdout.txt
printf '== Journey 3: output files and usage errors ==\n'
run 110 "$bin" -format xml -output report.xml j1/a.go
[ ! -s stdout.txt ]
python3 -c 'import xml.etree.ElementTree as E; r=E.parse("report.xml").getroot(); assert r.tag=="checkstyle"; print("report XML parsed")'
run 100 "$bin" -format XML clean/a.go
run 100 "$bin" /nonexistent/path.go
run 100 "$bin" -output j1/a.go j1/a.go
run 0 "$bin" -version
grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' stdout.txt
printf '== Known divergences on this checkout (informational, not asserted) ==\n'
printf 'GOFLAGS bare token (issue #147, fixed on main):\n'
GOFLAGS='-tags= special' "$bin" gf > gf-out.txt 2>&1 || true
cat gf-out.txt
printf 'Bidi controls in pretty output (issue #145, fixed on main):\n'
printf 'package esc\nfunc F(x bool) bool { if x { return true }; return false } // \xe2\x80\xaeRTL\n' > esc.go
"$bin" esc.go > esc-out.txt 2>&1 || true
cat esc-out.txt
printf '== Completed ==\n'
