---
name: copilot-init
description: Initialize a project-specific Copilot + Mastermind layer for the current repository. Use when you need to bootstrap project standards, detect stack, build or refresh the graph, define preflight profiles, and set up project-specific agents and skills under .mastermind.
argument-hint: Describe the repository you want to bootstrap. Optionally add known languages, constraints, and whether a graph already exists.
agent: Domain Implementer
---

Use this prompt to bootstrap the project-specific Copilot layer.

## Goal

Turn the current repository into a workspace with:

- neutral reusable core in `.github`
- project-specific knowledge in `.mastermind`
- explicit user-approved standards, preflights, and expert roster
- graph bootstrap or refresh when needed

## Required flow

1. Detect the repository structure and stack.
2. Check whether `.mastermind/project-paths.json`, `.mastermind/agent-paths.json`, and graph artifacts already exist.
3. If the graph is missing, analyze the repository and build the initial graph.
4. Ask the user for standards and decisions that cannot be inferred safely:
   - languages in active use
   - coding standards and architectural rules
   - required preflight checks
   - required test profiles
   - which agents/skills should stay neutral vs project-specific
5. Save project-specific configuration under `.mastermind`.
6. Propose or create project-specific agents and skills under `.mastermind/agents` and `.mastermind/skills`.
7. Return a short bootstrap report with:
   - detected stack
   - created or updated files
   - open decisions still waiting for user confirmation

## Constraints

- Keep reusable platform logic in `.github`.
- Put repository-specific rules, standards, language conventions, and domain knowledge in `.mastermind`.
- Do not assume coding standards without either evidence from the repository or explicit user confirmation.
- If a graph is missing, prefer building it before creating advanced project-specific routing.
- Keep the user in the loop for standards, preflights, and expert roster.

## Expected outputs

- `.mastermind/project-paths.json`
- `.mastermind/agent-paths.json`
- `.mastermind/skills/*`
- `.mastermind/agents/*`
- optional graph refresh/build summary
