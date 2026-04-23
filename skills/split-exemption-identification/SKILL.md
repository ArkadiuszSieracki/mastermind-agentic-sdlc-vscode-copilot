---
name: split-exemption-identification
description: "Identification of files that should not be split despite their size. Use for: registry/icon maps, dictionaries, generated code, migration snapshots, central contracts and aggregation files."
argument-hint: "Provide file and domain context; skill returns decision keep-single/split-required/split-optional with justification and guardrails."
---

# Split Exemption Identification

## Goal

This skill reduces false positives in split refactoring.
Not every large file needs to be split - some files are intentionally central and splitting them worsens readability, discoverability, or API cohesion.

## When to use

- File is primarily a collection of constants/maps/definitions (e.g. `icons.ts`, dictionaries, registry).
- File is auto-generated (codegen, snapshots, migrations).
- File is an export aggregation point (public API barrel) and contains no logic.
- File contains contracts that must remain central for domain readability.

## Decision (required format)

Always return one of the decisions:

- `keep-single` - file stays as a single entity.
- `split-optional` - split possible but not required now.
- `split-required` - split required (multi-responsibility logic / architecture violations).

Attach to the decision:

1. 2-4 concrete domain reasons.
2. Risk of leaving the file without a split.
3. Guardrails (what must be met to maintain `keep-single`).

## Guardrails for `keep-single`

All conditions must be met for a file kept as a single entity:

- No business logic (conditions, flows, IO, side-effects) beyond simple mapping.
- No style or i18n violations for the given layer.
- Stable file role (registry/contracts/aggregation) confirmed by name and domain location.
- Architectural comment added to the iteration report: why `keep-single`.

## Red flags (forces `split-required`)

- File mixes roles: registry + logic + orchestration.
- Growing number of conditions and helper functions.
- Difficulty testing (large number of scenarios hidden in one entity).
- Ambiguous responsibility and frequent merge conflicts.

## Practical example

`icons.ts`:

- If primarily icon sets and mappings => `keep-single`.
- If transformation logic, conditions, and side-effects appear => `split-required` (e.g. `icons.registry.ts` + `icons.model.ts` + `icons.resolve.ts`).

`pcm-processor.js` (AudioWorklet):

- Technical environment limitation: `AudioWorkletGlobalScope` does not support ES module imports.
- File must be loaded as a single standalone script via `context.audioWorklet.addModule()`.
- Even when size grows => `keep-single`. Threshold: ~120 lines; above that review responsibilities (no split).
- Guardrails: no domain logic (e.g. transcript parsing) inside the processor; configuration via `port.onmessage`.

## Definition of Done

- Decision `keep-single/split-optional/split-required` is explicit.
- Justification contains reasons and guardrails.
- Decision is recorded in the iteration report and tied to the `PFR` metric (preflight pass).
