defmodule FrontierDoc.S16.ExcelImport do
  @moduledoc """
  Адаптер импорта графа процессов S-16 из Excel (`.xlsx`) — первый внешний
  источник по Постановлению №776 (B-01..B-03).

  Контракт v1:
    * файл `.xlsx`, два обязательных поля процесса — `code` и `name`; остальные
      атрибуты необязательны, пустая ячейка = «неизвестно» (`nil`);
    * лист процессов обязателен, лист связей необязателен;
    * имена листов и колонок сопоставляются без учёта регистра и лишних
      пробелов; принимаются канонические и русские названия (таблица ниже);
    * несколько значений в одной ячейке разделяются `;` или переводом строки;
      порядок сохраняется, дубликаты схлопываются;
    * колонки, которых нет в контракте, не теряются молча — они перечисляются
      в `ignored_columns` отчёта.

  Адаптер структурный: он разбирает книгу и строит канонический payload
  `process_graph_import_v1`. Смысловую проверку (пустые `code`/`name`, дубли
  кодов, ссылки на несуществующие процессы, идентичные связи) делает
  `FrontierDoc.S16.Import`, применяет `FrontierDoc.S16.Graph` — адаптер не
  пишет в состояние.

  Таблица имён (каноническое ← алиасы):
    процессы: `code` ← code|код; `name` ← name|название|наименование;
      `performers` ← performers|исполнители; `systems` ← information_systems|
      systems|информационные системы|ис; `norms` ← regulatory_norms|norms|
      регулирующие нормы|нормы; `inputs` ← inputs|входы; `outputs` ← outputs|выходы
    связи: `from_code` ← from_code|from|из|откуда|исходный код; `to_code` ←
      to_code|to|в|куда|целевой код; `condition` ← condition|условие; `data` ←
      data|данные; `performers`, `systems` — как у процессов; `norm` ←
      regulatory_norm|norm|регулирующая норма|норма
  """

  alias FrontierDoc.S16.Import
  alias FrontierDoc.S16.Xlsx

  @process_sheets ["processes", "процессы"]
  @link_sheets ["links", "связи"]

  @process_columns [
    {:code, ["code", "код"]},
    {:name, ["name", "название", "наименование"]},
    {:performers, ["performers", "исполнители"]},
    {:systems, ["information_systems", "systems", "информационные системы", "ис"]},
    {:norms, ["regulatory_norms", "norms", "регулирующие нормы", "нормы"]},
    {:inputs, ["inputs", "входы"]},
    {:outputs, ["outputs", "выходы"]}
  ]

  @link_columns [
    {:from_code, ["from_code", "from", "из", "откуда", "исходный код"]},
    {:to_code, ["to_code", "to", "в", "куда", "целевой код"]},
    {:condition, ["condition", "условие"]},
    {:data, ["data", "данные"]},
    {:performers, ["performers", "исполнители"]},
    {:systems, ["information_systems", "systems", "информационные системы", "ис"]},
    {:norm, ["regulatory_norm", "norm", "регулирующая норма", "норма"]}
  ]

  @process_required [:code, :name]
  @link_required [:from_code, :to_code]
  @process_lists [:performers, :systems, :norms, :inputs, :outputs]
  @link_lists [:data, :performers, :systems]

  @doc """
  Разбирает `.xlsx` в канонический payload `process_graph_import_v1`.

  Возвращает `{:ok, payload}` либо `{:error, код, подробность}`:
  `:xlsx_invalid` / `:xlsx_too_large` (от ридера), `:sheet_missing`,
  `:header_missing` (в листе нет ни одной строки), `:column_missing`,
  `:duplicate_column`.
  """
  @spec parse(binary()) :: {:ok, map()} | {:error, atom(), binary()}
  def parse(binary) when is_binary(binary) do
    with {:ok, %{sheets: sheets}} <- read(binary),
         {:ok, process_rows} <- sheet_rows(sheets, @process_sheets, "processes"),
         {:ok, link_rows} <- optional_sheet_rows(sheets, @link_sheets),
         {:ok, {processes, ignored_p}} <-
           build(process_rows, @process_columns, @process_required, @process_lists, true),
         {:ok, {links, ignored_l}} <- build(link_rows, @link_columns, @link_required, @link_lists, false) do
      {:ok,
       %{
         schema_version: Import.schema_version(),
         source: "excel",
         processes: processes,
         links: links,
         ignored_columns: %{processes: ignored_p, links: ignored_l}
       }}
    end
  end

  def parse(_), do: {:error, :xlsx_invalid, "тело не является .xlsx"}

  defp read(binary) do
    case Xlsx.read(binary) do
      {:ok, result} -> {:ok, result}
      {:error, code} -> {:error, code, "файл не разобран как .xlsx"}
    end
  end

  # ─── Листы ─────────────────────────────────────────────────────────────────

  defp sheet_rows(sheets, names, label) do
    case find_sheet(sheets, names) do
      nil -> {:error, :sheet_missing, label}
      rows -> {:ok, rows}
    end
  end

  defp optional_sheet_rows(sheets, names) do
    case find_sheet(sheets, names) do
      nil -> {:ok, []}
      rows -> {:ok, rows}
    end
  end

  defp find_sheet(sheets, names) do
    Enum.find_value(sheets, fn sheet ->
      case normalize(sheet.name) in names do
        true -> sheet.rows
        false -> nil
      end
    end)
  end

  # ─── Шапка и строки ────────────────────────────────────────────────────────

  # Пустой ОБЯЗАТЕЛЬНЫЙ лист (нет ни шапки) — ошибка; необязательный лист без
  # строк (в т.ч. когда самого листа нет) — пустой результат, а не ошибка.
  defp build([], _columns, _required, _lists, false), do: {:ok, {[], []}}
  defp build([], _columns, _required, _lists, true), do: {:error, :header_missing, "лист пуст"}

  defp build(rows, columns, required, lists, _required_sheet?) do
    with {:ok, {header, data}} <- split_header(rows),
         {:ok, mapping} <- map_columns(header, columns, required) do
      items = Enum.map(data, &row_item(&1, mapping, columns, lists))
      {:ok, {items, ignored(header, mapping)}}
    end
  end

  defp split_header(rows) do
    case Enum.find_index(rows, &(not blank_row?(&1))) do
      nil -> {:error, :header_missing, "нет ни одной непустой строки"}
      index -> {:ok, {Enum.at(rows, index), Enum.drop(rows, index + 1)}}
    end
  end

  defp blank_row?(row), do: Enum.all?(row, &(String.trim(&1) == ""))

  defp map_columns(header, columns, required) do
    normalized = Enum.map(header, &normalize/1)

    Enum.reduce_while(columns, {:ok, %{}}, fn {field, aliases}, {:ok, acc} ->
      matches = Enum.with_index(normalized) |> Enum.filter(fn {h, _i} -> h in aliases end)

      case matches do
        [{_h, index}] ->
          {:cont, {:ok, Map.put(acc, field, index)}}

        [] ->
          case field in required do
            true -> {:halt, {:error, :column_missing, Atom.to_string(field)}}
            false -> {:cont, {:ok, acc}}
          end

        _many ->
          {:halt, {:error, :duplicate_column, Atom.to_string(field)}}
      end
    end)
  end

  defp ignored(header, mapping) do
    used = Map.values(mapping) |> MapSet.new()

    header
    |> Enum.with_index()
    |> Enum.reject(fn {cell, index} -> MapSet.member?(used, index) or String.trim(cell) == "" end)
    |> Enum.map(fn {cell, _index} -> String.trim(cell) end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp row_item(row, mapping, columns, lists) do
    Enum.reduce(columns, %{}, fn {field, _aliases}, acc ->
      case Map.fetch(mapping, field) do
        {:ok, index} ->
          raw = row |> Enum.at(index, "") |> String.trim()
          Map.put(acc, field, value(raw, field in lists))

        :error ->
          acc
      end
    end)
  end

  defp value("", _list?), do: nil
  defp value(raw, false), do: raw

  defp value(raw, true) do
    raw
    |> String.split(~r/[;\r\n]+/)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> case do
      [] -> nil
      parts -> parts
    end
  end

  defp normalize(value) do
    value
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/\s+/, " ")
  end
end
