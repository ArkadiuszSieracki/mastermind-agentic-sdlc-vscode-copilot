---
name: preflight-gate
description: "Preflight policy for boundary, i18n, styling, property drilling, and test targeting with pass metrics."
---

## Quick Reference

- Run preflight checks before merge-oriented validation.
- Verify boundary integrity, i18n coverage, style policy, and property drilling limits.
- Confirm test target selection matches changed domains.
- Report both PreflightChecksPassed and PreflightChecksTotal.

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

## Rules

- Boundary check: confirm changes stay in the correct domain/layer and avoid cross-domain leakage.
- i18n check: all user-facing text must come from localization resources.
- Style check: enforce approved UI styling rules and reject forbidden styling patterns.
- Property drilling check: flag props passed through 2+ levels when reducer/context is required.
- Test target check: map changed files to the minimal required test set and execute targeted validation.
- A preflight result is valid only when metrics are emitted as integers:
  - PreflightChecksPassed
  - PreflightChecksTotal
- Gate passes only when PreflightChecksPassed equals PreflightChecksTotal.
