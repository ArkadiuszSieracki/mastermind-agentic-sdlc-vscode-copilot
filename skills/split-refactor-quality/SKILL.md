---
name: split-refactor-quality
description: "Split code into smaller units and refactor while preserving DRY/KISS/SOLID. Use for: god file, large classes/components, too many responsibilities, too many constructor dependencies, domain split."
argument-hint: "Provide file or domain and the refactoring goal; the agent will propose and execute a safe split into smaller modules."
---

# Split + Refactor Quality

## When to use

- File has 150+ lines and is growing quickly
- File has 200+ lines (mandatory split),
- If splitting a file introduces performance risk (for example audio recording pipeline), more lines are acceptable, but strong tests and SOLID compliance are required.
- Class/component has multiple responsibilities
- Constructor has too many dependencies
- Code contains duplications and poor testability

## Mandatory rules

- Preserve DRY, KISS, and SOLID during the whole refactor.
- Do not use partial class (or equivalents in other languages) as a workaround for file size limits.
- File with 200+ lines must always be split into new domain classes/entities/modules.
- For 150-199 lines, plan split immediately if scope grows or responsibilities are mixed.
- Limit constructor dependencies via factories and composition.
- C#: do not pass primitive types to constructors (string/int/bool/decimal). Use value objects, options, or dedicated contracts.
- React/Python: in domain logic, avoid "bags of primitives"; prefer models/contracts (interfaces, dataclass, TypedDict). In simple UI/helpers, primitives are acceptable.

## How to split code

1. Identify responsibility axes (for example validation, mapping, IO, orchestration, policy).
2. Extract separate entities/modules for each responsibility axis.
3. Move infrastructure-dependent logic to infra/persistence/api layer.
4. Preserve domain boundaries and naming consistent with domain language.
5. Keep a thin entry point (facade/handler/hook), delegating to smaller units.

## Anti-patterns (BLOCKER)

- "God file" kept despite 200+ lines
- Split via partial class instead of real responsibility split
- C# constructor taking many services and primitive types as parameters
- Mixing domain logic with UI/infrastructure

## Checklist

- [ ] No files above 200+ lines after the change
- [ ] Each new entity has one primary responsibility
- [ ] No partial class / equivalent workarounds
- [ ] Fewer constructor dependencies (factory/composition)
- [ ] C#: no primitive constructor types
- [ ] React/Python: no "bags of primitives" in domain logic
- [ ] DRY/KISS/SOLID preserved
- [ ] Tests added and adequate to the change (Reqnroll/Cucumber/pytest-bdd)
