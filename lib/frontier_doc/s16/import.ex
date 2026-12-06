defmodule FrontierDoc.S16.Import do
  @moduledoc """
  Канонический payload импорта графа процессов S-16 — `process_graph_import_v1`
  (решение «Архимеда» по T-01, №767) и его fail-closed валидация.

  Контракт (Постановление №776, B-01..B-03; ТЗ №39 §6, §7):
    * идентичность процесса — внешний `code`; `name` обязателен, но не ключ;
    * пустое значение атрибута — `nil` = «неизвестно» (не «нет» и не
      «разрешено»); список атрибутов нормализуется (обрезка, дедупликация с
      сохранением порядка);
    * связь направлена `from_code → to_code`; несколько связей между парой
      процессов допустимы, если различаются атрибуты; идентичная связь —
      ошибка;
    * полный импорт: новое состояние заменяет текущее целиком (ручные правки
      перезаписываются, исчезнувшие коды удаляются) — отчёт считает
      `FrontierDoc.S16.Graph`.

  Модуль чистый: ни ETS, ни процессов — только проверка и нормализация.
  Ошибка — `{:error, код, подробность}`; один код на одно условие.
  """

  @schema_version "process_graph_import_v1"
  @max_processes 50_000
  @max_links 200_000

  @process_list_fields [:performers, :systems, :norms, :inputs, :outputs]
  @link_list_fields [:data, :performers, :systems]

  @type process :: %{
          code: binary(),
          name: binary(),
          performers: [binary()] | nil,
          systems: [binary()] | nil,
          norms: [binary()] | nil,
          inputs: [binary()] | nil,
          outputs: [binary()] | nil
        }

  @type link :: %{
          from_code: binary(),
          to_code: binary(),
          condition: binary() | nil,
          data: [binary()] | nil,
          performers: [binary()] | nil,
          systems: [binary()] | nil,
          norm: binary() | nil
        }

  @doc "Версия канонической схемы импорта."
  @spec schema_version() :: binary()
  def schema_version, do: @schema_version

  @doc "Пределы размера выгрузки (защита от переполнения)."
  @spec limits() :: %{processes: pos_integer(), links: pos_integer()}
  def limits, do: %{processes: @max_processes, links: @max_links}

  @doc """
  Проверяет и нормализует payload.

  Принимает атомные и строковые ключи. Возвращает
  `{:ok, %{schema_version: ..., processes: [...], links: [...]}}` либо
  `{:error, код, подробность}`.
  """
  @spec validate(term()) ::
          {:ok, %{schema_version: binary(), processes: [process()], links: [link()]}} | {:error, atom(), binary()}
  def validate(payload) when is_map(payload) do
    with :ok <- check_schema(payload),
         {:ok, raw_processes} <- fetch_list(payload, :processes),
         {:ok, raw_links} <- fetch_list(payload, :links),
         :ok <- check_limits(raw_processes, raw_links),
         {:ok, processes} <- validate_processes(raw_processes),
         {:ok, links} <- validate_links(raw_links, processes) do
      {:ok, %{schema_version: @schema_version, processes: processes, links: links}}
    end
  end

  def validate(_), do: {:error, :import_schema_invalid, "payload не является объектом"}

  defp check_schema(payload) do
    case get(payload, :schema_version) do
      @schema_version -> :ok
      nil -> {:error, :import_schema_invalid, "нет schema_version=#{@schema_version}"}
      other -> {:error, :import_schema_invalid, "schema_version=#{inspect(other)}"}
    end
  end

  defp fetch_list(payload, key) do
    case get(payload, key) do
      nil -> {:ok, []}
      list when is_list(list) -> {:ok, list}
      other -> {:error, :import_schema_invalid, "#{key} не список: #{inspect(other)}"}
    end
  end

  defp check_limits(processes, links) do
    cond do
      length(processes) > @max_processes ->
        {:error, :import_too_large, "процессов больше #{@max_processes}"}

      length(links) > @max_links ->
        {:error, :import_too_large, "связей больше #{@max_links}"}

      true ->
        :ok
    end
  end

  # ─── Процессы ──────────────────────────────────────────────────────────────

  defp validate_processes(raw) do
    raw
    |> Enum.reduce_while({:ok, %{}}, fn item, {:ok, acc} ->
      case validate_process(item) do
        {:ok, process} ->
          case Map.has_key?(acc, process.code) do
            true -> {:halt, {:error, :duplicate_code, process.code}}
            false -> {:cont, {:ok, Map.put(acc, process.code, process)}}
          end

        err ->
          {:halt, err}
      end
    end)
    |> case do
      {:ok, map} -> {:ok, Map.values(map)}
      err -> err
    end
  end

  defp validate_process(item) when is_map(item) do
    with {:ok, code} <- required_text(item, :code, :empty_code),
         {:ok, name} <- required_text(item, :name, :empty_name),
         {:ok, lists} <- list_fields(item, @process_list_fields) do
      {:ok, Map.merge(%{code: code, name: name}, lists)}
    end
  end

  defp validate_process(other), do: {:error, :import_schema_invalid, "процесс не объект: #{inspect(other)}"}

  # ─── Связи ─────────────────────────────────────────────────────────────────

  defp validate_links(raw, processes) do
    codes = MapSet.new(processes, & &1.code)

    raw
    |> Enum.reduce_while({:ok, {[], MapSet.new()}}, fn item, {:ok, {acc, seen}} ->
      case validate_link(item, codes) do
        {:ok, link} ->
          key = link_key(link)

          case MapSet.member?(seen, key) do
            true -> {:halt, {:error, :duplicate_link, "#{link.from_code} -> #{link.to_code}"}}
            false -> {:cont, {:ok, {[link | acc], MapSet.put(seen, key)}}}
          end

        err ->
          {:halt, err}
      end
    end)
    |> case do
      {:ok, {links, _seen}} -> {:ok, Enum.reverse(links)}
      err -> err
    end
  end

  defp validate_link(item, codes) when is_map(item) do
    with {:ok, from} <- required_text(item, :from_code, :empty_link_endpoint),
         {:ok, to} <- required_text(item, :to_code, :empty_link_endpoint),
         :ok <- known(codes, from),
         :ok <- known(codes, to),
         {:ok, condition} <- optional_text(item, :condition),
         {:ok, norm} <- optional_text(item, :norm),
         {:ok, lists} <- list_fields(item, @link_list_fields) do
      {:ok, Map.merge(%{from_code: from, to_code: to, condition: condition, norm: norm}, lists)}
    end
  end

  defp validate_link(other, _codes),
    do: {:error, :import_schema_invalid, "связь не объект: #{inspect(other)}"}

  defp known(codes, code) do
    case MapSet.member?(codes, code) do
      true -> :ok
      false -> {:error, :unknown_process, code}
    end
  end

  @doc false
  # Идентичность связи: пара кодов + все атрибуты (мультиграф допустим, если
  # атрибуты различаются).
  @spec link_key(link()) :: tuple()
  def link_key(link) do
    {link.from_code, link.to_code, link.condition, link.data, link.performers, link.systems, link.norm}
  end

  # ─── Поля ──────────────────────────────────────────────────────────────────

  defp required_text(item, key, error) do
    case get(item, key) do
      value when is_binary(value) ->
        case String.trim(value) do
          "" -> {:error, error, "#{key} пуст"}
          trimmed -> {:ok, trimmed}
        end

      nil ->
        {:error, error, "#{key} отсутствует"}

      other ->
        {:error, :import_schema_invalid, "#{key} не строка: #{inspect(other)}"}
    end
  end

  defp optional_text(item, key) do
    case get(item, key) do
      nil -> {:ok, nil}
      value when is_binary(value) -> {:ok, blank_to_nil(String.trim(value))}
      other -> {:error, :import_schema_invalid, "#{key} не строка: #{inspect(other)}"}
    end
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp list_fields(item, keys) do
    Enum.reduce_while(keys, {:ok, %{}}, fn key, {:ok, acc} ->
      case list_field(item, key) do
        {:ok, value} -> {:cont, {:ok, Map.put(acc, key, value)}}
        err -> {:halt, err}
      end
    end)
  end

  defp list_field(item, key) do
    case get(item, key) do
      nil ->
        {:ok, nil}

      list when is_list(list) ->
        normalized =
          list
          |> Enum.reduce_while({:ok, []}, fn
            value, {:ok, acc} when is_binary(value) ->
              case String.trim(value) do
                "" -> {:cont, {:ok, acc}}
                trimmed -> {:cont, {:ok, [trimmed | acc]}}
              end

            other, _acc ->
              {:halt, {:error, :import_schema_invalid, "#{key}: элемент не строка: #{inspect(other)}"}}
          end)
          |> case do
            {:ok, acc} -> {:ok, acc |> Enum.reverse() |> Enum.uniq()}
            err -> err
          end

        case normalized do
          {:ok, []} -> {:ok, nil}
          other -> other
        end

      other ->
        {:error, :import_schema_invalid, "#{key} не список: #{inspect(other)}"}
    end
  end

  defp get(map, key) when is_atom(key) do
    case Map.fetch(map, key) do
      {:ok, value} -> value
      :error -> Map.get(map, Atom.to_string(key))
    end
  end
end
