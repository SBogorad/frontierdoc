defmodule FrontierDoc.S16.Xlsx do
  @moduledoc """
  Минимальный детерминированный читатель `.xlsx` (Office Open XML) без внешних
  зависимостей: ZIP через `:zip`, XML через `:xmerl` (оба — штатные средства
  OTP, как и в проверке BPMN).

  Зачем свой ридер, а не Hex-библиотека: контракт импорта S-16 v1
  (Постановление №776) узкий — листы с шапкой, значения как текст, — а новая
  зависимость меняет `mix.lock` и SBOM релизного пакета. Ридер fail-closed:
  любое отклонение от ожидаемой структуры даёт `{:error, :xlsx_invalid}`, а не
  «частичный разбор».

  Поддержано: несколько листов (имена из `xl/workbook.xml` + `xl/_rels`),
  общие строки (`xl/sharedStrings.xml`, включая `<si>` из нескольких
  `<r><t>`), inline-строки (`t="inlineStr"`), формульные строки (`t="str"`),
  числа (как текст), пустые ячейки, разреженные строки и столбцы (пропуски
  заполняются `""`).

  Не поддержано (контрактом не требуется): стили, даты как числа, формулы
  (берётся только кэшированное значение), объединённые ячейки, скрытые листы.

  Ограничения (защита от «zip-бомбы» и переполнения): размер входа, суммарный
  распакованный размер по центральному каталогу, число листов, строк и
  столбцов. Каждое можно понизить через `opts` (тесты, нестандартные выгрузки).
  """

  @max_input_bytes 32 * 1024 * 1024
  @max_uncompressed_bytes 256 * 1024 * 1024
  @max_sheets 64
  @max_rows 200_000
  @max_cols 512

  @type sheet :: %{name: binary(), rows: [[binary()]]}

  @doc """
  Разбирает `.xlsx` в памяти.

  Возвращает `{:ok, %{sheets: [%{name: binary, rows: [[binary]]}]}}` — листы в
  порядке книги, строки в порядке документа, ячейки по позициям столбцов.
  Ошибки: `:xlsx_invalid` (не ZIP, нет обязательных частей, битый XML,
  неизвестный тип ячейки, ссылка на отсутствующий общий строковый индекс),
  `:xlsx_too_large` (превышено любое ограничение).
  """
  @spec read(binary(), keyword()) :: {:ok, %{sheets: [sheet()]}} | {:error, atom()}
  def read(binary, opts \\ [])

  def read(binary, opts) when is_binary(binary) do
    limits = %{
      input: Keyword.get(opts, :max_input_bytes, @max_input_bytes),
      uncompressed: Keyword.get(opts, :max_uncompressed_bytes, @max_uncompressed_bytes),
      sheets: Keyword.get(opts, :max_sheets, @max_sheets),
      rows: Keyword.get(opts, :max_rows, @max_rows),
      cols: Keyword.get(opts, :max_cols, @max_cols)
    }

    with :ok <- limit(byte_size(binary) <= limits.input),
         {:ok, infos} <- list_dir(binary),
         :ok <- limit(total_size(infos) <= limits.uncompressed),
         {:ok, entries} <- extract(binary),
         {:ok, sheets} <- parse(entries, limits) do
      {:ok, %{sheets: sheets}}
    end
  end

  def read(_, _), do: {:error, :xlsx_invalid}

  # ─── ZIP ───────────────────────────────────────────────────────────────────

  defp limit(true), do: :ok
  defp limit(false), do: {:error, :xlsx_too_large}

  defp list_dir(binary) do
    case :zip.list_dir(binary) do
      {:ok, infos} when is_list(infos) -> {:ok, infos}
      _ -> {:error, :xlsx_invalid}
    end
  rescue
    _ -> {:error, :xlsx_invalid}
  catch
    _, _ -> {:error, :xlsx_invalid}
  end

  defp total_size(infos) do
    Enum.reduce(infos, 0, fn info, acc ->
      case info do
        {:file_info, _name, size, _mtime, _access, _comment, _type, _comp_size, _offset}
        when is_integer(size) ->
          acc + size

        {:file_info, _name, size, _mtime, _access, _comment, _type, _comp_size, _offset, _extra}
        when is_integer(size) ->
          acc + size

        _ ->
          acc
      end
    end)
  end

  defp extract(binary) do
    case :zip.extract(binary, [:memory]) do
      {:ok, files} when is_list(files) ->
        entries =
          Map.new(files, fn {name, content} -> {to_string(name), content} end)

        {:ok, entries}

      _ ->
        {:error, :xlsx_invalid}
    end
  rescue
    _ -> {:error, :xlsx_invalid}
  catch
    _, _ -> {:error, :xlsx_invalid}
  end

  # ─── Книга, связи, общие строки ───────────────────────────────────────────

  defp parse(entries, limits) do
    with {:ok, wb} <- xml(Map.get(entries, "xl/workbook.xml")),
         {:ok, rels} <- xml(Map.get(entries, "xl/_rels/workbook.xml.rels")),
         {:ok, defs} <- sheet_defs(wb),
         :ok <- limit(length(defs) <= limits.sheets),
         {:ok, shared} <- shared_strings(Map.get(entries, "xl/sharedStrings.xml")),
         {:ok, sheets} <- build_sheets(defs, rels, entries, shared, limits) do
      {:ok, sheets}
    end
  end

  defp sheet_defs(wb) do
    wb
    |> find_all(:sheet)
    |> Enum.reduce_while({:ok, []}, fn sheet, {:ok, acc} ->
      case {attr(sheet, :name), attr(sheet, :"r:id")} do
        {name, rid} when is_binary(name) and is_binary(rid) -> {:cont, {:ok, [{name, rid} | acc]}}
        _ -> {:halt, {:error, :xlsx_invalid}}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      err -> err
    end
  end

  defp rel_map(rels) do
    rels
    |> find_all(:Relationship)
    |> Map.new(fn rel -> {attr(rel, :Id), attr(rel, :Target)} end)
  end

  defp shared_strings(nil), do: {:ok, []}

  defp shared_strings(binary) do
    with {:ok, doc} <- xml(binary) do
      {:ok, Enum.map(find_all(doc, :si), &text_of/1)}
    end
  end

  defp build_sheets(defs, rels, entries, shared, limits) do
    targets = rel_map(rels)

    Enum.reduce_while(defs, {:ok, []}, fn {name, rid}, {:ok, acc} ->
      with {:ok, target} <- resolve_target(Map.get(targets, rid)),
           {:ok, sheet_xml} <- xml(Map.get(entries, target)),
           {:ok, rows} <- parse_sheet(sheet_xml, shared, limits) do
        {:cont, {:ok, [%{name: name, rows: rows} | acc]}}
      else
        err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      err -> err
    end
  end

  defp resolve_target(nil), do: {:error, :xlsx_invalid}

  defp resolve_target(target) when is_binary(target) do
    path =
      case target do
        "/" <> rest -> rest
        rel -> "xl/" <> rel
      end

    segments = String.split(path, "/", trim: true)

    case Enum.any?(segments, &(&1 in ["..", "."])) or segments == [] do
      true -> {:error, :xlsx_invalid}
      false -> {:ok, Enum.join(segments, "/")}
    end
  end

  # ─── Лист ──────────────────────────────────────────────────────────────────

  defp parse_sheet(doc, shared, limits) do
    doc
    |> find_all(:row)
    |> Enum.reduce_while({:ok, []}, fn row, {:ok, acc} ->
      case length(acc) < limits.rows do
        false ->
          {:halt, {:error, :xlsx_too_large}}

        true ->
          case parse_row(row, shared, limits) do
            {:ok, cells} -> {:cont, {:ok, [cells | acc]}}
            err -> {:halt, err}
          end
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      err -> err
    end
  end

  defp parse_row(row, shared, limits) do
    row
    |> direct_children(:c)
    |> Enum.reduce_while({:ok, {[], -1}}, fn cell, {:ok, {acc, prev}} ->
      with {:ok, col} <- column_index(attr(cell, :r), prev),
           :ok <- limit(col < limits.cols),
           {:ok, value} <- cell_value(cell, shared) do
        {:cont, {:ok, {[{col, value} | acc], col}}}
      else
        err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, {pairs, last}} ->
        width = last + 1
        cells = pairs |> Enum.reverse() |> Enum.into(%{}) |> fill_row(width)
        {:ok, cells}

      err ->
        err
    end
  end

  defp fill_row(map, width) when width > 0 do
    Enum.map(0..(width - 1), fn i -> Map.get(map, i, "") end)
  end

  defp fill_row(_map, _width), do: []

  # "B7" -> 1 (A = 0). Без атрибута r — следующий столбец подряд.
  defp column_index(nil, prev), do: {:ok, prev + 1}

  defp column_index(ref, _prev) when is_binary(ref) do
    case Regex.run(~r/^([A-Z]+)\d+$/, ref) do
      [_, letters] ->
        {:ok,
         letters
         |> String.to_charlist()
         |> Enum.reduce(0, fn ch, acc -> acc * 26 + (ch - ?A + 1) end)
         |> Kernel.-(1)}

      _ ->
        {:error, :xlsx_invalid}
    end
  end

  defp column_index(_, _), do: {:error, :xlsx_invalid}

  defp cell_value(cell, shared) do
    case attr(cell, :t) do
      "s" ->
        with {:ok, idx} <- shared_index(text_of_first(cell, :v)),
             {:ok, value} <- fetch_shared(shared, idx) do
          {:ok, value}
        end

      "inlineStr" ->
        {:ok, text_of(cell)}

      _ ->
        {:ok, text_of_first(cell, :v)}
    end
  end

  defp shared_index(text) do
    case Integer.parse(text) do
      {idx, ""} when idx >= 0 -> {:ok, idx}
      _ -> {:error, :xlsx_invalid}
    end
  end

  defp fetch_shared(shared, idx) do
    case Enum.at(shared, idx) do
      nil -> {:error, :xlsx_invalid}
      value -> {:ok, value}
    end
  end

  # ─── XML: разбор и обход ───────────────────────────────────────────────────

  defp xml(nil), do: {:error, :xlsx_invalid}

  defp xml(binary) when is_binary(binary) do
    {doc, _rest} = :xmerl_scan.string(:binary.bin_to_list(binary))
    {:ok, doc}
  rescue
    _ -> {:error, :xlsx_invalid}
  catch
    _, _ -> {:error, :xlsx_invalid}
  end

  @doc false
  # Все элементы-потомки с данным именем (в порядке документа).
  def find_all({:xmlElement, name, _, _, _, _, _, _, content, _, _, _} = el, name),
    do: [el | do_find(content, name)]

  def find_all({:xmlElement, _, _, _, _, _, _, _, content, _, _, _}, name), do: do_find(content, name)
  def find_all(_, _), do: []

  defp do_find(content, name), do: Enum.flat_map(content, &find_all(&1, name))

  defp direct_children({:xmlElement, _, _, _, _, _, _, _, content, _, _, _}, name) do
    Enum.filter(content, fn
      {:xmlElement, ^name, _, _, _, _, _, _, _, _, _, _} -> true
      _ -> false
    end)
  end

  defp direct_children(_, _), do: []

  defp attr({:xmlElement, _, _, _, _, _, _, attributes, _, _, _, _}, name) do
    case Enum.find(attributes, fn
           {:xmlAttribute, ^name, _, _, _, _, _, _, _, _} -> true
           _ -> false
         end) do
      {:xmlAttribute, _, _, _, _, _, _, _, value, _} when is_list(value) or is_binary(value) ->
        to_string(value)

      _ ->
        nil
    end
  end

  defp attr(_, _), do: nil

  # Текст всех текстовых узлов поддерева (включая <si><r><t>…</t></r></si>).
  defp text_of({:xmlElement, _, _, _, _, _, _, _, content, _, _, _}), do: text_of(content)
  defp text_of({:xmlText, _, _, _, value, _}), do: to_string(value)
  defp text_of(bin) when is_binary(bin), do: bin
  defp text_of(int) when is_integer(int), do: <<int>>

  # Список целых чисел — чарлист (текст); иначе это список узлов (смешанное
  # содержимое) — обходим элементы и склеиваем.
  defp text_of(list) when is_list(list) do
    case Enum.all?(list, &is_integer/1) do
      true -> List.to_string(list)
      false -> Enum.map_join(list, &text_of/1)
    end
  end

  defp text_of(_), do: ""

  defp text_of_first(el, name) do
    case find_all(el, name) do
      [first | _] -> text_of(first)
      [] -> ""
    end
  end
end
