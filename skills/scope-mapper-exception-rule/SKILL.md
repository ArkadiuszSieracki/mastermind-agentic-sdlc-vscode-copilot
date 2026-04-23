---
name: scope-mapper-exception-rule
description: "Read-only exception for single-command or single-script flows with strict no-write constraints."
---

## Quick Reference

- Exception is allowed only for read-only single-command or single-script execution.
- The command must be deterministic, bounded, and directly tied to the current question.
- Exception is forbidden if any write, mutate, or side-effect risk exists.
- If in doubt, use normal scope mapping and explicit task decomposition.

## Rules

- Use the exception only when exactly one command or one script call is sufficient to answer the request.
- Allowed actions are read-only: inspect, list, search, status, or validate without modifying files, state, or environment.
- The exception must not be used for multi-step diagnosis, chained commands, or iterative probing.
- Do not use the exception when output can be ambiguous, stale, or requires follow-up edits.
- Do not use the exception for commands that may trigger build artifacts, cache writes, lock files, network mutations, or background jobs.
- Do not use the exception when security, compliance, or permission boundaries are unclear.
- If any forbidden condition appears, stop and switch to standard scoped workflow with explicit checks.
