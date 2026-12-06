defmodule FrontierDoc.S16.ExcelImportTest do
  @moduledoc """
  v66.5.0: адаптер Excel → канонический payload `process_graph_import_v1`
  (Постановление №776, B-01..B-03: `.xlsx`, обязательные поля `code` + `name`).

  Адаптер структурный: разбирает книгу и строит payload; смысловую проверку
  делает `FrontierDoc.S16.Import`. Здесь фиксируются: сопоставление имён
  листов и колонок (рус/англ, без учёта регистра и пробелов), пустая ячейка
  как «неизвестно» (`nil`), разделители `;`/перевод строки в одной ячейке,
  прозрачность по лишним колонкам (`ignored_columns`) и fail-closed отказы.
  """
  use ExUnit.Case, async: true

  alias FrontierDoc.S16.ExcelImport

  # Инварианты безопасности, которые фиксирует этот модуль (каталог
  # FrontierDoc.Security.Invariants, гейт scripts/verify_security_invariants.py).
  @invariants ["S16-04"]

  import FrontierDoc.S16.XlsxFixture

  test "минимальная книга: лист процессов с code и name" do
    zip =
      xlsx(
        ["Процессы"],
        [
          [
            [{"A1", :inline, "code"}, {"B1", :inline, "name"}],
            [{"A2", :inline, "P-01"}, {"B2", :inline, "Приём документа"}]
          ]
        ]
      )

    assert {:ok, payload} = ExcelImport.parse(zip)
    assert payload.schema_version == "process_graph_import_v1"
    assert payload.source == "excel"
    assert [%{code: "P-01", name: "Приём документа"}] = payload.processes
    assert payload.links == []
  end

  test "русские имена листов и колонок, разный регистр и пробелы" do
    zip =
      xlsx(
        ["  ПРОЦЕССЫ "],
        [
          [
            [{"A1", :inline, " Код "}, {"B1", :inline, "Название"}, {"C1", :inline, "Исполнители"}],
            [{"A2", :inline, "P-01"}, {"B2", :inline, "Приём"}, {"C2", :inline, "Канцелярия; Секретарь"}]
          ]
        ]
      )

    assert {:ok, payload} = ExcelImport.parse(zip)
    assert [%{code: "P-01", name: "Приём", performers: ["Канцелярия", "Секретарь"]}] = payload.processes
  end

  test "пустая ячейка — неизвестно (nil), а не пустая строка" do
    zip =
      xlsx(
        ["processes"],
        [
          [
            [{"A1", :inline, "code"}, {"B1", :inline, "name"}, {"C1", :inline, "inputs"}],
            [{"A2", :inline, "P-01"}, {"B2", :inline, "Приём"}, {"C2", :empty, nil}]
          ]
        ]
      )

    assert {:ok, payload} = ExcelImport.parse(zip)
    assert [%{inputs: nil}] = payload.processes
  end

  test "несколько значений в ячейке через ; и перевод строки, дубликаты схлопываются" do
    zip =
      xlsx(
        ["processes"],
        [
          [
            [{"A1", :inline, "code"}, {"B1", :inline, "name"}, {"C1", :inline, "norms"}],
            [{"A2", :inline, "P-01"}, {"B2", :inline, "A"}, {"C2", :inline, "Норма 1; Норма 2\nНорма 1"}]
          ]
        ]
      )

    assert {:ok, payload} = ExcelImport.parse(zip)
    assert [%{norms: ["Норма 1", "Норма 2"]}] = payload.processes
  end

  test "лист связей: from/to, несколько строк; неизвестные имена колонок не теряются" do
    zip =
      xlsx(
        ["Processes", "Links"],
        [
          [
            [{"A1", :inline, "code"}, {"B1", :inline, "name"}],
            [{"A2", :inline, "P-01"}, {"B2", :inline, "A"}],
            [{"A3", :inline, "P-02"}, {"B3", :inline, "B"}]
          ],
          [
            [{"A1", :inline, "from_code"}, {"B1", :inline, "to_code"}, {"C1", :inline, "примечание"}],
            [{"A2", :inline, "P-01"}, {"B2", :inline, "P-02"}, {"C2", :inline, "служебное"}]
          ]
        ]
      )

    assert {:ok, payload} = ExcelImport.parse(zip)
    assert [%{from_code: "P-01", to_code: "P-02"}] = payload.links
    assert payload.ignored_columns.processes == []
    assert payload.ignored_columns.links == ["примечание"]
  end

  test "без листа связей — связи пусты" do
    zip = xlsx(["processes"], [[[{"A1", :inline, "code"}, {"B1", :inline, "name"}]]])
    assert {:ok, %{links: []}} = ExcelImport.parse(zip)
  end

  # ─── fail-closed ──────────────────────────────────────────────────────────

  test "нет листа процессов — sheet_missing" do
    zip = xlsx(["Связи"], [[[{"A1", :inline, "from_code"}]]])
    assert {:error, :sheet_missing, "processes"} = ExcelImport.parse(zip)
  end

  test "нет обязательной колонки code — column_missing" do
    zip = xlsx(["processes"], [[[{"A1", :inline, "name"}, {"B1", :inline, "inputs"}]]])
    assert {:error, :column_missing, "code"} = ExcelImport.parse(zip)
  end

  test "две колонки name — duplicate_column" do
    zip =
      xlsx(
        ["processes"],
        [[[{"A1", :inline, "code"}, {"B1", :inline, "name"}, {"C1", :inline, "название"}]]]
      )

    assert {:error, :duplicate_column, "name"} = ExcelImport.parse(zip)
  end

  test "пустой лист — header_missing" do
    zip = xlsx(["processes"], [[]])
    assert {:error, :header_missing, _} = ExcelImport.parse(zip)
  end

  test "не xlsx — xlsx_invalid" do
    assert {:error, :xlsx_invalid, _} = ExcelImport.parse(<<"nope">>)
  end
end
