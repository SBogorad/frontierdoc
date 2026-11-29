#!/usr/bin/env elixir
# diagnose_fold_v2.exs — офлайн-диагностика Merkle-цепи FrontierDoc (Orca №426).
#
#   curl -s localhost:PORT/api/audit/export > export.json
#   elixir audit_chain_diag.exs export.json
#
# Ничего не пишет, WAL не трогает, состояние не меняет. Только читает JSON.
# Работает на голом Elixir/OTP 27+ (`:json` в stdlib), Mix не нужен.
#
# ────────────────────────────────────────────────────────────────────────
# ГЛАВНОЕ, ЧТО НАДО ЗНАТЬ ПЕРЕД ЗАПУСКОМ
#
# entry_hash = sha256(:erlang.term_to_binary({seq, prev_hash, event, doc_id,
#                                                  actor, details}))
#
# `details` — это map. А `term_to_binary/1` для map сортирует ключи **по
# порядку атомов в таблице атомов текущей VM**, а не по алфавиту. Порядок
# загрузки атомов зависит от того, какие модули успели прочитаться.
#
# Следствие, проверенное на байтах:
#   в одной VM  : %{unit: "U", targets: ["A"], parent_doc_id: "D"}
#                 → ...756E6974 7461726765 7473... (unit, targets, parent)
#   в другой VM : тот же map
#                 → ...706172656E745F646F635F6964 74617267657473 756E6974...
#                 (parent, targets, unit)
#
# То есть ПЕРЕСЧИТАТЬ entry_hash по скачанному JSON нельзя: у вашей VM
# другой порядок атомов, чем у той, что писала WAL. Любой «пересчёт» даст
# ложное «повреждено» на здоровых записях.
#
# Поэтому скрипт разделяет две проверки:
#   1. СЦЕПКА (всегда достоверна): entry_hash[i] == prev_hash[i+1],
#      непрерывность seq, дубли, наличие и типы полей. От порядка атомов
#      не зависит вообще.
#   2. ПЕРЕСЧЁТ (только для справки): сверяет хеши в текущей VM. Если
#      расходится — это НЕ доказывает подмену, см. выше. Используется
#      лишь чтобы отличить «поле изменено» от «другая VM».
# ────────────────────────────────────────────────────────────────────────

defmodule Diag do
  @genesis "0000000000000000000000000000000000000000000000000000000000000000"
  @required [:event, :doc_id, :actor, :details, :prev_hash, :entry_hash]

  # ---------- доступ к полям (JSON даёт строковые ключи) ----------

  def f(map, key) when is_map(map), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))
  def f(_, _), do: nil

  defp short(nil), do: "nil"
  defp short(s) when is_binary(s) and byte_size(s) > 18, do: String.slice(s, 0, 18) <> "…"
  defp short(s), do: inspect(s)

  # ---------- нормализация (копия FrontierDoc.AuditChain.Order) ----------

  def numeric_seq(entry) when is_map(entry) do
    case f(entry, :seq) do
      s when is_integer(s) and s >= 0 ->
        {:ok, s}

      s when is_binary(s) ->
        case Integer.parse(s) do
          {n, ""} when n >= 0 -> {:ok, n}
          _ -> :error
        end

      _ ->
        :error
    end
  end

  def numeric_seq(_), do: :error

  def normalize(entries) do
    entries
    |> maybe_reverse()
    |> Enum.with_index()
    |> Enum.sort_by(fn {e, i} ->
      case numeric_seq(e) do
        {:ok, s} -> {1, s, i}
        _ -> {0, 0, i}
      end
    end)
    |> Enum.map(&elem(&1, 0))
  end

  defp maybe_reverse(entries) do
    seqs =
      entries |> Enum.map(&numeric_seq/1) |> Enum.filter(&match?({:ok, _}, &1)) |> Enum.map(&elem(&1, 1))

    if length(seqs) >= 2 and Enum.zip(seqs, tl(seqs)) |> Enum.all?(fn {a, b} -> a > b end),
      do: Enum.reverse(entries),
      else: entries
  end

  def dedupe(entries) do
    {kept, _} =
      Enum.reduce(entries, {[], MapSet.new()}, fn e, {acc, seen} ->
        case numeric_seq(e) do
          {:ok, s} ->
            k = {s, f(e, :entry_hash)}
            if MapSet.member?(seen, k), do: {acc, seen}, else: {[e | acc], MapSet.put(seen, k)}

          _ ->
            {[e | acc], seen}
        end
      end)

    Enum.reverse(kept)
  end

  # ---------- пересчёт (справочно, зависит от VM) ----------

  def recalc(seq, prev, event, doc_id, actor, details) do
    hdr = [seq, prev, event, doc_id, actor]

    variants =
      [
        {details, "ключи как есть"},
        {atomize(details), "ключи→атомы"}
      ]
      |> Enum.uniq_by(fn {v, _} -> v end)

    for {d, label} <- variants, into: %{} do
      h = :crypto.hash(:sha256, :erlang.term_to_binary(List.to_tuple(hdr ++ [d])))
      {label, Base.encode16(h, case: :lower)}
    end
  end

  # Атомы создаём по имени, а не to_existing_atom: последний зависит от
  # загруженных модулей и молча возвращал строку, из-за чего скрипт
  # объявлял здоровую запись повреждённой. Ключи details — фиксированный
  # словарь кода, не пользовательский ввод.
  defp atomize(map) when is_map(map) do
    Map.new(map, fn {k, v} ->
      key = if is_binary(k), do: String.to_atom(k), else: k
      {key, if(is_map(v), do: atomize(v), else: v)}
    end)
  end

  defp atomize(other), do: other

  defp stored_variants(entry) do
    recalc(f(entry, :seq), f(entry, :prev_hash), f(entry, :event),
      f(entry, :doc_id), f(entry, :actor), f(entry, :details) || %{})
  end

  # ---------- отчёт ----------

  def run(path) do
    raw = File.read!(path)

    data =
      case decode(raw) do
        {:ok, d} ->
          d

        {:error, why} ->
          IO.puts("НЕ РАЗОБРАН JSON: #{path}")
          IO.puts("  #{why}")
          IO.puts("  размер файла: #{byte_size(raw)} б")
          IO.puts("")
          IO.puts("Скорее всего ответ скачан не целиком (обрыв curl/сети),")
          IO.puts("либо сервер отдал HTML-ошибку вместо JSON.")
          IO.puts("Проверьте: tail -c 200 <файл> — там должен быть закрывающий }.")
          System.halt(4)
      end

    chain = Map.get(data, "audit_chain") || []
    mi = Map.get(data, "merkle_integrity") || %{}

    IO.puts("файл:                   #{path}")
    IO.puts("записей в audit_chain:  #{length(chain)}")
    IO.puts("сервер сообщил:         status=#{mi["status"]} blocks=#{mi["blocks"]} legacy=#{mi["legacy_unverifiable_count"]}")

    if chain == [] do
      IO.puts("\nПУСТО: в JSON нет audit_chain. Ответ скачан целиком?")
      System.halt(2)
    end

    deduped = dedupe(chain)
    ordered = normalize(deduped)

    IO.puts("после dedupe:           #{length(deduped)} (дублей отброшено: #{length(chain) - length(deduped)})")

    report_inventory(ordered)
    result = report_linkage(ordered)
    report_recompute(ordered)

    IO.puts("\n=== ИТОГ ===")

    status =
      cond do
        result.fail_index != nil -> "ЦЕПЬ РАЗОРВАНА"
        result.gaps != [] -> "ПРОПУСКИ seq"
        true -> "сцепка цела"
      end

    IO.puts("сцепка:                 #{status}")
    IO.puts("legacy без хеш-полей:   #{result.legacy}")
    IO.puts("записей проверено:      #{result.reached} из #{length(ordered)}")

    cond do
      result.fail_index != nil ->
        show_broken(ordered, result)

      result.gaps != [] ->
        IO.puts("\nПЕРВЫЙ ПРОПУСК: seq=#{hd(result.gaps)} отсутствует.")
        IO.puts("Запись с этим seq не попала в WAL либо потеряна при чтении disk_log.")

      result.legacy > 0 ->
        IO.puts("\nЦепь не повреждена, но в ней #{result.legacy} исторических записей без полей")
        IO.puts("хеш-цепочки. Verifier вернёт :degraded_legacy — это ожидаемо, а не сбой.")

      true ->
        IO.puts("\nСцепка prev_hash непрерывна, seq без дыр, поля на месте.")
        IO.puts("Если сервер при этом отдаёт :corrupted — причина НЕ в разрыве цепи,")
        IO.puts("а в пересчёте хеша. Смотрите блок «ПЕРЕСЧЁТ» выше и раздел о")
        IO.puts("term_to_binary в шапке скрипта.")
    end

    IO.puts("\nWAL не изменялся: скрипт только читает JSON.")
  end

  defp report_inventory(ordered) do
    seqs = Enum.map(ordered, &numeric_seq/1)
    nums = for {:ok, n} <- seqs, do: n
    max = Enum.max(nums, fn -> 0 end)
    gaps = if nums == [], do: [], else: Enum.to_list(1..max) -- nums

    IO.puts("")
    IO.puts("с числовым seq:         #{length(nums)} из #{length(ordered)}")
    IO.puts("уникальных seq:         #{Enum.uniq(nums) |> length()} (максимум #{max})")

    if gaps == [] do
      IO.puts("пропусков seq:          нет")
    else
      IO.puts("ПРОПУСКИ seq:           #{inspect(Enum.take(gaps, 20))}#{if length(gaps) > 20, do: " …"}")
    end

    gaps
  end

  # Сцепка: единственная проверка, не зависящая от порядка атомов.
  defp report_linkage(ordered) do
    IO.puts("\n=== СЦЕПКА (достоверно, от VM не зависит) ===")

    {legacy, reached, fail_index, reason, _prev} =
      Enum.reduce_while(Enum.with_index(ordered), {0, 0, nil, nil, @genesis}, fn {e, i},
                                                                                {n, _r, _f, _w,
                                                                                 expected} ->
        missing = Enum.filter(@required, fn k -> f(e, k) == nil end)

        cond do
          missing != [] ->
            {:cont, {n + 1, i + 1, nil, nil, expected}}

          f(e, :prev_hash) != expected ->
            why =
              "prev_hash=#{short(f(e, :prev_hash))}, ожидался #{short(expected)} " <>
                "(это entry_hash предыдущей записи)."

            {:halt, {n, i + 1, i, why, expected}}

          true ->
            {:cont, {n, i + 1, nil, nil, f(e, :entry_hash)}}
        end
      end)

    total = length(ordered)

    if fail_index == nil do
      IO.puts("  OK    все #{total} записей связаны по prev_hash без разрыва")
    else
      IO.puts("  РАЗРЫВ на индексе #{fail_index} — см. разбор ниже")
    end

    %{
      legacy: legacy,
      reached: reached,
      fail_index: fail_index,
      reason: reason,
      gaps: report_inventory_gaps(ordered)
    }
  end

  defp report_inventory_gaps(ordered) do
    nums = for {:ok, n} <- Enum.map(ordered, &numeric_seq/1), do: n
    max = Enum.max(nums, fn -> 0 end)
    if nums == [], do: [], else: Enum.to_list(1..max) -- nums
  end

  defp report_recompute(ordered) do
    IO.puts("\n=== ПЕРЕСЧЁТ (справочно; зависит от порядка атомов в ВАШЕЙ VM) ===")

    matches =
      Enum.count(ordered, fn e ->
        if Enum.any?(@required, fn k -> f(e, k) == nil end) do
          true
        else
          stored = f(e, :entry_hash)
          Map.values(stored_variants(e)) |> Enum.any?(&(&1 == stored))
        end
      end)

    total = length(ordered)
    IO.puts("  воспроизвелось: #{matches} из #{total}")

    cond do
      matches == total ->
        IO.puts("  все хеши сошлись в этой VM — порядок атомов совпал с писавшим.")
        IO.puts("  Здесь расхождение пересчёта означало бы подмену. Его нет.")

      # Ключевой случай. Если сцепка prev_hash цела, а пересчёт расходится
      # лишь у ЧАСТИ записей — это не подмена: подмена details НЕ рвёт
      # prev_hash (он берётся из прошлой записи), поэтому «сцепка цела»
      # сама по себе подмену не ловит. Но и различие VM бьёт по всем
      # записям сразу с одинаковым составом ключей, а не выборочно.
      matches > 0 ->
        IO.puts("  ВНИМАНИЕ: часть хешей сошлась, часть — нет.")
        IO.puts("  Так бывает, когда у записей РАЗНЫЙ состав ключей details:")
        IO.puts("  для одних порядок атомов совпал, для других нет.")
        IO.puts("  Это ещё не улика подмены — но и не чисто. Смотрите, у каких")
        IO.puts("  именно записей не сошлось, и совпадает ли их набор ключей.")

      true ->
        IO.puts("  ВНИМАНИЕ: ни один хеш не воспроизвёлся.")
        IO.puts("  Скорее всего это ДРУГАЯ VM: term_to_binary(map) зависит от")
        IO.puts("  порядка атомов. Судите по блоку СЦЕПКА.")
    end
  end

  defp show_broken(ordered, result) do
    i = result.fail_index
    e = Enum.at(ordered, i)

    IO.puts("\nПЕРВАЯ РАЗОРВАННАЯ ЗАПИСЬ (индекс #{i}, с нуля):")
    IO.puts("  seq:        #{inspect(f(e, :seq))}")
    IO.puts("  event:      #{inspect(f(e, :event))}")
    IO.puts("  doc_id:     #{inspect(f(e, :doc_id))}")
    IO.puts("  actor:      #{inspect(f(e, :actor))}")
    IO.puts("  prev_hash:  #{inspect(f(e, :prev_hash))}")
    IO.puts("  entry_hash: #{inspect(f(e, :entry_hash))}")
    IO.puts("  details:    #{inspect(f(e, :details), limit: 6)}")

    if i > 0 do
      p = Enum.at(ordered, i - 1)
      IO.puts("  ПРЕДЫДУЩАЯ (индекс #{i - 1}):")
      IO.puts("    seq=#{inspect(f(p, :seq))} event=#{inspect(f(p, :event))}")
      IO.puts("    entry_hash=#{inspect(f(p, :entry_hash))}")
    else
      IO.puts("  Это ПЕРВАЯ запись в файле. Ожидался genesis.")
    end

    if i + 1 < length(ordered) do
      n = Enum.at(ordered, i + 1)
      IO.puts("  СЛЕДУЮЩАЯ (индекс #{i + 1}):")
      IO.puts("    seq=#{inspect(f(n, :seq))} event=#{inspect(f(n, :event))}")
      IO.puts("    prev_hash=#{inspect(f(n, :prev_hash))}")
    end

    IO.puts("\n  ПРИЧИНА: #{result.reason}")

    IO.puts("""
      \n  КАК ЧИТАТЬ:
        * если prev_hash записи[i] РАВЕН entry_hash записи[i-1], а скрипт
          всё равно говорит «ожидался» — моя ошибка, пришлите файл;
        * если не равен и предыдущей записи в файле НЕТ — потеряна запись
          с seq на единицу меньше, WAL читается неполностью;
        * если не равен, а запись есть — в цепь вставлена чужая запись или
          у предыдущей подменён entry_hash.
    """)
  end

  defp decode(raw) do
    cond do
      Code.ensure_loaded?(:json) and function_exported?(:json, :decode, 1) ->
        try do
          {:ok, :json.decode(raw)}
        rescue
          e -> {:error, "stdlib json: #{Exception.message(e)}"}
        end

      Code.ensure_loaded?(Jason) and function_exported?(Jason, :decode, 1) ->
        # apply/3, а не Jason.decode/1: иначе компилятор ругается
        # «Jason is undefined» в голом elixir, где модуля нет.
        case apply(Jason, :decode, [raw]) do
          {:ok, d} -> {:ok, d}
          {:error, e} -> {:error, "Jason: #{inspect(e)}"}
        end

      true ->
        {:error, "нет JSON-декодера: нужен OTP 27+ либо mix run внутри проекта"}
    end
  end
end

Diag.run(List.first(System.argv()) || "export.json")