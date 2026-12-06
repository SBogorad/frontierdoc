defmodule FrontierDoc.S16.XlsxFixture do
  @moduledoc """
  Сборщик настоящих `.xlsx` (OOXML) для тестов S-16 — без бинарных фикстур в
  репозитории. Лист — список строк, строка — список ячеек `{ref, тип, значение}`:

      xlsx(["Процессы"], [[[{"A1", :inline, "code"}, {"B1", :inline, "name"}]]])

  Типы: `:shared` (индекс общей строки), `:inline`, `:str` (формульная
  строка), `nil` (число как текст), `:empty` (пустая ячейка).
  """
  @ns_main "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
  @ns_rel "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
  @ns_pkg "http://schemas.openxmlformats.org/package/2006/relationships"
  @decl ~S(<?xml version="1.0" encoding="UTF-8"?>)

  def xlsx(names, sheets, shared \\ []) when length(names) == length(sheets) do
    sheet_files =
      sheets
      |> Enum.with_index(1)
      |> Map.new(fn {rows, i} -> {"xl/worksheets/sheet#{i}.xml", worksheet(rows)} end)

    files =
      %{
        "xl/workbook.xml" => @decl <> workbook(names),
        "xl/_rels/workbook.xml.rels" => @decl <> rels(length(sheets)),
        "[Content_Types].xml" => @decl <> "<Types/>",
        "_rels/.rels" => @decl <> "<Relationships/>"
      }
      |> Map.merge(sheet_files)
      |> then(fn m ->
        if shared == [], do: m, else: Map.put(m, "xl/sharedStrings.xml", @decl <> shared_strings(shared))
      end)

    zipped = Enum.map(files, fn {k, v} -> {String.to_charlist(k), v} end)
    {:ok, {_name, zip}} = :zip.create(~c"mem", zipped, [:memory])
    zip
  end

  defp workbook(names) do
    sheets =
      names
      |> Enum.with_index(1)
      |> Enum.map(fn {name, i} -> ~s(<sheet name="#{name}" sheetId="#{i}" r:id="rId#{i}"/>) end)
      |> Enum.join()

    ~s(<workbook xmlns="#{@ns_main}" xmlns:r="#{@ns_rel}"><sheets>) <>
      sheets <> "</sheets></workbook>"
  end

  defp rels(n) do
    items =
      Enum.map_join(1..n, fn i ->
        ~s(<Relationship Id="rId#{i}" Type="#{@ns_rel}/worksheet" Target="worksheets/sheet#{i}.xml"/>)
      end)

    ~s(<Relationships xmlns="#{@ns_pkg}">) <> items <> "</Relationships>"
  end

  defp shared_strings(strings) do
    items =
      Enum.map_join(strings, fn
        {:runs, parts} -> "<si>" <> Enum.map_join(parts, &"<r><t>#{&1}</t></r>") <> "</si>"
        value -> "<si><t>#{value}</t></si>"
      end)

    n = length(strings)
    ~s(<sst xmlns="#{@ns_main}" count="#{n}" uniqueCount="#{n}">) <> items <> "</sst>"
  end

  defp cell({ref, :shared, idx}), do: ~s(<c r="#{ref}" t="s"><v>#{idx}</v></c>)
  defp cell({ref, :inline, text}), do: ~s(<c r="#{ref}" t="inlineStr"><is><t>#{text}</t></is></c>)
  defp cell({ref, :str, text}), do: ~s(<c r="#{ref}" t="str"><v>#{text}</v></c>)
  defp cell({ref, nil, text}), do: ~s(<c r="#{ref}"><v>#{text}</v></c>)
  defp cell({ref, :empty, _}), do: ~s(<c r="#{ref}"/>)

  defp worksheet(rows) do
    rows_xml =
      rows
      |> Enum.with_index(1)
      |> Enum.map(fn {cells, r} -> ~s(<row r="#{r}">) <> Enum.map_join(cells, &cell/1) <> "</row>" end)
      |> Enum.join()

    @decl <> ~s(<worksheet xmlns="#{@ns_main}"><sheetData>) <> rows_xml <> "</sheetData></worksheet>"
  end
end
