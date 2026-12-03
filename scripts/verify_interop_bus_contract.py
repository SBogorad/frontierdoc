#!/usr/bin/env python3
"""Minimal cloud-sandbox verifier for sync_v66_1_interop_bus_contract v1.1 (#567)."""
import json, re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
contract = json.loads((ROOT / "contracts" / "interop_event_v1.json").read_text(encoding="utf-8"))
schema = json.loads((ROOT / "schemas" / "interop_event_v1.schema.json").read_text(encoding="utf-8"))
cards_doc = json.loads((ROOT / "fixtures" / "decision_cards_week1_v1.json").read_text(encoding="utf-8"))
ex_src = (ROOT / "lib" / "frontier_doc" / "security" / "interop_bus_referee.ex").read_text(encoding="utf-8")

assert contract["version"] == "1.4.0"
assert contract["auth_bus_v1"]["timestamp_checked_before_key_read"] is True
assert contract["auth_bus_v1"]["client_trust_level_forbidden"] is True
assert contract["auth_bus_v1"]["orca_bridge_policy"]["bridge_only"] is True
assert schema["not"] == {"required": ["trust_level"]}
assert "auth_proof" in schema["required"]
assert "base_state_hash" in schema["required"]

# Check DEC-001..003 match #567 §1 p.5 and independent objection authors
assert len(cards_doc["cards"]) == 3
assert "corrupted" in cards_doc["cards"][0]["title_ru"]
for c in cards_doc["cards"]:
    assert c["proposal_author_id"] != c["objection_author_id"]
    assert c["default_safe_action"] == "reject"

# Ensure 100% @spec and NO bypass validate_event/2 wrapper
pub_defs = re.findall(r"^\s+def\s+([a-z0-9_?!]+)\(", ex_src, re.M)
specs = re.findall(r"^\s+@spec\s+([a-z0-9_?!]+)\(", ex_src, re.M)
assert pub_defs and set(pub_defs) == set(specs), f"Spec mismatch: defs={pub_defs} specs={specs}"
assert "def validate_event(event, %VerifiedActor{} = verified" in ex_src
for code in ("REF-05", "REF-06", "REF-07", "REF-08", "REF-09", "BUS-04", "bus06_fingerprint_mismatch", "REF-10", "MAYBE_SENT_AWAIT_IDEMPOTENCY_RECONCILIATION"):
    assert code in ex_src, f"Missing {code}"

assert "Base.decode64(pub_b64)" in ex_src, "BUS-06 must hash decoded pubkey bytes"
assert "def valid_bus06_fingerprint?" in ex_src, "valid_bus06_fingerprint?/2 must be public"
print("V66_INTEROP_BUS_CONTRACT_V1_4_VERIFY_PASS")
