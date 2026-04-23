---
name: workflow-ui-ux-gate
description: "Continuous UI/UX quality gate without a separate stage. Use for: responsiveness, i18n, loading/empty/error states, a11y."
argument-hint: "Provide a component/screen; the skill will return ACCEPTANCE/NOTES/BLOCKER status with a list of issues."
---

## workflow-ui-ux-gate

Goal: continuous UI quality gate without a separate stage agent.

### UI acceptance criteria

1. Mobile-first responsiveness (`xs` to `xl`).
2. No hardcoded text (i18n).
3. Clear states: loading, empty, error.
4. No accessibility regressions: contrast, focus, icon labels.

### Reporting

- Status: `ACCEPTANCE`, `NOTES`, `BLOCKER`.
- For a blocker: file, cause, remediation recommendation.
