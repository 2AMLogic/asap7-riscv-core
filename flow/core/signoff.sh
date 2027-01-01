#!/usr/bin/env bash
# Grade one captured revision with the decision 0008 grader. --manifests-only
# validates committed bindings without fetching anything or claiming a grade.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO"
# shellcheck source=flow/lib.sh
source flow/lib.sh
# shellcheck source=flow/core/committed_gds.sh
source flow/core/committed_gds.sh

[[ $# == 0 || ( $# == 1 && $1 == --manifests-only ) ]] \
  || die "usage: flow/core/signoff.sh [--manifests-only]"
rev="$(git rev-parse --verify 'HEAD^{commit}')"
par="$(committed_record_path "$rev" par.json)"
[[ -n "$par" ]] || die "no committed routing record" 1
resolve=(python3 -I flow/core/artifacts.py signoff "$rev" "$par")
if (( $# )); then
  "${resolve[@]}"
  exit 0
fi

# The grader resolves repo-scoped envelope paths from --repo-root. Give it
# the actual verified files in an isolated tree, never a rewritten envelope
# or a replacement for the release's checklist.
setup_scratch signoff
git archive "$rev" | tar -x -C "$SCRATCH"
# Read both the artifact client and DRC acceptance pins from this commit.
pin="$(REPO="$SCRATCH" spec_klt_pin)"
REPO="$SCRATCH" read_drc_pins
klt_cmd "$pin"
"${resolve[@]}" "$SCRATCH" "$PIN_DECK" "$EXPECT_CATEGORIES" "${KLT[@]}"
read -r -a grader <<<"${SIGNOFF_CMD:-uvx --quiet --from klayout-tools==0.8.0 klt}"
cd "$SCRATCH"
"${grader[@]}" signoff --manifest manifests/asap7-riscv-core.json --repo-root . --format json
