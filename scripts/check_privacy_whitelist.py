#!/usr/bin/env python3
"""Fail-closed privacy whitelist gate for employee potential profiles (Aegis v56.0.0)."""
import json
import sys

ALLOWED_KEYS = {
    "employee_id",
    "role",
    "skills",
    "growth_skills",
    "daily_capacity_min",
    "assigned_min",
    "routine_min",
    "focus_window_active",
    "max_load_ratio",
}


def validate_profile(obj):
    if not isinstance(obj, dict):
        return ["profile must be a JSON object"]
    extra = sorted(set(obj.keys()) - ALLOWED_KEYS)
    return [f"forbidden_or_unknown_field:{k}" for k in extra]


if __name__ == "__main__":
    if "--self-test" in sys.argv:
        assert validate_profile({"employee_id": "1", "skills": ["routing"]}) == []
        bad = validate_profile({"employee_id": "1", "salary_rub": 100000, "health_status": "ok"})
        assert len(bad) == 2, bad
        print("PRIVACY_WHITELIST_GATE_OK 2/2")
        sys.exit(0)
    data = json.load(sys.stdin)
    violations = validate_profile(data)
    if violations:
        print(json.dumps({"status": "FAIL", "violations": violations}, ensure_ascii=False))
        sys.exit(2)
    print(json.dumps({"status": "PASS", "violations": []}, ensure_ascii=False))
