defmodule FrontierDoc.PreMeetingAnalyzerTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.PreMeetingAnalyzer, as: Analyzer

  @now 1_800_000_000

  @healthy_team [
    %{employee_id: "emp_1", daily_capacity_min: 480, assigned_min: 300, max_load_ratio: 0.85},
    %{employee_id: "emp_2", daily_capacity_min: 480, assigned_min: 240, max_load_ratio: 0.85}
  ]

  test "PM-01: при 0 конфликтов утверждается режим «Нулевое совещание» и экономится время" do
    items = [
      %{item_id: "A-1", title: "Подготовить опись", owner_id: "emp_1", status: :done, due_unix: @now - 100},
      %{
        item_id: "A-2",
        title: "Сверить смету",
        owner_id: "emp_2",
        status: :open,
        due_unix: @now + 3600,
        deferral_count: 0
      }
    ]

    res = Analyzer.analyze(items, @healthy_team, now_unix: @now, min_per_item: 10)

    assert res.decision == :zero_meeting_approved
    assert res.agenda_items == []
    assert length(res.auto_cleared_items) == 2
    assert res.metrics.conservation_ok == true
    assert res.metrics.estimated_meeting_min_saved == 20
  end

  test "PM-02 и PM-05: просроченное поручение блокирует отмену встречи и попадает в сжатую повестку" do
    items = [
      %{item_id: "A-1", title: "Исполнено", owner_id: "emp_1", status: :done, due_unix: @now - 100},
      %{item_id: "A-2", title: "Просроченный отчёт", owner_id: "emp_2", status: :open, due_unix: @now - 7200}
    ]

    res = Analyzer.analyze(items, @healthy_team, now_unix: @now)

    assert res.decision == :live_meeting_required
    assert [%{item_id: "A-2", overdue_sec: 7200, blocker_reasons: [:overdue]}] = res.agenda_items
    assert length(res.auto_cleared_items) == 1
    assert res.metrics.conservation_ok == true
  end

  test "PM-04: хронически переносимое поручение (>= 3 переносов) эскалируется в повестку" do
    items = [
      %{
        item_id: "A-3",
        title: "Вечный перенос",
        owner_id: "emp_1",
        status: :open,
        due_unix: @now + 86_400,
        deferral_count: 3
      }
    ]

    res = Analyzer.analyze(items, @healthy_team, now_unix: @now)

    assert res.decision == :live_meeting_required
    assert res.metrics.chronic_deferral_count == 1
    assert [%{item_id: "A-3", blocker_reasons: [:chronic_deferral]}] = res.agenda_items
  end

  test "PM-06: цикл зависимостей (A -> B -> A) обнаруживается и выносится на разбор" do
    items = [
      %{item_id: "A", title: "Шаг A", owner_id: "emp_1", status: :open, due_unix: @now + 3600, depends_on: ["B"]},
      %{item_id: "B", title: "Шаг B", owner_id: "emp_2", status: :open, due_unix: @now + 3600, depends_on: ["A"]}
    ]

    res = Analyzer.analyze(items, @healthy_team, now_unix: @now)

    assert res.decision == :live_meeting_required
    assert res.metrics.cycle_count >= 1
    assert Enum.all?(res.agenda_items, &(:dependency_cycle in &1.blocker_reasons))
  end

  test "Критический путь DAG вычисляет самую длинную цепочку незакрытых зависимостей" do
    items = [
      %{item_id: "T1", title: "База", owner_id: "emp_1", status: :open, due_unix: @now + 3600, depends_on: []},
      %{item_id: "T2", title: "Середина", owner_id: "emp_1", status: :open, due_unix: @now + 3600, depends_on: ["T1"]},
      %{item_id: "T3", title: "Финал", owner_id: "emp_2", status: :open, due_unix: @now + 3600, depends_on: ["T2"]},
      %{item_id: "T4", title: "Короткая ветка", owner_id: "emp_2", status: :open, due_unix: @now + 3600, depends_on: []}
    ]

    res = Analyzer.analyze(items, @healthy_team, now_unix: @now)
    assert res.critical_path == ["T1", "T2", "T3"]
  end

  test "Стыковка с PotentialGuard: перегрузка ответственного (> 85%) выносит поручение в повестку" do
    overloaded_team = [
      %{employee_id: "emp_hot", daily_capacity_min: 480, assigned_min: 450, max_load_ratio: 0.85}
    ]

    items = [
      %{item_id: "O-1", title: "Важная задача", owner_id: "emp_hot", status: :open, due_unix: @now + 3600}
    ]

    res = Analyzer.analyze(items, overloaded_team, now_unix: @now)
    assert res.decision == :live_meeting_required
    assert res.overloaded_owners == ["emp_hot"]
    assert [%{item_id: "O-1", blocker_reasons: [:owner_overloaded]}] = res.agenda_items
  end
end
