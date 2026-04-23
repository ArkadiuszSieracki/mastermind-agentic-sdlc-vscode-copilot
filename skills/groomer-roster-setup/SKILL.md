---
name: groomer-roster-setup
description: "Interactive bootstrap skill for building a project-specific grooming roster. Use when you need to define which experts, reviewers, and domain specialists should participate in planning and validation for this repository."
argument-hint: "Provide the repository root and the domains or stacks that need dedicated experts."
---

# groomer-roster-setup

Purpose: define the repository-specific grooming and expert model under `.mastermind`.

## Use When

- A project needs domain-specific experts beyond the neutral core.
- The user wants a custom groomer setup per stack.
- Planning must reflect repository-specific architecture and quality constraints.

## What To Define

1. Which experts exist per stack or domain.
2. Which experts are required vs optional.
3. Which experts are used for planning, implementation, review, and testing.
4. Which experts are neutral reusable roles vs project-specific roles.

## Outputs

- Project-specific grooming roster.
- Mapping between domain, expert, and workflow phase.
- A short rationale for each added project-specific expert.

## Guardrails

- Do not create too many overlapping experts.
- Prefer a minimal roster with clear responsibilities.
- Keep the user in the loop for expert scope and required approvals.
