---
name: workflow-security-gate
description: "Quick security gate for code iterations. Use for: authz/authn, injection, unsafe rendering, secrets, endpoint hardening."
argument-hint: "Provide changed files and change type; skill returns PASS/WARN/BLOCK with a list of risks and minimal fixes."
---

# workflow-security-gate

Goal: detect critical vulnerabilities without a full security review stage.

## Minimum checklist

1. User input:

- no SQL injection / command injection
- data validation and size restriction

2. UI rendering:

- no unsafe HTML injection
- correct labels and event control

3. Endpoints/API:

- authorization of access to resources
- error normalization without leaking details

4. Secrets and configuration:

- no secrets in code or tests
- no logging of tokens/passwords/keys

## Result

- PASS: no critical problems
- WARN: medium risks, possible to close in this iteration
- BLOCK: critical vulnerability (iteration cannot be completed)
