#!/usr/bin/env bash
#
# parse-issue.sh -- Read the fields of a "Release" issue form.
#
# The issue body is untrusted text. This script only ever prints a validated
# version and a yes/no flag; the release notes are copied to a file verbatim
# and are never evaluated.
#
# Usage:
#   ./hack/release/parse-issue.sh <ISSUE_BODY_FILE> <NOTES_OUT_FILE>
#
# Output (stdout, KEY=value lines):
#   version=0.0.10
#   dry_run=false

set -euo pipefail

# shellcheck source=hack/release/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <ISSUE_BODY_FILE> <NOTES_OUT_FILE>"
  exit 1
fi

BODY_FILE="$1"
NOTES_OUT="$2"
[[ -f "$BODY_FILE" ]] || die "issue body file not found: $BODY_FILE"

# Issue forms render each field as '### <label>' followed by the value.
# 'Release notes' is the last field, so its value may contain headings itself.
BODY="$(tr -d '\r' < "$BODY_FILE")"

field() {
  awk -v heading="### $1" '
    $0 == heading { found = 1; next }
    found && /^### / { exit }
    found && NF { print; exit }
  ' <<<"$BODY"
}

VERSION="$(field "Version" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^v//')"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
  || die "the Version field must be X.Y.Z"

case "$(field "Dry run")" in
  Yes) DRY_RUN=true ;;
  No) DRY_RUN=false ;;
  *) die "the Dry run field must be Yes or No" ;;
esac

awk '
  $0 == "### Release notes" { found = 1; next }
  found { print }
' <<<"$BODY" | sed -e '/^_No response_$/d' | sed -e '/./,$!d' > "$NOTES_OUT"

echo "version=${VERSION}"
echo "dry_run=${DRY_RUN}"
