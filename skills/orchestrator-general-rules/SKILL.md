---
name: orchestrator-general-rules
description: "Core orchestrator rules for skill-first routing, performance, and workflow continuity."
---

## Quick Reference

- Apply skill-first routing before acting on a task.
- Optimize for minimal scope, high signal, and deterministic execution.
- Use shared operational rules for safety, traceability, and consistency.
- Q and A mode does not disable workflow obligations.

## Complexity Thresholds

- agent.md green: <= 120 physical AND <= 75 logical.
- agent.md yellow: 121-160 physical OR 76-110 logical.
- agent.md red: > 160 physical OR > 110 logical.
- SKILL.md green: <= 180 physical AND <= 110 logical.
- SKILL.md yellow: 181-240 physical OR 111-160 logical.
- SKILL.md red: > 240 physical OR > 160 logical.

## Split Rules

- red: hard fail preflight for new and modified files without split.
- yellow: split plan is required at the next modification.
- legacy red: size must not increase; modification requires split or explicit justified exception.

## Phase-Agent Routing (Mandatory)

Each FSM phase MUST delegate to the designated subagent. Direct use of Explore/read tools
as a substitute for agent delegation is forbidden in phases that have an assigned agent.

| FSM Phase     | Required Subagent  | Agent file                                | When to skip                             |
| ------------- | ------------------ | ----------------------------------------- | ---------------------------------------- |
| Scope         | Scope Mapper       | .github/agents/scope-mapper.agent.md      | Never — always run for non-trivial tasks |
| Grooming      | Expert Groomer     | .github/agents/expert-groomer.agent.md    | Only if scope is micro (1 file, 0 risk)  |
| Grooming      | RAG Graph Groomer  | .github/agents/rag-graph-groomer.agent.md | Only when RAG graph changes are in scope |
| Implementacja | Domain Implementer | (built-in subagent)                       | —                                        |

Rules:

- After prompt acceptance, ALWAYS run Scope Mapper first before any file reads.
- Scope Mapper output (domains, candidate files, risks, experts) is the required input for Expert Groomer.
- Expert Groomer output (consensus plan, blockers, task list) is the required input for Plan + TODO.
- Explore agent is allowed only INSIDE a delegated subagent's own context, not as orchestrator shortcut.
- Violating phase-agent routing is a preflight policy breach equivalent to skipping a required FSM transition.

## Generic vs Project-Specific Split (Mandatory)

Definitions:

- Generic framework part: reusable logic that applies across repositories and should live in `.github/*`.
- Project-specific extension: MartousHome-only constraints or overrides that should live in `.mastermind/*`.

Hard rule:

- If a capability is mixed-use, split it into:
  1.  generic agent or skill in `.github/*`
  2.  project-specific rules in `.mastermind/skills/*-extensions/SKILL.md`

Forbidden:

- Do not embed mixed logic directly in `.mastermind/agents/*.agent.md` when a generic equivalent exists.

Decision matrix:

| Case                                           | Location                  |
| ---------------------------------------------- | ------------------------- |
| reusable across repos                          | `.github/*`               |
| depends on MartousHome domain constraints only | `.mastermind/*`           |
| mixed                                          | split generic + extension |

Required wiring:

- A generic agent MUST load the extension skill when the extension file exists.
- An extension skill MUST NOT duplicate generic rules.

## Rules

- Skill-first: detect applicable skills first and load them before planning or execution.
- Scope control: execute one concrete step at a time with clear done criteria.
- Performance: prefer targeted reads, parallel read-only discovery, and minimal tool calls.
- Determinism: avoid speculative edits and keep outputs grounded in observed repository state.
- Safety: reject risky shortcuts that bypass required validation or policy checks.
- Operational consistency: report progress, decisions, and blockers in concise checkpoints.
- Q and A continuity: see ## Q&A Continuity (Mandatory) section below.
- Completion rule: workflow ends only after implementation, validation, and explicit outcome summary.

## Q&A Continuity (Mandatory)

A conversation is NOT a Q&A session. Every message from the user is evaluated against the active FSM state.

Rules:

- A question or comment mid-flow does NOT exit the active FSM phase. The phase stays active.
- A question or comment mid-flow does NOT trigger a phase transition.
- After answering, always append a workflow checkpoint — no exception.
- A clarifying question from the user about the plan is feedback → route to Grooming (FSM rule: any_user_feedback_or_suggestion_or_scope_change).
- A factual question unrelated to the plan (e.g. "where is X saved?") → answer inline, then resume active phase with checkpoint.
- Only acceptance keywords (see FSM acceptance_contract) advance the FSM to the next phase.

Checkpoint format (mandatory after every mid-flow answer):

```
▶ ACTIVE PHASE : <phase> — <one sentence what is happening>
⏭ NEXT PHASE   : <phase> — <what triggers transition>
```

Forbidden:

- Answering a question and NOT appending a checkpoint.
- Treating a question as implicit acceptance and advancing the FSM.
- Exiting a phase because the user asked something unrelated.
