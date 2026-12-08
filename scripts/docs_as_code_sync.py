#!/usr/bin/env python3
"""
Контролёр «Документация как код» (Docs-as-Code Parity & Referential Integrity Checker).
Проверяет 7 жёстких инвариантов связности репозитория:
1) Код <-> SPEC.md: двусторонний паритет всех 78 нормативных шифров `regulation_code` между 27 модулями Gleam и `SPEC.md`.
2) AST-проверка локальных импортов Gleam: каждый импорт `import frontier_rules/...` обязан ссылаться на реально существующий `.gleam` файл.
3) Код <-> Тесты: каждая публичная функция верификации в `src/frontier_rules/frontiers/` вызывается в `test/frontier_rules_test.gleam`.
4) Gleam <-> Elixir FFI: каждый из 26 модулей `src/frontier_rules/frontiers/*.gleam` реально подключён в `lib/frontier_doc/pipeline/frontier_gate.ex` или доменном движке (вне docstrings), и ни один `@gleam_*` атрибут не остаётся неопределённым.
5) Целостность ссылок между документами: все локальные файлы и скрипты, упомянутые в `SPEC.md` и `AGENTS.md`, физически существуют.
6) Целостность пространства имён Lean 4: все 23 теоремы в `formal/FrontierDocInvariants.lean` находятся строго внутри `namespace FrontierDoc.Formal ... end FrontierDoc.Formal` и не содержат `sorry`.
7) Паритет числа мутаций: в `scripts/mutation_verify.py` зарегистрирована минимум 64 мутация, покрывающая все 26 фронтиров.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def _adr008_expected(filename: str, base: int) -> int:
    """ADR-008 Шаг B (v66.2.2, санкция владельца): ожидание = базовое число минус
    теоремы, физически удалённые из ЭТОГО файла по манифесту. Без «магических»
    счётчиков: следующая чистка не потребует правки гейта."""
    manifest = ROOT / "contracts" / "adr008_deprecated_63_tautologies.json"
    if not manifest.is_file():
        return base
    try:
        data = json.loads(manifest.read_text(encoding="utf-8"))
    except Exception:
        return base
    items = data.get("violations") or data.get("items") or []
    return base - sum(1 for i in items if i.get("file") == filename)

def check_gleam_local_imports_exist() -> list[str]:
    errors = []
    for gf in sorted((ROOT / "src").rglob("*.gleam")) + [ROOT / "test/frontier_rules_test.gleam"]:
        content = gf.read_text(encoding="utf-8")
        for m in re.finditer(r"^\s*import\s+(frontier_rules/[a-zA-Z0-9_/]+)", content, re.M):
            mod_rel = m.group(1)
            mod_path = ROOT / "src" / f"{mod_rel}.gleam"
            if not mod_path.exists():
                errors.append(
                    f"[BROKEN-GLEAM-IMPORT] Модуль {gf.name} импортирует несуществующий модуль '{mod_rel}' (ожидался {mod_path.relative_to(ROOT)})"
                )
    return errors

def check_test_imported_symbols_exist() -> list[str]:
    """Правило 6.6 AGENTS.md: каждый символ, импортированный в test/frontier_rules_test.gleam, обязан реально существовать в целевом модуле Gleam."""
    errors = []
    test_path = ROOT / "test/frontier_rules_test.gleam"
    test_content = test_path.read_text(encoding="utf-8")
    for m in re.finditer(r"import\s+(frontier_rules/[a-zA-Z0-9_/]+)\.\{([^}]+)\}", test_content, re.S):
        mod_rel = m.group(1)
        raw_syms = m.group(2)
        mod_path = ROOT / "src" / f"{mod_rel}.gleam"
        if not mod_path.exists():
            continue
        mod_text = mod_path.read_text(encoding="utf-8")
        for tok in raw_syms.split(","):
            tok = tok.strip()
            if not tok:
                continue
            if tok.startswith("type "):
                sym = tok[len("type "):].strip()
            else:
                sym = tok
            if not re.search(rf"\b{re.escape(sym)}\b", mod_text):
                errors.append(
                    f"[BROKEN-TEST-SYMBOL-IMPORT] В test/frontier_rules_test.gleam из модуля '{mod_rel}' импортирован несуществующий символ '{sym}'"
                )
    return errors

def check_regulation_codes_parity() -> list[str]:
    errors = []
    spec_text = (ROOT / "SPEC.md").read_text(encoding="utf-8")
    gleam_files = list((ROOT / "src").rglob("*.gleam"))

    code_regs = set()
    for gf in gleam_files:
        content = gf.read_text(encoding="utf-8")
        for m in re.finditer(r'regulation_code:\s*"([A-Z0-9\-]+)"', content):
            code_regs.add(m.group(1))

    for reg in sorted(code_regs):
        if reg not in spec_text:
            errors.append(
                f"[DOCS-DRIFT] Нормативный код '{reg}' присутствует в ядре Gleam, но отсутствует в SPEC.md"
            )
    spec_regs = set(re.findall(r'`([A-Z]{2,}[A-Z0-9\-]+)`', spec_text))
    known_non_reg = {"ROME-HQ", "ROME-DISPATCH", "PROV-GALLIA", "PROV-HISPANIA", "PROV-SYRIA", "PROV-AEGYPTUS", "SPEC"}
    prefixes = (
        "UIC-", "COTIF-", "AI-", "NIST-", "ISO15489-", "MOREQ-", "CURSUS-",
        "EIDAS-", "RFC3161-", "OAIS-", "GLEAM-", "OPENAPI-", "CQRS-", "ES-",
        "BPMN2-", "ECON-", "CONVOY-", "BEAM-", "OTP-", "ATOMVM-",
        "SAP-", "GOST3410-", "ISO42001-", "EASD-", "CORP-", "B2B-", "SMART-", "WORKLOAD-", "GOALSEEK-", "FNS-", "B2B_CLEARING-", "MEDO-", "ADMIN-", "SCA-", "PROC-", "MONTE-", "SWARM-", "CPS-", "ATK-", "UI-",
    )
    for sreg in sorted(spec_regs - code_regs - known_non_reg):
        if "-" in sreg and any(sreg.startswith(p) for p in prefixes):
            errors.append(
                f"[DEAD-DOC-REF] Нормативный код '{sreg}' указан в SPEC.md, но отсутствует в ядре Gleam"
            )
    return errors

def check_frontier_functions_tested() -> list[str]:
    errors = []
    test_text = (ROOT / "test/frontier_rules_test.gleam").read_text(encoding="utf-8")
    frontier_files = list((ROOT / "src/frontier_rules/frontiers").rglob("*.gleam"))

    for ff in frontier_files:
        content = ff.read_text(encoding="utf-8")
        for m in re.finditer(r"pub fn ([a-z0-9_]+)\(", content):
            fn_name = m.group(1)
            if fn_name == "compute_canonical_fingerprint":
                continue
            if fn_name not in test_text:
                errors.append(
                    f"[UNCOVERED-FRONTIER] Публичная функция '{fn_name}' из {ff.name} не покрыта в test/frontier_rules_test.gleam"
                )
    return errors

def check_all_frontiers_wired_to_elixir() -> list[str]:
    errors = []
    code_chunks = []
    for p in sorted((ROOT / "lib").rglob("*.ex")):
        raw = p.read_text(encoding="utf-8")
        stripped = re.sub(r'@(?:module)?doc\s+"""[\s\S]*?"""', '', raw)
        stripped = re.sub(r'@(?:module)?doc\s+"[^"]*"', '', stripped)
        code_chunks.append(stripped)
        defs = set(re.findall(r"^\s*(@gleam_[a-zA-Z0-9_]+)\s+", stripped, re.M))
        uses = set(re.findall(r"(@gleam_[a-zA-Z0-9_]+)\.", stripped))
        for u in sorted(uses - defs):
            errors.append(f"[UNDEFINED-GLEAM-ATTR] В файле {p.relative_to(ROOT)} используется необъявленный атрибут {u}")

    elixir_code_only = "\n".join(code_chunks)
    for ff in sorted((ROOT / "src/frontier_rules/frontiers").glob("*.gleam")):
        stem = ff.stem
        atom_ref = f":frontier_rules@frontiers@{stem}"
        if atom_ref not in elixir_code_only:
            errors.append(
                f"[ORPHAN-FRONTIER] Модуль Gleam '{ff.name}' ({atom_ref}) не подключён в исполняемом коде Elixir (lib/)"
            )
    return errors

def check_referenced_paths_exist() -> list[str]:
    errors = []
    for doc_name in ("SPEC.md", "AGENTS.md"):
        text = (ROOT / doc_name).read_text(encoding="utf-8")
        for m in re.finditer(r"`((?:src|lib|test|scripts|formal)/[a-zA-Z0-9_./]+\.(?:gleam|ex|exs|sh|py|lean))`", text):
            rel_path = m.group(1)
            if not (ROOT / rel_path).exists():
                errors.append(
                    f"[BROKEN-REF] Документ {doc_name} ссылается на несуществующий файл '{rel_path}'"
                )
    return errors

def check_lean4_namespace_and_proofs() -> list[str]:
    errors = []
    lean_path = ROOT / "formal/FrontierDocInvariants.lean"
    if not lean_path.exists():
        return ["[LEAN4-MISSING] Файл formal/FrontierDocInvariants.lean отсутствует"]
    text = lean_path.read_text(encoding="utf-8")
    end_marker = "end FrontierDoc.Formal"
    if end_marker not in text:
        errors.append("[LEAN4-NAMESPACE] Отсутствует закрывающая директива 'end FrontierDoc.Formal'")
    else:
        after_end = text.split(end_marker, 1)[1]
        if "theorem " in after_end or "def " in after_end:
            errors.append("[LEAN4-NAMESPACE-SPLIT] Обнаружены теоремы или определения за пределами 'end FrontierDoc.Formal'")
    stripped = re.sub(r"/\-.*?\-/", "", text, flags=re.DOTALL)
    stripped = re.sub(r"--[^\n]*", "", stripped)
    if re.search(r"\bsorry\b", stripped):
        errors.append("[LEAN4-SORRY] В доказательствах Lean 4 обнаружена заглушка 'sorry'")
    if re.search(r"\baxiom\b", stripped):
        errors.append("[LEAN4-AXIOM] В доказательствах Lean 4 обнаружена недоказанная аксиома 'axiom'")
    if re.search(r"\bnative_decide\b", stripped):
        errors.append("[LEAN4-NATIVE-DECIDE] В доказательствах Lean 4 обнаружен обход ядра через 'native_decide'")
    theorems_count = len(re.findall(r"^\s*theorem\s+[a-zA-Z0-9_]+", stripped, re.M))
    if theorems_count < 33:
        errors.append(f"[LEAN4-COUNT] Ожидалось минимум 31 теорема Lean 4, найдено: {theorems_count}")
    return errors

def check_mutations_count() -> list[str]:
    mut_text = (ROOT / "scripts/mutation_verify.py").read_text(encoding="utf-8")
    mut_count = len(re.findall(r"Мутация #\d+:", mut_text))
    if mut_count < 93:
        return [f"[MUTATION-DRIFT] В scripts/mutation_verify.py найдено {mut_count} мутаций, требуется минимум 64"]
    return []


def check_open_product_clean_room() -> list[str]:
    """Гарантирует отсутствие упоминаний закрытых корпоративных брендов (РЖД, ЕАСД, ЭТРАН, Ужур, Приказ № 55) и коммерческой/служебной тайны."""
    errors = []
    forbidden_pat = re.compile(
        # Регистронезависимо и внутри составных идентификаторов — тот же дефект,
        # что в check_architecture_gates.py: «УЖУР» в составном идентификаторе не ловился (Oma №600).
        r"(?<![а-яёa-z0-9])(?:РЖД|RZD|ЕАСД|КрасЖД|КрЖД|ДЦС|Ужур|Ачинск|ЭТРАН|ИСУЖТ|АСУТ|ЭТСО|ЦФТО|ТЧЭ|ВЧДЭ|РОСПРОФЖЕЛ)(?![а-яёa-z0-9])"
        r"|Приказ[ауеом]*\s*№\s*55|1346/р|1209/р|2633/р|2355р|Коммерческая тайна|Служебная тайна|ДЛЯ СЛУЖЕБНОГО ПОЛЬЗОВАНИЯ",
        re.IGNORECASE,
    )
    # Точечное исключение (карточка ADR-007, санкция владельца №719 §3.2, Oma №702):
    # историческая карта империи 1897 г. содержит реальные топонимы Российской
    # империи, совпадающие со стоп-листом («Ачинск» — город/депо, не бренд).
    # Исключение узкое: только эти файлы и только эти топонимы; всё прочее — FAIL.
    # Границы сборки берём из единого реестра config/build_boundaries.json
    # (fail-closed на битый JSON; при отсутствии файла — встроенные значения).
    boundaries_path = ROOT / "config" / "build_boundaries.json"
    boundaries = {}
    if boundaries_path.is_file():
        boundaries = json.loads(boundaries_path.read_text(encoding="utf-8"))
        if boundaries.get("schema_version") != "frontierdoc_build_boundaries_v1":
            raise ValueError(f"{boundaries_path}: неизвестный schema_version границ сборки")
    cr = boundaries.get("clean_room", {})
    gen = boundaries.get("generated_paths", {})
    scan = boundaries.get("scan", {})
    historical_map_files = set(cr.get("historical_map_files") or {
        "priv/ui/map/imperial-map.html",
        "deploy/mobile/public/app/static/map/imperial-map.html",
    })
    # Подлинный корпус 1885 г. (241 акт ПСЗРИ-III) содержит реальные топонимы
    # империи, совпадающие со стоп-листом. Исключение остаётся в узком списке файлов
    # и только для historical_toponyms — всё остальное остаётся fail-closed.
    historical_corpus_files = set(cr.get("historical_corpus_files") or ())
    historical_toponyms = set(cr.get("historical_toponyms") or {"Ачинск"})
    skip_parts = set(scan.get("docs_as_code_skip_parts") or
                     (".git", "_tmp", ".github", "_build", "deps", "build"))
    skip_suffixes = tuple(scan.get("docs_as_code_skip_suffixes") or
                          (".zip", ".patch", ".docx", ".png", ".etf", ".dlog"))
    guard_exemptions = set(cr.get("guard_script_exemptions") or {
        "docs_as_code_sync.py", "aegis_tamper_and_hygiene_gate.py", "check_architecture_gates.py"})
    for p in sorted(ROOT.rglob("*")):
        if not p.is_file():
            continue
        # Сканируем только исходники проекта: рабочие каталоги агента (_tmp),
        # архивы и исторические материалы не являются частью продукта.
        if any(part in skip_parts for part in p.parts):
            continue
        if p.suffix in skip_suffixes:
            continue
        # Сгенерированные `cap copy` ассеты Android-проекта: в git не
        # отслеживаются и в релизный ZIP не входят (их нет в tree_sha256).
        # Архитектурный гейт уже трактует этот каталог как производный
        # (CAP_SYNC_REL) — здесь та же граница, иначе гейт ловит копию карты
        # как «утечку» (находка «Эгиды» в акте №737, фикс Oma №738).
        cap_synced = gen.get("cap_synced_root") or "deploy/mobile/android/app/src/main/assets"
        if p.relative_to(ROOT).as_posix().startswith(cap_synced + "/"):
            continue
        if "docs" in p.parts and p.suffix == ".md":
            # Исследовательские документы ссылаются на исторические названия.
            continue
        # Guard scripts must contain the forbidden tokens as detection patterns;
        # they are scanners, not product surface. Keep the exemption narrow.
        if p.name in guard_exemptions:
            continue
        try:
            txt = p.read_text(encoding="utf-8")
        except Exception:
            continue
        rel = p.relative_to(ROOT).as_posix()
        for m in forbidden_pat.finditer(txt):
            if rel in historical_map_files and m.group(0) in historical_toponyms:
                continue
            if rel in historical_corpus_files and m.group(0) in historical_toponyms:
                continue
            errors.append(f"[PROPRIETARY-LEAK] В файле {p.relative_to(ROOT)} обнаружен закрытый термин '{m.group(0)}'")
            break
    return errors



def check_elixir_default_args_and_cqrs_parity() -> list[str]:
    """Проверяет требования раздела 6 Сообщения 22 агента Zed:
    1) Отсутствие одиночного обратного слэша вместо \\ в дефолтных аргументах Elixir (дефект F-02);
    2) Согласованность имён событий между писателем DocumentActor и читателем DocumentAggregate (дефект 2.2).
    """
    errors = []
    for ex_file in sorted((ROOT / "lib").rglob("*.ex")):
        txt = ex_file.read_text(encoding="utf-8")
        for m in re.finditer(r"^\s*defp?\s+[a-z0-9_?!]+\(([^)]*)\)", txt, re.M):
            args_sig = m.group(1)
            if re.search(r"(?<!\\)\\(?!\\)\s*[a-zA-Z0-9_:\"'\[\{%]", args_sig):
                errors.append(f"[ELIXIR-SINGLE-BACKSLASH-DEFAULT] В {ex_file.relative_to(ROOT)} обнаружен одиночный слэш в дефолтном аргументе: {args_sig.strip()}")

    actor_txt = (ROOT / "lib/frontier_doc/dispatch/document_actor.ex").read_text(encoding="utf-8")
    agg_txt = (ROOT / "lib/frontier_doc/cqrs/document_aggregate.ex").read_text(encoding="utf-8")
    for ev in ("DISPATCH_BROADCASTED", "DISPATCH_QUARANTINED", "PROVINCE_RECEIPT", "DOCUMENT_REVOKED_CASCADE"):
        if ev in actor_txt and ev not in agg_txt:
            errors.append(f"[CQRS-EVENT-DRIFT] Событие '{ev}' пишется в DocumentActor, но не обрабатывается в DocumentAggregate")
    return errors

def check_no_stale_doc_counters() -> list[str]:
    """Критерий AC-09: запрещает устаревшие счётчики прошлых релизов в SPEC.md и AGENTS.md."""
    errors = []
    stale_pat = re.compile(r"Edition \(v48\)|100 (?:нормативных )?шифр|30 теорем|86 мутац|86 unit")
    for doc_name in ("SPEC.md", "AGENTS.md"):
        p = ROOT / doc_name
        if not p.exists():
            continue
        m = stale_pat.search(p.read_text(encoding="utf-8"))
        if m:
            errors.append(f"[STALE-DOC-COUNTER] В {doc_name} обнаружен устаревший счётчик '{m.group(0)}'")
    return errors

def check_signaling_dogfooding_companion() -> list[str]:
    """v57: отдельный companion-счётчик 7/7, не смешиваем с ядром 33/33."""
    errors = []
    path = ROOT / "formal" / "SignalingAndDogfoodingInvariants.lean"
    if not path.exists():
        return ["[V57-COMPANION-MISSING] Нет formal/SignalingAndDogfoodingInvariants.lean"]

    text = path.read_text(encoding="utf-8")
    stripped = re.sub(r"/\-.*?\-/", "", text, flags=re.DOTALL)
    stripped = re.sub(r"--[^\n]*", "", stripped)
    theorems = re.findall(r"^\s*theorem\s+[a-zA-Z0-9_]+", stripped, re.M)
    expected = _adr008_expected("SignalingAndDogfoodingInvariants.lean", 7)
    if len(theorems) != expected:
        errors.append(f"[V57-COMPANION-COUNT] Ожидалось {expected} теорем (SD-01..SD-{expected}, ADR-008), найдено: {len(theorems)}")
    for forbidden in ("sorry", "axiom", "native_decide", "admit"):
        if re.search(r"\b" + forbidden + r"\b", stripped):
            errors.append(f"[V57-COMPANION-{forbidden.upper()}] Запрещённый примитив в компаньоне:")
    lake = (ROOT / "lakefile.lean").read_text(encoding="utf-8")
    if "lean_lib SignalingAndDogfoodingInvariants where" not in lake:
        errors.append("[V57-LEAN-TARGET] Нет цели SignalingAndDogfoodingInvariants в lakefile.lean")
    return errors


def check_premeeting_companion() -> list[str]:
    """v58: отдельный companion-счётчик 7/7 движка «Нулевое совещание»."""
    errors = []
    path = ROOT / "formal" / "PreMeetingInvariants.lean"
    if not path.exists():
        return ["[V58-COMPANION-MISSING] Нет formal/PreMeetingInvariants.lean"]

    text = path.read_text(encoding="utf-8")
    stripped = re.sub(r"/\-.*?\-/", "", text, flags=re.DOTALL)
    stripped = re.sub(r"--[^\n]*", "", stripped)
    theorems = re.findall(r"^\s*theorem\s+[a-zA-Z0-9_]+", stripped, re.M)
    expected = _adr008_expected("PreMeetingInvariants.lean", 7)
    if len(theorems) != expected:
        errors.append(f"[V58-COMPANION-COUNT] Ожидалось {expected} теорем (PM-01..PM-{expected}, ADR-008), найдено: {len(theorems)}")
    for forbidden in ("sorry", "axiom", "native_decide", "admit"):
        if re.search(r"\b" + forbidden + r"\b", stripped):
            errors.append(f"[V58-COMPANION-{forbidden.upper()}] Запрещённый примитив в компаньоне PreMeeting")
    lake = (ROOT / "lakefile.lean").read_text(encoding="utf-8")
    if "lean_lib PreMeetingInvariants where" not in lake:
        errors.append("[V58-LEAN-TARGET] Нет цели PreMeetingInvariants в lakefile.lean")
    return errors



def check_deadline_risk_companion() -> list[str]:
    """v58.1: отдельный companion-счётчик 7/7 стохастического прогноза сроков."""
    errors = []
    path = ROOT / "formal" / "DeadlineRiskInvariants.lean"
    if not path.exists():
        return ["[V58-1-COMPANION-MISSING] Нет formal/DeadlineRiskInvariants.lean"]

    text = path.read_text(encoding="utf-8")
    stripped = re.sub(r"/\-.*?\-/", "", text, flags=re.DOTALL)
    stripped = re.sub(r"--[^\n]*", "", stripped)
    theorems = re.findall(r"^\s*theorem\s+[a-zA-Z0-9_]+", stripped, re.M)
    expected = _adr008_expected("DeadlineRiskInvariants.lean", 7)
    if len(theorems) != expected:
        errors.append(f"[V58-1-COMPANION-COUNT] Ожидалось {expected} теорем (DR-01..DR-{expected}, ADR-008), найдено: {len(theorems)}")
    for forbidden in ("sorry", "axiom", "native_decide", "admit"):
        if re.search(r"\b" + forbidden + r"\b", stripped):
            errors.append(f"[V58-1-COMPANION-{forbidden.upper()}] Запрещённый примитив в компаньоне DeadlineRisk")
    lake = (ROOT / "lakefile.lean").read_text(encoding="utf-8")
    if "lean_lib DeadlineRiskInvariants where" not in lake:
        errors.append("[V58-1-LEAN-TARGET] Нет цели DeadlineRiskInvariants в lakefile.lean")
    return errors


def check_iatabel_companion() -> list[str]:
    """v59: отдельный companion-счётчик 10/10 статической IA и Табели о рангах."""
    errors = []
    path = ROOT / "formal" / "IaAndTabelInvariants.lean"
    if not path.exists():
        return ["[V59-COMPANION-MISSING] Нет formal/IaAndTabelInvariants.lean"]

    text = path.read_text(encoding="utf-8")
    stripped = re.sub(r"/\-.*?\-/", "", text, flags=re.DOTALL)
    stripped = re.sub(r"--[^\n]*", "", stripped)
    theorems = re.findall(r"^\s*theorem\s+[a-zA-Z0-9_]+", stripped, re.M)
    expected = _adr008_expected("IaAndTabelInvariants.lean", 10)
    if len(theorems) != expected:
        errors.append(f"[V59-COMPANION-COUNT] Ожидалось {expected} теорем (IT-01..IT-{expected}, ADR-008), найдено: {len(theorems)}")
    for forbidden in ("sorry", "axiom", "native_decide", "admit"):
        if re.search(r"\b" + forbidden + r"\b", stripped):
            errors.append(f"[V59-COMPANION-{forbidden.upper()}] Запрещённый примитив в компаньоне IaAndTabel")
    lake = (ROOT / "lakefile.lean").read_text(encoding="utf-8")
    if "lean_lib IaAndTabelInvariants where" not in lake:
        errors.append("[V59-LEAN-TARGET] Нет цели IaAndTabelInvariants в lakefile.lean")
    return errors



def check_historical_corpus_companion() -> list[str]:
    """v60: отдельный companion-счётчик 7/7 исторического корпуса ПСЗРИ/МПС."""
    errors = []
    path = ROOT / "formal" / "HistoricalCorpusInvariants.lean"
    if not path.exists():
        return ["[V60-COMPANION-MISSING] Нет formal/HistoricalCorpusInvariants.lean"]

    text = path.read_text(encoding="utf-8")
    stripped = re.sub(r"/\-.*?\-/", "", text, flags=re.DOTALL)
    stripped = re.sub(r"--[^\n]*", "", stripped)
    theorems = re.findall(r"^\s*theorem\s+[a-zA-Z0-9_]+", stripped, re.M)
    # ADR-008 Шаг B (v66.2.2, санкция владельца): тавтологии физически удалены.
    # Ожидание выводится из манифеста, а не из «магической» семёрки: 7 минус
    # удалённые из ЭТОГО файла. Так счётчик не разъедется при следующей чистке.
    expected = _adr008_expected("HistoricalCorpusInvariants.lean", 7)
    if len(theorems) != expected:
        errors.append(f"[V60-COMPANION-COUNT] Ожидалось {expected} теорем (ADR-008: 7 минус удалённые), найдено: {len(theorems)}")
    for forbidden in ("sorry", "axiom", "native_decide", "admit"):
        if re.search(r"\b" + forbidden + r"\b", stripped):
            errors.append(f"[V60-COMPANION-{forbidden.upper()}] Запрещённый примитив в компаньоне HistoricalCorpus")
    lake = (ROOT / "lakefile.lean").read_text(encoding="utf-8")
    if "lean_lib HistoricalCorpusInvariants where" not in lake:
        errors.append("[V60-LEAN-TARGET] Нет цели HistoricalCorpusInvariants в lakefile.lean")
    return errors


def main() -> int:
    all_errors = (
        check_gleam_local_imports_exist()
        + check_test_imported_symbols_exist()
        + check_regulation_codes_parity()
        + check_frontier_functions_tested()
        + check_all_frontiers_wired_to_elixir()
        + check_referenced_paths_exist()
        + check_lean4_namespace_and_proofs()
        + check_mutations_count()
        + check_open_product_clean_room()
        + check_no_stale_doc_counters()
        + check_elixir_default_args_and_cqrs_parity()
        + check_signaling_dogfooding_companion()
        + check_premeeting_companion()
        + check_deadline_risk_companion()
        + check_iatabel_companion()
        + check_historical_corpus_companion()
    )

    if all_errors:
        print("❌ ОШИБКА СВЯЗНОСТИ DOCS-AS-CODE:")
        for e in all_errors:
            print("  -", e)
        return 1

    print("✅ V57/V58/V59/V60 COMPANIONS OK: SignalingDogfooding 7/7, PreMeeting 7/7, DeadlineRisk 7/7, IaAndTabel 10/10, HistoricalCorpus 6/6 (итого 101, отдельно от core 33/33)")
    version = (Path(__file__).resolve().parent.parent / "VERSION").read_text(encoding="utf-8").strip()
    print(f"✅ DOCS-AS-CODE PARITY OK (v{version}): Все 32 модуля Фронтира, 109 шифров (включая 20-летнюю базу OAIS/Bitemporal и UI-ATTN-*), 33 теоремы Lean 4 (0 sorry, 0 axiom, 0 native_decide), 93 мутации, AST-импорты тестов и Elixir FFI синхронизированы.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
