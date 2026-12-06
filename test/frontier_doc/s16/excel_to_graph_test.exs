defmodule FrontierDoc.S16.ExcelToGraphTest do
  @moduledoc """
  v66.5.0: сквозной сценарий S-16.1 — файл `.xlsx` → канонический payload →
  граф (ТЗ №39 §7, §17; Постановление №776 B-01..B-03).

  Фиксирует полный цикл администратора процессной модели: первый импорт,
  повторный импорт без дублей, исчезнувшие коды в `removed_codes`, и
  `graph_state_sha256` как основу следа мониторинга без хранения снимков.
  """
  use ExUnit.Case, async: false

  alias FrontierDoc.S16.ExcelImport
  alias FrontierDoc.S16.Graph

  # Инварианты безопасности, которые фиксирует этот модуль (каталог
  # FrontierDoc.Security.Invariants, гейт scripts/verify_security_invariants.py).
  @invariants ["S16-02"]

  import FrontierDoc.S16.XlsxFixture

  setup do
    Graph.reset()
    :ok
  end

  defp book(process_rows) do
    header = [{"A1", :inline, "Код"}, {"B1", :inline, "Название"}, {"C1", :inline, "Исполнители"}]
    rows = [header | process_rows]
    xlsx(["Процессы"], [rows])
  end

  defp row(r, code, name, performers) do
    [{"A#{r}", :inline, code}, {"B#{r}", :inline, name}, {"C#{r}", :inline, performers}]
  end

  test "xlsx → граф: импорт, повторный импорт, исчезнувший код, state_sha256" do
    zip1 = book([row(2, "P-01", "Приём документа", "Канцелярия"), row(3, "P-02", "Рассмотрение", "")])
    {:ok, payload1} = ExcelImport.parse(zip1)
    {:ok, report1} = Graph.import(payload1)

    assert report1.added == ["P-01", "P-02"]
    assert %{name: "Приём документа", performers: ["Канцелярия"], origin: :import} = Graph.process("P-01")
    assert %{performers: nil} = Graph.process("P-02")
    h1 = Graph.state_sha256()
    assert String.length(h1) == 64

    # Повторный импорт той же книги: дублей нет, состояние то же, хеш тот же.
    {:ok, payload1b} =
      ExcelImport.parse(book([row(2, "P-01", "Приём документа", "Канцелярия"), row(3, "P-02", "Рассмотрение", "")]))

    {:ok, report2} = Graph.import(payload1b)
    assert report2.added == [] and report2.updated == []
    assert Graph.state_sha256() == h1

    # P-02 исчез во внешней системе: удалён и назван в отчёте; хеш изменился.
    {:ok, payload2} = ExcelImport.parse(book([row(2, "P-01", "Приём документа", "Канцелярия")]))
    {:ok, report3} = Graph.import(payload2)
    assert report3.removed_codes == ["P-02"]
    assert Graph.process("P-02") == nil
    assert Graph.state_sha256() != h1
  end

  test "ошибка в книге не меняет состояние графа" do
    {:ok, payload} = ExcelImport.parse(book([row(2, "P-01", "Приём", "")]))
    {:ok, _} = Graph.import(payload)
    h = Graph.state_sha256()

    # Дубль кода во внешней системе — Import отклоняет payload целиком.
    bad = book([row(2, "P-01", "A", ""), row(3, "P-01", "B", "")])
    {:ok, bad_payload} = ExcelImport.parse(bad)

    assert {:error, :duplicate_code, "P-01"} = Graph.import(bad_payload)
    assert Graph.state_sha256() == h
    assert [%{code: "P-01", name: "Приём"}] = Graph.snapshot().processes
  end

  test "лист связей становится связями графа с origin import" do
    zip =
      xlsx(
        ["Процессы", "Связи"],
        [
          [row(1, "Код", "Название", ""), row(2, "P-01", "A", ""), row(3, "P-02", "B", "")],
          [
            [{"A1", :inline, "from_code"}, {"B1", :inline, "to_code"}, {"C1", :inline, "условие"}],
            [{"A2", :inline, "P-01"}, {"B2", :inline, "P-02"}, {"C2", :inline, "по докладу"}]
          ]
        ]
      )

    {:ok, payload} = ExcelImport.parse(zip)
    {:ok, _} = Graph.import(payload)
    assert [%{from_code: "P-01", to_code: "P-02", condition: "по докладу", origin: :import}] = Graph.links_from("P-01")
  end
end
