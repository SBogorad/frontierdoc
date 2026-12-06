defmodule FrontierDoc.S16.GraphTest do
  @moduledoc """
  v66.5.0, волна S-16.1 (ТЗ №39 №764; Постановление №776): детерминированное
  ядро графа процессов — идентичность по внешнему `code`, признак
  происхождения, ТОЛЬКО текущее состояние (без версий и истории).

  Поведение фиксировано по контрактам ТЗ: §6.1 (пустое = «неизвестно»),
  §6.2 (мультирёбра при различии атрибутов, идентичная связь — ошибка),
  §7 (импорт перезаписывает ручные правки, исчезнувшие коды удаляются,
  происхождение видно).
  """
  use ExUnit.Case, async: false

  alias FrontierDoc.S16.Graph

  # Инварианты безопасности, которые фиксирует этот модуль (каталог
  # FrontierDoc.Security.Invariants, гейт scripts/verify_security_invariants.py).
  @invariants ["S16-01"]

  setup do
    Graph.reset()
    :ok
  end

  defp payload(processes, links \\ []) do
    %{schema_version: "process_graph_import_v1", processes: processes, links: links}
  end

  defp process(code, name, extra \\ %{}) do
    Map.merge(%{"code" => code, "name" => name}, extra)
  end

  # ─── §7: импорт — источник истины ─────────────────────────────────────────

  test "импорт: процессы и связи, происхождение — import", ctx do
    {:ok, report} =
      Graph.import(
        payload([process("P-01", "Приём"), process("P-02", "Рассмотрение")], [
          %{"from_code" => "P-01", "to_code" => "P-02"}
        ])
      )

    assert report.added == ["P-01", "P-02"]
    assert report.removed_codes == []
    assert report.links_imported == 1

    snap = Graph.snapshot()
    assert length(snap.processes) == 2
    assert [%{from_code: "P-01", to_code: "P-02", origin: :import}] = Graph.links_from("P-01")

    assert %{name: "Приём", origin: :import} = Graph.process("P-01")
    assert String.length(snap.sha256) == 64
  end

  test "§17: повторный импорт не создаёт дублей (идентичность по code)", _ctx do
    {:ok, _} = Graph.import(payload([process("P-01", "Приём")]))
    {:ok, report} = Graph.import(payload([process("P-01", "Приём документа")]))

    assert report.added == []
    assert report.updated == ["P-01"]
    assert [%{name: "Приём документа", origin: :import}] = Graph.snapshot().processes
  end

  test "§7: импорт перезаписывает ручную правку — источник истины внешняя система", _ctx do
    {:ok, _} = Graph.import(payload([process("P-01", "Из импорта")]))
    assert {:ok, :updated} = Graph.put_process(process("P-01", "Ручная правка"))
    assert %{name: "Ручная правка", origin: :manual} = Graph.process("P-01")

    {:ok, report} = Graph.import(payload([process("P-01", "Из импорта")]))
    assert report.overwritten_manual_edits == 1
    assert report.overwritten_manual_codes == ["P-01"]
    assert %{name: "Из импорта", origin: :import} = Graph.process("P-01")
  end

  test "§7/B-03: исчезнувший код удаляется и попадает в removed_codes", _ctx do
    {:ok, _} = Graph.import(payload([process("P-01", "A"), process("P-02", "B")]))
    {:ok, report} = Graph.import(payload([process("P-01", "A")]))

    assert report.removed_codes == ["P-02"]
    assert Graph.process("P-02") == nil
    assert [%{code: "P-01"}] = Graph.snapshot().processes
  end

  test "§7: связи исчезнувшего процесса удаляются вместе с ним", _ctx do
    {:ok, _} =
      Graph.import(
        payload(
          [process("P-01", "A"), process("P-02", "B")],
          [%{"from_code" => "P-01", "to_code" => "P-02"}]
        )
      )

    {:ok, _} = Graph.import(payload([process("P-01", "A")]))
    assert Graph.links_from("P-01") == []
  end

  # ─── §6.1: пустое = «неизвестно» ─────────────────────────────────────────

  test "§6.1: пустое значение — это неизвестно (nil), а не «нет»", _ctx do
    {:ok, _} = Graph.import(payload([process("P-01", "Приём", %{"performers" => nil, "inputs" => nil})]))
    assert %{performers: nil, inputs: nil} = Graph.process("P-01")
  end

  test "канонический payload строг: пустая строка в списковом поле — ошибка схемы", _ctx do
    # В каноническом payload списковые поля — списки или nil; строка с
    # разделителями — это форма Экселя, её нормализует ExcelImport, а не ядро.
    assert {:error, :import_schema_invalid, _} =
             Graph.import(payload([process("P-01", "Приём", %{"performers" => ""})]))
  end

  # ─── fail-closed: ошибочный импорт не меняет состояние ────────────────────

  test "дубль кода в файле: импорт отклонён целиком, состояние не тронуто", _ctx do
    {:ok, _} = Graph.import(payload([process("P-00", "Существующий")]))

    assert {:error, :duplicate_code, "P-01"} =
             Graph.import(payload([process("P-01", "A"), process("P-01", "B")]))

    assert [%{code: "P-00"}] = Graph.snapshot().processes
  end

  test "связь на несуществующий процесс: импорт отклонён целиком", _ctx do
    assert {:error, :unknown_process, "P-99"} =
             Graph.import(
               payload(
                 [process("P-01", "A")],
                 [%{"from_code" => "P-01", "to_code" => "P-99"}]
               )
             )

    assert Graph.snapshot().processes == []
  end

  test "пустой code отклонён", _ctx do
    assert {:error, :empty_code, "code пуст"} = Graph.import(payload([process("  ", "Без кода")]))
  end

  test "без schema_version импорт отклонён", _ctx do
    assert {:error, :import_schema_invalid, _} = Graph.import(%{processes: [process("P-01", "A")]})
  end

  # ─── §6.2: связи ──────────────────────────────────────────────────────────

  test "§6.2: несколько связей между парой допустимы, идентичная — ошибка", _ctx do
    {:ok, _} = Graph.import(payload([process("P-01", "A"), process("P-02", "B")]))

    assert {:ok, :created} =
             Graph.add_link(%{"from_code" => "P-01", "to_code" => "P-02", "condition" => "при Акте"})

    assert {:error, :duplicate_link, "P-01 -> P-02"} =
             Graph.add_link(%{"from_code" => "P-01", "to_code" => "P-02", "condition" => "при Акте"})

    assert {:ok, :created} =
             Graph.add_link(%{"from_code" => "P-01", "to_code" => "P-02", "condition" => "при Вере"})

    assert length(Graph.links_from("P-01")) == 2
    assert [%{origin: :manual} | _] = Graph.links_from("P-01")
  end

  test "§6.2: мультирёбра из импорта различаются по атрибутам", _ctx do
    {:ok, _} =
      Graph.import(
        payload(
          [process("P-01", "A"), process("P-02", "B")],
          [
            %{"from_code" => "P-01", "to_code" => "P-02", "condition" => "по докладу"},
            %{"from_code" => "P-01", "to_code" => "P-02", "condition" => "по указу"}
          ]
        )
      )

    assert length(Graph.links_from("P-01")) == 2
  end

  # ─── dry_run: отчёт без изменения состояния ──────────────────────────────

  test "dry_run считает отчёт, но не меняет состояние", _ctx do
    {:ok, _} = Graph.import(payload([process("P-01", "A"), process("P-02", "B")]))
    {:ok, report} = Graph.import(payload([process("P-02", "B")]), dry_run: true)

    assert report.removed_codes == ["P-01"]
    assert length(Graph.snapshot().processes) == 2
  end

  # ─── graph_state_sha256: детерминизм (№765, №776 B-07/B-14) ──────────────

  test "state_sha256 детерминирован и не зависит от порядка строк", _ctx do
    {:ok, _} = Graph.import(payload([process("P-01", "A"), process("P-02", "B")]))
    h1 = Graph.state_sha256()

    {:ok, _} = Graph.import(payload([process("P-02", "B"), process("P-01", "A")]))
    assert Graph.state_sha256() == h1

    {:ok, _} = Graph.import(payload([process("P-02", "B"), process("P-01", "A переименован")]))
    assert Graph.state_sha256() != h1
  end
end
