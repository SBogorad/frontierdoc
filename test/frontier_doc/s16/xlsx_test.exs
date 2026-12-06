defmodule FrontierDoc.S16.XlsxTest do
  @moduledoc """
  v66.5.0: минимальный детерминированный читатель `.xlsx` (`:zip` + `:xmerl`,
  без новых зависимостей). Фикстуры собираются в тесте как настоящий OOXML:
  лист — это список строк, строка — список ячеек `{ref, тип, значение}`.

  Покрывает: общие строки (кириллица, `<si>` из нескольких `<r><t>`),
  inline-строки, формульные строки, числа как текст, разреженные строки,
  несколько листов через `xl/_rels`, пределы размера (`opts`) и fail-closed
  отказы (не ZIP, нет частей, битый XML, неизвестный индекс общей строки,
  превышение лимитов).
  """
  use ExUnit.Case, async: true

  alias FrontierDoc.S16.Xlsx

  # Инварианты безопасности, которые фиксирует этот модуль (каталог
  # FrontierDoc.Security.Invariants, гейт scripts/verify_security_invariants.py).
  @invariants ["S16-03"]

  import FrontierDoc.S16.XlsxFixture

  # ─── Чтение ───────────────────────────────────────────────────────────────

  test "общие строки, кириллица, несколько листов по r:id" do
    zip =
      xlsx(
        ["Процессы", "Связи"],
        [
          [[{"A1", :shared, 0}, {"B1", :shared, 1}], [{"A2", :shared, 2}]],
          [[{"A1", :shared, 2}]]
        ],
        ["код", {:runs, ["При", "ём"]}, "документ"]
      )

    assert {:ok, %{sheets: [p, l]}} = Xlsx.read(zip)
    assert p.name == "Процессы"
    assert p.rows == [["код", "Приём"], ["документ"]]
    assert l.name == "Связи"
    assert l.rows == [["документ"]]
  end

  test "inline-строки, формульные строки, числа как текст" do
    zip = xlsx(["S"], [[[{"A1", :inline, "прямо"}, {"B1", :str, "результат"}, {"C1", nil, "42"}]]])
    assert {:ok, %{sheets: [%{rows: [["прямо", "результат", "42"]]}]}} = Xlsx.read(zip)
  end

  test "разреженная строка: пропуски заполнены пустыми строками" do
    zip = xlsx(["S"], [[[{"A1", :shared, 0}, {"C1", :shared, 1}]]], ["a", "b"])
    assert {:ok, %{sheets: [%{rows: [["a", "", "b"]]}]}} = Xlsx.read(zip)
  end

  test "пустая ячейка (<c/>) — пустая строка" do
    zip = xlsx(["S"], [[[{"A1", :empty, nil}, {"B1", :inline, "x"}]]])
    assert {:ok, %{sheets: [%{rows: [["", "x"]]}]}} = Xlsx.read(zip)
  end

  # ─── fail-closed ──────────────────────────────────────────────────────────

  test "не ZIP — отказ" do
    assert {:error, :xlsx_invalid} = Xlsx.read(<<"not a zip">>)
  end

  test "нет workbook.xml — отказ" do
    {:ok, entries} = :zip.extract(xlsx(["S"], [[]]), [:memory])
    stripped = Enum.reject(entries, fn {n, _} -> n == ~c"xl/workbook.xml" end)
    {:ok, {_name, zip}} = :zip.create(~c"mem", stripped, [:memory])
    assert {:error, :xlsx_invalid} = Xlsx.read(zip)
  end

  test "битый XML листа — отказ" do
    {:ok, entries} = :zip.extract(xlsx(["S"], [[[{"A1", :inline, "x"}]]]), [:memory])

    broken =
      Enum.map(entries, fn {n, _} = e ->
        if n == ~c"xl/worksheets/sheet1.xml", do: {n, "<worksheet><row>"}, else: e
      end)

    {:ok, {_name, zip}} = :zip.create(~c"mem", broken, [:memory])
    assert {:error, :xlsx_invalid} = Xlsx.read(zip)
  end

  test "ссылка на несуществующий индекс общей строки — отказ" do
    zip = xlsx(["S"], [[[{"A1", :shared, 7}]]], ["только одна"])
    assert {:error, :xlsx_invalid} = Xlsx.read(zip)
  end

  test "превышение лимита строк — отказ; лимит понижается через opts" do
    rows = Enum.map(1..3, fn i -> [{"A#{i}", :inline, "x"}] end)
    zip = xlsx(["S"], [rows])

    assert {:error, :xlsx_too_large} = Xlsx.read(zip, max_rows: 2)
    assert {:ok, _} = Xlsx.read(zip, max_rows: 3)
  end

  test "превышение лимита входа — отказ" do
    zip = xlsx(["S"], [[[{"A1", :inline, "x"}]]])
    assert {:error, :xlsx_too_large} = Xlsx.read(zip, max_input_bytes: 10)
  end
end
