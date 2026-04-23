---
name: repo-discovery-init
description: "Bootstrap skill for repository discovery. Use when you need to identify the stack, source roots, test roots, domain boundaries, and whether a project already has a Mastermind layer or graph artifacts."
argument-hint: "Provide the repository root and whether you want quick discovery or a full bootstrap scan."
---

# repo-discovery-init

Purpose: discover the real project structure before any project-specific Copilot setup is generated.

## Use When

- A repository has no `.mastermind` layer yet.
- You need to detect active languages and source roots.
- You need to identify backend, frontend, test, and Python/ML roots.
- You need to decide what belongs in neutral `.github` vs project-specific `.mastermind`.

## Required Outputs

1. Detected language and framework inventory.
2. Candidate source roots and test roots.
3. Candidate project paths for `.mastermind/project-paths.json`.
4. Signal whether graph artifacts already exist.
5. Signal whether `.mastermind/agent-paths.json` already exists.

## Minimum Checklist

- Detect top-level code roots.
- Detect test roots and BDD locations.
- Detect whether project-specific runtime artifacts still leak into `.github`.
- Detect whether repository-specific standards are already encoded in instructions or skills.
- Produce a short list of items that require explicit user confirmation.

## Do Not

- Invent standards.
- Create project-specific agents before discovery is complete.
- Assume a graph exists if only partial artifacts are present.
