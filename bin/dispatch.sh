#!/usr/bin/env bash
# arbiter dispatch.sh
# Walk the executor ladder in arbiter.config.yml. The first rung that produces a clean
# diff (and passes verify_command, if set) wins. Quota/timeout = fall through to next rung.
# Never runs git. The premium (orchestrator) session reviews the diff and commits.
#
# Usage:
#   dispatch.sh <worktree> "<objective>" [task_type] [--rung <rung_id>]
#
# Exit codes:
#   0   a rung produced a clean diff -> "DIFF_READY <worktree>" on stdout
#   75  every enabled rung failed    -> "ESCAPE" on stdout (orchestrator self-codes)
#   2   missing dependency / bad usage
set -uo pipefail

# ---- args -------------------------------------------------------------------
WORKTREE="${1:-}"
OBJECTIVE="${2:-}"
TASK_TYPE="${3:-}"
RUNG_OVERRIDE=""
# allow `--rung <id>` in positions 3 or 4
shift_args=("$@")
for i in "${!shift_args[@]}"; do
  if [ "${shift_args[$i]}" = "--rung" ]; then
    RUNG_OVERRIDE="${shift_args[$((i+1))]:-}"
    [ "$TASK_TYPE" = "--rung" ] && TASK_TYPE=""
  fi
done

if [ -z "$WORKTREE" ] || [ -z "$OBJECTIVE" ]; then
  echo "usage: dispatch.sh <worktree> \"<objective>\" [task_type] [--rung <id>]" >&2
  exit 2
fi

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${ARBITER_CONFIG:-$SKILL_DIR/arbiter.config.yml}"
RUNLOG="$SKILL_DIR/bin/runlog.sh"
RUN_ID="run-$(date -u +%Y%m%d-%H%M%S)"

# ---- dependencies -----------------------------------------------------------
command -v yq >/dev/null 2>&1 || { echo "arbiter: need 'yq' (mikefarah). brew install yq" >&2; exit 2; }
TIMEOUT_BIN=""
for c in timeout gtimeout; do command -v "$c" >/dev/null 2>&1 && { TIMEOUT_BIN="$c"; break; }; done
[ -n "$TIMEOUT_BIN" ] || { echo "arbiter: need 'timeout' (GNU coreutils). brew install coreutils" >&2; exit 2; }
[ -f "$CONFIG" ] || { echo "arbiter: config not found: $CONFIG" >&2; exit 2; }

# ---- config helpers ---------------------------------------------------------
cfg()  { yq "$1" "$CONFIG" 2>/dev/null; }                          # scalar by path
rget() { yq ".ladder[] | select(.id == \"$1\") | .$2" "$CONFIG" 2>/dev/null; }  # rung field

DEF_TIMEOUT="$(cfg '.policy.default_timeout_s')"; [ "$DEF_TIMEOUT" = "null" ] && DEF_TIMEOUT=600
VERIFY_CMD="$(cfg '.policy.verify_command')"
QUOTA_RE="$(yq '.quota_dead_signals[]' "$CONFIG" 2>/dev/null | paste -sd '|' -)"
[ -z "$QUOTA_RE" ] && QUOTA_RE='insufficient_quota|usage_limit_reached'

# ---- build the ordered list of rung ids to try ------------------------------
if [ -n "$RUNG_OVERRIDE" ]; then
  ORDER="$RUNG_OVERRIDE"
elif [ -n "$TASK_TYPE" ]; then
  o="$(cfg ".overrides.by_task_type.${TASK_TYPE}")"
  if [ -n "$o" ] && [ "$o" != "null" ]; then ORDER="$o"; else ORDER="$(yq '.ladder[].id' "$CONFIG" 2>/dev/null)"; fi
else
  ORDER="$(yq '.ladder[].id' "$CONFIG" 2>/dev/null)"
fi

# ---- executor command runners (no eval, no adapter DSL) ---------------------
run_codex() { # wt model effort timeout obj out err
  local wt=$1 model=$2 effort=$3 tmo=$4 obj=$5 out=$6 err=$7
  local args=(exec --cd "$wt" -m "$model")
  [ -n "$effort" ] && [ "$effort" != "null" ] && args+=(-c "model_reasoning_effort=$effort")
  args+=("$obj")
  "$TIMEOUT_BIN" "${tmo}s" codex "${args[@]}" >"$out" 2>"$err"
}

run_opencode() { # wt model variant timeout obj out err
  local wt=$1 model=$2 variant=$3 tmo=$4 obj=$5 out=$6 err=$7
  local args=(run --dir "$wt" -m "$model" --format json)
  [ -n "$variant" ] && [ "$variant" != "null" ] && args+=(--variant "$variant")
  args+=("$obj")
  ( unset OPENCODE_SERVER_PASSWORD; "$TIMEOUT_BIN" "${tmo}s" opencode "${args[@]}" ) >"$out" 2>"$err"
}

# ---- walk the ladder --------------------------------------------------------
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

for id in $ORDER; do
  [ "$(rget "$id" enabled)" = "true" ] || { echo "SKIP $id (disabled)"; continue; }

  # requires_env gate: skip the rung if any required env var is unset
  skip=""
  for v in $(yq ".ladder[] | select(.id==\"$id\") | .requires_env // [] | .[]" "$CONFIG" 2>/dev/null); do
    [ -n "${!v:-}" ] || { echo "SKIP $id (missing env $v)"; skip=1; break; }
  done
  [ -n "$skip" ] && continue

  executor="$(rget "$id" executor)"
  model="$(rget "$id" model)"
  tmo="$(rget "$id" timeout_s)"; { [ -z "$tmo" ] || [ "$tmo" = "null" ]; } && tmo="$DEF_TIMEOUT"
  out="$tmp/$id.out"; err="$tmp/$id.err"

  echo "TRY $id ($executor $model, ${tmo}s)"
  t0=$(date +%s)
  case "$executor" in
    codex)    run_codex    "$WORKTREE" "$model" "$(rget "$id" reasoning_effort)" "$tmo" "$OBJECTIVE" "$out" "$err"; rc=$? ;;
    opencode) run_opencode "$WORKTREE" "$model" "$(rget "$id" variant)"          "$tmo" "$OBJECTIVE" "$out" "$err"; rc=$? ;;
    *)        echo "SKIP $id (unknown executor '$executor')"; continue ;;
  esac
  dur=$(( $(date +%s) - t0 ))

  # ---- verdict: dual-signal detection -------------------------------------
  verdict=""; reason=""
  if [ "$rc" -eq 124 ]; then
    verdict="fallthrough"; reason="timeout_${tmo}s"
  elif grep -qiE "$QUOTA_RE" "$out" "$err" 2>/dev/null; then
    verdict="fallthrough"; reason="quota_dead"
  elif [ "$rc" -ne 0 ]; then
    verdict="fail"; reason="exit_${rc}"
  else
    # ran clean. apply the acceptance gate.
    if [ -n "$VERIFY_CMD" ] && [ "$VERIFY_CMD" != "null" ]; then
      if ( cd "$WORKTREE" && eval "$VERIFY_CMD" ) >/dev/null 2>&1; then
        verdict="pass"; reason="verify_ok"
      else
        verdict="fail"; reason="verify_failed"
      fi
    else
      verdict="pass"; reason="clean_run_diff_review"
    fi
  fi

  "$RUNLOG" "$RUN_ID" "$OBJECTIVE" "$id" "$executor" "$model" "$dur" "$verdict" "$reason" "$rc" 2>/dev/null || true

  case "$verdict" in
    pass)
      echo "WON $id (${dur}s, $reason)"
      git -C "$WORKTREE" --no-pager diff --stat 2>/dev/null || true
      echo "DIFF_READY $WORKTREE"
      exit 0 ;;
    fallthrough)
      echo "FALLTHROUGH $id ($reason)" ;;
    fail)
      echo "FAIL $id ($reason)" ;;
  esac
done

echo "ESCAPE (ladder exhausted; orchestrator must self-code)"
exit 75
