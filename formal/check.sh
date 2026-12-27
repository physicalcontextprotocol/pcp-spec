#!/usr/bin/env bash
#
# Model-check both PCP TLA+ specs, then prove the checker is not
# passing vacuously.
#
# The second half matters more than the first. A model checker that
# accepts a deliberately broken spec will happily accept anything, and
# that is not a hypothetical here: a `pcal.trans` retranslation bug once
# silently overwrote the .cfg files and wiped the invariant declarations,
# after which every check went green while testing nothing. So this
# script's pass condition is not "TLC said no error" -- it is "TLC said
# no error on the real specs AND said error on the mutants".
#
# Exit 0 = all four behaved correctly.
# Exit 1 = something regressed. Do not trust any formal claim until fixed.
#
# Usage:  ./formal/check.sh
# Needs:  a JDK 11+ on PATH, sha256sum (or shasum -a 256)

set -uo pipefail

# SHA-256 of the tla2tools.jar checked into this repository (TLC 2026.09.25).
# We verify that jar rather than downloading the upstream
# releases/download/v1.8.0 asset: upstream re-publishes that asset and its
# bytes changed between 2026-12-24 and 2026-12-27, so a pinned hash of it
# cannot hold. If the jar is missing or differs, restore it from git
# (git checkout -- tla2tools.jar); do not silently fetch a replacement.
TLA_SHA256="ab4694601923fd5ac06452abbf847c366a5054a3d739552085edd6ed986c29ec"

cd "$(dirname "$0")/.."
JAR="tla2tools.jar"
FAILED=0

tlc() { java -cp "$JAR" tlc2.TLC -workers auto -config "$1" "$2"; }

# --- verify the checked-in TLC jar -----------------------------------------
if [ ! -f "$JAR" ]; then
  echo "ERROR: $JAR is missing. Restore it with: git checkout -- $JAR"
  echo "The models were NOT checked."
  exit 1
fi
if command -v sha256sum >/dev/null 2>&1; then
  ACTUAL_SHA=$(sha256sum "$JAR" | awk '{print $1}')
else
  ACTUAL_SHA=$(shasum -a 256 "$JAR" | awk '{print $1}')
fi
if [ "$ACTUAL_SHA" != "$TLA_SHA256" ]; then
  echo "ERROR: $JAR checksum mismatch (got $ACTUAL_SHA). Refusing to run."
  echo "Restore the checked-in jar with: git checkout -- $JAR"
  exit 1
fi
echo "Checked-in tla2tools.jar (TLC 2026.09.25) verified"

# --- the real specs: must check clean -------------------------------------
for m in PMCPCore PMCPRecovery; do
  echo
  echo "=== $m ==="
  out=$(tlc "formal/${m}.cfg" "formal/${m}.tla" 2>&1); rc=$?
  echo "$out" | grep -E "Model checking completed|Invariant .* is violated|states generated"
  if [ $rc -ne 0 ] || ! echo "$out" | grep -q "No error has been found"; then
    echo "FAIL: $m did not check clean"
    FAILED=1
  fi
done

# --- the mutants: must NOT check clean ------------------------------------
# A non-zero exit alone could be a parse or startup failure. Require the
# specific invariant violation as well.
for m in PMCPCore_mutant PMCPRecovery_mutant; do
  echo
  echo "=== $m (must be REJECTED) ==="
  invariant=SafetyInv
  if [ "$m" = PMCPRecovery_mutant ]; then invariant=RecoverySafetyInv; fi
  out=$(tlc "formal/self-test/${m}.cfg" "formal/self-test/${m}.tla" 2>&1); rc=$?
  printf '%s\n' "$out"
  if [ "$rc" -eq 0 ] || ! grep -Fq "Error: Invariant ${invariant} is violated." <<< "$out"; then
    echo "FAIL: $m did not report the expected invariant violation."
    FAILED=1
  else
    echo "OK: TLC rejected $m with the expected invariant violation"
  fi
done

# --- trace files are build junk ------------------------------------------
find formal -name '*TTrace*' -delete 2>/dev/null
rm -rf formal/states formal/self-test/states 2>/dev/null

echo
if [ $FAILED -eq 0 ]; then
  echo "PASS: both specs check clean AND TLC rejects both mutants."
  echo "Reminder: these models explore ~10 distinct states. Clean means"
  echo "self-consistent, not 'real hardware is proved'. See LIMITATIONS.md."
else
  echo "FAILED: see above."
fi
exit $FAILED
