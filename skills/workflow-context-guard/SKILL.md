---
name: workflow-context-guard
description: "Control context budget and file-reading discipline. Use for: token reduction and scope minimization."
argument-hint: "Provide task and file scope; the skill will return how to reduce context and keep iteration stable."
---

## workflow-context-guard

Goal: keep token cost low and context consistent during iteration.

### Rules

1. Read only files related to current task.
2. Maximum 3 active-context files per step.
3. Avoid repeated reads of same fragments without new need.
4. Summarize results into operational facts (decision, risk, next step).
5. Under context limit, narrow scope to one micro-step and confirm status before next change.

### Step checklist

- Is file scope minimal?
- Does task have unambiguous DoD?
- Were decisions saved in TODO/step report?
