---
name: workflow-refactor-docs
description: "Refactor gate + documentation in one loop. Use for: closing quality after a change and checking whether documentation was updated."
argument-hint: "Provide change scope and whether user behavior changes; the skill will return required refactor and docs steps."
---

## workflow-refactor-docs

Goal: close code quality and documentation in the same implementation loop.

### Refactor gate

1. Remove duplication within the change scope.
2. Limit size of new classes/modules (target <200 LOC).
3. Clean up naming and domain responsibilities.

### Documentation gate

1. If user behavior changes, update user documentation.
2. Add changelog entry for significant changes.
3. For complex flows, add a short usage example.

### Extended Definition of Done

- Code passes build + tests.
- Refactor quality evaluated.
- Documentation updated (if required).
