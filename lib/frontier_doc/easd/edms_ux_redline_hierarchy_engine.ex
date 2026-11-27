defmodule FrontierDoc.Easd.EdmsUxRedlineHierarchyEngine do
  @moduledoc """
  Движок прикладной эргономики и контроля UI-механик СЭД Открытая СЭД Корпорация «Синтез» (Релиз v32.0.0, Фронтир №27):
  - Визуальный Redline-Diff версий текста (`v1 <-> v2`) и выверка SMART-параметров (`EASD-REDLINE-DIFF-SMART-LOCK`);
  - Иерархическое дерево соисполнителей «Матрёшка резолюций» (`ДИР -> Д -> ОЦ-2 -> ДС`) с живым индикатором загрузки `ρ %` (`CORP-SEC4-MATRYOSHKA-DEADLINE-BOUND`);
  - Интерактивный конструктор маршрутов согласования в Контуре 7 с проверкой SoD 4-Eyes и ацикличности (`EASD-ROUTE-BUILDER-SOD-ACYCLIC`).
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @default_redline_diff %{
    doc_id: "РАСП-ДИРЕКЦИЯ-ВОСТОК-2026-805/р",
    rev_from: 1,
    rev_to: 2,
    redline_diff_inspected: true,
    unacknowledged_smart_deltas: 0,
    smart_chips: [
      %{
        code: "SMART-NODE90100-805",
        label: "Норматив простоя Узел Северный-Синтез 90100 ОЦ-2",
        old_val: "92,0 ч",
        new_val: "80,5 ч",
        json_val: 80.5,
        status: "SYNCHRONIZED"
      },
      %{
        code: "SMART-MCHD-LIMIT",
        label: "Лимит полномочий по МЧД 003 ЦПРР",
        old_val: "250 000 ₽",
        new_val: "300 000 ₽",
        json_val: 300_000,
        status: "SYNCHRONIZED"
      },
      %{
        code: "SMART-BRIEFING-ACK",
        label: "Окно синхронизации инструктажа ISO-45001",
        old_val: "96 ч",
        new_val: "72 ч",
        json_val: 72,
        status: "SYNCHRONIZED"
      }
    ]
  }

  @default_matryoshka_tree [
    %{
      tier: 1,
      unit: "ДИР (Центральная дирекция)",
      res_id: "РЕЗ-ДИР-2026-805/1",
      executor: "Захаров В. П. (И.О. Громов И. С. по МЧД 003)",
      head_responsible: true,
      deadline_hours: 24,
      parent_deadline_hours: 24,
      load_rho_pct: 68,
      wip_count: 6,
      status: "В работе (Каскадировано в Д Дирекция-Восток)"
    },
    %{
      tier: 2,
      unit: "Дирекция-Восток (Региональный операционный центр)",
      res_id: "РЕЗ-ДИР-2026-805/1.1",
      executor: "Воронов А. К. (Начальник ОЦ-2 — отв.)",
      head_responsible: true,
      deadline_hours: 18,
      parent_deadline_hours: 24,
      load_rho_pct: 62,
      wip_count: 5,
      status: "На контроле (Свод по 14 станциям)"
    },
    %{
      tier: 3,
      unit: "ОЦ-2 (Региональный операционный центр управления)",
      res_id: "РЕЗ-ОЦ2-2026-805/1.1.1",
      executor: "Соколов Д. М. (Главный инженер ОЦ-2 — отв.)",
      head_responsible: true,
      deadline_hours: 12,
      parent_deadline_hours: 18,
      load_rho_pct: 58,
      wip_count: 5,
      status: "Выверка ТРА и норм простоя"
    },
    %{
      tier: 4,
      unit: "Узел Северный-Синтез 90100 (Железнодорожная Узел Северный-Синтез 90100)",
      res_id: "РЕЗ-УЗЕЛ90100-2026-805/1.1.1.1",
      executor: "Семёнов К. В. (Начальник Узел Северный-Синтез 90100 — отв.)",
      head_responsible: true,
      deadline_hours: 8,
      parent_deadline_hours: 12,
      load_rho_pct: 64,
      wip_count: 6,
      status: "Исполнено (Норматив 80,5 ч введён в АСОУ)"
    }
  ]

  def evaluate(params \\ %{}) when is_map(params) do
    doc_id = Map.get(params, "doc_id", "РАСП-ДИРЕКЦИЯ-ВОСТОК-2026-805/р")
    editor_rev = Map.get(params, "editor_revision", 2)
    unack_deltas = Map.get(params, "unacknowledged_smart_deltas", 0)
    diff_inspected = Map.get(params, "redline_diff_inspected", true)

    parent_res_id = Map.get(params, "parent_res_id", "РЕЗ-ДИР-2026-805/1")
    parent_dl = Map.get(params, "parent_deadline_hours", 24)
    child_dl = Map.get(params, "child_deadline_hours", 18)
    head_execs = Map.get(params, "head_executors_per_tier", 1)
    load_pct = Map.get(params, "executor_load_pct", 64)

    route_code = Map.get(params, "route_code", "ROUTE-ORD-55")
    steps_cnt = Map.get(params, "route_steps_count", 4)
    has_legal = Map.get(params, "has_legal_or_norm_stage", true)
    self_sign = Map.get(params, "author_equals_final_signer", false)
    dup_cycles = Map.get(params, "duplicate_cycle_steps", 0)

    verdict =
      FrontierGate.verify_edms_ux_redline_hierarchy_gate(
        doc_id,
        editor_rev,
        unack_deltas,
        diff_inspected,
        parent_res_id,
        parent_dl,
        child_dl,
        head_execs,
        load_pct,
        route_code,
        steps_cnt,
        has_legal,
        self_sign,
        dup_cycles
      )

    {status, violations} =
      case verdict do
        :ok -> {"allowed", []}
        {:quarantine, errs} -> {"quarantined", errs}
      end

    %{
      status: status,
      frontier: "Frontier #27 (edms_ux_redline_hierarchy_frontier.gleam)",
      theorem: "Lean 4 Theorem #24 (edms_redline_matryoshka_and_route_sod_soundness)",
      redline_diff: @default_redline_diff,
      matryoshka_tree: @default_matryoshka_tree,
      violations: violations
    }
  end
end
