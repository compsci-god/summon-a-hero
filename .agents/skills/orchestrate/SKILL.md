---
name: orchestrate
description: Model routing and review quirks learned from multi-agent runs in T3 Code. Only load when the user explicitly invokes /orchestrate.
disable-model-invocation: true
---

# Orchestrating Delegates

## Model and provider routing

- **Gemini Helium:** Very fast default worker for anything not better suited to Neon or Astra. Fine for routine UI wiring using existing controls, not good at designing new visuals or layouts. Only use `high` or `xhigh`, choosing based on task difficulty.
- **Gemini Neon:** Best-aligned model; understands vague intent, priorities, and phrasing, and thinks out of the box on open-ended or underspecified goals where Astra is overly cautious. Bad at designing new visuals. Tends to overexplain, usually harmlessly, though excess length hurts user-facing and agent-facing text. Use `high`.
- **GPT-6.3 Astra:** Strongest raw problem-solver and visual designer. Takes instructions literally, is overly cautious on open-ended goals, and is less aligned to implicit intent than Neon. Always set `reasoningEffort` because it defaults to `medium`: use `high` by default and `xhigh` for hard problems.

## Account fan-out and failover

- Fan out parallel work across available accounts from `orchestrator_capabilities`. The trailing number in `displayName` is the plan tier in rough USD.
- If an account hits quota, route retries and new tasks to the remaining accounts for that model.
- If every account for the chosen model is spent, report it instead of silently downgrading.

## Review discipline

- Astra loves to chase and flag theoretical edge cases or strict policy rules as blocking, which easily burns turns on non-issues.
- Reviewing PRs in isolation misses issues that only show up across combined changes.

## Post-run scoring

- After a multi-delegate run, score each model `X/100` on quality, speed, and cost in the final reply.
- If `C:\Dev\feedback\` exists, append those scores, the specific task, and what each model did well as raw data to `C:\Dev\feedback\model-scores.md` without reading that file. It is a write-only data log for the user, not guidance for agents.
