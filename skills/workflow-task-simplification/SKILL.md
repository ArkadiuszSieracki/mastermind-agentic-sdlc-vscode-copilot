---
name: workflow-task-simplification
description: "Split work into micro-tasks with measurable DoD and validation. Use for: overly broad scope, task inflation, missing done criteria."
argument-hint: "Provide goal and file list; the skill will split this into micro-tasks of 1-3 files with validation."
---

## workflow-task-simplification

Goal: split changes into micro-tasks that can be completed in a single iteration.

### Split rules

1. One task covers one functional goal.
2. 1-3 files per task.
3. Each task has measurable DoD.
4. Each task has an assigned validation test.

### Micro-task template

- Task: action name
- Files: file list
- DoD: completion criteria
- Validation: build/test/lint command

### Anti-patterns

- Task "refactor everything".
- Task without a test.
- Task crossing more than one domain without justification.
