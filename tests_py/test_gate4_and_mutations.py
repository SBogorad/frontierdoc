import copy
import json
import sys
import unittest
from pathlib import Path

PKG_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PKG_ROOT / "scripts"))

import validate_interactive_scenarios_gate4 as g4


class TestGate4ContractsAndMutations(unittest.TestCase):
    def setUp(self) -> None:
        self.scenarios = json.loads(
            (PKG_ROOT / "contracts" / "interactive_scenarios_v1.json").read_text(encoding="utf-8")
        )
        self.bridge = json.loads(
            (PKG_ROOT / "contracts" / "ui_bridge_modules_v1.json").read_text(encoding="utf-8")
        )
        self.sync_idx = json.loads(
            (PKG_ROOT / "fixtures" / "sync_index_v1_sample.json").read_text(encoding="utf-8")
        )
        self.comments = json.loads(
            (PKG_ROOT / "fixtures" / "gdocs_comments_export_v1_sample.json").read_text(encoding="utf-8")
        )
        self.mini_corpus = {
            "cases": [
                {"id": "DG-E-001", "expected": {"allowed": True, "reason_codes": []}},
                {"id": "DG-E-005", "expected": {"allowed": False, "reason_codes": ["UIC-IRS-30301-CUMULATIVE"]}},
                {"id": "DG-E-091", "expected": {"allowed": False, "reason_codes": ["MOREQ-DOC-GRAPH"]}},
                {"id": "PC-01", "expected": {"allowed": True, "reason_codes": []}},
                {"id": "PC-13", "expected": {"allowed": True, "reason_codes": []}},
                {"id": "PC-14", "expected": {"allowed": False, "reason_codes": ["SIGNATORY_NOT_HUMAN"]}},
                {"id": "PC-20", "expected": {"allowed": True, "reason_codes": []}},
                {"id": "PC-24", "expected": {"allowed": True, "reason_codes": []}},
                {"id": "PC-25", "expected": {"allowed": False, "reason_codes": ["SIGNATORY_NOT_HUMAN"]}},
                {"id": "PC-26", "expected": {"allowed": False, "reason_codes": ["HUMAN_OWNER_ACCEPTANCE_MISSING"]}},
            ]
        }

    # --- GREEN BASELINE ---
    def test_green_baseline_all_contracts(self) -> None:
        self.assertEqual(g4.validate_interactive_scenarios(self.scenarios, self.mini_corpus), [])
        self.assertEqual(g4.validate_ui_bridge_modules(self.bridge), [])
        self.assertEqual(g4.validate_sync_index(self.sync_idx), [])
        self.assertEqual(g4.validate_gdocs_comments_export(self.comments), [])

    # --- CONTROL MUTATIONS (RED PROOFS) ---
    def test_mutation_m1_forbidden_expected_codes_fails_red(self) -> None:
        mut = copy.deepcopy(self.scenarios)
        mut["scenarios"][0]["steps"][1]["expected_codes"] = ["UIC-IRS-30301-CUMULATIVE"]
        errs = g4.validate_interactive_scenarios(mut, self.mini_corpus)
        self.assertTrue(any("FORBIDDEN_EXPECTED_CODES" in e for e in errs), errs)

    def test_mutation_m2_unknown_corpus_case_id_fails_red(self) -> None:
        mut = copy.deepcopy(self.scenarios)
        mut["scenarios"][0]["steps"][0]["corpus_case_id"] = "DG-E-999"
        errs = g4.validate_interactive_scenarios(mut, self.mini_corpus)
        self.assertTrue(any("NOT FOUND in parity_corpus.json" in e for e in errs), errs)

    def test_mutation_m3_invalid_agent_policy_level_fails_red(self) -> None:
        mut = copy.deepcopy(self.scenarios)
        mut["scenarios"][0]["agent_policy_level_expected"] = 5
        errs = g4.validate_interactive_scenarios(mut, self.mini_corpus)
        self.assertTrue(any("agent_policy_level_expected" in e for e in errs), errs)

    def test_mutation_m4_missing_data_result_marker_fails_red(self) -> None:
        mut = copy.deepcopy(self.scenarios)
        mut["result_card_contract"]["required_data_attributes"].remove("data-result")
        errs = g4.validate_interactive_scenarios(mut, self.mini_corpus)
        self.assertTrue(any("required_data_attributes" in e for e in errs), errs)

    def test_mutation_m5_ui_bridge_18_literal_fails_red(self) -> None:
        mut = copy.deepcopy(self.bridge)
        mut["sign_profile_count"] = 18
        errs = g4.validate_ui_bridge_modules(mut)
        self.assertTrue(any("sign_profile_count" in e for e in errs), errs)

    def test_mutation_m6_runtime_code_in_parity_corpus_fails_red(self) -> None:
        mut_corpus = copy.deepcopy(self.mini_corpus)
        mut_corpus["cases"].append(
            {"id": "PC-99", "expected": {"allowed": False, "reason_codes": ["ENGINE-UNAVAILABLE"]}}
        )
        errs = g4.validate_interactive_scenarios(self.scenarios, mut_corpus)
        self.assertTrue(any("RUNTIME_CODE_IN_PARITY_CORPUS" in e for e in errs), errs)

    def test_mutation_m7_sync_index_broken_next_number_fails_red(self) -> None:
        mut = copy.deepcopy(self.sync_idx)
        mut["next_number"] = 517
        errs = g4.validate_sync_index(mut)
        self.assertTrue(any("next_number" in e for e in errs), errs)

    def test_mutation_m8_gdocs_comment_status_mismatch_fails_red(self) -> None:
        mut = copy.deepcopy(self.comments)
        mut["comments"][0]["status"] = "resolved"
        mut["comments"][0]["resolved"] = False
        errs = g4.validate_gdocs_comments_export(mut)
        self.assertTrue(any("resolved" in e for e in errs), errs)


if __name__ == "__main__":
    unittest.main()
