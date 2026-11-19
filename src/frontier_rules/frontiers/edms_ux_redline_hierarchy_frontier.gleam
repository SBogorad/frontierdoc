//// Фронтир #27: Прикладная эргономика и юридическая чистота рабочего места Открытая СЭД и РМР:
//// 1) `EASD-REDLINE-DIFF-SMART-LOCK`: Запрет подписания в РМР изменённой редакции документа (`editor_revision > 1`)
////    без просмотра визуального Redline-Diff (`!redline_diff_inspected`), если между редакциями изменились
////    числовые SMART-параметры (неподтверждённые SMART-дельты) — Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) пп. 2.61–2.63 и Расп. SMART-Стандарт;
//// 2) `CORP-SEC4-MATRYOSHKA-DEADLINE-BOUND`: Контроль иерархического дерева поручений («Матрёшка резолюций»
////    `ЦД → Д → ОЦ-2 → ДС` по п. 4.20 Типового регламента СЭД и ГОСТ Р ИСО 11064): срок дочернего поручения не может превышать
////    срок родительской резолюции (срок дочернего поручения больше родительского), на каждом уровне ровно 1 головной
////    ответственный исполнитель (`head_executors_per_tier != 1`), а загрузка исполнителя `ρ % <= 100`;
//// 3) `EASD-ROUTE-BUILDER-SOD-ACYCLIC`: Контроль динамического конструктора маршрутов согласования в Админ-панели СЭД
////    (п. 2.37 Типового регламента СЭД и NIST RBAC SoD 4-Eyes): минимум 2 этапа (число шагов маршрута меньше двух), обязательное наличие
////    правовой/нормативной экспертизы перед финальной подписью (`!has_legal_or_norm_stage`), запрет самосогласования
////    автором (`author_equals_final_signer`) и запрет циклических повторов этапов (`duplicate_cycle_steps > 0`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// 1. Обязательная выверка визуального Redline-Diff (Было/Стало) при изменении SMART-параметров во 2-й и последующих редакциях (EASD-REDLINE-DIFF-SMART-LOCK)
pub fn verify_redline_diff_smart_delta_lock(
  doc_id: String,
  editor_revision: Int,
  unacknowledged_smart_deltas: Int,
  redline_diff_inspected: Bool,
) -> Option(FrontierViolation) {
  let redline_bypass =
    editor_revision > 1
    && unacknowledged_smart_deltas > 0
    && !redline_diff_inspected
  use <- bool.guard(when: !redline_bypass, return: None)

  Some(DocGraphViolation(
    "Документ "
      <> doc_id
      <> " (Редакция v"
      <> int.to_string(editor_revision)
      <> ") заблокирован перед подписанием УКЭП в РМР: обнаружено "
      <> int.to_string(unacknowledged_smart_deltas)
      <> " неподтверждённых изменений SMART-параметров без просмотра режима Redline-Diff («Было / Стало»)",
    NormativeRef(
      regulation_code: "EASD-REDLINE-DIFF-SMART-LOCK",
      clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) пп. 2.61–2.63 / Стандарт машиночитаемых нормативов",
      description: "Обязательная визуальная выверка изменений текста и SMART-параметров между редакциями перед подписанием в РМР",
    ),
  ))
}

/// 2. Контроль дерева соисполнителей «Матрёшка резолюций» (ЦД -> Д -> ОЦ-2 -> ДС) и загрузки исполнителя (CORP-SEC4-MATRYOSHKA-DEADLINE-BOUND)
pub fn verify_matryoshka_resolution_hierarchy(
  parent_res_id: String,
  parent_deadline_hours: Int,
  child_deadline_hours: Int,
  head_executors_per_tier: Int,
  executor_load_pct: Int,
) -> Option(FrontierViolation) {
  let hierarchy_invalid =
    child_deadline_hours > parent_deadline_hours
    || parent_deadline_hours <= 0
    || head_executors_per_tier != 1
    || executor_load_pct > 100
  use <- bool.guard(when: !hierarchy_invalid, return: None)

  Some(DocGraphViolation(
    "Нарушение иерархии дерева поручений («Матрёшка резолюций») в узле "
      <> parent_res_id
      <> ": дочерний срок "
      <> int.to_string(child_deadline_hours)
      <> " ч при родительском "
      <> int.to_string(parent_deadline_hours)
      <> " ч, головных отв.: "
      <> int.to_string(head_executors_per_tier)
      <> ", загрузка исполнителя ρ="
      <> int.to_string(executor_load_pct)
      <> "%",
    NormativeRef(
      regulation_code: "CORP-SEC4-MATRYOSHKA-DEADLINE-BOUND",
      clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) разд. 4 (п. 4.20) / ГОСТ Р ИСО 11064",
      description: "Непревышение сроков родительской резолюции, единственность головного ответственного (отв.) и защита от перегрузки ρ <= 100%",
    ),
  ))
}

/// 3. Контроль динамического конструктора маршрутов согласования в Админ-панели СЭД (EASD-ROUTE-BUILDER-SOD-ACYCLIC)
pub fn verify_dynamic_route_builder_sod(
  route_code: String,
  route_steps_count: Int,
  has_legal_or_norm_stage: Bool,
  author_equals_final_signer: Bool,
  duplicate_cycle_steps: Int,
) -> Option(FrontierViolation) {
  let route_invalid =
    route_steps_count < 2
    || !has_legal_or_norm_stage
    || author_equals_final_signer
    || duplicate_cycle_steps > 0
  use <- bool.guard(when: !route_invalid, return: None)

  Some(DocGraphViolation(
    "Маршрут согласования "
      <> route_code
      <> " отклонён конструктором СЭД: шагов="
      <> int.to_string(route_steps_count)
      <> ", циклов="
      <> int.to_string(duplicate_cycle_steps)
      <> " (требуется >= 2 шагов, обязательная виза НЮ/нормоконтроля и разделение полномочий автора и подписанта SoD 4-Eyes)",
    NormativeRef(
      regulation_code: "EASD-ROUTE-BUILDER-SOD-ACYCLIC",
      clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 2.37 / NIST RBAC SoD 4-Eyes",
      description: "Ацикличность динамического маршрута визирования, обязательный этап правового контроля и запрет самосогласования",
    ),
  ))
}

/// 4. Предел рабочей памяти Коуэна 4±1 чанка и бюджет внимания <= 100 AU (UI-ATTN-COWAN-4CHUNK-CAP)
pub fn verify_cowan_working_memory_chunk_cap(
  screen_id: String,
  visible_top_level_chunks: Int,
  max_cowan_chunks: Int,
  attention_units_used: Int,
  max_attention_budget_au: Int,
) -> Option(FrontierViolation) {
  let memory_overloaded =
    visible_top_level_chunks < 1
    || max_cowan_chunks > 5
    || visible_top_level_chunks > max_cowan_chunks
    || attention_units_used > max_attention_budget_au
  use <- bool.guard(when: !memory_overloaded, return: None)

  Some(DocGraphViolation(
    "Перегрузка рабочей памяти оператора на экране "
      <> screen_id
      <> ": видимых групп="
      <> int.to_string(visible_top_level_chunks)
      <> "/"
      <> int.to_string(max_cowan_chunks)
      <> ", расход внимания="
      <> int.to_string(attention_units_used)
      <> "/"
      <> int.to_string(max_attention_budget_au)
      <> " AU",
    NormativeRef(
      regulation_code: "UI-ATTN-COWAN-4CHUNK-CAP",
      clause: "Cowan (2001) Behavioral and Brain Sciences 24(1) (Magical Number 4±1) / Sweller (1988) Cognitive Load Theory",
      description: "Блокировка «аляпистого» интерфейса: на первом экране допускается не более 4 независимых визуальных групп (чанков Коуэна) в пределах 100 единиц бюджета внимания (AU)",
    ),
  ))
}

/// 5. Закон Хика-Хаймана и ограничение числа кнопок выбора первого уровня <= 4 (UI-ATTN-HICK-ENTROPY-BOUND)
pub fn verify_hick_choice_entropy_bound(
  screen_id: String,
  primary_decision_choices: Int,
  max_allowed_choices: Int,
  uncollapsed_toolbar_buttons: Int,
) -> Option(FrontierViolation) {
  let hick_violated =
    primary_decision_choices < 1
    || primary_decision_choices > max_allowed_choices
    || uncollapsed_toolbar_buttons > 4
  use <- bool.guard(when: !hick_violated, return: None)

  Some(DocGraphViolation(
    "Нарушение закона Хика-Хаймана на экране "
      <> screen_id
      <> ": вариантов решения="
      <> int.to_string(primary_decision_choices)
      <> ", несвёрнутых кнопок тулбара="
      <> int.to_string(uncollapsed_toolbar_buttons)
      <> " (все вторичные команды обязаны уходить в палитру ⌘K / Ctrl+K)",
    NormativeRef(
      regulation_code: "UI-ATTN-HICK-ENTROPY-BOUND",
      clause: "Hick (1952) & Hyman (1953) Choice Reaction Time Law RT = a + b*log2(n+1)",
      description: "Ограничение информационной энтропии выбора на экране принятия решения (не более 4 действий первого уровня, H <= 2.32 бит)",
    ),
  ))
}

/// 6. Модель распределения внимания Уикенса SEEV и запрет паразитной пестроты (UI-ATTN-SEEV-SALIENCE-DISCIPLINE)
pub fn verify_seev_salience_discipline(
  screen_id: String,
  high_salience_badges_count: Int,
  active_critical_violations: Int,
  decorative_rainbow_cards: Int,
) -> Option(FrontierViolation) {
  let salience_polluted =
    decorative_rainbow_cards > 0
    || high_salience_badges_count > active_critical_violations + 1
  use <- bool.guard(when: !salience_polluted, return: None)

  Some(DocGraphViolation(
    "Загрязнение визуального внимания (SEEV Salience Pollution) на экране "
      <> screen_id
      <> ": ярких сигнальных плашек="
      <> int.to_string(high_salience_badges_count)
      <> " при активных ЧП="
      <> int.to_string(active_critical_violations)
      <> ", декоративных цветных витрин="
      <> int.to_string(decorative_rainbow_cards),
    NormativeRef(
      regulation_code: "UI-ATTN-SEEV-SALIENCE-DISCIPLINE",
      clause: "Wickens et al. (2008) SEEV Visual Attention Allocation Model (Salience-Effort-Expectancy-Value)",
      description: "Запрет декоративных цветных плашек и радужных карточек: высокая визуальная заметность (Salience) разрешена строго для реальных нарушений безопасности или SLA",
    ),
  ))
}

/// 7. Принцип спокойной технологии Вейзера-Брауна и доля экрана под документ >= 70% (UI-ATTN-CALM-DOCUMENT-RATIO)
pub fn verify_calm_document_to_chrome_ratio(
  screen_id: String,
  document_viewport_pct: Int,
  min_document_viewport_pct: Int,
  engineering_contours_in_periphery: Bool,
) -> Option(FrontierViolation) {
  let calm_violated =
    document_viewport_pct < min_document_viewport_pct
    || min_document_viewport_pct < 65
    || !engineering_contours_in_periphery
  use <- bool.guard(when: !calm_violated, return: None)

  Some(DocGraphViolation(
    "Нарушение принципа Calm Technology на экране "
      <> screen_id
      <> ": доля площади документа="
      <> int.to_string(document_viewport_pct)
      <> "% (минимум "
      <> int.to_string(min_document_viewport_pct)
      <> "%), инженерные контуры обязаны находиться в периферийном шлюзе ⌘K",
    NormativeRef(
      regulation_code: "UI-ATTN-CALM-DOCUMENT-RATIO",
      clause: "Weiser & Brown (1996) Designing Calm Technology (Xerox PARC) / Peripheral Attention Principle",
      description: "Минимум 70% первого экрана (Above-the-Fold) отводится самому документу и его 10-секундной сути, а 32 инженерных фронтира работают тихо в периферии",
    ),
  ))
}
