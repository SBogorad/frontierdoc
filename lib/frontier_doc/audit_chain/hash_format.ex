defmodule FrontierDoc.AuditChain.HashFormat do
  @moduledoc """
  Канонический хеш записи аудит-цепи: формат 2 и проверка формата 1.

  ## Почему формат 2

  Формат 1 (до v66.3.1) считал хеш как `sha256(:erlang.term_to_binary/1)` от
  6-кортежа `{seq, prev_hash, event, doc_id, actor, details}`. Для `map` ETF
  пишет пары «ключ-значение» в term-порядке, а атомы сравниваются **по номеру
  в таблице атомов загружающей VM**. Номер зависит от того, какие модули и
  атомы поднялись раньше, поэтому хеш одной и той же записи различался между
  процессами: запись, созданная в одном VM, в другом давала `:corrupted`
  (доказательство на байтах — отчёт №709).

  ## Раскладка формата 2

  Все сортировки — по байтам, ни одна операция не обращается к таблице атомов:

      "FDAC" 0x02                      домен и версия формата
      canon(seq) canon(prev_hash) canon(event) canon(doc_id)
      canon(actor) canon(details)

  Примитивы `canon/1`:

    * `nil` → `?n`; `true` → `?t`; `false` → `?f`;
    * целое → `?i, len::32, decimal` (десятичная запись, без переполнений);
    * атом → `?a, str(name)`;
    * бинарник → `?s, len::32, bin`;
    * float → `?d, <<f::float-big-64>>` (IEEE-754, сетевой порядок);
    * список → `?l, n::32, items`; кортеж → `?p, n::32, items`;
    * map → `?m, n::32, (canon(key) canon(value))*`, пары отсортированы по
      байтам `canon(key)`.

  Кодировка самодескрипторная: тип входит в первые байты, длина каждой строки
  фиксирована 4 байтами, поэтому конкатенация однозначна и два разных значения
  не могут дать одинаковые байты.

  Golden vectors в `test/frontier_doc/audit_chain/hash_format_test.exs`
  фиксируют конкретные hex-значения: изменение кодировки не может пройти тихо.

  ## Проверка формата 1

  Старые записи записаны с хешем, который зависел от порядка ключей `details` в
  писавшей VM. Восстановить этот порядок нельзя, но можно доказать, что набор
  полей тот же: перебрать все порядки ключей (для плоской map это ≤ 7! = 5040
  вариантов) и найти тот, при котором sha256 совпадает со stored. Совпадение —
  свидетельство целостности данных: `map` неупорядочен, поэтому порядок пар не
  меняет ни одного поля.

  Вложенные map и > 7 ключей перебором не покрываются — тогда честно
  возвращается `:unsupported`, а не «наверное, цело».
  """

  @format 2
  @domain "FDAC\x02"
  @max_legacy_keys 7

  @typedoc "Вердикт перебора порядков ключей для записи формата 1."
  @type legacy_verdict :: {:ok, [atom() | binary()]} | :no | :unsupported

  @doc "Номер текущего формата хеша (пишется в запись как `chain_format`)."
  @spec format() :: 2
  def format, do: @format

  @doc """
  Хеш записи в формате 2: `sha256` от канонического payload, hex в нижнем регистре.
  """
  @spec hash(term(), term(), term(), term(), term(), term()) :: String.t()
  def hash(seq, prev_hash, event, doc_id, actor, details) do
    :crypto.hash(:sha256, payload(seq, prev_hash, event, doc_id, actor, details))
    |> Base.encode16(case: :lower)
  end

  @doc "Канонический payload формата 2 (байты, которые попадают в sha256)."
  @spec payload(term(), term(), term(), term(), term(), term()) :: binary()
  def payload(seq, prev_hash, event, doc_id, actor, details) do
    IO.iodata_to_binary([
      @domain,
      canon(seq),
      canon(prev_hash),
      canon(event),
      canon(doc_id),
      canon(actor),
      canon(details)
    ])
  end

  @doc """
  Хеш формата 1 — исторический `term_to_binary/1` от 6-кортежа как есть.

  Сохраняется только для чтения старых записей: в текущей VM он даёт хеш,
  совпадающий со stored лишь тогда, когда порядок атомов совпал с писавшей VM.
  Для новых записей использовать нельзя.
  """
  @spec legacy_hash(term(), term(), term(), term(), term(), term()) :: String.t()
  def legacy_hash(seq, prev_hash, event, doc_id, actor, details) do
    :crypto.hash(:sha256, :erlang.term_to_binary({seq, prev_hash, event, doc_id, actor, details}))
    |> Base.encode16(case: :lower)
  end

  @doc """
  Хеш формата 1 с ЯВНО заданным порядком ключей `details`.

  Существует для тестов и golden vectors: позволяет воспроизвести запись,
  созданную VM с другим порядком атомов, не поднимая вторую VM.
  """
  @spec legacy_hash_with_order(term(), term(), term(), term(), term(), map(), [atom() | binary()]) ::
          String.t()
  def legacy_hash_with_order(seq, prev_hash, event, doc_id, actor, details, order) do
    etf_hash(seq, prev_hash, event, doc_id, actor, details, order)
  end

  @doc """
  Доказывает целостность записи формата 1 перебором порядков ключей `details`.

  Возвращает `{:ok, order}` — порядок, при котором хеш совпал; `:no` — ни один
  порядок не даёт stored (подмена или другая формула payload); `:unsupported` —
  вложенные map или больше #{@max_legacy_keys} ключей.
  """
  @spec legacy_keyorder_match(term(), term(), term(), term(), term(), term(), String.t(), pos_integer()) ::
          legacy_verdict()
  def legacy_keyorder_match(seq, prev_hash, event, doc_id, actor, details, stored, max_keys \\ @max_legacy_keys) do
    cond do
      not is_map(details) ->
        :no

      map_size(details) > max_keys ->
        :unsupported

      Enum.any?(Map.values(details), &contains_map?/1) ->
        :unsupported

      true ->
        details
        |> Map.keys()
        |> permutations()
        |> Enum.find_value(:no, fn order ->
          if etf_hash(seq, prev_hash, event, doc_id, actor, details, order) == stored do
            {:ok, order}
          end
        end)
    end
  end

  # ---------- каноническая кодировка ----------

  @doc false
  @spec canon(term()) :: iodata()
  def canon(nil), do: "n"
  def canon(true), do: "t"
  def canon(false), do: "f"

  def canon(value) when is_integer(value) do
    digits = Integer.to_string(value)
    [?i, <<byte_size(digits)::32>>, digits]
  end

  def canon(value) when is_atom(value), do: [?a, str(Atom.to_string(value))]
  def canon(value) when is_binary(value), do: str(value)
  def canon(value) when is_float(value), do: [?d, <<value::float-big-64>>]

  def canon(value) when is_list(value) do
    [?l, <<length(value)::32>>, Enum.map(value, &canon/1)]
  end

  def canon(value) when is_tuple(value) do
    members = Tuple.to_list(value)
    [?p, <<length(members)::32>>, Enum.map(members, &canon/1)]
  end

  def canon(value) when is_map(value) do
    pairs =
      value
      |> Enum.map(fn {key, val} -> {IO.iodata_to_binary(canon(key)), canon(val)} end)
      |> Enum.sort_by(fn {key_bytes, _} -> key_bytes end)

    [?m, <<map_size(value)::32>>, Enum.map(pairs, fn {key_bytes, val} -> [key_bytes, val] end)]
  end

  def canon(other) do
    raise ArgumentError,
          "HashFormat: тип #{inspect(other)} не входит в каноническую кодировку " <>
            "(допустимы nil/bool/integer/float/atom/binary/list/tuple/map)"
  end

  defp str(bin) when is_binary(bin), do: [?s, <<byte_size(bin)::32>>, bin]

  # ---------- ETF-кодировщик с управляемым порядком ключей (формат 1) ----------

  defp etf_hash(seq, prev_hash, event, doc_id, actor, details, order) do
    payload =
      <<131, 104, 6>> <>
        IO.iodata_to_binary([
          etf(seq),
          etf(prev_hash),
          etf(event),
          etf(doc_id),
          etf(actor),
          etf_map(details, order)
        ])

    :crypto.hash(:sha256, payload) |> Base.encode16(case: :lower)
  end

  defp etf(int) when is_integer(int) and int >= 0 and int < 256, do: <<97, int>>
  defp etf(int) when is_integer(int), do: <<98, int::signed-32>>
  defp etf(atom) when is_atom(atom), do: etf_atom(Atom.to_string(atom))
  defp etf([]), do: <<106>>
  defp etf(bin) when is_binary(bin), do: <<109, byte_size(bin)::32, bin::binary>>

  defp etf(list) when is_list(list),
    do: <<108, length(list)::32>> <> IO.iodata_to_binary(Enum.map(list, &etf/1)) <> <<106>>

  defp etf(float) when is_float(float), do: <<70, float::float-big-64>>

  defp etf(tuple) when is_tuple(tuple) and tuple_size(tuple) < 256 do
    <<104, tuple_size(tuple)>> <> (tuple |> Tuple.to_list() |> Enum.map(&etf/1) |> IO.iodata_to_binary())
  end

  defp etf_map(map, order) do
    pairs =
      Enum.map(order, fn key ->
        [etf_atom(key_name(key)), etf(Map.fetch!(map, key))]
      end)

    <<116, map_size(map)::32>> <> IO.iodata_to_binary(pairs)
  end

  defp key_name(key) when is_atom(key), do: Atom.to_string(key)
  defp key_name(key) when is_binary(key), do: key

  defp etf_atom(name) do
    size = byte_size(name)
    if size < 256, do: <<119, size::8, name::binary>>, else: <<119, size::16, name::binary>>
  end

  defp contains_map?(value) when is_map(value), do: true
  defp contains_map?(value) when is_list(value), do: Enum.any?(value, &contains_map?/1)
  defp contains_map?(value) when is_tuple(value), do: value |> Tuple.to_list() |> Enum.any?(&contains_map?/1)
  defp contains_map?(_), do: false

  defp permutations([]), do: [[]]

  defp permutations(list) do
    for head <- list, rest <- permutations(list -- [head]), do: [head | rest]
  end
end
