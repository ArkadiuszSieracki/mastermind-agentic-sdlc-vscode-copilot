---
name: starter-workflow
description: Starter prompt for launching the agent pipeline, with mandatory prompt improvement by Prompt Architect before Domain Orchestrator.
argument-hint: Simply write what you want to achieve; optionally add context, constraints, and what you consider done.
agent: Domain Orchestrator
---

Use this starter as the first message for orchestration.

## Step 0: Prompt improvement (mandatory)

Before the Domain Orchestrator pipeline starts, go through Prompt Architect:

1. Analyze the input prompt (gaps, ambiguities, interpretation risks).
2. Improve the prompt to executable form: goal, scope, constraints, done.
3. Show the improved prompt to the user and get explicit acceptance.
4. Only after acceptance, start the pipeline (Scope → next phases).

Deterministic shortcut:

- If the prompt is already complete (`goal + scope + done`), skip steps 2–3 and go directly to Scope.

## How to write (simple and natural)

- No need to follow a template.
- 1–3 sentences is enough: what we're doing and how we'll know it works.
- You can write loosely, e.g. "let's find large files and split them".

## Useful to include (optional)

- Business/technical goal.
- Scope: frontend/backend/both (if you want to specify).
- Constraints: SOLID, DRY, KISS, DDD, performance, security.
- Tests required for the change (Reqnroll/Cucumber/pytest-bdd).
- Done criterion.
- Whether runtime debug is needed (and port), if the problem involves running UI.

## How the orchestrator should read this

- Use Domain Orchestrator and match the level of detail to the task.
- Do not reject a prompt just because it lacks formal fields.
- Clarify gaps with a minimal set of questions only when critical.
- Always respect `.github/copilot-instructions.md`.
- Transitions and gates are enforced by the FSM in `.mastermind/workflow-fsm.json`.
- Report briefly: phase → action → result → next step.

## Examples of real starter messages

```
Let's find large files and split them by domain.
Remember SOLID/DRY/KISS, BDD tests and user docs for every change if missing.
```

```
Frontend won't start after npm run dev, fix it and check at runtime on port 5174.
Done: page loads, no console errors, build and tests pass.
```

```
Add recording export (backend + frontend) across domains.
Done: endpoint returns Result<T>, frontend via React Query, Reqnroll and Cucumber tests green.
```

## Short fallback (when you want maximum brevity)

You can start with just one line:

```
Goal: <what we're doing now>. Done: <how we verify it's finished>.
```
