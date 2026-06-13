#!/usr/bin/env bash
# arbiter runlog.sh
# Append ONE JSONL line per dispatch attempt. No viewer (use `jq` to read it):
#   jq -r '[.ts,.rung,.executor,.result,.reason]|@tsv' ~/.arbiter/runs.jsonl | column -t
#
# Usage: runlog.sh <run_id> <unit> <rung> <executor> <model> <duration_s> <result> <reason> <rc>
set -uo pipefail

LOG="${ARBITER_LOG:-$HOME/.arbiter/runs.jsonl}"
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true

# JSON-escape a string (prefer python3; fall back to sed for backslash and quote).
esc() {
  if command -v python3 >/dev/null 2>&1; then
    printf '%s' "${1:-}" | python3 -c 'import json,sys; sys.stdout.write(json.dumps(sys.stdin.read())[1:-1])'
  else
    printf '%s' "${1:-}" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr -d '\n'
  fi
}

run="${1:-}"; unit="${2:-}"; rung="${3:-}"; executor="${4:-}"; model="${5:-}"
dur="${6:-0}"; result="${7:-}"; reason="${8:-}"; rc="${9:-0}"

# numeric fields default to 0 if non-numeric
case "$dur" in (*[!0-9]*|'') dur=0 ;; esac
case "$rc"  in (*[!0-9-]*|'') rc=0 ;; esac

ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","run":"%s","unit":"%s","rung":"%s","executor":"%s","model":"%s","duration_s":%s,"result":"%s","reason":"%s","rc":%s}\n' \
  "$ts" "$(esc "$run")" "$(esc "$unit")" "$(esc "$rung")" "$(esc "$executor")" "$(esc "$model")" \
  "$dur" "$(esc "$result")" "$(esc "$reason")" "$rc" >> "$LOG"
