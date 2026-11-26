#!/usr/bin/env python3
"""FrontierDoc v60.0.0 — Historical PSZRI/MPS Entity Extractor & Mathematical Problem Miner.

Zero external dependencies (Python 3 stdlib only). Clean-Room MIT.
Works directly on Nestor's corpus ZIP (imperial_mps_full_texts_corpus.zip /
imperial_mps_structured_v1.zip) or unpacked directory containing corpus.jsonl + *.md.

Extracts entities from real Russian Empire documents (up to 1917), normalizes
pre-reform orthography (ѣ/і/ѳ/ъ), builds directed legal reference graphs, mines
5 mathematically verifiable failure classes, and emits differential test vectors.
"""

import argparse
import datetime
import json
import re
import sys
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

MONTHS_RU = {
    "января": 1, "февраля": 2, "марта": 3, "апреля": 4,
    "мая": 5, "июня": 6, "июля": 7, "августа": 8,
    "сентября": 9, "октября": 10, "ноября": 11, "декабря": 12,
}

ORGAN_PATTERNS = [
    ("МПС", r"министерств\w*\s+путей\s+сообщени|министр\w*\s+путей\s+сообщени|главноуправляющ\w*\s+путями\s+сообщени"),
    ("Государственный совет", r"государственн\w*\s+совет"),
    ("Правительствующий Сенат", r"правительствующ\w*\s+сенат|объявленн\w*\s+сенату"),
    ("Министерство финансов", r"министерств\w*\s+финансов|министр\w*\s+финансов"),
    ("МВД", r"министерств\w*\s+внутренних\s+дел|министр\w*\s+внутренних\s+дел"),
    ("Комитет министров", r"комитет\w*\s+министров"),
    ("Совет по ж/д делам", r"совет\w*\s+по\s+железнодорожным\s+делам"),
]

RANK_PATTERNS = [
    (2, r"действительн\w*\s+тайн\w*\s+советник|министр\s+путей\s+сообщени"),
    (3, r"(?<!действительный\s)тайн\w*\s+советник"),
    (4, r"действительн\w*\s+статск\w*\s+советник"),
    (5, r"(?<!действительный\s)статск\w*\s+советник"),
    (6, r"коллежск\w*\s+советник"),
    (7, r"надворн\w*\s+советник"),
    (8, r"коллежск\w*\s+асессор"),
    (9, r"титулярн\w*\s+советник"),
    (12, r"губернск\w*\s+секретар"),
    (14, r"коллежск\w*\s+регистратор"),
]

OBJECT_PATTERNS = [
    ("Николаевская ж.д.", r"николаевск\w*\s+железн"),
    ("Сибирская ж.д.", r"сибирск\w*\s+железн"),
    ("Тарифы и сборы", r"тариф\w*|провозн\w*\s+плат"),
    ("Штаты и форма", r"штат\w*|нашивк\w*|мундир|форменн\w*\s+одежд"),
    ("Устав железных дорог", r"общ\w*\s+устав\w*\s+российских\s+железных\s+дорог|устав\w*\s+обществ\w*"),
    ("Отчуждение земель", r"отчуждени\w*\s+имуществ|отвод\w*\s+земел"),
]


def normalize_prereform(text: str) -> str:
    """Normalize pre-1918 Russian orthography while keeping structure intact."""
    trans = str.maketrans({"ѣ": "е", "Ѣ": "Е", "і": "и", "І": "И", "ѳ": "ф", "Ѳ": "Ф", "ѵ": "и", "Ѵ": "И"})
    s = text.translate(trans)
    s = re.sub(r"ъ\b", "", s)
    s = re.sub(r"Ъ\b", "", s)
    return s


def extract_dates(norm_text: str) -> list:
    """Extract Russian dates '12 июня 1885' -> datetime.date."""
    out = []
    pat = re.compile(
        r"\b(\d{1,2})\s+(" + "|".join(MONTHS_RU.keys()) + r")\s+(17\d\d|18\d\d|190\d|191[0-7])\b",
        flags=re.I,
    )
    for m in pat.finditer(norm_text[:3000]):
        day = int(m.group(1))
        mon = MONTHS_RU[m.group(2).lower()]
        yr = int(m.group(3))
        try:
            out.append(datetime.date(yr, mon, day))
        except ValueError:
            pass
    return out


def extract_typed_refs(norm_text: str, self_ids: set) -> list:
    """Extract directed references with relation type: repeals / amends / implements / references."""
    refs = []
    low = norm_text.lower()
    pat = re.compile(r"([^.\n;]{0,80})№\s*(\d{3,5})")
    seen = set()
    for m in pat.finditer(low):
        ctx = m.group(1)
        num = m.group(2)
        if num in self_ids:
            continue
        if re.search(r"отмен|упраздн|признат\w*\s+утративш", ctx):
            rel = "repeals"
        elif re.search(r"изменени|дополнени|взамен|исправлени", ctx):
            rel = "amends"
        elif re.search(r"во\s+исполнени|на\s+основани|согласно", ctx):
            rel = "implements"
        else:
            rel = "references"
        key = (num, rel)
        if key not in seen:
            seen.add(key)
            refs.append({"target_act": num, "relation": rel})
    return refs


def extract_doc_entities(doc_meta: dict, full_text: str) -> dict:
    title = doc_meta.get("title", "")
    norm = normalize_prereform(title + "\n" + full_text)
    low = norm.lower()

    psz_nums = list(doc_meta.get("psz_numbers") or [])
    if not psz_nums:
        psz_nums = sorted(set(re.findall(r"№\s*(\d{3,5})", norm[:1500])))
    act_id = psz_nums[0] if psz_nums else str(doc_meta.get("id", "unknown"))

    dates = extract_dates(norm)
    year = doc_meta.get("year")
    if not year and dates:
        year = dates[0].year
    if not year:
        ym = re.search(r"\b(17\d\d|18\d\d|190\d|191[0-7])\b", norm[:1500])
        year = int(ym.group(1)) if ym else None

    pub_lag_days = None
    if len(dates) >= 2:
        delta = (dates[1] - dates[0]).days
        if 0 <= delta <= 3650:
            pub_lag_days = delta

    organs = [name for name, pat in ORGAN_PATTERNS if re.search(pat, low)]
    ranks = sorted(set(cls for cls, pat in RANK_PATTERNS if re.search(pat, low)))
    objects = [name for name, pat in OBJECT_PATTERNS if re.search(pat, low)]
    refs = extract_typed_refs(norm, set(psz_nums[:1]))

    is_routine = bool(re.search(r"нашивк|мундир|форменн|штат\w*\s+станц|отвод\w*\s+земел|канцеляр", low))

    return {
        "doc_id": doc_meta.get("id", act_id),
        "act_id": act_id,
        "title": title,
        "year": year,
        "is_railway_mps": bool(doc_meta.get("is_railway_mps", False) or ("МПС" in organs)),
        "organs": organs,
        "tabel_classes": ranks,
        "top_rank_class": ranks[0] if ranks else None,
        "objects": objects,
        "dates": [d.isoformat() for d in dates[:4]],
        "publication_lag_days": pub_lag_days,
        "is_routine_act": is_routine,
        "typed_refs": refs,
    }


def gini_coefficient(values: list) -> float:
    vals = sorted(v for v in values if v >= 0)
    n = len(vals)
    if n == 0 or sum(vals) == 0:
        return 0.0
    cum = sum((i + 1) * v for i, v in enumerate(vals))
    return round((2.0 * cum) / (n * sum(vals)) - (n + 1.0) / n, 4)


def mine_problems(entities: list) -> dict:
    ordered = sorted(entities, key=lambda e: (e["year"] or 9999, str(e["act_id"])))

    lags = [e["publication_lag_days"] for e in ordered if e["publication_lag_days"] is not None]
    lags_sorted = sorted(lags)
    lag_stats = {
        "measured_acts": len(lags_sorted),
        "p50_days": lags_sorted[len(lags_sorted) // 2] if lags_sorted else None,
        "p95_days": lags_sorted[min(len(lags_sorted) - 1, int(len(lags_sorted) * 0.95))] if lags_sorted else None,
        "max_days": lags_sorted[-1] if lags_sorted else None,
    }

    rank_counts = Counter()
    routine_total = 0
    routine_top_classes = 0
    for e in ordered:
        c = e["top_rank_class"]
        if c is not None:
            rank_counts[c] += 1
        if e["is_routine_act"]:
            routine_total += 1
            if c is not None and c <= 4:
                routine_top_classes += 1
    routine_top_pct = round(100.0 * routine_top_classes / routine_total, 2) if routine_total else 0.0

    act_year = {e["act_id"]: e["year"] for e in ordered if e["year"] is not None}
    repealed_at = {}
    amend_counter = Counter()
    dangling_repeal_refs = []
    causal_violations = []

    for e in ordered:
        src_id = e["act_id"]
        src_yr = e["year"]
        for ref in e["typed_refs"]:
            tgt = ref["target_act"]
            rel = ref["relation"]
            if rel == "amends":
                amend_counter[tgt] += 1
            if tgt in repealed_at and src_yr is not None and src_yr >= repealed_at[tgt]:
                dangling_repeal_refs.append({
                    "source_act": src_id,
                    "source_year": src_yr,
                    "target_act": tgt,
                    "repealed_year": repealed_at[tgt],
                    "relation": rel,
                })
            if tgt in act_year and src_yr is not None and act_year[tgt] > src_yr:
                causal_violations.append({
                    "source_act": src_id,
                    "source_year": src_yr,
                    "target_act": tgt,
                    "target_year": act_year[tgt],
                })
            if rel == "repeals" and src_yr is not None:
                repealed_at.setdefault(tgt, src_yr)

    chronic_amendments = [
        {"target_act": act, "amendment_count": cnt}
        for act, cnt in amend_counter.most_common()
        if cnt >= 3
    ]

    obj_organs = defaultdict(set)
    obj_acts = defaultdict(list)
    for e in ordered:
        ministries = [o for o in e["organs"] if o in ("МПС", "Министерство финансов", "МВД")]
        for obj in e["objects"]:
            for m in ministries:
                obj_organs[obj].add(m)
            if ministries:
                obj_acts[obj].append(e["act_id"])

    authority_collisions = [
        {
            "object": obj,
            "organs": sorted(orgs),
            "organ_count": len(orgs),
            "sample_acts": obj_acts[obj][:10],
        }
        for obj, orgs in obj_organs.items()
        if len(orgs) >= 2
    ]

    return {
        "total_documents_analyzed": len(ordered),
        "railway_mps_documents": sum(1 for e in ordered if e["is_railway_mps"]),
        "problems": {
            "PUBLICATION_LAG": lag_stats,
            "RANK_BOTTLENECK": {
                "rank_distribution": dict(sorted(rank_counts.items())),
                "gini_coefficient": gini_coefficient(list(rank_counts.values())),
                "routine_acts_total": routine_total,
                "routine_acts_on_top_classes_2_4": routine_top_classes,
                "routine_top_pct": routine_top_pct,
                "bottleneck_flagged": routine_top_pct > 30.0,
            },
            "DANGLING_REPEAL_REF": {
                "count": len(dangling_repeal_refs),
                "cases": dangling_repeal_refs[:50],
            },
            "CAUSAL_TIME_VIOLATION": {
                "count": len(causal_violations),
                "cases": causal_violations[:50],
            },
            "CHRONIC_AMENDMENT": {
                "count": len(chronic_amendments),
                "cases": chronic_amendments[:50],
            },
            "AUTHORITY_COLLISION": {
                "count": len(authority_collisions),
                "cases": authority_collisions,
            },
        },
    }


def build_differential_vectors(report: dict) -> list:
    """Emit differential test vectors linking historical findings to Lean/Elixir guards."""
    vectors = []
    for c in report["problems"]["DANGLING_REPEAL_REF"]["cases"][:10]:
        vectors.append({
            "vector_id": f"HIST-REPEAL-{c['source_act']}-{c['target_act']}",
            "invariant": "HC-03",
            "input": {"is_repealed": True, "target_year": c["repealed_year"], "source_year": c["source_year"]},
            "expected": "danglingRepealRef",
        })
    for c in report["problems"]["CHRONIC_AMENDMENT"]["cases"][:10]:
        vectors.append({
            "vector_id": f"HIST-CHRONIC-{c['target_act']}",
            "invariant": "HC-04",
            "input": {"amendment_count": c["amendment_count"]},
            "expected": True,
        })
    for c in report["problems"]["AUTHORITY_COLLISION"]["cases"][:10]:
        vectors.append({
            "vector_id": f"HIST-COLLISION-{c['object']}",
            "invariant": "HC-06",
            "input": {"organ_count": c["organ_count"]},
            "expected": True,
        })
    return vectors


def load_from_zip(zip_path: Path) -> list:
    entities = []
    with zipfile.ZipFile(zip_path, "r") as zf:
        names = set(zf.namelist())
        jsonl_name = next((n for n in names if n.endswith("corpus.jsonl")), None)
        if not jsonl_name:
            raise FileNotFoundError("corpus.jsonl not found in ZIP")
        lines = zf.read(jsonl_name).decode("utf-8", errors="replace").splitlines()
        for line in lines:
            if not line.strip():
                continue
            meta = json.loads(line)
            md_rel = meta.get("local_md_path", "")
            full_text = ""
            if md_rel:
                cand = next((n for n in names if n.endswith(md_rel.lstrip("/"))), None)
                if cand:
                    full_text = zf.read(cand).decode("utf-8", errors="replace")
            entities.append(extract_doc_entities(meta, full_text))
    return entities


def load_from_dir(dir_path: Path) -> list:
    entities = []
    jsonl_path = dir_path / "corpus.jsonl"
    if not jsonl_path.exists():
        raise FileNotFoundError(f"corpus.jsonl not found in {dir_path}")
    for line in jsonl_path.read_text(encoding="utf-8", errors="replace").splitlines():
        if not line.strip():
            continue
        meta = json.loads(line)
        md_rel = meta.get("local_md_path", "")
        full_text = ""
        if md_rel and (dir_path / md_rel).exists():
            full_text = (dir_path / md_rel).read_text(encoding="utf-8", errors="replace")
        entities.append(extract_doc_entities(meta, full_text))
    return entities


def main() -> int:
    ap = argparse.ArgumentParser(description="FrontierDoc PSZRI/MPS Entity & Problem Miner")
    ap.add_argument("--input", required=True, help="Path to corpus ZIP or unpacked directory")
    ap.add_argument("--out-report", default="imperial_problem_report.json")
    ap.add_argument("--out-vectors", default="historical_differential_vectors.json")
    args = ap.parse_args()

    inp = Path(args.input)
    entities = load_from_zip(inp) if inp.is_file() and inp.suffix == ".zip" else load_from_dir(inp)
    report = mine_problems(entities)
    vectors = build_differential_vectors(report)

    Path(args.out_report).write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
    Path(args.out_vectors).write_text(json.dumps(vectors, indent=2, ensure_ascii=False), encoding="utf-8")
    print(json.dumps({
        "status": "PSZRI_MINER_OK",
        "documents": report["total_documents_analyzed"],
        "mps_documents": report["railway_mps_documents"],
        "vectors_emitted": len(vectors),
    }, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
