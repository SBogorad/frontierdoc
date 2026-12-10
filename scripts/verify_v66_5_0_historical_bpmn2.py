#!/usr/bin/env python3
"""Independent BPMN 2.0 structural & provenance verifier for FrontierDoc v66.5.0 (v1.1).

Implements Contour 3 (Laplace) of Spec #813 (2026-12-06-aegis-v66-5-0-historical-bpmn2-spec)
with full support for both individual decree BPMN 2.0 files (28 acts, kind=act) and
aggregate Monte Carlo profile BPMN 2.0 files (7 profiles, kind=profile) per Zed #818:

  1. Structural validation of every BPMN 2.0 XML (act & profile):
     - Valid BPMN 2.0 namespace (http://www.omg.org/spec/BPMN/20100524/MODEL).
     - Exactly 1 startEvent (0 incoming, >= 1 outgoing).
     - >= 1 endEvent (>= 1 incoming, 0 outgoing).
     - Full sequenceFlow connectivity: valid sourceRef/targetRef, no self-loops,
       forward reachability of every flow node from startEvent, and backward
       reachability from every flow node to at least one endEvent (zero isolated
       fragments and zero dead-end branches).
     - Every flow node bound via <flowNodeRef> to exactly one <lane> inside
       <laneSet>, and every <lane> resolved to an official role in rank_catalog
       from priv/historical_1885/correspondence_by_rank_v64_3.json.
  2. Provenance & rank-integrity validation:
     - kind=act (individual decrees, unchanged strict path):
       * Valid source_ref URN present and registered in correspondence_by_rank_v64_3.json
         (exact match to the decree's canonical source_ref when pszri_number is known,
         and no conflicting source_ref on individual nodes).
       * Exact match of required_min_class against the canonical decree record.
       * Signatory rank invariant: signatory role in rank_catalog, is_human=True,
         can_sign_legal=True (SIGNATORY_NOT_HUMAN), class_num <= required_min_class,
         and matches canonical signatory_role_id when declared.
     - kind=profile (aggregate Monte Carlo profile processes, profile_<key>.bpmn):
       * Primary source_ref must have canonical format
         urn:frontierdoc:bpms:historical:profile:<key>.
       * <key> must exist in config/mps_monte_carlo_profiles_v62.json and match
         both filename (profile_<key>.bpmn) and monte_carlo_profile_id metadata.
       * Must contain >= 1 <fd:actRef> (local name actRef) carrying real decree URN(s),
         and EVERY actRef URN must exist in correspondence_by_rank_v64_3.json and
         belong to that exact profile_id.
       * required_min_class must match the profile's canonical decree class range,
         and signatory rank invariant (SIGNATORY_NOT_HUMAN + class_num <= required_min_class)
         is enforced.
  3. Built-in --self-test with 11 negative mutations (7 act + 4 profile, RED -> GREEN):
     - Act mutations: M1..M7 (missing source_ref, spoofed required_min_class,
       broken sequenceFlow, node outside lane, unknown lane role, AI signatory,
       multiple startEvents).
     - Profile mutations: P1..P4 (unknown profile_id, profile key/source_ref mismatch,
       missing fd:actRef, unknown/forged fd:actRef URN).

Clean-Room MIT. Zero edits in src/ (ADR-001). Pure Python 3 standard library.

Usage:
    python3 scripts/verify_v66_5_0_historical_bpmn2.py --self-test
    python3 scripts/verify_v66_5_0_historical_bpmn2.py --repo-root .
    python3 scripts/verify_v66_5_0_historical_bpmn2.py --repo-root . --bpmn-dir priv/historical_1885/bpmn --strict-require-bpmn
"""
from __future__ import annotations

import argparse
import collections
import hashlib
import json
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from ui_asset_resolver import existing_ui_asset
from typing import Any

BPMN_NS = "http://www.omg.org/spec/BPMN/20100524/MODEL"
FRONTIER_NS = "https://frontierdoc.local/ns/historical-bpmn2/v1"
HERMES_META_NS = "urn:frontierdoc:bpms:historical:meta:v1"
PROFILE_URN_PREFIX = "urn:frontierdoc:bpms:historical:profile:"
MANIFEST_SCHEMA = "frontierdoc_pkg_manifest_v1"

# Flow-node local names aligned with BPMN 2.0 and MiroBoard wasm/board-core/src/lib.rs.
FLOW_NODE_TAGS = frozenset({
    "startEvent",
    "endEvent",
    "intermediateCatchEvent",
    "intermediateThrowEvent",
    "boundaryEvent",
    "task",
    "serviceTask",
    "userTask",
    "scriptTask",
    "sendTask",
    "receiveTask",
    "manualTask",
    "businessRuleTask",
    "subProcess",
    "callActivity",
    "exclusiveGateway",
    "parallelGateway",
    "inclusiveGateway",
    "eventBasedGateway",
    "complexGateway",
})

# Canonical embedded snapshot of rank_catalog (11 roles), 7 Monte Carlo profiles,
# and reference decrees (#3055, #14193) for isolated /tmp standalone --self-test.
# When live files exist in --repo-root, live data is always loaded from disk.
EMBEDDED_RANK_CATALOG: list[dict[str, Any]] = [
    {"role_id": "senate", "label_ru": "Правительствующий Сенат", "class_num": 1, "is_human": True, "can_sign_legal": True},
    {"role_id": "minister_mps", "label_ru": "Министр путей сообщения (МПС)", "class_num": 2, "is_human": True, "can_sign_legal": True},
    {"role_id": "minister_finance", "label_ru": "Министр финансов", "class_num": 2, "is_human": True, "can_sign_legal": True},
    {"role_id": "dept_director_mps", "label_ru": "Директор департамента МПС", "class_num": 4, "is_human": True, "can_sign_legal": True},
    {"role_id": "governor", "label_ru": "Губернатор (Действительный статский советник)", "class_num": 4, "is_human": True, "can_sign_legal": True},
    {"role_id": "provincial_security_military", "label_ru": "Начальник губернского управления / Военное ведомство", "class_num": 5, "is_human": True, "can_sign_legal": True},
    {"role_id": "railway_chief", "label_ru": "Начальник дороги", "class_num": 5, "is_human": True, "can_sign_legal": True},
    {"role_id": "track_service_chief", "label_ru": "Начальник службы пути", "class_num": 6, "is_human": True, "can_sign_legal": True},
    {"role_id": "junction_station_chief", "label_ru": "Начальник узловой станции", "class_num": 9, "is_human": True, "can_sign_legal": True},
    {"role_id": "collegiate_registrar", "label_ru": "Коллежский регистратор", "class_num": 14, "is_human": True, "can_sign_legal": True},
    {"role_id": "digital_assistant", "label_ru": "Цифровой ассистент", "class_num": 99, "is_human": False, "can_sign_legal": False},
]

EMBEDDED_PROFILE_IDS: frozenset[str] = frozenset({
    "charter",
    "epoch_1881_1901",
    "epoch_1902_1913",
    "land_expropriation",
    "mps_overall",
    "staffing",
    "tariffs",
})

EMBEDDED_REFERENCE_DECREES: list[dict[str, Any]] = [
    {
        "pszri_number": 3055,
        "title": "Общий Устав российских железных дорог 1885 г. (полный текст, главы)",
        "approval_date": "1885-06-12",
        "publication_date": "1885-07-16",
        "monte_carlo_profile_id": "charter",
        "source_ref": "urn:pszri:pszri3:1885:3055#sha256:4e370d63fe52a5dd",
        "sender_role_id": "minister_mps",
        "recipient_role_ids": ["railway_chief", "junction_station_chief", "governor"],
        "signatory_role_id": "minister_mps",
        "required_min_class": 2,
        "copy_or_review_role_ids": [],
    },
    {
        "pszri_number": 14193,
        "title": "Указ №14193 (отчуждение земель под железные дороги)",
        "approval_date": "1881-01-01",
        "publication_date": "1881-01-01",
        "monte_carlo_profile_id": "land_expropriation",
        "source_ref": "urn:pszri:pszri3:1881:14193#sha256:e78a655ecd264c22",
        "sender_role_id": "governor",
        "recipient_role_ids": ["governor", "minister_mps"],
        "signatory_role_id": "governor",
        "required_min_class": 4,
        "copy_or_review_role_ids": ["minister_finance", "provincial_security_military"],
    },
]

URN_PATTERN = re.compile(r"urn:pszri:[A-Za-z0-9_.:-]+#sha256:[0-9a-f]{16,64}")
PROFILE_URN_RE = re.compile(r"^urn:frontierdoc:bpms:historical:profile:([A-Za-z0-9_]+)$")
PROFILE_FILENAME_RE = re.compile(r"^profile_([A-Za-z0-9_]+)\.(?:bpmn|xml)$")


def _local_name(tag: str) -> str:
    if "}" in tag:
        return tag.split("}", 1)[1]
    if ":" in tag:
        return tag.split(":", 1)[1]
    return tag


def _tag_namespace(tag: str) -> str:
    if tag.startswith("{") and "}" in tag:
        return tag[1:].split("}", 1)[0]
    return ""


def _attr_ci(elem: ET.Element, *candidate_local_names: str) -> str | None:
    wanted = {c.lower() for c in candidate_local_names}
    for k, v in elem.attrib.items():
        if _local_name(k).lower() in wanted:
            val = v.strip()
            if val:
                return val
    return None


def _parse_int_strict(raw: Any) -> int | None:
    if isinstance(raw, bool):
        return None
    if isinstance(raw, int):
        return raw
    if isinstance(raw, str):
        s = raw.strip()
        if re.fullmatch(r"-?[0-9]+", s):
            return int(s)
    return None


def _extract_metadata_from_element(elem: ET.Element) -> dict[str, Any]:
    """Extract metadata (source_ref, required_min_class, pszri_number, signatory_role_id,
    role_id, monte_carlo_profile_id, kind) from attributes, <extensionElements>, and <documentation>.
    """
    meta: dict[str, Any] = {}

    attr_map = {
        "source_ref": ("source_ref", "sourceref", "data-source-ref"),
        "required_min_class": ("required_min_class", "requiredminclass", "data-required-min-class"),
        "pszri_number": ("pszri_number", "pszrinumber", "data-pszri-number"),
        "signatory_role_id": ("signatory_role_id", "signatoryroleid", "data-signatory-role-id"),
        "role_id": ("role_id", "roleid", "data-role-id"),
        "monte_carlo_profile_id": ("monte_carlo_profile_id", "montecarloprofileid", "profile_id", "profileid"),
        "kind": ("kind", "process_kind", "processkind"),
    }
    for key, names in attr_map.items():
        val = _attr_ci(elem, *names)
        if val is not None:
            meta[key] = val

    for child in elem:
        cname = _local_name(child.tag)
        if cname == "extensionElements":
            for ext in child.iter():
                if ext is child:
                    continue
                ename = _local_name(ext.tag).lower()
                # Skip actRef here (collected separately to preserve all actRefs without overriding source_ref)
                if ename in ("actref", "act_ref"):
                    continue
                prop_name = _attr_ci(ext, "name", "key")
                prop_val = _attr_ci(ext, "value")
                if prop_name:
                    p_low = prop_name.lower()
                    for key, names in attr_map.items():
                        if p_low in names:
                            val = prop_val if prop_val is not None else (ext.text or "").strip()
                            if val:
                                meta.setdefault(key, val)
                for key, names in attr_map.items():
                    if ename in names and ext.text and ext.text.strip():
                        meta.setdefault(key, ext.text.strip())
                    aval = _attr_ci(ext, *names)
                    if aval is not None:
                        meta.setdefault(key, aval)
        elif cname == "documentation":
            doc_text = (child.text or "").strip()
            if not doc_text:
                continue
            if doc_text.startswith("{") and doc_text.endswith("}"):
                try:
                    parsed = json.loads(doc_text)
                    if isinstance(parsed, dict):
                        for key in attr_map:
                            if key in parsed and parsed[key] is not None:
                                meta.setdefault(key, str(parsed[key]).strip())
                except json.JSONDecodeError:
                    pass
            for key in ("source_ref", "required_min_class", "pszri_number", "signatory_role_id", "monte_carlo_profile_id", "profile_id"):
                target_key = "monte_carlo_profile_id" if key == "profile_id" else key
                if target_key not in meta:
                    m = re.search(rf"\b{key}\s*[:=]\s*([^\s,;\"']+)", doc_text)
                    if m:
                        meta[target_key] = m.group(1).strip()
            if "source_ref" not in meta:
                urn_m = URN_PATTERN.search(doc_text)
                if urn_m:
                    meta["source_ref"] = urn_m.group(0)

    return meta


def _extract_act_refs(proc: ET.Element) -> list[str]:
    """Collect all <fd:actRef> / <actRef> URN values inside a process."""
    act_refs: list[str] = []
    for elem in proc.iter():
        lname = _local_name(elem.tag).lower()
        if lname in ("actref", "act_ref"):
            val = _attr_ci(elem, "source_ref", "sourceref", "urn", "href", "value", "ref")
            if val is None:
                val = (elem.text or "").strip()
            if val:
                act_refs.append(val)
    return act_refs


def load_correspondence_registry(
    correspondence_path: Path | None,
) -> tuple[dict[str, dict[str, Any]], dict[int, dict[str, Any]], dict[str, dict[str, Any]]]:
    """Load rank_catalog and decree registries from JSON file or embedded canonical snapshot."""
    if correspondence_path is not None and correspondence_path.is_file():
        data = json.loads(correspondence_path.read_text(encoding="utf-8"))
        rank_list = data.get("rank_catalog", [])
        docs_list = data.get("documents", [])
    else:
        rank_list = EMBEDDED_RANK_CATALOG
        docs_list = EMBEDDED_REFERENCE_DECREES

    rank_by_id: dict[str, dict[str, Any]] = {}
    for entry in rank_list:
        rid = str(entry["role_id"]).strip()
        rank_by_id[rid] = entry

    decree_by_pszri: dict[int, dict[str, Any]] = {}
    decree_by_urn: dict[str, dict[str, Any]] = {}
    for doc in docs_list:
        num = int(doc["pszri_number"])
        urn = str(doc["source_ref"]).strip()
        decree_by_pszri[num] = doc
        decree_by_urn[urn] = doc

    return rank_by_id, decree_by_pszri, decree_by_urn


def load_profile_registry(profiles_path: Path | None) -> frozenset[str]:
    """Load official Monte Carlo profile IDs from config/mps_monte_carlo_profiles_v62.json."""
    if profiles_path is not None and profiles_path.is_file():
        data = json.loads(profiles_path.read_text(encoding="utf-8"))
        profs = data.get("profiles")
        if isinstance(profs, dict):
            return frozenset(str(k).strip() for k in profs.keys())
        if isinstance(profs, list):
            return frozenset(str(p.get("profile_id") or p.get("id")).strip() for p in profs if isinstance(p, dict))
    return EMBEDDED_PROFILE_IDS


def _resolve_lane_role(lane_elem: ET.Element, rank_by_id: dict[str, dict[str, Any]], label_to_role: dict[str, str]) -> str | None:
    meta = _extract_metadata_from_element(lane_elem)
    if "role_id" in meta:
        rid = meta["role_id"].strip()
        return rid if rid in rank_by_id else None

    lane_id = (lane_elem.attrib.get("id") or "").strip()
    if lane_id in rank_by_id:
        return lane_id
    for prefix in ("lane_", "lane-", "Lane_", "Lane-"):
        if lane_id.startswith(prefix):
            cand = lane_id[len(prefix):]
            if cand in rank_by_id:
                return cand
    # Also support suffix-encoded lane IDs like lane_3055_minister_mps or lane_profile_charter_senate
    for rid in sorted(rank_by_id.keys(), key=len, reverse=True):
        if lane_id.endswith("_" + rid) or lane_id.endswith("-" + rid):
            return rid

    lane_name = (lane_elem.attrib.get("name") or "").strip()
    if lane_name in rank_by_id:
        return lane_name
    if lane_name in label_to_role:
        return label_to_role[lane_name]

    return None


def _infer_pszri_from_text(text: str) -> int | None:
    m = re.search(r"pszri[_-]?([0-9]{1,6})\b", text, re.IGNORECASE)
    if m:
        return int(m.group(1))
    return None


def _infer_profile_from_filename(filename_hint: str) -> str | None:
    m = PROFILE_FILENAME_RE.match(Path(filename_hint).name)
    if m:
        return m.group(1)
    return None


def verify_bpmn_xml(
    xml_text: str,
    rank_by_id: dict[str, dict[str, Any]],
    decree_by_pszri: dict[int, dict[str, Any]],
    decree_by_urn: dict[str, dict[str, Any]],
    *,
    filename_hint: str = "<memory>",
    profile_ids: frozenset[str] = EMBEDDED_PROFILE_IDS,
) -> list[str]:
    """Validate a single BPMN 2.0 XML document (act or profile).
    Returns a list of fail-closed error codes (empty = PASS).
    """
    errors: list[str] = []
    label_to_role = {str(v.get("label_ru", "")).strip(): k for k, v in rank_by_id.items() if v.get("label_ru")}

    try:
        root = ET.fromstring(xml_text)
    except ET.ParseError as exc:
        return [f"BPMN_INVALID_XML:{filename_hint}:{exc}"]

    if _local_name(root.tag) != "definitions":
        errors.append(f"BPMN_BAD_ROOT_TAG:{_local_name(root.tag)}")
    root_ns = _tag_namespace(root.tag)
    if root_ns != BPMN_NS:
        errors.append(f"BPMN_BAD_NAMESPACE:{root_ns or 'none'}")

    processes = [child for child in root if _local_name(child.tag) == "process"]
    if len(processes) != 1:
        errors.append(f"BPMN_PROCESS_COUNT_INVALID:{len(processes)}")
        return errors

    proc = processes[0]
    proc_id = (proc.attrib.get("id") or "").strip()

    # 1. Collect flow nodes and sequenceFlows (direct children of <process>)
    flow_nodes: dict[str, tuple[str, ET.Element]] = {}
    start_events: list[str] = []
    end_events: list[str] = []
    sequence_flows: list[tuple[str, str, str, ET.Element]] = []
    flow_ids_seen: set[str] = set()

    for child in proc:
        lname = _local_name(child.tag)
        if lname in FLOW_NODE_TAGS:
            nid = (child.attrib.get("id") or "").strip()
            if not nid:
                errors.append(f"BPMN_NODE_MISSING_ID:{lname}")
                continue
            if nid in flow_nodes:
                errors.append(f"BPMN_DUPLICATE_NODE_ID:{nid}")
                continue
            flow_nodes[nid] = (lname, child)
            if lname == "startEvent":
                start_events.append(nid)
            elif lname == "endEvent":
                end_events.append(nid)
        elif lname == "sequenceFlow":
            fid = (child.attrib.get("id") or "").strip()
            src = (child.attrib.get("sourceRef") or "").strip()
            tgt = (child.attrib.get("targetRef") or "").strip()
            if not fid:
                errors.append("BPMN_FLOW_MISSING_ID")
            elif fid in flow_ids_seen:
                errors.append(f"BPMN_DUPLICATE_FLOW_ID:{fid}")
            else:
                flow_ids_seen.add(fid)
            sequence_flows.append((fid, src, tgt, child))

    # 2. Exactly 1 startEvent and >= 1 endEvent
    if len(start_events) == 0:
        errors.append("BPMN_NO_START_EVENT")
    elif len(start_events) > 1:
        errors.append(f"BPMN_MULTIPLE_START_EVENTS:{','.join(sorted(start_events))}")

    if len(end_events) < 1:
        errors.append("BPMN_NO_END_EVENT")

    # 3. sequenceFlow endpoint integrity & graph connectivity
    adj_fwd: dict[str, list[str]] = {nid: [] for nid in flow_nodes}
    adj_rev: dict[str, list[str]] = {nid: [] for nid in flow_nodes}

    for fid, src, tgt, _ in sequence_flows:
        if not src or src not in flow_nodes:
            errors.append(f"BPMN_DANGLING_SEQUENCE_FLOW:{fid}:sourceRef={src or 'empty'}")
            continue
        if not tgt or tgt not in flow_nodes:
            errors.append(f"BPMN_DANGLING_SEQUENCE_FLOW:{fid}:targetRef={tgt or 'empty'}")
            continue
        if src == tgt:
            errors.append(f"BPMN_SELF_LOOP_FLOW:{fid}:{src}")
            continue
        adj_fwd[src].append(tgt)
        adj_rev[tgt].append(src)

    if len(start_events) == 1:
        s_id = start_events[0]
        if len(adj_rev[s_id]) > 0:
            errors.append(f"BPMN_START_HAS_INCOMING:{s_id}")
        if len(adj_fwd[s_id]) == 0:
            errors.append(f"BPMN_START_HAS_NO_OUTGOING:{s_id}")

        visited_fwd: set[str] = {s_id}
        q = collections.deque([s_id])
        while q:
            cur = q.popleft()
            for nxt in adj_fwd[cur]:
                if nxt not in visited_fwd:
                    visited_fwd.add(nxt)
                    q.append(nxt)
        unreachable = sorted(set(flow_nodes.keys()) - visited_fwd)
        for u in unreachable:
            errors.append(f"BPMN_UNREACHABLE_NODE:{u}")

    for e_id in end_events:
        if len(adj_fwd[e_id]) > 0:
            errors.append(f"BPMN_END_HAS_OUTGOING:{e_id}")
        if len(adj_rev[e_id]) == 0:
            errors.append(f"BPMN_END_HAS_NO_INCOMING:{e_id}")

    if end_events:
        visited_rev: set[str] = set(end_events)
        q_rev = collections.deque(end_events)
        while q_rev:
            cur = q_rev.popleft()
            for prev in adj_rev[cur]:
                if prev not in visited_rev:
                    visited_rev.add(prev)
                    q_rev.append(prev)
        dead_ends = sorted(set(flow_nodes.keys()) - visited_rev)
        for d in dead_ends:
            errors.append(f"BPMN_DEAD_END_NODE:{d}")

    # 4. laneSet & rank_catalog binding (universal quantifier over every flow node)
    lane_sets = [child for child in proc if _local_name(child.tag) == "laneSet"]
    node_to_lane_roles: dict[str, list[str]] = {nid: [] for nid in flow_nodes}

    if not lane_sets:
        errors.append("BPMN_MISSING_LANESET")
    else:
        total_lanes = 0
        for lset in lane_sets:
            for lane in lset:
                if _local_name(lane.tag) != "lane":
                    continue
                total_lanes += 1
                lane_id = (lane.attrib.get("id") or f"lane#{total_lanes}").strip()
                role_id = _resolve_lane_role(lane, rank_by_id, label_to_role)
                if role_id is None:
                    errors.append(f"BPMN_UNKNOWN_LANE_ROLE:{lane_id}")
                for ref in lane:
                    if _local_name(ref.tag) != "flowNodeRef":
                        continue
                    target_nid = (ref.text or "").strip()
                    if target_nid not in flow_nodes:
                        errors.append(f"BPMN_DANGLING_FLOW_NODE_REF:{lane_id}:{target_nid}")
                    else:
                        node_to_lane_roles[target_nid].append(role_id or f"INVALID:{lane_id}")
        if total_lanes == 0:
            errors.append("BPMN_EMPTY_LANESET")

    for nid in sorted(flow_nodes.keys()):
        assigned = node_to_lane_roles[nid]
        if len(assigned) == 0:
            errors.append(f"BPMN_NODE_OUTSIDE_LANE:{nid}")
        elif len(assigned) > 1:
            errors.append(f"BPMN_NODE_IN_MULTIPLE_LANES:{nid}:{','.join(assigned)}")

    # 5. Collect metadata across definitions, process, and flow nodes
    proc_meta = _extract_metadata_from_element(proc)
    root_meta = _extract_metadata_from_element(root)

    all_source_refs: list[tuple[str, str]] = []
    all_min_classes: list[tuple[str, str]] = []
    all_signatories: list[tuple[str, str]] = []
    all_profile_meta_ids: list[tuple[str, str]] = []
    pszri_candidates: list[int] = []

    for scope_name, mdict in (("definitions", root_meta), ("process", proc_meta)):
        if "source_ref" in mdict:
            all_source_refs.append((scope_name, mdict["source_ref"]))
        if "required_min_class" in mdict:
            all_min_classes.append((scope_name, mdict["required_min_class"]))
        if "signatory_role_id" in mdict:
            all_signatories.append((scope_name, mdict["signatory_role_id"]))
        if "monte_carlo_profile_id" in mdict:
            all_profile_meta_ids.append((scope_name, mdict["monte_carlo_profile_id"]))
        if "pszri_number" in mdict:
            pnum = _parse_int_strict(mdict["pszri_number"])
            if pnum is not None:
                pszri_candidates.append(pnum)

    for hint_str in (proc_id, filename_hint):
        inferred = _infer_pszri_from_text(hint_str)
        if inferred is not None:
            pszri_candidates.append(inferred)

    signing_task_lanes: list[tuple[str, str]] = []
    for nid, (lname, nelem) in flow_nodes.items():
        nmeta = _extract_metadata_from_element(nelem)
        if "source_ref" in nmeta:
            all_source_refs.append((nid, nmeta["source_ref"]))
        if "required_min_class" in nmeta:
            all_min_classes.append((nid, nmeta["required_min_class"]))
        if "signatory_role_id" in nmeta:
            all_signatories.append((nid, nmeta["signatory_role_id"]))
        if "monte_carlo_profile_id" in nmeta:
            all_profile_meta_ids.append((nid, nmeta["monte_carlo_profile_id"]))
        if "pszri_number" in nmeta:
            pnum = _parse_int_strict(nmeta["pszri_number"])
            if pnum is not None:
                pszri_candidates.append(pnum)
        nname_low = (nelem.attrib.get("name") or "").lower()
        nid_low = nid.lower()
        is_sign_node = (
            "sign" in nid_low
            or "подпис" in nname_low
            or (_attr_ci(nelem, "step_kind", "stepKind", "data-step-kind") or "").lower() == "sign"
        )
        if is_sign_node and lname in ("userTask", "serviceTask", "task"):
            roles_for_node = [r for r in node_to_lane_roles[nid] if r in rank_by_id]
            for r in roles_for_node:
                signing_task_lanes.append((nid, r))

    # Determine document kind: kind=profile vs kind=act
    # An act file (has pszri_number in filename/process/metadata) NEVER enters profile branch.
    file_profile_key = _infer_profile_from_filename(filename_hint)
    has_profile_urn = any(u.startswith(PROFILE_URN_PREFIX) for _, u in all_source_refs)
    explicit_profile_kind = (proc_meta.get("kind") or root_meta.get("kind") or "").lower() == "profile"
    is_profile = (not pszri_candidates) and (file_profile_key is not None or has_profile_urn or explicit_profile_kind)

    if is_profile:
        _verify_profile_provenance(
            proc=proc,
            all_source_refs=all_source_refs,
            all_min_classes=all_min_classes,
            all_signatories=all_signatories,
            all_profile_meta_ids=all_profile_meta_ids,
            signing_task_lanes=signing_task_lanes,
            file_profile_key=file_profile_key,
            rank_by_id=rank_by_id,
            decree_by_urn=decree_by_urn,
            profile_ids=profile_ids,
            errors=errors,
        )
        return errors

    # === kind=act (individual decree — unchanged strict path) ===
    if not all_source_refs:
        errors.append("BPMN_MISSING_SOURCE_REF")
        canonical_decree = decree_by_pszri.get(pszri_candidates[0]) if pszri_candidates else None
    else:
        unique_urns = sorted({u for _, u in all_source_refs})
        if len(unique_urns) > 1:
            errors.append(f"BPMN_CONFLICTING_SOURCE_REFS:{','.join(unique_urns)}")
        primary_urn = unique_urns[0]
        if primary_urn not in decree_by_urn:
            errors.append(f"BPMN_UNKNOWN_SOURCE_REF:{primary_urn}")
            canonical_decree = decree_by_pszri.get(pszri_candidates[0]) if pszri_candidates else None
        else:
            canonical_decree = decree_by_urn[primary_urn]
            if pszri_candidates:
                expected_num = pszri_candidates[0]
                if expected_num in decree_by_pszri and decree_by_pszri[expected_num]["source_ref"] != primary_urn:
                    errors.append(
                        f"BPMN_SOURCE_REF_MISMATCH:pszri={expected_num}:got={primary_urn}:expected={decree_by_pszri[expected_num]['source_ref']}"
                    )

    if not all_min_classes:
        errors.append("BPMN_MISSING_REQUIRED_MIN_CLASS")
        declared_min_class: int | None = None
    else:
        parsed_classes: list[int] = []
        for scope_name, raw_cls in all_min_classes:
            val = _parse_int_strict(raw_cls)
            if val is None or val <= 0:
                errors.append(f"BPMN_INVALID_REQUIRED_MIN_CLASS:{scope_name}:{raw_cls}")
            else:
                parsed_classes.append(val)
        unique_classes = sorted(set(parsed_classes))
        if len(unique_classes) > 1:
            errors.append(f"BPMN_CONFLICTING_REQUIRED_MIN_CLASS:{','.join(map(str, unique_classes))}")
        declared_min_class = unique_classes[0] if unique_classes else None
        if canonical_decree is not None and declared_min_class is not None:
            expected_cls = int(canonical_decree["required_min_class"])
            if declared_min_class != expected_cls:
                errors.append(
                    f"BPMN_REQUIRED_MIN_CLASS_MISMATCH:got={declared_min_class}:expected={expected_cls}"
                )

    signatory_checks: list[tuple[str, str]] = list(all_signatories) + list(signing_task_lanes)
    for scope_name, sig_role in signatory_checks:
        if sig_role not in rank_by_id:
            errors.append(f"BPMN_UNKNOWN_SIGNATORY_ROLE:{scope_name}:{sig_role}")
            continue
        rinfo = rank_by_id[sig_role]
        if not rinfo.get("is_human") or not rinfo.get("can_sign_legal"):
            errors.append(f"SIGNATORY_NOT_HUMAN:{scope_name}:{sig_role}")
        sig_class = int(rinfo["class_num"])
        ref_min_class = (
            int(canonical_decree["required_min_class"])
            if canonical_decree is not None
            else declared_min_class
        )
        if ref_min_class is not None and sig_class > ref_min_class:
            errors.append(
                f"BPMN_SIGNATORY_RANK_INSUFFICIENT:{scope_name}:{sig_role}:class={sig_class}>required_min_class={ref_min_class}"
            )
        if canonical_decree is not None and sig_role != canonical_decree["signatory_role_id"]:
            errors.append(
                f"BPMN_SIGNATORY_ROLE_MISMATCH:{scope_name}:got={sig_role}:expected={canonical_decree['signatory_role_id']}"
            )

    return errors


def _verify_profile_provenance(
    *,
    proc: ET.Element,
    all_source_refs: list[tuple[str, str]],
    all_min_classes: list[tuple[str, str]],
    all_signatories: list[tuple[str, str]],
    all_profile_meta_ids: list[tuple[str, str]],
    signing_task_lanes: list[tuple[str, str]],
    file_profile_key: str | None,
    rank_by_id: dict[str, dict[str, Any]],
    decree_by_urn: dict[str, dict[str, Any]],
    profile_ids: frozenset[str],
    errors: list[str],
) -> None:
    """Fail-closed provenance & rank verification for kind=profile (profile_<key>.bpmn)."""
    # 1. Profile source_ref format & key consistency
    urn_profile_key: str | None = None
    if not all_source_refs:
        errors.append("BPMN_MISSING_SOURCE_REF")
    else:
        profile_urns = sorted({u for _, u in all_source_refs if u.startswith(PROFILE_URN_PREFIX)})
        non_profile_urns = sorted({u for _, u in all_source_refs if not u.startswith(PROFILE_URN_PREFIX)})
        if not profile_urns:
            errors.append(f"BPMN_PROFILE_BAD_SOURCE_REF:{','.join(non_profile_urns)}")
        else:
            if len(profile_urns) > 1:
                errors.append(f"BPMN_CONFLICTING_SOURCE_REFS:{','.join(profile_urns)}")
            primary_prof_urn = profile_urns[0]
            m = PROFILE_URN_RE.match(primary_prof_urn)
            if not m:
                errors.append(f"BPMN_PROFILE_BAD_SOURCE_REF:{primary_prof_urn}")
            else:
                urn_profile_key = m.group(1)
        # Any non-profile source_ref on individual nodes must still be a valid decree URN
        for u in non_profile_urns:
            if u not in decree_by_urn:
                errors.append(f"BPMN_UNKNOWN_SOURCE_REF:{u}")

    # Reconcile key across filename, source_ref URN, and monte_carlo_profile_id metadata
    canonical_key = urn_profile_key or file_profile_key
    if file_profile_key and urn_profile_key and file_profile_key != urn_profile_key:
        errors.append(f"BPMN_PROFILE_KEY_MISMATCH:file={file_profile_key}:source_ref={urn_profile_key}")

    unique_meta_pids = sorted({pid for _, pid in all_profile_meta_ids})
    if len(unique_meta_pids) > 1:
        errors.append(f"BPMN_PROFILE_ID_CONFLICT:{','.join(unique_meta_pids)}")
    elif len(unique_meta_pids) == 1:
        meta_pid = unique_meta_pids[0]
        if canonical_key and meta_pid != canonical_key:
            errors.append(f"BPMN_PROFILE_ID_MISMATCH:meta={meta_pid}:key={canonical_key}")
        canonical_key = canonical_key or meta_pid

    # Check profile_id exists in config/mps_monte_carlo_profiles_v62.json
    if not canonical_key or canonical_key not in profile_ids:
        errors.append(f"BPMN_UNKNOWN_PROFILE_ID:{canonical_key or 'empty'}")

    # 2. Verify every <fd:actRef> URN exists in correspondence_by_rank_v64_3.json
    #    and belongs to canonical_key
    act_refs = _extract_act_refs(proc)
    if not act_refs:
        errors.append("BPMN_PROFILE_MISSING_ACT_REFS")
    referenced_decrees: list[dict[str, Any]] = []
    for ref_urn in sorted(set(act_refs)):
        if ref_urn not in decree_by_urn:
            errors.append(f"BPMN_PROFILE_UNKNOWN_ACT_REF:{ref_urn}")
        else:
            dec = decree_by_urn[ref_urn]
            referenced_decrees.append(dec)
            if canonical_key and canonical_key in profile_ids and dec.get("monte_carlo_profile_id") != canonical_key:
                errors.append(
                    f"BPMN_PROFILE_ACT_REF_WRONG_PROFILE:{ref_urn}:act_profile={dec.get('monte_carlo_profile_id')}:expected={canonical_key}"
                )

    # 3. Validate required_min_class against referenced decrees of the profile
    declared_min_class: int | None = None
    if all_min_classes:
        parsed_classes: list[int] = []
        for scope_name, raw_cls in all_min_classes:
            val = _parse_int_strict(raw_cls)
            if val is None or val <= 0:
                errors.append(f"BPMN_INVALID_REQUIRED_MIN_CLASS:{scope_name}:{raw_cls}")
            else:
                parsed_classes.append(val)
        unique_classes = sorted(set(parsed_classes))
        if unique_classes:
            declared_min_class = min(unique_classes)
            if referenced_decrees:
                act_classes = [int(d["required_min_class"]) for d in referenced_decrees]
                lo_cls, hi_cls = min(act_classes), max(act_classes)
                for c in unique_classes:
                    if not (lo_cls <= c <= hi_cls):
                        errors.append(
                            f"BPMN_PROFILE_REQUIRED_MIN_CLASS_MISMATCH:got={c}:expected_range={lo_cls}..{hi_cls}"
                        )

    # 4. Signatory rank integrity (human-only, legal signing authority, class_num <= required_min_class)
    for scope_name, sig_role in list(all_signatories) + list(signing_task_lanes):
        if sig_role not in rank_by_id:
            errors.append(f"BPMN_UNKNOWN_SIGNATORY_ROLE:{scope_name}:{sig_role}")
            continue
        rinfo = rank_by_id[sig_role]
        if not rinfo.get("is_human") or not rinfo.get("can_sign_legal"):
            errors.append(f"SIGNATORY_NOT_HUMAN:{scope_name}:{sig_role}")
        sig_class = int(rinfo["class_num"])
        if declared_min_class is not None and sig_class > declared_min_class:
            errors.append(
                f"BPMN_SIGNATORY_RANK_INSUFFICIENT:{scope_name}:{sig_role}:class={sig_class}>required_min_class={declared_min_class}"
            )


def build_reference_bpmn_xml(decree: dict[str, Any], rank_by_id: dict[str, dict[str, Any]]) -> str:
    """Build a deterministic, MiroBoard-compatible BPMN 2.0 XML for a decree record."""
    pszri = int(decree["pszri_number"])
    source_ref = decree["source_ref"]
    min_cls = int(decree["required_min_class"])
    sender = decree["sender_role_id"]
    signatory = decree["signatory_role_id"]
    recipients = list(decree.get("recipient_role_ids") or [])
    copies = list(decree.get("copy_or_review_role_ids") or [])
    profile = decree.get("monte_carlo_profile_id", "mps_overall")
    approval_date = decree.get("approval_date", "")
    publication_date = decree.get("publication_date", "")

    lane_roles: list[str] = []
    for r in [sender] + recipients + [signatory] + copies + ["senate"]:
        if r in rank_by_id and r not in lane_roles:
            lane_roles.append(r)

    lane_nodes: dict[str, list[str]] = {r: [] for r in lane_roles}
    node_xml_lines: list[str] = []
    flow_xml_lines: list[str] = []

    def add_node(role: str, xml_line: str, nid: str) -> None:
        lane_nodes[role].append(nid)
        node_xml_lines.append(xml_line)

    start_id = f"start_pszri_{pszri}"
    add_node(
        sender,
        f'    <startEvent id="{start_id}" name="Инициация ПСЗРИ №{pszri}">'
        f"<documentation>source_ref={source_ref}; required_min_class={min_cls}; monte_carlo_profile_id={profile}</documentation>"
        f"</startEvent>",
        start_id,
    )

    prev_id = start_id
    flow_idx = 1

    for idx, rec_role in enumerate(recipients, 1):
        tid = f"review_{idx}_{rec_role}"
        rlabel = rank_by_id[rec_role]["label_ru"]
        add_node(
            rec_role,
            f'    <userTask id="{tid}" name="Рассмотрение: {rlabel}">'
            f"<documentation>source_ref={source_ref}</documentation>"
            f"</userTask>",
            tid,
        )
        flow_xml_lines.append(f'    <sequenceFlow id="f{flow_idx}" sourceRef="{prev_id}" targetRef="{tid}" />')
        flow_idx += 1
        prev_id = tid

    gw_id = f"gw_rank_check_{pszri}"
    add_node(
        signatory,
        f'    <exclusiveGateway id="{gw_id}" name="Проверка чина (класс &lt;= {min_cls})">'
        f"<extensionElements>"
        f'<property name="required_min_class" value="{min_cls}" />'
        f'<property name="source_ref" value="{source_ref}" />'
        f"</extensionElements>"
        f"</exclusiveGateway>",
        gw_id,
    )
    flow_xml_lines.append(f'    <sequenceFlow id="f{flow_idx}" sourceRef="{prev_id}" targetRef="{gw_id}" />')
    flow_idx += 1

    sign_id = f"task_sign_{pszri}"
    sig_label = rank_by_id[signatory]["label_ru"]
    add_node(
        signatory,
        f'    <userTask id="{sign_id}" name="Подпись документа ({sig_label})" step_kind="sign">'
        f"<extensionElements>"
        f'<property name="signatory_role_id" value="{signatory}" />'
        f'<property name="required_min_class" value="{min_cls}" />'
        f'<property name="source_ref" value="{source_ref}" />'
        f"</extensionElements>"
        f"</userTask>",
        sign_id,
    )
    flow_xml_lines.append(
        f'    <sequenceFlow id="f{flow_idx}" name="SIGNATURE_ALLOWED" sourceRef="{gw_id}" targetRef="{sign_id}" />'
    )
    flow_idx += 1

    tail_id = sign_id
    for idx, copy_role in enumerate(copies, 1):
        cid = f"copy_{idx}_{copy_role}"
        clabel = rank_by_id[copy_role]["label_ru"]
        add_node(
            copy_role,
            f'    <serviceTask id="{cid}" name="Рассылка: {clabel}">'
            f"<documentation>source_ref={source_ref}</documentation>"
            f"</serviceTask>",
            cid,
        )
        flow_xml_lines.append(f'    <sequenceFlow id="f{flow_idx}" sourceRef="{tail_id}" targetRef="{cid}" />')
        flow_idx += 1
        tail_id = cid

    end_ok_id = f"end_signed_{pszri}"
    add_node(
        signatory,
        f'    <endEvent id="{end_ok_id}" name="Исполнено (ПСЗРИ №{pszri})" />',
        end_ok_id,
    )
    flow_xml_lines.append(f'    <sequenceFlow id="f{flow_idx}" sourceRef="{tail_id}" targetRef="{end_ok_id}" />')
    flow_idx += 1

    esc_role = "senate"
    esc_id = f"task_escalate_{pszri}"
    add_node(
        esc_role,
        f'    <userTask id="{esc_id}" name="Эскалация вышестоящему чину">'
        f"<documentation>source_ref={source_ref}</documentation>"
        f"</userTask>",
        esc_id,
    )
    flow_xml_lines.append(
        f'    <sequenceFlow id="f{flow_idx}" name="INSUFFICIENT_TABEL_RANK" sourceRef="{gw_id}" targetRef="{esc_id}" />'
    )
    flow_idx += 1

    end_esc_id = f"end_escalated_{pszri}"
    add_node(
        esc_role,
        f'    <endEvent id="{end_esc_id}" name="Возврат / эскалация" />',
        end_esc_id,
    )
    flow_xml_lines.append(f'    <sequenceFlow id="f{flow_idx}" sourceRef="{esc_id}" targetRef="{end_esc_id}" />')

    lane_lines = ['    <laneSet id="laneSet_historical">']
    for role in lane_roles:
        if not lane_nodes[role]:
            continue
        rlabel = rank_by_id[role]["label_ru"]
        lane_lines.append(f'      <lane id="lane_{role}" name="{rlabel}" role_id="{role}">')
        for nid in lane_nodes[role]:
            lane_lines.append(f"        <flowNodeRef>{nid}</flowNodeRef>")
        lane_lines.append("      </lane>")
    lane_lines.append("    </laneSet>")

    xml_parts = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        f'<definitions xmlns="{BPMN_NS}" targetNamespace="{FRONTIER_NS}" id="defs_pszri_{pszri}">',
        f'  <process id="process_pszri_{pszri}" name="ПСЗРИ №{pszri}" isExecutable="true">',
        "    <extensionElements>",
        f'      <property name="pszri_number" value="{pszri}" />',
        f'      <property name="source_ref" value="{source_ref}" />',
        f'      <property name="required_min_class" value="{min_cls}" />',
        f'      <property name="signatory_role_id" value="{signatory}" />',
        f'      <property name="monte_carlo_profile_id" value="{profile}" />',
        f'      <property name="approval_date" value="{approval_date}" />',
        f'      <property name="publication_date" value="{publication_date}" />',
        "    </extensionElements>",
        *lane_lines,
        *node_xml_lines,
        *flow_xml_lines,
        "  </process>",
        "</definitions>",
    ]
    return "\n".join(xml_parts) + "\n"


def build_reference_profile_bpmn_xml(
    profile_key: str,
    decrees: list[dict[str, Any]],
    rank_by_id: dict[str, dict[str, Any]],
) -> str:
    """Build a deterministic BPMN 2.0 XML for an aggregate Monte Carlo profile (Hermes fd:actRef schema)."""
    prof_urn = f"{PROFILE_URN_PREFIX}{profile_key}"
    min_cls = min(int(d["required_min_class"]) for d in decrees)
    act_ref_lines = [f'      <fd:actRef source_ref="{d["source_ref"]}">{d["source_ref"]}</fd:actRef>' for d in decrees]

    return "\n".join([
        '<?xml version="1.0" encoding="UTF-8"?>',
        f'<definitions xmlns="{BPMN_NS}" xmlns:fd="{HERMES_META_NS}" targetNamespace="{FRONTIER_NS}" id="defs_profile_{profile_key}">',
        f'  <process id="process_profile_{profile_key}" name="Профиль {profile_key}" isExecutable="false">',
        "    <extensionElements>",
        f'      <fd:meta source_ref="{prof_urn}" monte_carlo_profile_id="{profile_key}" required_min_class="{min_cls}" kind="profile" />',
        *act_ref_lines,
        "    </extensionElements>",
        '    <laneSet id="laneSet_profile">',
        f'      <lane id="lane_minister_mps" name="{rank_by_id["minister_mps"]["label_ru"]}" role_id="minister_mps">',
        f"        <flowNodeRef>start_profile_{profile_key}</flowNodeRef>",
        f"        <flowNodeRef>task_sign_profile_{profile_key}</flowNodeRef>",
        f"        <flowNodeRef>end_profile_{profile_key}</flowNodeRef>",
        "      </lane>",
        "    </laneSet>",
        f'    <startEvent id="start_profile_{profile_key}" name="Инициация профиля {profile_key}" />',
        f'    <userTask id="task_sign_profile_{profile_key}" name="Подпись профиля" step_kind="sign" />',
        f'    <endEvent id="end_profile_{profile_key}" name="Завершение профиля" />',
        f'    <sequenceFlow id="pf1" sourceRef="start_profile_{profile_key}" targetRef="task_sign_profile_{profile_key}" />',
        f'    <sequenceFlow id="pf2" sourceRef="task_sign_profile_{profile_key}" targetRef="end_profile_{profile_key}" />',
        "  </process>",
        "</definitions>",
    ]) + "\n"


def run_self_test(
    correspondence_path: Path | None,
    profiles_path: Path | None = None,
) -> tuple[bool, dict[str, Any]]:
    """Run positive baselines (#3055, #14193, profile charter) + 11 negative mutations (7 act + 4 profile, RED -> GREEN)."""
    rank_by_id, decree_by_pszri, decree_by_urn = load_correspondence_registry(correspondence_path)
    profile_ids = load_profile_registry(profiles_path)

    # Positive baselines: Decrees #3055, #14193 + aggregate profile 'charter'
    baseline_labels: list[str] = []
    for num in (3055, 14193):
        decree = decree_by_pszri[num]
        xml = build_reference_bpmn_xml(decree, rank_by_id)
        errs = verify_bpmn_xml(
            xml, rank_by_id, decree_by_pszri, decree_by_urn,
            filename_hint=f"pszri_{num}.bpmn", profile_ids=profile_ids,
        )
        if errs:
            return False, {"stage": f"baseline_pszri_{num}", "errors": errs}
        baseline_labels.append(f"pszri_{num}")

    charter_decrees = [d for d in decree_by_pszri.values() if d.get("monte_carlo_profile_id") == "charter"]
    base_profile_xml = build_reference_profile_bpmn_xml("charter", charter_decrees, rank_by_id)
    prof_errs = verify_bpmn_xml(
        base_profile_xml, rank_by_id, decree_by_pszri, decree_by_urn,
        filename_hint="profile_charter.bpmn", profile_ids=profile_ids,
    )
    if prof_errs:
        return False, {"stage": "baseline_profile_charter", "errors": prof_errs}
    baseline_labels.append("profile_charter")

    base_xml = build_reference_bpmn_xml(decree_by_pszri[3055], rank_by_id)

    # 7 Act mutations + 4 Profile mutations = 11 RED -> GREEN controls
    mutations: list[tuple[str, str, str, str]] = [
        (
            "M1_missing_source_ref",
            re.sub(r'urn:pszri:[^"<;\s]+', "", re.sub(r'<property name="source_ref"[^/]*/>', "", base_xml))
            .replace("source_ref=", "removed_ref="),
            "pszri_3055.bpmn",
            "BPMN_MISSING_SOURCE_REF",
        ),
        (
            "M2_spoofed_required_min_class",
            base_xml.replace('name="required_min_class" value="2"', 'name="required_min_class" value="5"')
            .replace("required_min_class=2", "required_min_class=5"),
            "pszri_3055.bpmn",
            "BPMN_REQUIRED_MIN_CLASS_MISMATCH",
        ),
        (
            "M3_broken_sequence_flow",
            base_xml.replace('targetRef="task_sign_3055"', 'targetRef="nonexistent_node_999"'),
            "pszri_3055.bpmn",
            "BPMN_DANGLING_SEQUENCE_FLOW",
        ),
        (
            "M4_node_outside_lane",
            base_xml.replace("        <flowNodeRef>task_sign_3055</flowNodeRef>\n", ""),
            "pszri_3055.bpmn",
            "BPMN_NODE_OUTSIDE_LANE",
        ),
        (
            "M5_unknown_lane_role",
            base_xml.replace(
                'id="lane_governor" name="Губернатор (Действительный статский советник)" role_id="governor"',
                'id="lane_rogue" name="Неизвестное ведомство" role_id="rogue_clerk"',
            ),
            "pszri_3055.bpmn",
            "BPMN_UNKNOWN_LANE_ROLE",
        ),
        (
            "M6_ai_signatory_not_human",
            base_xml.replace('name="signatory_role_id" value="minister_mps"', 'name="signatory_role_id" value="digital_assistant"'),
            "pszri_3055.bpmn",
            "SIGNATORY_NOT_HUMAN",
        ),
        (
            "M7_multiple_start_events",
            base_xml.replace(
                '    <endEvent id="end_escalated_3055"',
                '    <startEvent id="start_rogue_2" name="Лишний старт" />\n    <endEvent id="end_escalated_3055"',
            ),
            "pszri_3055.bpmn",
            "BPMN_MULTIPLE_START_EVENTS",
        ),
        (
            "P1_profile_unknown_profile_id",
            base_profile_xml.replace("charter", "phantom_profile_999"),
            "profile_phantom_profile_999.bpmn",
            "BPMN_UNKNOWN_PROFILE_ID",
        ),
        (
            "P2_profile_key_source_ref_mismatch",
            base_profile_xml.replace(
                f"{PROFILE_URN_PREFIX}charter",
                f"{PROFILE_URN_PREFIX}tariffs",
            ),
            "profile_charter.bpmn",
            "BPMN_PROFILE_KEY_MISMATCH",
        ),
        (
            "P3_profile_missing_act_refs",
            re.sub(r"\s*<fd:actRef[^>]*>.*?</fd:actRef>", "", base_profile_xml),
            "profile_charter.bpmn",
            "BPMN_PROFILE_MISSING_ACT_REFS",
        ),
        (
            "P4_profile_unknown_act_ref",
            base_profile_xml.replace(
                charter_decrees[0]["source_ref"],
                "urn:pszri:pszri3:1899:99999#sha256:0000000000000000",
            ),
            "profile_charter.bpmn",
            "BPMN_PROFILE_UNKNOWN_ACT_REF",
        ),
    ]

    caught: list[str] = []
    missed: list[dict[str, Any]] = []
    for name, mutated_xml, fname, expected_code in mutations:
        errs = verify_bpmn_xml(
            mutated_xml,
            rank_by_id,
            decree_by_pszri,
            decree_by_urn,
            filename_hint=fname,
            profile_ids=profile_ids,
        )
        if any(e.startswith(expected_code) for e in errs):
            caught.append(name)
        else:
            missed.append({"mutation": name, "expected": expected_code, "got": errs})

    ok = len(missed) == 0 and len(caught) == len(mutations)
    return ok, {
        "baselines_passed": baseline_labels,
        "mutations_caught": len(caught),
        "mutations_total": len(mutations),
        "caught": caught,
        "missed": missed,
        "live_correspondence": correspondence_path is not None and correspondence_path.is_file(),
        "live_profiles": profiles_path is not None and profiles_path.is_file(),
    }


def verify_directory(
    bpmn_dir: Path,
    correspondence_path: Path | None,
    profiles_path: Path | None = None,
) -> tuple[bool, dict[str, Any]]:
    rank_by_id, decree_by_pszri, decree_by_urn = load_correspondence_registry(correspondence_path)
    profile_ids = load_profile_registry(profiles_path)
    bpmn_files = sorted(bpmn_dir.glob("*.bpmn")) + sorted(bpmn_dir.glob("*.xml"))
    if not bpmn_files:
        return True, {"checked": 0, "failed": 0, "errors": {}}

    per_file_errors: dict[str, list[str]] = {}
    for fpath in bpmn_files:
        errs = verify_bpmn_xml(
            fpath.read_text(encoding="utf-8"),
            rank_by_id,
            decree_by_pszri,
            decree_by_urn,
            filename_hint=fpath.name,
            profile_ids=profile_ids,
        )
        if errs:
            per_file_errors[fpath.name] = errs

    return len(per_file_errors) == 0, {
        "checked": len(bpmn_files),
        "failed": len(per_file_errors),
        "errors": per_file_errors,
    }


def verify_local_manifest(base_dir: Path) -> tuple[bool, int, list[str]]:
    """Verify manifest.json if present alongside the unpacked package (frontierdoc_pkg_manifest_v1)."""
    mpath = base_dir / "manifest.json"
    if not mpath.is_file():
        return True, 0, []
    try:
        m = json.loads(mpath.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        return False, 0, [f"MANIFEST_INVALID_JSON:{exc}"]
    if m.get("schema_version") != MANIFEST_SCHEMA:
        return False, 0, [f"MANIFEST_BAD_SCHEMA:{m.get('schema_version')}"]
    errs: list[str] = []
    files = m.get("files", [])
    for item in files:
        rel = item.get("path", "")
        if rel.startswith("src/"):
            errs.append(f"ADR001_SRC_FORBIDDEN:{rel}")
        fpath = base_dir / rel
        if not fpath.is_file():
            errs.append(f"MANIFEST_MISSING_FILE:{rel}")
            continue
        actual_sha = hashlib.sha256(fpath.read_bytes()).hexdigest()
        if actual_sha != item.get("sha256"):
            errs.append(f"MANIFEST_SHA256_MISMATCH:{rel}")
    return len(errs) == 0, len(files), errs


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="FrontierDoc v66.5.0 Historical BPMN 2.0 Verifier v1.1 (Spec #813 Contour 3)")
    parser.add_argument("--repo-root", type=Path, default=Path("."), help="Repository or unpacked package root")
    parser.add_argument("--correspondence", type=Path, default=None, help="Path to correspondence_by_rank_v64_3.json")
    parser.add_argument("--profiles", type=Path, default=None, help="Path to mps_monte_carlo_profiles_v62.json")
    parser.add_argument("--bpmn-dir", type=Path, default=None, help="Directory containing .bpmn / .xml files to verify")
    parser.add_argument("--self-test", action="store_true", help="Run baselines + 11 negative mutations (7 act + 4 profile, RED -> GREEN)")
    parser.add_argument("--strict-require-bpmn", action="store_true", help="Fail if --bpmn-dir has 0 BPMN files")
    parser.add_argument("--json", action="store_true", help="Emit structured JSON summary")
    args = parser.parse_args(argv)

    repo_root = args.repo_root.resolve()
    corr_path = args.correspondence
    if corr_path is None:
        corr_path = existing_ui_asset(repo_root, "correspondence_by_rank_v64_3.json")

    profiles_path = args.profiles
    if profiles_path is None:
        for cand in (
            repo_root / "config" / "mps_monte_carlo_profiles_v62.json",
            existing_ui_asset(repo_root, "mps_monte_carlo_profiles_v62.json"),
        ):
            if cand is None:
                continue
            if cand.is_file():
                profiles_path = cand
                break

    manifest_ok, manifest_count, manifest_errs = verify_local_manifest(repo_root)
    if not manifest_ok:
        print(f"V66_5_0_HISTORICAL_BPMN2_FAIL manifest_errors={manifest_errs}", file=sys.stderr)
        return 1

    run_st = args.self_test or args.bpmn_dir is None
    st_info: dict[str, Any] = {}
    if run_st:
        st_ok, st_info = run_self_test(corr_path, profiles_path)
        if not st_ok:
            if args.json:
                print(json.dumps({"status": "FAIL", "self_test": st_info}, ensure_ascii=False, indent=2))
            else:
                print(f"V66_5_0_HISTORICAL_BPMN2_SELF_TEST_FAIL details={st_info}", file=sys.stderr)
            return 1

    bpmn_dir = args.bpmn_dir
    if bpmn_dir is None:
        default_dir = existing_ui_asset(repo_root, "bpmn")
        if default_dir is not None and default_dir.is_dir():
            bpmn_dir = default_dir

    dir_info: dict[str, Any] = {"checked": 0, "failed": 0, "errors": {}}
    if bpmn_dir is not None and bpmn_dir.is_dir():
        dir_ok, dir_info = verify_directory(bpmn_dir, corr_path, profiles_path)
        if not dir_ok:
            if args.json:
                print(json.dumps({"status": "FAIL", "dir_check": dir_info}, ensure_ascii=False, indent=2))
            else:
                print(f"V66_5_0_HISTORICAL_BPMN2_FAIL checked={dir_info['checked']} failed={dir_info['failed']} errors={dir_info['errors']}", file=sys.stderr)
            return 1
        if args.strict_require_bpmn and dir_info["checked"] == 0:
            print(f"V66_5_0_HISTORICAL_BPMN2_FAIL reason=NO_BPMN_FILES_IN_{bpmn_dir}", file=sys.stderr)
            return 1
    elif args.strict_require_bpmn:
        print("V66_5_0_HISTORICAL_BPMN2_FAIL reason=BPMN_DIR_NOT_FOUND", file=sys.stderr)
        return 1

    mode = "self_test" if args.self_test and bpmn_dir is None else ("repo" if bpmn_dir is not None else "standalone")
    if args.json:
        print(json.dumps({
            "status": "PASS",
            "version": "1.1.0",
            "mode": mode,
            "manifest_files": manifest_count,
            "self_test": st_info,
            "dir_check": dir_info,
        }, ensure_ascii=False, indent=2))
    else:
        muts = f"{st_info.get('mutations_caught', 0)}/{st_info.get('mutations_total', 0)}" if st_info else "skipped"
        print(
            f"V66_5_0_HISTORICAL_BPMN2_PASS version=1.1.0 mode={mode} manifest={manifest_count} "
            f"baselines={len(st_info.get('baselines_passed', []))} mutations={muts}(RED_OK) "
            f"bpmn_checked={dir_info['checked']} live_correspondence={st_info.get('live_correspondence', corr_path is not None)} "
            f"live_profiles={st_info.get('live_profiles', profiles_path is not None)}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
