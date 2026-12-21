#!/bin/sh
# Aegis's detect_database_need (the verbatim copy in contract/), run as Aegis runs it: in a plain sh, never sourced
# into a bash script. Under bash's pipefail its early-exiting `| grep -q` pipelines fail (the upstream command gets
# SIGPIPE), and a large Prisma schema reads as indeterminate instead of needed. The one way app-run.sh,
# app-context.sh (and so app-db.sh) and deploy-check.sh ask it, so they never disagree.
# Prints `<verdict> <reason>` (needed | not_needed | indeterminate, and Aegis's reason), or
# `indeterminate detection_failed` when the rule itself fails. Reads the current folder. Always exits 0.
# Usage: database-need.sh
dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || { echo "indeterminate detection_failed"; exit 0; }
# shellcheck source=contract/detect_database.sh disable=SC1091
out=$( (. "$dir/contract/detect_database.sh"; detect_database_need; printf '%s %s' "$DATABASE_NEED" "$DATABASE_NEED_REASON") 2>/dev/null ) || out=
case "$out" in
  needed* | not_needed* | indeterminate*) printf '%s\n' "${out% }" ;;
  *) echo "indeterminate detection_failed" ;;
esac
