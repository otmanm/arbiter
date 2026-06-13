---
name: arbiter
description: "Cost arbitrage for coding. Active when implementation work is being planned, scoped, or about to start in a premium Claude session, BEFORE writing code. The premium session stays orchestrator (plan, spec, diff review, git) and dispatches code-writing down a user-defined ladder of executor CLIs (codex, opencode) declared in arbiter.config.yml, falling through on quota or timeout. Use when about to write or modify code, run a refactor, scaffold a feature, or when an executor runs out of quota and you need graceful fall-through to a cheaper model."
when_to_use: "any implementation, refactor, feature scaffolding, or bug-fix coding task; choosing where code runs; when a dispatch hits a quota limit"
allowed-tools:
  - Bash(codex *)
  - Bash(opencode *)
  - Bash(git *)
  - Bash(${CLAUDE_SKILL_DIR}/bin/*)
---

# Arbiter

Premium tokens are expensive; your idle subscription and cheaper models are not. Spend premium tokens on **judgment** (planning, specs, diff review, git) and dispatch all **code-writing** down a user-defined ladder of cheaper executors. You decide WHAT and WHERE-by-policy; the ladder decides WHICH model; the dispatcher walks it.

**You ARE the premium (orchestrator) session.** You never appear as a rung. You are the final rung: when the ladder is exhausted, you write the code yourself.

## The model ladder lives in config, not here

The executors and models are declared in `arbiter.config.yml`. The user edits that file to pick which model runs each rung. **Never edit this skill to change models.** You only classify the task and dispatch.

## Routing protocol

| Step | You (orchestrator) do | Mechanism |
|------|------------------------|-----------|
| 1 | Write the spec into the worktree (objective, constraints, acceptance criteria, what NOT to touch). For frontend, include the design intent. | judgment, never dispatched |
| 2 | Create an isolated worktree for the task | `git worktree add` |
| 3 | (optional) Classify the task type for a per-type override | one label |
| 4 | Dispatch the objective down the ladder | `bash ${CLAUDE_SKILL_DIR}/bin/dispatch.sh <worktree> "<objective; spec in SPEC.md>" [task_type] [--rung <id>]` |
| 5 | On `DIFF_READY` (exit 0): review the diff against the spec | judgment, the real arbitrage value |
| 6 | If the diff is wrong: re-dispatch the SAME unit with concrete corrective feedback | bounded by `strikes_before_escape` |
| 7 | After that many failed rounds, or on exit 75 (`ESCAPE`): write the code yourself | you are the last rung |
| 8 | Commit, push, open PRs | `git`, never dispatched |

## What the dispatcher does for you (so this file stays thin)

- Reads `arbiter.config.yml`, walks rungs **sequentially**, top to bottom.
- Skips any rung with `enabled: false` or a missing `requires_env` (for example the optional ollama-cloud rung).
- Honors a per-task-type override (config) or an ad-hoc `--rung <id>` you pass.
- Wraps every rung in `timeout`. A timeout or a quota signal is a **fall-through** (try the next rung), not a strike.
- Does NOT trust opencode's exit code (it can exit 0 on error); it parses the `--format json` stream and stderr.
- Unsets `OPENCODE_SERVER_PASSWORD` in the opencode subshell (otherwise `opencode run` dies with "Session not found").
- If `verify_command` is set in config, runs it as an acceptance gate before accepting a rung. If null (default), a clean run is handed to you for diff review.
- Appends one JSONL line per attempt to `~/.arbiter/runs.jsonl` (executor, model, duration, result, reason).
- Returns exit 0 with `DIFF_READY <worktree>` on success, or exit 75 with `ESCAPE` when every enabled rung failed.

## Acceptance gate (locked default: diff review)

By default the acceptance gate is YOUR diff review, not an automated test. A rung "passing" means it produced a clean-running diff; YOU decide if it is correct. Set `policy.verify_command` in config (for example `pytest -q`) to make the gate an automated test instead, which makes the run fully autonomous on testable tasks.

## Escape hatch (preserved from blader, now configurable)

The premium session is always the last rung. When `dispatch.sh` returns exit 75, or after `strikes_before_escape` rounds of re-dispatching a wrong diff with feedback, stop delegating and write the implementation yourself. The quality bar never moves; only WHO writes the code moves.

## Red flags

| Thought | Reality |
|---------|---------|
| "Frontend is design-critical, I'll code it here" | Your taste shows up in the spec and the diff review, not in typing. Dispatch it. |
| "Faster to write it myself" | Premium tokens on rote work. Spec it, dispatch it, review the diff. |
| "I'll change the model in the skill" | Edit `arbiter.config.yml`, never this file. |
| "I'll let the executor commit" | Review the diff and run git from this session. |
| "No time for a spec" | An unspecced dispatch comes back wrong and costs more premium tokens to fix than the spec would have. |

## Common mistakes

- Dispatching without acceptance criteria in the spec. Name what "done" looks like.
- Dispatching frontend work without design intent. Generic UI comes back.
- Editing this file to add CLI flags. The executor command templates live in `bin/dispatch.sh`; the model choices live in `arbiter.config.yml`.
- Splitting one coherent unit across rungs in a single dispatch. Pick one owner per unit; split at the API boundary, not mid-feature.
