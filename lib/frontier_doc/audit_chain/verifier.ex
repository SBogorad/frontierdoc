defmodule FrontierDoc.AuditChain.Verifier do
  @moduledoc """
  v63.2.0 (№338, №342): чистая свёрка Мерkle-цепи **вне GenServer актора**.

  Раньше `verify_audit_chain` делал полный проход по цепи внутри
  `DocumentActor` (измерено: 20k записей ~158 мс, 100k ~684 мс). Пока шла
  свёрка, весь документооборот стоял за одним актором. Здесь тот же код
  вынесен в отдельный `Task`: актор отдаёт только снимок `{seq, last_hash,
  wal_path, ram_log}`, а вычисление идёт в HTTP-воркере.

  Ничего не пишет и не меняет состояние: `verify/1` — чистая функция.
  Кэш результата и его инвалидацию по мутации ведёт `DocumentActor`.

  ## Два формата хеша (v66.3.1, отчёт №709)

  Новые записи несут `chain_format: 2` и проверяются строго каноническим
  хешем (`FrontierDoc.AuditChain.HashFormat.hash/6`): он переносим между VM,
  потому что не зависит от таблицы атомов.

  Записи без `chain_format` — формат 1: `sha256(term_to_binary/1)` от
  6-кортежа. Их хеш зависел от порядка ключей `details` в писавшей VM, поэтому
  сначала пробуется строгий пересчёт (сходится, если порядок атомов совпал), а
  при расхождении — доказательство перебором порядков ключей. Запись,
  целостность которой доказана перебором, считается проверенной, а не
  деградированной: `map` неупорядочен, набор полей тот же, проверка не
  ослабляется — просто учитывается сериализация.
  """

  alias FrontierDoc.AuditChain.HashFormat
  alias FrontierDoc.AuditChain.Order
  alias FrontierDoc.Storage.StorageEngine

  @genesis_hash "0000000000000000000000000000000000000000000000000000000000000000"

  @required_fields [:event, :doc_id, :actor, :details, :prev_hash, :entry_hash]

  @typedoc """
  Вердикт по одной записи.

  * `:match` — хеш сошёлся по правилу своего формата;
  * `:match_legacy_keyorder` — формат 1, хеш сошёлся при некотором порядке
    ключей `details` (данные целы, различалась сериализация);
  * `:mismatch` — ни одно правило не дало stored-хеш (подмена или другая форма);
  * `:unsupported` — формат 1 с вложенной map или > 7 ключей: перебор не
    выполняется, честно «не проверено»;
  * `:legacy` — запись без полей цепи (историческая).
  """
  @type verdict :: :match | :match_legacy_keyorder | :mismatch | :unsupported

  @doc """
  Сворачивает цепь из снимка актора и возвращает `{status, blocks, unverifiable}`.

  `status`:
    * `:ok` — все `seq` от 1 до `seq` проверены, разрывов нет;
    * `:degraded_legacy` — цепь не разорвана, но есть записи, которые нельзя
      проверить: исторические без полей цепи или формат 1, не покрытый
      перебором ключей (`:unsupported`); решение «Эгиды» №342 раздел 2;
    * `:corrupted` — повреждена запись **с** `:seq`.

  Третий элемент — сколько записей не удалось проверить (исторические без
  полей цепи плюс `:unsupported`), параметр прозрачности №342 раздел 2.
  Записи, проверенные перебором порядков ключей, сюда не входят: их
  целостность доказана, деградацией это не является.
  """
  @spec verify(map()) :: {:ok | :degraded_legacy | :corrupted, non_neg_integer(), non_neg_integer()}
  def verify(%{seq: seq, ram_log: ram, wal_path: wal_path}) do
    entries = choose_chain(seq, ram, wal_path)

    # Один проход по хешам: classify_entry считает вердикт ровно один раз,
    # иначе перебор порядков ключей шёл бы повторно на каждом шаге.
    annotated = Enum.map(entries, &{&1, classify_entry(&1)})

    # №375: из длины цепи вычитаются только legacy БЕЗ :seq — они не занимают
    # номер в счётчике актора. Legacy с :seq (№342) номер занял и не вычитается.
    # Иначе 1 legacy + 3521 новых даёт 3522 != 3521 и ложное :corrupted
    # вместо честного :degraded_legacy.
    unsequenced_legacy_count =
      Enum.count(annotated, fn {entry, class} ->
        class == :legacy and Map.get(entry, :seq) == nil
      end)

    # Не проверено = исторические записи (любые) + формат 1, не покрытый
    # перебором порядков ключей. Записи, доказанные перебором, сюда не входят.
    unverifiable_total =
      Enum.count(annotated, fn {_entry, class} -> class == :legacy end) +
        Enum.count(annotated, fn {_entry, class} ->
          match?({:sequenced, _, _, _, :unsupported}, class)
        end)

    valid? = fold(annotated)
    sequenced_count = length(entries) - unsequenced_legacy_count
    complete? = sequenced_count == seq

    status =
      cond do
        not valid? or not complete? -> :corrupted
        unverifiable_total > 0 -> :degraded_legacy
        true -> :ok
      end

    {status, length(entries), unverifiable_total}
  end

  def verify(_), do: {:corrupted, 0, 0}

  @doc """
  Классификация одной записи без свёртки — для экспорта, аудита и тестов.

  Возвращает `:legacy`, `:corrupted` или
  `{:sequenced, seq, prev_hash, entry_hash, verdict}`.

  Отсутствие любого поля хеш-цепочки — это `:legacy`: запись нельзя проверить,
  но и утверждать подмену нельзя (§342 раздел 2). `:corrupted` означает
  доказанное расхождение у записи, у которой все поля на месте.
  """
  @spec classify_entry(term()) :: :legacy | :corrupted | {:sequenced, integer(), term(), term(), verdict()}
  def classify_entry(entry) when is_map(entry) do
    # Историческая запись отличается от повреждённой ОТСУТСТВИЕМ полей, а не
    # неверным значением. Отсутствие любого поля хеш-цепочки => legacy.
    if Enum.any?(@required_fields, &(Map.get(entry, &1) == nil)) do
      :legacy
    else
      case Order.numeric_seq(entry) do
        {:ok, seq} ->
          prev_hash = Map.get(entry, :prev_hash)
          entry_hash = Map.get(entry, :entry_hash)

          {:sequenced, seq, prev_hash, entry_hash, entry_verdict(entry, seq, prev_hash, entry_hash)}

        _ ->
          :corrupted
      end
    end
  end

  def classify_entry(_), do: :corrupted

  # RAM полон (length >= seq) — источник RAM, WAL не читаем вообще.
  # Иначе читаем WAL: он источник полной цепи.
  defp choose_chain(seq, ram, wal_path) do
    # НЕ реверсируем вручную: Order.normalize/1 сам определяет направление
    # (строго убывающие seq => newest-first) и реверсирует один раз.
    ram = ram || []

    if length(ram) >= seq do
      Order.normalize(ram)
    else
      case StorageEngine.read_merkle_disk_log(wal_path) do
        {:ok, wal} when wal != [] ->
          wal
          |> Enum.map(&Map.put_new(&1, :details, %{}))
          |> Order.dedupe_numeric()
          |> Order.normalize()

        _ ->
          Order.normalize(ram)
      end
    end
  end

  defp fold(annotated) do
    # №420: legacy внутри цепи не разрывает sequenced-подцепь. Состояние:
    # {expected_prev, expected_seq, desync?, valid?}. desync? включается после
    # legacy — следующая sequenced-запись становится якорем.
    annotated
    |> Enum.reduce_while(
      {@genesis_hash, 1, false},
      fn {_entry, class}, {expected_prev, expected_seq, desync?} ->
        case class do
          {:sequenced, seq, prev_hash, entry_hash, verdict} ->
            continuous_seq? = seq == expected_seq
            # Обычный путь: prev_hash должен совпадать с ожидаемым.
            # После legacy связи нет по определению — якорь не проверяем,
            # но seq остаётся обязательным (иначе подмена номера пройдёт).
            prev_ok? = if desync?, do: true, else: prev_hash == expected_prev

            if continuous_seq? and prev_ok? and verdict != :mismatch do
              {:cont, {entry_hash, seq + 1, false}}
            else
              {:halt, false}
            end

          :legacy ->
            # Историческая запись: хеш пересчитать нельзя. Она не ломает цепь,
            # но помечает её как degradation и требует пересинхронизации
            # по следующей sequenced-записи (№420).
            {:cont, {expected_prev, expected_seq, true}}

          :corrupted ->
            {:halt, false}
        end
      end
    )
    |> case do
      false -> false
      {_entry_hash, _seq, _desync?} -> true
    end
  end

  defp entry_verdict(entry, seq, prev_hash, stored) do
    event = Map.get(entry, :event)
    doc_id = Map.get(entry, :doc_id)
    actor = Map.get(entry, :actor)
    details = Map.get(entry, :details)

    if entry_format(entry) == 2 do
      if HashFormat.hash(seq, prev_hash, event, doc_id, actor, details) == stored,
        do: :match,
        else: :mismatch
    else
      legacy_verdict(seq, prev_hash, event, doc_id, actor, details, stored)
    end
  end

  defp legacy_verdict(seq, prev_hash, event, doc_id, actor, details, stored) do
    if HashFormat.legacy_hash(seq, prev_hash, event, doc_id, actor, details) == stored do
      :match
    else
      case HashFormat.legacy_keyorder_match(seq, prev_hash, event, doc_id, actor, details, stored) do
        {:ok, _order} -> :match_legacy_keyorder
        :no -> :mismatch
        :unsupported -> :unsupported
      end
    end
  end

  defp entry_format(entry) do
    case Map.get(entry, :chain_format) do
      2 -> 2
      "2" -> 2
      _ -> 1
    end
  end
end
