# Arbiter

A Claude Code skill that does token arbitrage across a ladder of coding CLIs you choose.

The premium Claude session keeps the judgment work (planning, specs, diff review, git) and dispatches every line of code-writing down a ladder of cheaper executors that you declare in one config file. When the first rung runs out of quota or hangs, it falls through to the next. When the whole ladder is exhausted, the premium session writes the code itself.

It is the descendant of [blader/arbitrage](https://github.com/blader/arbitrage), with one difference that matters: the executor is no longer hardcoded to `codex`. You pick which models populate each rung, in `arbiter.config.yml`, without touching the skill.

## Why

Most tokens in a coding session are spent typing code, which a cheaper model already does well. The expensive model earns its price on judgment: the plan, the spec, the diff review, the commit. Arbiter keeps the expensive model on judgment and rents the typing out to whichever cheaper executor you have idle quota on.

## Install

```bash
git clone https://github.com/otmanm/arbiter ~/.claude/skills/arbiter
# optional, so it also works when codex is the orchestrator:
git clone https://github.com/otmanm/arbiter ~/.codex/skills/arbiter
```

The clone directory name (`arbiter`) becomes the skill name in Claude Code.

## Prerequisites

| Tool | Why |
|---|---|
| `codex` | the tier 1 executor (`codex exec`) |
| `opencode` | the tier 2+ executor (`opencode run`), drives OpenAI, Ollama Cloud, and more |
| `git` | worktrees, diff, commit (run by the orchestrator, not by executors) |
| `yq` (mikefarah) | reads `arbiter.config.yml`. `brew install yq` |
| GNU `timeout` | wraps each rung so a hang cannot freeze the dispatch. On macOS: `brew install coreutils` gives `gtimeout`, which arbiter detects automatically |
| `python3` (optional) | cleaner JSON escaping in the run log; falls back to `sed` if absent |

## Configure: the ladder is the whole product

Edit `arbiter.config.yml`. Each rung is an executor plus a model plus how hard it thinks:

```yaml
ladder:
  - id: tier1-codex
    enabled: true
    executor: codex
    model: gpt-5.5
    reasoning_effort: xhigh        # codex: -c model_reasoning_effort="xhigh"
  - id: tier2-opencode-openai
    enabled: true
    executor: opencode
    model: openai/gpt-5.2-codex    # opencode: -m provider/model
    variant: high                  # opencode: --variant
  - id: tier3-ollama-cloud
    enabled: false                 # opt-in; runs on Ollama GPUs, not your RAM
    executor: opencode
    model: ollama-cloud/qwen3-coder:480b-cloud
    requires_env: [OLLAMA_API_KEY]
```

To change a model, edit one line. To turn a paid rung off, set `enabled: false`. To add Ollama Cloud, set `OLLAMA_API_KEY` and flip `enabled: true`. You never edit `SKILL.md`.

## Use

The skill activates on coding tasks. Under the hood the premium session calls:

```bash
bash ~/.claude/skills/arbiter/bin/dispatch.sh <worktree> "<objective; full spec in SPEC.md>" [task_type] [--rung <id>]
```

- exit 0 prints `DIFF_READY <worktree>`: the premium session reviews the diff and commits.
- exit 75 prints `ESCAPE`: every rung is exhausted, so the premium session writes the code itself.

A quota signal or a timeout is a fall-through to the next rung, not a failure. The premium session is always the last rung.

## Acceptance gate

By default the gate is the premium session's diff review (works on every task). Set `policy.verify_command` (for example `pytest -q`) to make the gate an automated test instead, which makes dispatch fully autonomous on testable tasks. The run log records which rung produced the accepted diff either way.

## The run log

One JSONL line per attempt, in `~/.arbiter/runs.jsonl`. This turns "we exploited idle quota and saved money" from a claim into a record. Read it with `jq`:

```bash
jq -r '[.ts,.rung,.executor,.result,.reason,.duration_s]|@tsv' ~/.arbiter/runs.jsonl | column -t
```

## How this is smarter than the original

blader/arbitrage makes one decision (codex, or self-code) with the executor hardcoded; when codex quota runs out it breaks. Arbiter keeps the same thin spine (premium orchestrates, spec-first, two-strikes escape hatch, premium self-codes as last resort) and turns the single hardcoded fallback into a user-owned, ordered ladder spanning codex, opencode, and ollama-cloud. It falls through on quota and timeout instead of hanging (it wraps every rung in `timeout` and never trusts opencode's exit code), and it logs every dispatch so the savings are measurable.

## Caveats (verify on your machine)

- The codex and opencode flags are taken from the official docs. Confirm against your installed builds with `codex exec --help` and `opencode run --help`.
- Pointing codex itself at a third-party endpoint needs `wire_api = "responses"`; in this skill, Ollama Cloud is reached through opencode, which sidesteps that.
- Confirm the exact current Ollama Cloud model tag at `ollama.com/search?c=cloud` before pinning one.
- opencode's OpenAI auth uses the `opencode-openai-codex-auth` plugin plus `opencode auth login`. Verify with `opencode run -m openai/gpt-5.2-codex "write hello to test.txt"`.

## License

MIT.
