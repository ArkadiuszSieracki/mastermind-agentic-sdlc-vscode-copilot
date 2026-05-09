"""Skill: preflight — deterministic rule derivation from action_type + files.

This module contains NO LLM calls.  Rules are derived from a static mapping
(the "C# deterministic logic" referenced in the spec) and optionally tightened
based on which files are touched.
"""

from __future__ import annotations

from mastermind_mcp.schemas import ActionType, PreflightResult, PreflightRules

# ---------------------------------------------------------------------------
# Static rule table — one entry per ActionType
# ---------------------------------------------------------------------------

_BASE_RULES: dict[ActionType, dict] = {
    ActionType.UI_FIX: {
        "max_lines_per_file": 200,
        "required_tests": ["unit", "snapshot"],
        "forbidden_patterns": ["business logic in view", "DateTime.Now", "static state"],
        "naming_rules": ["PascalCase for components", "camelCase for props"],
        "boundaries": ["UI cannot call Domain directly", "UI cannot call DB directly"],
        "xml_docs_required": False,
        "changelog_required": True,
    },
    ActionType.DOMAIN_FIX: {
        "max_lines_per_file": 300,
        "required_tests": ["unit", "integration"],
        "forbidden_patterns": ["DateTime.Now", "static state", "UI references in Domain"],
        "naming_rules": ["PascalCase for classes", "PascalCase for methods"],
        "boundaries": ["Domain cannot reference UI", "Domain cannot reference Infrastructure directly"],
        "xml_docs_required": True,
        "changelog_required": True,
    },
    ActionType.WORKFLOW_FIX: {
        "max_lines_per_file": 250,
        "required_tests": ["unit", "integration", "e2e"],
        "forbidden_patterns": ["DateTime.Now", "hardcoded timeouts", "static state"],
        "naming_rules": ["PascalCase for classes", "Verb+Noun for methods"],
        "boundaries": ["Workflow cannot reference UI directly"],
        "xml_docs_required": True,
        "changelog_required": True,
    },
    ActionType.EVENT_HANDLER_FIX: {
        "max_lines_per_file": 150,
        "required_tests": ["unit"],
        "forbidden_patterns": ["blocking calls in handler", "DateTime.Now", "static state"],
        "naming_rules": ["On+EventName for handlers", "PascalCase for classes"],
        "boundaries": ["Handler must not mutate shared state directly"],
        "xml_docs_required": False,
        "changelog_required": True,
    },
    ActionType.STATE_MACHINE_FIX: {
        "max_lines_per_file": 200,
        "required_tests": ["unit", "state-transition"],
        "forbidden_patterns": ["DateTime.Now", "static state", "implicit transitions"],
        "naming_rules": ["PascalCase for states", "PascalCase for transitions"],
        "boundaries": ["State machine must not perform IO"],
        "xml_docs_required": True,
        "changelog_required": True,
    },
    ActionType.FEATURE_ADD: {
        "max_lines_per_file": 300,
        "required_tests": ["unit", "integration", "e2e"],
        "forbidden_patterns": ["DateTime.Now", "hardcoded strings", "static state"],
        "naming_rules": ["PascalCase for classes", "Verb+Noun for methods"],
        "boundaries": ["Follow layered architecture boundaries"],
        "xml_docs_required": True,
        "changelog_required": True,
    },
    ActionType.BUGFIX: {
        "max_lines_per_file": 200,
        "required_tests": ["unit", "regression"],
        "forbidden_patterns": ["DateTime.Now", "static state"],
        "naming_rules": ["PascalCase for classes"],
        "boundaries": ["Fix must not cross architecture boundaries"],
        "xml_docs_required": False,
        "changelog_required": True,
    },
}

# If any touched file is a test file, enforce stricter line limit
_TEST_FILE_MARKERS = (".test.", ".spec.", "Test", "Spec", "_tests")


def _is_test_file(path: str) -> bool:
    return any(marker in path for marker in _TEST_FILE_MARKERS)


def compute_rules(action_type: ActionType, touched_files: list[str]) -> PreflightResult:
    base = dict(_BASE_RULES[action_type])

    # Tighten line limit when test files are touched
    if any(_is_test_file(f) for f in touched_files):
        base["max_lines_per_file"] = min(base["max_lines_per_file"], 150)
        if "unit" not in base["required_tests"]:
            base["required_tests"].append("unit")

    return PreflightResult(rules=PreflightRules(**base))
