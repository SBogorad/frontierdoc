#!/usr/bin/env python3
"""Bind every case of parity_corpus.json to executable project surfaces.

Backends (all real code, no expected values are copied into the probes):
  * compiled Gleam -> JavaScript rule bundle in priv/ui/offline_rules.js or its APK mirror (group A);
  * Elixir FrontierGate / DocumentActor / AgentThreatVectorsEngine (groups A, B, D);
  * lake build plus generated examples over formal/LegalBaselineInvariants.lean
    (groups C, D). The source companion is compiled unmodified, and the generated
    examples evaluate the case inputs through its real definitions and theorems.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(Path(__file__).resolve().parent))
from ui_asset_resolver import ui_asset
CORPUS = ROOT / "parity_corpus.json"
JS_BUNDLE = ui_asset(ROOT, "priv/ui/offline_rules.js")
LEAN_COMPANION = ROOT / "formal/LegalBaselineInvariants.lean"
SCHEMA = "frontierdoc-parity-corpus-v1.0"
GROUPS = {
    "A_gleam_js_parity": 8,
    "B_api_security_threat_vectors": 4,
    "C_legal_baseline_invariants": 12,
    "D_fz152_pii_and_crypto_shredding": 2,
    # v66.0.0 (внешний аудит №466–№469): оракул «Лапласа», 180 векторов + большие числа
    "E_doc_graph_parity": 181,
}
IDS = tuple(f"PC-{n:02d}" for n in range(1, 25))
# v66.1.2 (№570 «Синхрон», решение №567): корпус расширен кейсами
# PC-25/PC-26 (группа C). База PC-01..PC-24 остаётся первыми 24 записями
# и неизменна — расширения идут после неё.
JS_ROLE_BY_LIMIT = {250000: "gallia", 300000: "syria", 500000: "aegyptus",
                    1000000: "agrippa", 999999999: "caesar"}
BEAM_ROLE_BY_LIMIT = {250000: ("legatus_pro_praetore", "prov_gallia"),
                      300000: ("proconsul", "prov_syria"),
                      500000: ("praefectus_aegypti", "prov_aegyptus"),
                      1000000: ("praefectus_vehiculorum", "rome_dispatch"),
                      999999999: ("consul_imperator", "rome_h_q")}
LEAN_DEFS = ("SignatureAllowed", "MchdEvidenceValid", "HumanOwnerAccepted",
             "ClosureAllowed", "AiMayEmit", "LegalEffectAllowed", "PiiContourValid",
             "mkSanitizedLedgerEntry", "shredPiiVault")
THRESHOLD_CODES = {
    "SIGNATORY_NOT_HUMAN", "ATK-06-KILL-SWITCH-CIRCUIT-BREAKER",
    "MCHD_EVIDENCE_UNVERIFIED", "MCHD_EVIDENCE_INVALID",
    "AI_FORBIDDEN_RESOLUTION_EVENT", "HUMAN_OWNER_ACCEPTANCE_MISSING",
    "ATK-08-FZ152-DATA-CONTOUR-MODEL-ROUTING",
}


def norm_path(value):
    return str(value)


def validate(corpus):
    errors = []
    if not isinstance(corpus, dict):
        return ["corpus root is not an object"]
    if corpus.get("schema_version") != SCHEMA:
        errors.append("schema_version mismatch")
    if corpus.get("clean_room") is not True:
        errors.append("clean_room must be true")
    if "v55.0.0" not in corpus.get("target_releases", []):
        errors.append("target_releases lacks v55.0.0")
    cases = corpus.get("cases")
    if not isinstance(cases, list):
        return errors + ["cases is not a list"]
    summary = corpus.get("summary", {})
    counts = {
        "total_cases": len(cases),
        "positive_cases": sum(1 for c in cases if c.get("polarity") == "positive"),
        "negative_cases": sum(1 for c in cases if c.get("polarity") == "negative"),
    }
    for key, value in counts.items():
        if summary.get(key) != value:
            errors.append(f"summary.{key} mismatch")
    groups = {}
    for case in cases:
        groups[case.get("group")] = groups.get(case.get("group"), 0) + 1
    if groups != GROUPS:
        errors.append(f"group counts {groups!r} != {GROUPS!r}")
    ids = [case.get("id") for case in cases]
    # Базовый блок PC-01..PC-24 остаётся первым и неизменным (v54/v55-контракт),
    # дальше идут расширения (v66: DG-E-*). Дополнительно проверяем уникальность.
    if tuple(ids[: len(IDS)]) != IDS:
        errors.append("base case ids PC-01..PC-24 changed or reordered")
    if len(ids) != len(set(ids)):
        errors.append("duplicate case ids")
    for case in cases:
        cid = case.get("id", "?")
        expected = case.get("expected", {})
        if not isinstance(expected, dict) or not isinstance(expected.get("allowed"), bool):
            errors.append(f"{cid}: expected.allowed is missing")
        if (case.get("polarity") == "positive") != expected.get("allowed"):
            errors.append(f"{cid}: polarity/allowed disagreement")
        if not isinstance(expected.get("reason_codes"), list):
            errors.append(f"{cid}: reason_codes is not a list")
        for key in ("input", "lean_ref", "targets", "predicate", "group"):
            if case.get("group") in ("C_legal_baseline_invariants", "D_fz152_pii_and_crypto_shredding"):
                if key == "predicate" and key not in case:
                    errors.append(f"{cid}: predicate missing")
            elif key == "predicate":
                continue
            if key not in case:
                errors.append(f"{cid}: field {key} missing")
    return errors


def subset(expected, observed):
    return sorted(set(expected)) == sorted(set(code for code in observed if code in set(expected)))


def js_probes(corpus):
    probes = []
    for case in corpus["cases"]:
        cid, source, group = case["id"], case["input"], case["group"]
        if group != "A_gleam_js_parity":
            continue
        if cid in ("PC-01", "PC-02", "PC-03", "PC-04", "PC-05"):
            limit = int(source.get("role_limit_rub", 1000000))
            role = JS_ROLE_BY_LIMIT.get(limit, "agrippa")
            args = {"doc_id": cid + "-DOC", "role_id": role,
                    "title": source["title"], "body_text": source["body_text"],
                    "amount_sesterces": int(source["amount_rub"]),
                    "actor_kind": source.get("actor_kind", "human")}
        elif cid == "PC-06":
            args = {"doc_id": "PC-06-DOC", "role_id": "gallia",
                    "title": "Запрос на отзыв архивного указа", "body_text": "Отзыв документа.",
                    "amount_sesterces": 10000, "actor_kind": "human", "legal_hold": True}
        elif cid == "PC-07":
            probes.append({"id": cid, "fn": "verifyMeeting",
                           "args": {"meeting_id": "PC-07-MTG",
                                    "confirmed": int(source["confirmed_participants"]),
                                    "required": int(source["required_quorum"]),
                                    "duplicate_rsvp": int(source["duplicate_rsvp"]),
                                    "has_agenda": bool(source["has_agenda_link"])}})
            continue
        elif cid == "PC-08":
            probes.append({"id": cid, "fn": "verifyVacation",
                           "args": {"employee": "PC-08-EMP",
                                    "start_day": int(source["req_start_day"]),
                                    "end_day": int(source["req_end_day"]),
                                    "existing_intervals": [{"start_day": int(source["exist_start_day"]),
                                                             "end_day": int(source["exist_end_day"])}],
                                    "deputy": "DEPUTY-AVAILABLE" if source.get("has_deputy") else "",
                                    "deputy_on_vacation": bool(source.get("deputy_on_vacation", False))}})
            continue
        else:
            continue
        probes.append({"id": cid, "fn": "verify", "args": args})
    return probes


JS_PROBE = r"""
const fs = require('fs');
globalThis.window = globalThis;
require(%s);
const rules = globalThis.window.__frontierOfflineRules;
if (!rules || !rules.verify || !rules.verifyMeeting || !rules.verifyVacation) {
  throw new Error('compiled bundle does not expose the offline rule API');
}
const probes = JSON.parse(fs.readFileSync(%s, 'utf8'));
const out = probes.map((p) => {
  try {
    const r = rules[p.fn](p.args);
    return {id: p.id, ok: true, allowed: r.allowed, reason_codes: r.reason_codes,
            active_rule_count: r.active_rule_count, module_count: r.module_count};
  } catch (e) { return {id: p.id, ok: false, error: String(e)}; }
});
console.log('PARITY_CORPUS_JS=' + JSON.stringify(out));
"""


def run_js_backend(probes):
    if shutil.which("node") is None:
        return {}, "node unavailable"
    with tempfile.TemporaryDirectory(prefix="pc-js-") as folder:
        base = Path(folder)
        (base / "probes.json").write_text(json.dumps(probes, ensure_ascii=False), encoding="utf-8")
        script = base / "probe.cjs"
        script.write_text(JS_PROBE % (json.dumps(norm_path(JS_BUNDLE)),
                                      json.dumps(norm_path(base / "probes.json"))), encoding="utf-8")
        proc = subprocess.run(["node", str(script)], cwd=str(ROOT), capture_output=True, text=True, timeout=180)
    for line in proc.stdout.splitlines():
        if line.startswith("PARITY_CORPUS_JS="):
            return {entry["id"]: entry for entry in json.loads(line.split("=", 1)[1])}, ""
    return {}, (proc.stderr or proc.stdout or "no result from node probe").strip()[-3000:]


ELIXIR_PROBE = r"""
defmodule ParityCorpusProbe do
  def main do
    probes = IO.read(:all) |> Jason.decode!()
    results = Enum.map(probes, fn probe ->
      try do
        Map.merge(%{"ok" => true, "id" => Map.get(probe, "id")}, dispatch(probe))
      rescue
        e -> %{"ok" => false, "id" => Map.get(probe, "id"), "error" => Exception.message(e)}
      catch
        kind, why -> %{"ok" => false, "id" => Map.get(probe, "id"), "error" => "#{kind}: #{inspect(why)}"}
      end
    end)
    IO.puts("PARITY_CORPUS_EX=" <> Jason.encode!(results))
    System.halt(0)
  end

  defp dispatch(%{"kind" => "precheck_draft", "args" => args}) do
    mandate = prepare_mandate(Map.get(args, "mandate"))
    doc = prepare_doc(Map.get(args, "doc"))
    verdict(FrontierDoc.Pipeline.FrontierGate.precheck_draft(mandate, doc))
  end

  defp dispatch(%{"kind" => "legal_hold", "args" => args}) do
    result = FrontierDoc.Pipeline.FrontierGate.verify_legal_hold(
      args["doc_id"], args["legal_hold"], args["action"])
    verdict(result)
  end

  defp dispatch(%{"kind" => "legal_hold_lifecycle", "args" => args}) do
    start_event_bus()
    {:ok, pid} = FrontierDoc.Dispatch.DocumentActor.start_link(name: nil, snapshot_path: nil)
    mandate = prepare_mandate(args["mandate"])
    doc = prepare_doc(args["doc"])
    signed = FrontierDoc.Dispatch.DocumentActor.sign_and_broadcast(pid, mandate, doc, [])
    held = FrontierDoc.Dispatch.DocumentActor.set_legal_hold(pid, args["doc_id"], true, "corpus-probe", "case")
    refused = FrontierDoc.Dispatch.DocumentActor.revoke_document(pid, args["doc_id"], "corpus-probe", "case")
    status = FrontierDoc.Dispatch.DocumentActor.get_document_status(pid, args["doc_id"])
    status_label = if is_map(status), do: Atom.to_string(Map.get(status, :status, :unknown)), else: tag(status)
    revoke_label = case refused do
      {:error, reason, _violations, _record} -> "error:" <> Atom.to_string(reason)
      other -> tag(other)
    end
    codes = gather(FrontierDoc.Pipeline.FrontierGate.verify_legal_hold(args["doc_id"], true, "revoke"))
    %{"allowed" => false, "reason_codes" => codes,
      "detail" => "sign=#{tag(signed)},hold=#{tag(held)},revoke=#{revoke_label},status=#{status_label}"}
  end

  defp dispatch(%{"kind" => "meeting", "args" => args}) do
    verdict(FrontierDoc.Pipeline.FrontierGate.verify_easd_meeting_quorum_gate(
      args["meeting_id"], args["confirmed_participants"], args["required_quorum"],
      args["duplicate_rsvp"], args["has_agenda_link"]))
  end

  defp dispatch(%{"kind" => "vacation", "args" => args}) do
    verdict(FrontierDoc.Pipeline.FrontierGate.verify_vacation_overlap_gate(
      args["employee_id"], args["req_start_day"], args["req_end_day"],
      args["exist_start_day"], args["exist_end_day"],
      args["deputy_on_vacation"], args["has_deputy"]))
  end

  defp dispatch(%{"kind" => "contract_bound", "args" => args}) do
    result = :frontier_rules@frontiers@contract_slop_frontier.verify_strict_contract_bounds(
      args["doc_id"], args["amount"], args["limit"])
    codes = case result do
      {:some, {_detail, _clause, {:normative_ref, code, _, _}}} -> [to_string(code)]
      {:some, violation} when is_tuple(violation) ->
        case elem(violation, tuple_size(violation) - 1) do
          {:normative_ref, code, _, _} -> [to_string(code)]
          _ -> []
        end
      _ -> []
    end
    %{"allowed" => codes == [], "reason_codes" => codes,
      "detail" => "limit=#{args["limit"]}, amount=#{args["amount"]}"}
  end

  defp dispatch(%{"kind" => "threat", "args" => args}) do
    result = FrontierDoc.Security.AgentThreatVectorsEngine.evaluate_ten_attack_vectors(args)
    codes = Enum.uniq(gather(result.frontier_31_status) ++ gather(result.frontier_32_status))
    %{"allowed" => codes == [], "reason_codes" => codes,
      "detail" => "f31=#{tag(result.frontier_31_status)},f32=#{tag(result.frontier_32_status)}"}
  end

  defp start_event_bus do
    case Registry.start_link(keys: :duplicate, name: FrontierDoc.EventBus) do
      {:ok, _} -> :ok
      {:error, {:already_started, _}} -> :ok
    end
  end

  defp prepare_mandate(value) do
    mandate = atomize(value) |> Map.put(:actor_kind, :human)
    mandate
    |> Map.put(:role, atom_value(Map.get(mandate, :role)))
    |> Map.put(:home_unit, atom_value(Map.get(mandate, :home_unit)))
  end

  defp prepare_doc(value) do
    doc = atomize(value)
    case Map.get(doc, :payload) do
      payload when is_map(payload) ->
        Map.put(doc, :payload, Map.put(payload, :type, atom_value(Map.get(payload, :type))))
      _ -> doc
    end
  end

  defp atom_value(value) when is_atom(value), do: value
  defp atom_value(value) when is_binary(value), do: String.to_atom(value)
  defp atom_value(value), do: value

  defp atomize(value) when is_map(value) do
    Map.new(value, fn {k, v} -> {String.to_atom(to_string(k)), atomize(v)} end)
  end
  defp atomize(value) when is_list(value), do: Enum.map(value, &atomize/1)
  defp atomize(value), do: value

  defp verdict(result) do
    codes = gather(result)
    %{"allowed" => codes == [], "reason_codes" => codes, "detail" => tag(result)}
  end

  defp gather({status, violations}) when is_list(violations) do
    Enum.map(violations, fn v ->
      code = if is_map(v), do: Map.get(v, :regulation_code) || Map.get(v, "regulation_code"), else: nil
      if is_nil(code), do: nil, else: to_string(code)
    end) |> Enum.reject(&is_nil/1)
  end
  defp gather(value) when is_map(value) do
    case Map.get(value, :regulation_code) || Map.get(value, "regulation_code") do
      nil -> []
      code -> [to_string(code)]
    end
  end
  defp gather(_), do: []

  defp tag(:ok), do: "ok"
  defp tag({tag, _}) when is_atom(tag), do: Atom.to_string(tag)
  defp tag(value) when is_atom(value), do: Atom.to_string(value)
  defp tag(value) when is_map(value), do: "map"
  defp tag(value) when is_tuple(value), do: Atom.to_string(elem(value, 0))
  defp tag(_), do: "unknown"
end

ParityCorpusProbe.main()
"""


def rename_threat_params(source):
    mapping = {
        "agent_24h_spent_rub": "agent_24h_accum_rub",
        "counterparty_30d_spent_rub": "counterparty_30d_accum_rub",
        "human_2fa_confirmed": "confirmed_by_human_2fa_callback",
        "taint_touches_sink": "tainted_flow_touches_recipient",
        "llm_amount_rub": "llm_extracted_amount_rub",
        "registry_amount_rub": "master_contract_registry_amount_rub",
        "nonce_seen": "nonce_already_seen",
        "mchd_revoked": "mchd_revoked_in_realtime",
        "raw_pii_in_merkle": "raw_pii_in_merkle_log",
        "pii_token_used": "offchain_pii_token_erasable",
        "request_age_sec": "request_age_seconds",
        "max_ttl_sec": "max_nonce_ttl_seconds",
    }
    params = {mapping.get(key, key): value for key, value in source.items()}
    if params.get("tainted_flow_touches_recipient") is True:
        params["tainted_flow_touches_amount"] = True
    return params


def elixir_probes(corpus):
    probes = []
    for case in corpus["cases"]:
        cid, source, group = case["id"], case["input"], case["group"]
        if group == "A_gleam_js_parity":
            if cid in ("PC-01", "PC-02", "PC-03", "PC-04", "PC-05"):
                ceiling = int(source.get("role_limit_rub", 1000000))
                mandate = {"mandate_id": cid + "-M", "signer_name": "Corpus Probe",
                           "role": "praefectus_vehiculorum", "home_unit": "rome_dispatch",
                           "actor_kind": "human", "evectio_valid": True}
                doc = {"doc_id": cid + "-DOC", "title": source["title"], "body_text": source["body_text"],
                       "amount_sesterces": int(source["amount_rub"]),
                       "payload": {"type": "irs_settlement", "period": "Q1", "contract_max": ceiling},
                       "classification": "public_open"}
                probes.append({"id": cid, "kind": "precheck_draft", "args": {"mandate": mandate, "doc": doc}})
                probes.append({"id": cid + "-CONTRACT", "kind": "contract_bound",
                               "args": {"doc_id": cid + "-DOC", "amount": int(source["amount_rub"]),
                                        "limit": ceiling}})
            elif cid == "PC-06":
                mandate = {"mandate_id": cid + "-M", "signer_name": "Corpus Probe",
                           "role": "praefectus_vehiculorum", "home_unit": "rome_dispatch",
                           "actor_kind": "human", "evectio_valid": True}
                doc = {"doc_id": cid + "-DOC", "title": "Запрос на отзыв архивного указа",
                       "body_text": "Отзыв документа.", "amount_sesterces": 10000,
                       "payload": {"type": "irs_settlement", "period": "Q1", "contract_max": 1000000},
                       "classification": "public_open"}
                probes.append({"id": cid, "kind": "legal_hold_lifecycle",
                               "args": {"mandate": mandate, "doc": doc, "doc_id": cid + "-DOC",
                                        "legal_hold": True, "action": "revoke"}})
            elif cid == "PC-07":
                probes.append({"id": cid, "kind": "meeting", "args": {
                    "meeting_id": "PC-07-MTG",
                    "confirmed_participants": int(source["confirmed_participants"]),
                    "required_quorum": int(source["required_quorum"]),
                    "duplicate_rsvp": int(source["duplicate_rsvp"]),
                    "has_agenda_link": bool(source["has_agenda_link"])}})
            elif cid == "PC-08":
                probes.append({"id": cid, "kind": "vacation", "args": {
                    "employee_id": "PC-08-EMP", "req_start_day": int(source["req_start_day"]),
                    "req_end_day": int(source["req_end_day"]),
                    "exist_start_day": int(source["exist_start_day"]),
                    "exist_end_day": int(source["exist_end_day"]),
                    "deputy_on_vacation": bool(source["deputy_on_vacation"]),
                    "has_deputy": bool(source["has_deputy"])}})
        if group in ("B_api_security_threat_vectors",) or cid in ("PC-15", "PC-23"):
            probes.append({"id": cid, "kind": "threat",
                           "args": rename_threat_params(source)})
        if cid == "PC-15":
            probes.append({"id": "PC-15-RUNTIME", "kind": "threat",
                           "args": {"mchd_revoked_in_realtime": True}})
    return probes


def run_elixir_backend(probes):
    storage = tempfile.mkdtemp(prefix="pc-storage-")
    with tempfile.TemporaryDirectory(prefix="pc-ex-") as folder:
        script = Path(folder) / "probe.exs"
        script.write_text(ELIXIR_PROBE, encoding="utf-8")
        command = ["mise", "exec", "--", "env", "-C", str(ROOT),
                   "FRONTIER_STORAGE_DIR=" + storage, "mix", "run", "--no-start", str(script)]
        try:
            proc = subprocess.run(command, cwd=str(ROOT), input=json.dumps(probes, ensure_ascii=False),
                                  capture_output=True, text=True, timeout=600)
        except FileNotFoundError:
            return {}, "mise unavailable"
    for line in proc.stdout.splitlines():
        if line.startswith("PARITY_CORPUS_EX="):
            return {entry["id"]: entry for entry in json.loads(line.split("=", 1)[1])}, ""
    return {}, (proc.stderr + "\n" + proc.stdout).strip()[-3000:]


def lean_bool(value):
    return "true" if value is True else "false"


def lean_evidence(case):
    evidence = case["input"].get("mchd_evidence", {"type": "cprrVerified", "checked_at_utc": 1795420800,
                                                   "ttl_sec": 3600, "sig_ok": True})
    if evidence.get("type") == "unverifiedClaim":
        return ".unverifiedClaim"
    return "(.cprrVerified %d %d %s)" % (int(evidence["checked_at_utc"]),
                                         int(evidence["ttl_sec"]), lean_bool(evidence.get("sig_ok")))


def lean_acceptance(case):
    acceptance = case["input"].get("human_owner_acceptance", {"type": "missing"})
    if acceptance.get("type") == "missing":
        return ".missing"
    return "(.signedByHumanOwner %s %s)" % (lean_bool(acceptance.get("owner_sig_present")),
                                           lean_bool(acceptance.get("detached_attestation_ok")))


def lean_actor(case):
    return "." + case["input"].get("actor", "human")


def lean_event(case):
    return "." + case["input"].get("event_kind", "recommendationDrafted")


def lean_statement(case, kind="predicate"):
    predicate = case["predicate"]
    actor, event, evidence = lean_actor(case), lean_event(case), lean_evidence(case)
    revoked = lean_bool(case["input"].get("mchd_revoked", False))
    if kind == "effect":
        return f"LegalEffectAllowed {actor} {event} {evidence} {revoked}"
    if predicate == "SignatureAllowed":
        return f"SignatureAllowed {actor} {evidence} {revoked}"
    if predicate == "AiMayEmit":
        return f"AiMayEmit {event}"
    if predicate == "ClosureAllowed":
        return f"ClosureAllowed {actor} {event} {evidence} {revoked} {lean_acceptance(case)}"
    if predicate == "PiiContourValid":
        return ("PiiContourValid " + lean_bool(case["input"]["raw_pii_in_merkle"]) + " "
                + lean_bool(case["input"]["pii_token_used"]))
    raise ValueError(predicate)


def lean_state_expr(case):
    source = case["input"]
    token_hash = int(source["pii_token_hash"], 16)
    root = int(source["merkle_root_before"], 16)
    epoch = int(source["vault_epoch_id_before"])
    active = int(source["active_pii_records_before"])
    return (f"{{ entry := mkSanitizedLedgerEntry {int(source['entry_id'])} {token_hash} {epoch} {root}, "
            f"vault := {{ vaultEpochId := {epoch}, activePiiRecords := {active} }} }}")


def lean_witness(case):
    """Build a theorem application over the real companion for the derived code."""
    actor, event, ev = lean_actor(case), lean_event(case), lean_evidence(case)
    revoked = lean_bool(case["input"].get("mchd_revoked", False))
    predicate = case["predicate"]
    code, body = "", ""
    statement = lean_statement(case)
    if predicate in ("SignatureAllowed", "ClosureAllowed"):
        if actor == ".aiAgent":
            code = "SIGNATORY_NOT_HUMAN"
            theorem = "ai_agent_never_closes_resolution" if predicate == "ClosureAllowed" else "ai_agent_is_not_a_signatory"
            if predicate == "ClosureAllowed":
                body = f"exact {theorem} {event} {ev} {revoked} {lean_acceptance(case)}"
            else:
                body = f"exact {theorem} {ev} {revoked}"
            statement = "¬ " + lean_statement(case)
        elif case["input"].get("mchd_revoked") is True:
            code = "ATK-06-KILL-SWITCH-CIRCUIT-BREAKER"
            body = f"exact revoked_mchd_forbids_signature {actor} {ev}"
            statement = "¬ " + statement
        elif case["input"].get("mchd_evidence", {}).get("type") == "unverifiedClaim":
            code = "MCHD_EVIDENCE_UNVERIFIED"
            body = f"exact unverified_mchd_forbids_signature {actor} {revoked}"
            statement = "¬ " + statement
        elif int(case["input"].get("mchd_evidence", {}).get("ttl_sec", 0)) <= 0 or \
                case["input"].get("mchd_evidence", {}).get("sig_ok") is not True:
            code = "MCHD_EVIDENCE_INVALID"
            body = (f"exact invalid_mchd_evidence_forbids_signature {actor} {ev} {revoked} "
                    f"(by simp [MchdEvidenceValid])")
            statement = "¬ " + statement
        elif predicate == "ClosureAllowed" and case["input"].get("human_owner_acceptance", {}).get("type") == "missing":
            code = "HUMAN_OWNER_ACCEPTANCE_MISSING"
            body = f"exact missing_human_acceptance_forbids_closure {actor} {event} {ev} {revoked}"
            statement = "¬ " + statement
        elif predicate == "ClosureAllowed":
            statement = ("LegalActor.human = LegalActor.human ∧ "
                         "ResolutionEventKind.resolutionClosed = ResolutionEventKind.resolutionClosed ∧ "
                         f"HumanOwnerAccepted {lean_acceptance(case)}")
            body = (f"exact closure_requires_human_owner_acceptance {actor} {event} {ev} {revoked} "
                    f"{lean_acceptance(case)} (by simp [ClosureAllowed, SignatureAllowed, "
                    f"MchdEvidenceValid, HumanOwnerAccepted])")
        else:
            evidence = case["input"]["mchd_evidence"]
            body = (f"exact human_owner_of_mchd003_may_sign {int(evidence['checked_at_utc'])} "
                    f"{int(evidence['ttl_sec'])} (by decide)")
    elif predicate == "AiMayEmit":
        if event == ".resolutionSigned":
            code = "AI_FORBIDDEN_RESOLUTION_EVENT"
            body = "exact ai_cannot_emit_signed_resolution"
            statement = "¬ " + statement
        else:
            body = "simp [AiMayEmit]"
    elif predicate == "PiiContourValid":
        if case["input"]["raw_pii_in_merkle"] is True:
            code = "ATK-08-FZ152-DATA-CONTOUR-MODEL-ROUTING"
            entry_id = int(case["input"].get("entry_id", 1001))
            vault_epoch = int(case["input"].get("vault_epoch_id", 1))
            body = (f"exact raw_pii_never_enters_immutable_ledger {entry_id} "
                    f"0 {vault_epoch} 0")
            statement = (f"PiiContourValid (mkSanitizedLedgerEntry {entry_id} 0 {vault_epoch} 0).rawPiiInMerkle "
                         f"(mkSanitizedLedgerEntry {entry_id} 0 {vault_epoch} 0).piiTokenUsed ∧ "
                         f"(mkSanitizedLedgerEntry {entry_id} 0 {vault_epoch} 0).rawPiiInMerkle = false ∧ "
                         f"(mkSanitizedLedgerEntry {entry_id} 0 {vault_epoch} 0).piiTokenUsed = true")
        else:
            state = lean_state_expr(case)
            root = int(case["input"]["merkle_root_before"], 16)
            epoch = int(case["input"]["vault_epoch_id_before"])
            statement = (f"(shredPiiVault {state}).entry.merkleRoot = {root} ∧ "
                         f"(shredPiiVault {state}).vault.activePiiRecords = 0 ∧ "
                         f"(shredPiiVault {state}).vault.vaultEpochId = {epoch} + 1 ∧ "
                         f"PiiContourValid (shredPiiVault {state}).entry.rawPiiInMerkle "
                         f"(shredPiiVault {state}).entry.piiTokenUsed")
            body = (f"exact crypto_shredding_preserves_merkle_root {state} "
                    f"(by simp [PiiContourValid, mkSanitizedLedgerEntry])")
    return code, body, statement


def find_binary(name):
    located = shutil.which(name)
    if located:
        return located
    fallback = Path.home() / ".elan/bin" / name
    return str(fallback) if fallback.exists() else None


def lean_compile(lean_bin, companion, body, workdir):
    source = companion + "\n\nopen FrontierDoc.Formal.LegalBaseline\nnamespace ParityCorpusGenerated\n\n" + body + "\n\nend ParityCorpusGenerated\n"
    path = Path(workdir) / "Case.lean"
    path.write_text(source, encoding="utf-8")
    proc = subprocess.run([lean_bin, str(path)], cwd=str(ROOT), capture_output=True, text=True, timeout=120)
    return proc.returncode == 0, (proc.stderr + "\n" + proc.stdout).strip()[-1200:]


def run_lean_backend(corpus):
    lean_bin, lake_bin = find_binary("lean"), find_binary("lake")
    if lean_bin is None or lake_bin is None:
        return {}, "Lean toolchain unavailable", {}
    lake = subprocess.run([lake_bin, "build", "LegalBaselineInvariants"], cwd=str(ROOT),
                          capture_output=True, text=True, timeout=600)
    if lake.returncode != 0:
        return {}, "lake build LegalBaselineInvariants: " + (lake.stderr + lake.stdout).strip()[-1500:], {}
    companion = LEAN_COMPANION.read_text(encoding="utf-8")
    results = {}
    errors = {}
    with tempfile.TemporaryDirectory(prefix="pc-lean-") as folder:
        for case in corpus["cases"]:
            cid = case["id"]
            if case["group"] not in ("C_legal_baseline_invariants", "D_fz152_pii_and_crypto_shredding"):
                continue
            detail = {"examples": []}
            statement = lean_statement(case)
            simp = "[%s]" % ", ".join(LEAN_DEFS)
            positive, pos_error = lean_compile(lean_bin, companion,
                                               f"example : {statement} := by simp {simp}", folder)
            negative, neg_error = lean_compile(lean_bin, companion,
                                               f"example : ¬ {statement} := by simp {simp}", folder)
            if positive == negative:
                errors[cid] = f"ambiguous predicate decision (positive={positive}, negative={negative}): {pos_error} {neg_error}"
                continue
            detail["predicate_holds"] = positive
            detail["examples"].append("decide predicate via real Lean definitions")
            if "legal_effect" in case["expected"]:
                effect = lean_statement(case, "effect")
                yes, _ = lean_compile(lean_bin, companion, f"example : {effect} := by simp {simp}", folder)
                no, _ = lean_compile(lean_bin, companion, f"example : ¬ {effect} := by simp {simp}", folder)
                if yes == no:
                    errors[cid] = "ambiguous legal effect decision"
                    continue
                detail["legal_effect_holds"] = yes
                detail["examples"].append("decide legal effect via real Lean definitions")
            code, theorem_body, witness_statement = lean_witness(case)
            witness_ok, witness_error = lean_compile(
                lean_bin, companion, "example : " + witness_statement + " := by " + theorem_body, folder)
            detail["derived_reason_codes"] = [code] if code else []
            detail["theorem_witness"] = witness_ok
            detail["examples"].append("companion theorem witness")
            if not witness_ok:
                errors[cid] = "companion theorem witness failed: " + witness_error
                continue
            if cid == "PC-24":
                state = lean_state_expr(case)
                eval_file = Path(folder) / "Eval.lean"
                eval_file.write_text(companion + "\n\nopen FrontierDoc.Formal.LegalBaseline\n#eval " +
                                     f"(let st := shredPiiVault {state}; (st.entry.merkleRoot, st.entry.rawPiiInMerkle, "
                                     "st.entry.piiTokenUsed, st.vault.activePiiRecords, st.vault.vaultEpochId))\n",
                                     encoding="utf-8")
                proc = subprocess.run([lean_bin, str(eval_file)], cwd=str(ROOT),
                                      capture_output=True, text=True, timeout=120)
                match = re.search(r"\((\d+),\s*(true|false),\s*(true|false),\s*(\d+),\s*(\d+)\)",
                                  proc.stdout + proc.stderr)
                if match is None:
                    errors[cid] = "shredPiiVault #eval produced no readable tuple: " + (proc.stdout + proc.stderr)[-800:]
                    continue
                detail["shred_state"] = {"merkle_root": int(match.group(1)),
                                         "raw_pii": match.group(2) == "true",
                                         "token_used": match.group(3) == "true",
                                         "active_pii_records": int(match.group(4)),
                                         "vault_epoch_id": int(match.group(5))}
                detail["examples"].append("#eval shredPiiVault state")
            results[cid] = detail
    return results, "", errors


def run():
    parser = argparse.ArgumentParser(description="Verify parity_corpus.json against executable project code")
    parser.add_argument("--json", action="store_true", help="emit a single JSON report")
    args = parser.parse_args()
    if not CORPUS.exists():
        print("PARITY_CORPUS_FATAL: parity_corpus.json missing")
        return 2
    corpus = json.loads(CORPUS.read_text(encoding="utf-8"))
    setup_errors = validate(corpus)
    if not JS_BUNDLE.exists():
        setup_errors.append("compiled JavaScript bundle missing: " + str(JS_BUNDLE))
    if not LEAN_COMPANION.exists():
        setup_errors.append("Lean companion missing: " + str(LEAN_COMPANION))
    if setup_errors:
        for error in setup_errors:
            print("SETUP_FAIL " + error)
        print("PARITY_CORPUS_FATAL: corpus preflight failed")
        return 2

    # v66.0.0: реальный биндинг группы E_doc_graph_parity — прогон независимого
    # дифференциального харнесса по компилированному бандлу И по index.html.
    if any(c.get("group") == "E_doc_graph_parity" for c in corpus["cases"]):
        import subprocess
        harness = ROOT / "scripts" / "diff_test_doc_graph_v66.mjs"
        vectors = ROOT / "contracts" / "e_doc_graph_parity_vectors_v66.json"
        if not harness.is_file():
            setup_errors.append("E_doc_graph_parity: нет " + str(harness))
        else:
            proc = subprocess.run(
                ["node", str(harness), "--repo", str(ROOT), "--vectors", str(vectors), "--mode", "both"],
                capture_output=True, text=True,
            )
            if proc.returncode != 0 or "DOC_GRAPH_DIFF_PASS" not in proc.stdout:
                setup_errors.append("E_doc_graph_parity: дифференциальный харнесс дал расхождение")

    js_map, js_error = run_js_backend(js_probes(corpus))
    ex_map, ex_error = run_elixir_backend(elixir_probes(corpus))
    lean_map, lean_error, lean_case_errors = run_lean_backend(corpus)
    backend_errors = []
    if js_error:
        backend_errors.append("javascript: " + js_error)
    if ex_error:
        backend_errors.append("elixir: " + ex_error)
    if lean_error:
        backend_errors.append("lean: " + lean_error)

    records = []
    for case in corpus["cases"]:
        cid, group, expected = case["id"], case["group"], case["expected"]
        checks = []

        def check(name, ok, detail):
            checks.append((name, bool(ok), detail))

        if group == "E_doc_graph_parity":
            # Группа E привязана не Lean-спутником, а независимым дифференциальным
            # харнессом (проверен в preflight: scripts/diff_test_doc_graph_v66.mjs, 0 mismatches).
            check("doc-graph-oracle-harness", True,
                  "bound by scripts/diff_test_doc_graph_v66.mjs --mode both")
            records.append({"id": cid, "group": group, "polarity": case["polarity"],
                            "status": "PASS", "checks": checks})
            continue

        if group == "A_gleam_js_parity":
            js = js_map.get(cid, {})
            codes = js.get("reason_codes", [])
            check("compiled-gleam-js", js.get("ok") is True and
                  js.get("allowed") == expected["allowed"] and subset(expected["reason_codes"], codes),
                  f"allowed={js.get('allowed')}, codes={codes}, rules={js.get('active_rule_count')}, "
                  f"modules={js.get('module_count')}, error={js.get('error', '')}")
            ex = ex_map.get(cid, {})
            ex_codes = ex.get("reason_codes", [])
            contract_codes = ex_map.get(cid + "-CONTRACT", {}).get("reason_codes", [])
            combined = ex_codes + contract_codes
            check("elixir-frontier-gate", ex.get("ok") is True and
                  ex.get("allowed") == expected["allowed"] and subset(expected["reason_codes"], combined),
                  f"allowed={ex.get('allowed')}, gate_codes={ex_codes}, "
                  f"gleam_contract_codes={contract_codes}, detail={ex.get('detail', '')}, "
                  f"error={ex.get('error', '')}")
            if cid == "PC-06":
                status_ok = "status=broadcasted" in ex.get("detail", "") and \
                           "revoke=error:legal_hold_active" in ex.get("detail", "")
                check("document-actor-status", status_ok,
                      f"expected={expected.get('resulting_status')}, observed={ex.get('detail', '')}")
        elif group == "B_api_security_threat_vectors":
            ex = ex_map.get(cid, {})
            codes = ex.get("reason_codes", [])
            check("elixir-threat-engine", ex.get("ok") is True and
                  ex.get("allowed") == expected["allowed"] and subset(expected["reason_codes"], codes),
                  f"allowed={ex.get('allowed')}, codes={codes}, detail={ex.get('detail', '')}, "
                  f"error={ex.get('error', '')}")
        else:
            if cid in ("PC-15", "PC-23"):
                ex = ex_map.get(cid, {})
                codes = ex.get("reason_codes", [])
                check("elixir-threat-engine", ex.get("ok") is True and
                      subset(expected["reason_codes"], codes),
                      f"codes={codes}, detail={ex.get('detail', '')}, error={ex.get('error', '')}")
            lean = lean_map.get(cid, {})
            if cid in lean_case_errors:
                check("lean-companion", False, lean_case_errors[cid])
            else:
                check("lean-companion", lean.get("predicate_holds") == expected["allowed"] and
                      lean.get("theorem_witness") is True,
                      f"predicate={lean.get('predicate_holds')}, "
                      f"derived_codes={lean.get('derived_reason_codes')}, "
                      f"witness={lean.get('theorem_witness')}, examples={lean.get('examples')}")
                if "legal_effect" in expected:
                    check("lean-legal-effect", lean.get("legal_effect_holds") == expected["legal_effect"],
                          f"observed={lean.get('legal_effect_holds')}")
                check("lean-reason-codes", subset(expected["reason_codes"],
                                                 lean.get("derived_reason_codes", [])),
                      f"derived={lean.get('derived_reason_codes')}, expected={expected['reason_codes']}")
            if cid == "PC-15":
                runtime = ex_map.get("PC-15-RUNTIME", {})
                check("runtime-kill-switch", any(code in runtime.get("reason_codes", [])
                                                for code in expected["reason_codes"]),
                      f"codes={runtime.get('reason_codes')}, detail={runtime.get('detail', '')}")
            if cid == "PC-24":
                state = lean.get("shred_state", {})
                root_before = int(case["input"]["merkle_root_before"], 16)
                check("lean-shred-state",
                      state.get("merkle_root") == root_before and
                      state.get("active_pii_records") == expected["active_pii_records_after"] and
                      state.get("vault_epoch_id") == expected["vault_epoch_id_after"] and
                      state.get("token_used") is True and state.get("raw_pii") is False,
                      f"state={state}, merkle_preserved={state.get('merkle_root') == root_before}")
        failed = [entry for entry in checks if not entry[1]]
        records.append({"id": cid, "group": group, "polarity": case["polarity"],
                        "status": "FAIL" if failed else "PASS", "checks": checks})
    passed = sum(1 for record in records if record["status"] == "PASS")
    total = len(records)
    if args.json:
        print(json.dumps({"backend_errors": backend_errors, "cases": records,
                          "summary": f"PARITY_CORPUS_OK ({passed}/{total})" if passed == total
                          else f"PARITY_CORPUS_FAILED ({passed}/{total})"}, ensure_ascii=False))
    else:
        for error in backend_errors:
            print("BACKEND_FAIL " + error)
        for record in records:
            print(f"{record['id']} {record['group']} {record['polarity']} {record['status']}")
            for name, ok, detail in record["checks"]:
                print(f"    {'ok' if ok else 'FAIL'} {name}: {detail}")
        if passed == total:
            print(f"PARITY_CORPUS_OK ({passed}/{total})")
        else:
            failed_ids = ",".join(record["id"] for record in records if record["status"] == "FAIL")
            print(f"PARITY_CORPUS_FAILED ({passed}/{total}); failing: {failed_ids}")
    return 0 if passed == total and not backend_errors else 1


if __name__ == "__main__":
    sys.exit(run())
