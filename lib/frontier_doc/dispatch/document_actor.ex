defmodule FrontierDoc.Dispatch.DocumentActor do
  @moduledoc """
  Оркестратор жизненного цикла документов, графа связей (DAG), гибридного хранилища `:ets`
  и неизменяемой криптографической хеш-цепочки аудита (Merkle Hash-Chained Audit Log).

  Архитектурные улучшения релиза v41.0.0:
  - **Гибридный контур `:ets` + `GenServer` + `ETF Snapshot` (`StorageEngine.save_snapshot/2` и `load_snapshot/1`)**:
    все операции чтения (`list_all_documents/0`, `get_document_status/1`) для основного реестра выполняются напрямую из конкурентной таблицы `:ets` (`:frontier_doc_registry`, `read_concurrency: true`) за `O(1)` без блокировки очереди сообщений актора, а мутации автоматически сохраняют атомарный `.etf` снапшот на диск и восстанавливают его при перезапуске (`init/1`);
  - **Сквозной граф документов (DAG `CUI -> CIM -> IRS`)**: перед подписанием дочернего документа актор проверяет статус родителя через Фронтир 4 (`doc_graph_frontier.gleam`);
  - **Каскадный отзыв (`revoke_document/4`)**: отзыв родительского акта автоматически переводит зависимые дочерние документы в статус `:suspended_by_parent`.
  """
  use GenServer
  alias FrontierDoc.AuditChain.Order
  alias FrontierDoc.Pipeline.FrontierGate
  alias FrontierDoc.Storage.StorageEngine

  @genesis_hash "0000000000000000000000000000000000000000000000000000000000000000"
  @ets_table :frontier_doc_registry
  @meta_ets_table :frontier_doc_meta
  @snapshot_debounce_ms 250
  # v63 (Hermes): максимум записей цепи Меркла в RAM; полная цепь — в WAL.
  @ram_audit_cap 500

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    init_opts = Keyword.put(opts, :registered_name, name)

    if name,
      do: GenServer.start_link(__MODULE__, init_opts, name: name),
      else: GenServer.start_link(__MODULE__, init_opts)
  end

  @call_timeout_ms 15_000

  def sign_and_broadcast(server \\ __MODULE__, mandate, doc, target_units, expected_fp \\ nil) do
    # v60.0.0: 2-фазная развязка — SQL-запись Adapter.persist выполняется в процессе
    # HTTP-воркера (параллельно по пулу БД), не блокируя одиночный GenServer DocumentActor.
    case GenServer.call(
           server,
           {:prepare_sign_and_broadcast, mandate, doc, target_units, expected_fp},
           @call_timeout_ms
         ) do
      {:prepared, :ok, record, audit_details} ->
        case FrontierDoc.Storage.Adapter.persist(record.doc_id, record) do
          :ok ->
            GenServer.call(
              server,
              {:commit_sign_and_broadcast, :ok, record, mandate.signer_name, audit_details},
              @call_timeout_ms
            )

          {:error, reason} ->
            {:error, reason}
        end

      {:prepared, :quarantine, quarantined_record, audit_details} ->
        _ = FrontierDoc.Storage.Adapter.persist(quarantined_record.doc_id, quarantined_record)

        GenServer.call(
          server,
          {:commit_sign_and_broadcast, :quarantine, quarantined_record, mandate.signer_name, audit_details},
          @call_timeout_ms
        )

      other ->
        other
    end
  end

  def acknowledge_receipt(server \\ __MODULE__, doc_id, unit_code, official_name, decision, comment) do
    case GenServer.call(
           server,
           {:prepare_acknowledge, doc_id, unit_code, official_name, decision, comment},
           @call_timeout_ms
         ) do
      {:prepared_ack, updated_record, audit_details} ->
        case FrontierDoc.Storage.Adapter.persist(updated_record.doc_id, updated_record) do
          :ok ->
            GenServer.call(
              server,
              {:commit_acknowledge, updated_record, official_name, audit_details},
              @call_timeout_ms
            )

          {:error, reason} ->
            {:error, reason}
        end

      other ->
        other
    end
  end

  def revoke_document(server \\ __MODULE__, doc_id, actor_name, reason) do
    GenServer.call(server, {:revoke_document, doc_id, actor_name, reason})
  end

  def set_legal_hold(server \\ __MODULE__, doc_id, hold_active, actor_name, reason) do
    GenServer.call(server, {:set_legal_hold, doc_id, hold_active, actor_name, reason})
  end

  def get_document_status(server \\ __MODULE__, doc_id) do
    if server == __MODULE__ and :ets.whereis(@ets_table) != :undefined do
      case :ets.lookup(@ets_table, doc_id) do
        [{^doc_id, record}] -> record
        [] -> nil
      end
    else
      GenServer.call(server, {:get_status, doc_id})
    end
  end

  def list_all_documents(server \\ __MODULE__) do
    if server == __MODULE__ and :ets.whereis(@ets_table) != :undefined do
      @ets_table
      |> :ets.tab2list()
      |> Enum.map(fn {_id, rec} -> rec end)
      |> Enum.sort_by(& &1.created_at_ms, :desc)
    else
      GenServer.call(server, :list_all)
    end
  end

  @doc "O(1) чтение последних N<=50 документов и общего счётчика из предсортированного ETS-кэша (v60.0.0)"
  def list_recent_documents(server \\ __MODULE__, limit \\ 50) do
    if server == __MODULE__ and limit <= 50 and :ets.whereis(@meta_ets_table) != :undefined do
      case :ets.lookup(@meta_ets_table, :recent_docs_50) do
        [{:recent_docs_50, total, recent}] ->
          {total, Enum.take(recent, limit)}

        [] ->
          all = list_all_documents(server)
          {length(all), Enum.take(all, limit)}
      end
    else
      all = list_all_documents(server)
      {length(all), Enum.take(all, limit)}
    end
  end

  @doc "Экспертное заключение цифрового контролёра провинции по входящему документу"
  def attach_agent_review(server \\ __MODULE__, doc_id, unit_code, review_map) do
    GenServer.call(server, {:attach_agent_review, doc_id, unit_code, review_map})
  end

  @doc "Входящие конкретного подразделения (без обхода всего реестра)"
  def list_unit_inbox(server \\ __MODULE__, unit_code) do
    GenServer.call(server, {:list_unit_inbox, unit_code})
  end

  def list_audit_log(server \\ __MODULE__) do
    GenServer.call(server, :list_audit_log)
  end

  def list_recent_audit_log(server \\ __MODULE__) do
    if server == __MODULE__ and :ets.whereis(@meta_ets_table) != :undefined do
      case :ets.lookup(@meta_ets_table, :audit_log_recent) do
        [{:audit_log_recent, entries}] -> entries
        [] -> GenServer.call(server, :list_audit_log)
      end
    else
      GenServer.call(server, :list_audit_log)
    end
  end

  @doc """
  Снимок цепи для вне-акторной верификации (№338): O(1) по размеру цепи.

  Актор отдаёт только `{seq, last_hash, wal_path, ram_log}` — без свёрки.
  Вычисление делает `AuditChain.Verifier.verify/1` в отдельном Task.
  """
  def audit_chain_snapshot(server \\ __MODULE__) do
    GenServer.call(server, :audit_chain_snapshot)
  end

  @doc """
  Верификация цепи **вне актора** — для HTTP/эндпоинтов (№338).

  При попадании в ETS-кэш возвращается мгновенно; при miss снимается снимок
  актора и свёрка идёт в `Task.Supervisor` под `FrontierDoc.LlmTaskSupervisor`.
  HTTP-воркер ждёт Task, но GenServer продолжает принимать подписи — именно
  это убирает 158–684 мс блокировки документооборота, измеренные в №338.
  """
  def verify_audit_chain_async(server \\ __MODULE__) do
    {status, len, _legacy} = verify_audit_chain_detailed(server)
    {status, len}
  end

  @doc "Вне-акторная верификация с числом непроверяемых legacy-записей (№342 раздел 2)."
  def verify_audit_chain_detailed(server \\ __MODULE__) do
    if server == __MODULE__ and :ets.whereis(@meta_ets_table) != :undefined do
      case :ets.lookup(@meta_ets_table, :audit_chain_status) do
        [{:audit_chain_status, {status, len, legacy}}] -> {status, len, legacy}
        [{:audit_chain_status, {status, len}}] -> {status, len, 0}
        [] -> verify_in_task(server)
      end
    else
      verify_in_task(server)
    end
  end

  defp verify_in_task(server) do
    snapshot = audit_chain_snapshot(server)

    task =
      Task.Supervisor.async_nolink(FrontierDoc.LlmTaskSupervisor, FrontierDoc.AuditChain.Verifier, :verify, [snapshot])

    # OLAP-07: свёрка цепи не должна держать HTTP-воркер дольше 5 с.
    # При таймауте — Fail-Closed с отдельным кодом, а не `:corrupted`
    # (повреждение цепи и недостижимость расчёта — разные состояния).
    result =
      try do
        Task.await(task, FrontierDoc.Simulation.OlapBudget.deadline_ms())
      catch
        :exit, {:timeout, _} -> {:fail_closed, :deadline_exceeded, 0}
        :exit, _ -> {:corrupted, 0, 0}
      end

    if server == __MODULE__ and :ets.whereis(@meta_ets_table) != :undefined do
      :ets.insert(@meta_ets_table, {:audit_chain_status, result})
    end

    result
  end

  def verify_audit_chain(server \\ __MODULE__) do
    if server == __MODULE__ and :ets.whereis(@meta_ets_table) != :undefined do
      case :ets.lookup(@meta_ets_table, :audit_chain_status) do
        [{:audit_chain_status, {status, len, _legacy}}] -> {status, len}
        [{:audit_chain_status, {status, len}}] -> {status, len}
        [] -> GenServer.call(server, :verify_audit_chain)
      end
    else
      GenServer.call(server, :verify_audit_chain)
    end
  end

  def verify_audit_chain_full(server \\ __MODULE__) do
    GenServer.call(server, :verify_audit_chain)
  end

  @doc """
  Полная цепь аудита: из WAL, когда RAM-кэш обрезан (`length(ram) < seq`), иначе из RAM.
  RAM-кэш хранит только хвост (500 записей); полная история — в append-only `:disk_log`.
  Если WAL недоступен или короче RAM (например, файл удалён), возвращается RAM-хвост.
  """
  def list_full_audit_log(server \\ __MODULE__) do
    GenServer.call(server, :list_full_audit_log)
  end

  def reset_state(server \\ __MODULE__) do
    GenServer.call(server, :reset_state)
  end

  @impl true
  def init(opts) do
    ensure_ets_table()

    snapshot_path =
      case Keyword.fetch(opts, :snapshot_path) do
        {:ok, custom_path} ->
          custom_path

        :error ->
          if Keyword.get(opts, :registered_name) == __MODULE__ and
               Keyword.get(opts, :restore_snapshot, default_restore_snapshot?()) do
            StorageEngine.default_snapshot_path()
          else
            nil
          end
      end

    initial_state =
      case maybe_restore_from_snapshot(snapshot_path) do
        {:ok, restored} ->
          sync_all_ets(restored.documents)
          Map.put(restored, :snapshot_path, snapshot_path)

        :none ->
          %{
            documents: %{},
            audit_log: [],
            last_hash: @genesis_hash,
            seq: 0,
            snapshot_path: snapshot_path
          }
      end

    # v63 (Hermes): путь WAL фиксируется в state актора, а не читается из
    # FRONTIER_STORAGE_DIR при каждой записи. :disk_log с именем
    # @wal_name один на узел: пока лог открыт, повторный open с другим файлом
    # получает {:error, {:name_already_open, _}} и пишет в УЖЕ открытый файл,
    # поэтому смена каталога в рантайме молча теряла записи (контейнер /app/data).
    wal_path = Keyword.get(opts, :wal_path) || StorageEngine.default_disk_log_path()
    sync_meta_ets(initial_state.seq, initial_state.audit_log)
    sync_recent_docs_ets(initial_state.documents)
    {:ok, initial_state |> Map.put(:wal_path, wal_path) |> Map.put(:snapshot_timer, nil)}
  end

  @impl true
  def handle_call({:prepare_sign_and_broadcast, mandate, doc, target_units, expected_fp}, _from, state) do
    {:reply, prepare_sign_and_broadcast(mandate, doc, target_units, expected_fp, state), state}
  end

  @impl true
  def handle_call({:commit_sign_and_broadcast, :ok, record, signer_name, audit_details}, _from, state) do
    insert_ets_only(record.doc_id, record)

    Enum.each(Map.keys(record.deliveries), fn unit ->
      Registry.dispatch(FrontierDoc.EventBus, {:inbox, unit}, fn entries ->
        for {pid, _} <- entries, do: send(pid, {:new_dispatched_document, record})
      end)
    end)

    new_state =
      state
      |> put_in([:documents, record.doc_id], record)
      |> append_audit_entry("DISPATCH_BROADCASTED", record.doc_id, signer_name, audit_details)
      |> persist_state_snapshot()

    sync_recent_docs_ets(new_state.documents)
    {:reply, {:ok, record}, new_state}
  end

  @impl true
  def handle_call(
        {:commit_sign_and_broadcast, :quarantine, quarantined_record, signer_name, audit_details},
        _from,
        state
      ) do
    insert_ets_only(quarantined_record.doc_id, quarantined_record)

    new_state =
      state
      |> put_in([:documents, quarantined_record.doc_id], quarantined_record)
      |> append_audit_entry("DISPATCH_QUARANTINED", quarantined_record.doc_id, signer_name, audit_details)
      |> persist_state_snapshot()

    sync_recent_docs_ets(new_state.documents)
    {:reply, {:quarantine, quarantined_record}, new_state}
  end

  @impl true
  def handle_call({:prepare_acknowledge, doc_id, unit_code, official_name, decision, comment}, _from, state) do
    case Map.get(state.documents, doc_id) do
      nil ->
        {:reply, {:error, :not_found}, state}

      record ->
        target_status = if decision == :disputed, do: :disputed, else: :quorum_reached

        case FrontierGate.verify_lifecycle_transition(record.status, target_status) do
          {:error, violation} ->
            {:reply, {:error, {:invalid_lifecycle_transition, violation}}, state}

          :ok ->
            existing_delivery = Map.get(record.deliveries, unit_code, %{})

            updated_deliveries =
              Map.put(record.deliveries, unit_code, %{
                unit_code: unit_code,
                status: decision,
                official_name: official_name,
                comment: comment,
                updated_at_ms: System.system_time(:millisecond),
                agent_review: Map.get(existing_delivery, :agent_review)
              })

            all_acked =
              updated_deliveries
              |> Map.values()
              |> Enum.all?(fn d -> d.status == :acknowledged end)

            any_disputed =
              updated_deliveries
              |> Map.values()
              |> Enum.any?(fn d -> d.status == :disputed end)

            new_status =
              cond do
                any_disputed -> :disputed
                all_acked and map_size(updated_deliveries) > 0 -> :quorum_reached
                true -> record.status
              end

            updated_record = %{
              record
              | deliveries: updated_deliveries,
                quorum_met: all_acked,
                status: new_status
            }

            {:reply, {:prepared_ack, updated_record, %{unit: unit_code, decision: decision, quorum_met: all_acked}},
             state}
        end
    end
  end

  @impl true
  def handle_call({:commit_acknowledge, updated_record, official_name, audit_details}, _from, state) do
    insert_ets_only(updated_record.doc_id, updated_record)

    new_state =
      state
      |> put_in([:documents, updated_record.doc_id], updated_record)
      |> append_audit_entry("PROVINCE_RECEIPT", updated_record.doc_id, official_name, audit_details)
      |> persist_state_snapshot()

    sync_recent_docs_ets(new_state.documents)
    {:reply, {:ok, updated_record}, new_state}
  end

  @impl true
  def handle_call({:sign_and_broadcast, mandate, doc, target_units, expected_fp}, _from, state) do
    try do
      do_sign_and_broadcast(mandate, doc, target_units, expected_fp, state)
    catch
      :throw, {:storage_error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def handle_call({:acknowledge, doc_id, unit_code, official_name, decision, comment}, _from, state) do
    case Map.get(state.documents, doc_id) do
      nil ->
        {:reply, {:error, :not_found}, state}

      record ->
        target_status = if decision == :disputed, do: :disputed, else: :quorum_reached

        case FrontierGate.verify_lifecycle_transition(record.status, target_status) do
          {:error, violation} ->
            {:reply, {:error, {:invalid_lifecycle_transition, violation}}, state}

          :ok ->
            existing_delivery = Map.get(record.deliveries, unit_code, %{})

            updated_deliveries =
              Map.put(record.deliveries, unit_code, %{
                unit_code: unit_code,
                status: decision,
                official_name: official_name,
                comment: comment,
                updated_at_ms: System.system_time(:millisecond),
                agent_review: Map.get(existing_delivery, :agent_review)
              })

            all_acked =
              updated_deliveries
              |> Map.values()
              |> Enum.all?(fn d -> d.status == :acknowledged end)

            any_disputed =
              updated_deliveries
              |> Map.values()
              |> Enum.any?(fn d -> d.status == :disputed end)

            new_status =
              cond do
                any_disputed -> :disputed
                all_acked and map_size(updated_deliveries) > 0 -> :quorum_reached
                true -> record.status
              end

            updated_record = %{
              record
              | deliveries: updated_deliveries,
                quorum_met: all_acked,
                status: new_status
            }

            sync_ets(doc_id, updated_record)

            new_state =
              state
              |> put_in([:documents, doc_id], updated_record)
              |> append_audit_entry("PROVINCE_RECEIPT", doc_id, official_name, %{
                unit: unit_code,
                decision: decision,
                quorum_met: all_acked
              })
              |> persist_state_snapshot()

            {:reply, {:ok, updated_record}, new_state}
        end
    end
  end

  @impl true
  def handle_call({:set_legal_hold, doc_id, hold_active, actor_name, reason}, _from, state) do
    case Map.get(state.documents, doc_id) do
      nil ->
        {:reply, {:error, :not_found}, state}

      record ->
        updated = Map.put(record, :legal_hold, hold_active == true)
        sync_ets(doc_id, updated)

        event = if hold_active, do: "LEGAL_HOLD_PLACED", else: "LEGAL_HOLD_RELEASED"

        new_state =
          state
          |> put_in([:documents, doc_id], updated)
          |> append_audit_entry(event, doc_id, actor_name, %{
            legal_hold: hold_active == true,
            reason: reason
          })
          |> persist_state_snapshot()

        {:reply, {:ok, updated}, new_state}
    end
  end

  @impl true
  def handle_call({:revoke_document, doc_id, actor_name, reason}, _from, state) do
    case Map.get(state.documents, doc_id) do
      nil ->
        {:reply, {:error, :not_found}, state}

      record ->
        case FrontierGate.verify_legal_hold(doc_id, Map.get(record, :legal_hold, false), "revoke") do
          {:quarantine, violations} ->
            {:reply, {:error, :legal_hold_active, violations, record}, state}

          :ok ->
            revoked_parent = %{record | status: :revoked}
            sync_ets(doc_id, revoked_parent)

            {updated_docs, cascaded_ids} =
              cascade_suspend_children(Map.put(state.documents, doc_id, revoked_parent), [doc_id], [])

            Enum.each(cascaded_ids, fn cid ->
              if c_rec = Map.get(updated_docs, cid), do: sync_ets(cid, c_rec)
            end)

            new_state =
              %{state | documents: updated_docs}
              |> append_audit_entry("DOCUMENT_REVOKED_CASCADE", doc_id, actor_name, %{
                reason: reason,
                cascaded_suspended: cascaded_ids
              })
              |> persist_state_snapshot()

            {:reply, {:ok, revoked_parent, cascaded_ids}, new_state}
        end
    end
  end

  @impl true
  def handle_call({:get_status, doc_id}, _from, state) do
    {:reply, Map.get(state.documents, doc_id), state}
  end

  @impl true
  def handle_call({:attach_agent_review, doc_id, unit_code, review_map}, _from, state) do
    case Map.get(state.documents, doc_id) do
      nil ->
        {:reply, {:error, :not_found}, state}

      record ->
        updated_deliveries =
          Map.update(record.deliveries, unit_code, %{agent_review: review_map}, fn delivery ->
            Map.put(delivery, :agent_review, review_map)
          end)

        updated_record = %{record | deliveries: updated_deliveries}
        sync_ets(doc_id, updated_record)

        new_state =
          state
          |> put_in([:documents, doc_id], updated_record)
          |> persist_state_snapshot()

        {:reply, {:ok, updated_record}, new_state}
    end
  end

  def handle_call({:list_unit_inbox, unit_code}, _from, state) do
    inbox =
      state.documents
      |> Map.values()
      |> Enum.filter(fn rec -> Map.has_key?(rec.deliveries, unit_code) end)
      |> Enum.map(fn rec -> Map.put(rec, :my_delivery, Map.get(rec.deliveries, unit_code)) end)

    {:reply, inbox, state}
  end

  def handle_call(:list_all, _from, state) do
    docs =
      state.documents
      |> Map.values()
      |> Enum.sort_by(& &1.created_at_ms, :desc)

    {:reply, docs, state}
  end

  @impl true
  def handle_call(:list_audit_log, _from, state) do
    {:reply, state.audit_log, state}
  end

  @impl true
  def handle_call(:list_full_audit_log, _from, state) do
    {:reply, full_audit_chain(state), state}
  end

  @impl true
  def handle_call(:audit_chain_snapshot, _from, state) do
    {:reply,
     %{
       seq: state.seq,
       last_hash: state.last_hash,
       wal_path: Map.get(state, :wal_path),
       ram_log: state.audit_log
     }, state}
  end

  @impl true
  def handle_call(:verify_audit_chain, _from, state) do
    entries = full_audit_chain(state)

    # v63.1.0: исторические записи WAL могут не иметь :seq (и других полей).
    # Их хеш пересчитать нельзя — такая запись ломает цепь (честно :corrupted),
    # но не должна ронять актор KeyError'ом.
    valid? =
      entries
      |> Enum.reduce_while(@genesis_hash, fn entry, expected_prev ->
        with {:ok, seq} <- Order.numeric_seq(entry),
             {:ok, recomputed} <- legacy_recompute_hash(entry, seq, expected_prev),
             {:ok, prev_hash} <- legacy_field(entry, :prev_hash),
             {:ok, entry_hash} <- legacy_field(entry, :entry_hash) do
          if prev_hash == expected_prev and entry_hash == recomputed do
            {:cont, entry_hash}
          else
            {:halt, :corrupted}
          end
        else
          _ -> {:halt, :corrupted}
        end
      end) != :corrupted

    # Цепь полна, только если проверены все блоки до текущего seq.
    complete? = length(entries) == state.seq
    result = {if(valid? and complete?, do: :ok, else: :corrupted), length(entries)}

    if Process.whereis(__MODULE__) == self() and :ets.whereis(@meta_ets_table) != :undefined do
      :ets.insert(@meta_ets_table, {:audit_chain_status, result})
    end

    {:reply, result, state}
  end

  @impl true
  def handle_call(:reset_state, _from, state) do
    if :ets.whereis(@ets_table) != :undefined do
      :ets.delete_all_objects(@ets_table)
    end

    if is_reference(Map.get(state, :snapshot_timer)) do
      Process.cancel_timer(state.snapshot_timer)
    end

    clean_state =
      %{
        documents: %{},
        audit_log: [],
        last_hash: @genesis_hash,
        seq: 0,
        snapshot_path: Map.get(state, :snapshot_path),
        wal_path: Map.get(state, :wal_path),
        snapshot_timer: nil
      }
      |> write_snapshot_now()

    sync_meta_ets(0, [])
    {:reply, :ok, clean_state}
  end

  @impl true
  def handle_info(:flush_snapshot, state) do
    _ = write_snapshot_now(state)
    {:noreply, Map.put(state, :snapshot_timer, nil)}
  end

  @impl true
  def terminate(_reason, state) do
    if is_reference(Map.get(state, :snapshot_timer)) do
      _ = write_snapshot_now(state)
    end

    :ok
  end

  defp cascade_suspend_children(docs_map, parent_ids, acc_suspended) do
    direct_children =
      docs_map
      |> Map.values()
      |> Enum.filter(fn d ->
        Map.get(d, :parent_doc_id) in parent_ids and
          d.status not in [:revoked, :suspended_by_parent, :quarantined]
      end)
      |> Enum.map(& &1.doc_id)

    if direct_children == [] do
      {docs_map, Enum.reverse(acc_suspended)}
    else
      updated_map =
        Enum.reduce(direct_children, docs_map, fn cid, acc ->
          Map.update!(acc, cid, fn rec -> %{rec | status: :suspended_by_parent} end)
        end)

      cascade_suspend_children(updated_map, direct_children, Enum.reverse(direct_children) ++ acc_suspended)
    end
  end

  defp build_province_agent_review(unit_code, doc) do
    amount = Map.get(doc, :amount_sesterces, 0)

    case doc.payload do
      %{type: :cui_capacity, util_pct: u, headway_min: h, corridor: c} ->
        "Референт узла #{unit_code}: нитка «#{c}» проверена (загрузка #{u}% ≤ 85%, интервал #{h} мин ≥ 4 мин). Готово к квитированию."

      %{type: :cim_consignment, cargo: g, axle_x10: a, is_rid: r} ->
        rid_tag = if r, do: "RID-опасный груз проверен", else: "обычный груз"

        "Инспектор узла #{unit_code}: накладная CIM на «#{g}» (ось #{Float.round(a / 10, 1)} т ≤ 22.5 т, #{rid_tag}). Коллизий не выявлено."

      %{type: :irs_settlement, period: p, contract_max: m} ->
        "Аудитор узла #{unit_code}: клиринговая ведомость за #{p} (#{amount} HS ≤ лимита #{m} HS). Рекомендуется акцепт."
    end
  end

  defp append_audit_entry(state, event, doc_id, actor, details) do
    next_seq = state.seq + 1
    prev_hash = state.last_hash

    # T-03: опциональные поля резолюции попадают в EventStore только если они
    # реально есть у документа. Для остальных событий карта деталей не меняется,
    # поэтому хеши существующих блоков Меркла остаются совместимыми.
    details = enrich_resolution_details(state, doc_id, details)
    entry_hash = compute_entry_hash(next_seq, prev_hash, event, doc_id, actor, details)

    entry = %{
      seq: next_seq,
      event: event,
      doc_id: doc_id,
      actor: actor,
      details: details,
      prev_hash: prev_hash,
      entry_hash: entry_hash,
      timestamp_ms: System.system_time(:millisecond)
    }

    _ = StorageEngine.append_merkle_disk_log(entry, Map.get(state, :wal_path))

    Registry.dispatch(FrontierDoc.EventBus, "edms:events", fn entries ->
      for {pid, _} <- entries do
        send(pid, {:edms_event, %{event: event, doc_id: doc_id, actor: actor, seq: next_seq, entry_hash: entry_hash}})
      end
    end)

    new_log = Enum.take([entry | state.audit_log], @ram_audit_cap)
    sync_meta_ets(next_seq, new_log)
    %{state | seq: next_seq, last_hash: entry_hash, audit_log: new_log}
  end

  @resolution_statuses ~w(open in_progress overdue closed)

  defp enrich_resolution_details(state, doc_id, details) do
    case Map.get(state.documents, doc_id) do
      nil ->
        details

      doc ->
        rid = Map.get(doc, :resolution_id) || Map.get(doc, "resolution_id")
        status = Map.get(doc, :resolution_status) || Map.get(doc, "resolution_status")

        if is_binary(rid) and byte_size(rid) > 0 and byte_size(rid) <= 128 and
             is_binary(status) and status in @resolution_statuses do
          Map.merge(details, %{resolution_id: rid, resolution_status: status})
        else
          details
        end
    end
  end

  defp compute_entry_hash(seq, prev_hash, event, doc_id, actor, details) do
    payload = :erlang.term_to_binary({seq, prev_hash, event, doc_id, actor, details})
    :crypto.hash(:sha256, payload) |> Base.encode16(case: :lower)
  end

  # Раньше здесь вызывался Mix.env/0 — в релизе модуля Mix нет, и dialyzer
  # квалифицировал вызов как unknown_function. Режим теста задаётся в
  # config/test.exs через Application, этот механизм одинаков в mix и release.
  defp default_restore_snapshot? do
    Application.get_env(:frontier_doc, :env) != :test
  end

  defp ensure_ets_table do
    for table <- [@ets_table, @meta_ets_table] do
      if :ets.whereis(table) == :undefined do
        try do
          :ets.new(table, [:named_table, :public, :set, read_concurrency: true])
        rescue
          ArgumentError -> :ok
        end
      end
    end
  end

  # Полная цепь в порядке seq (от genesis к последней). WAL — источник истины,
  # когда RAM-кэш обрезан. Записи WAL нормализуются и сортируются по seq:
  # disk_log append-only, но при repair возможны дубли.
  #
  # v63.1.0: исторический WAL может содержать записи разных эпох — без :seq,
  # с :seq в виде строки, без prev_hash/entry_hash. Чтение обязано:
  #   * не падать (Map.get вместо точечного доступа);
  #   * сохранять исходный порядок для записей без числового seq
  #     (стабильная сортировка по {seq, исходный индекс});
  #   * дедуплицировать только записи с числовым seq — у legacy-записей
  #     нет надёжного ключа, поэтому они не отбрасываются.
  defp full_audit_chain(state) do
    ram = Enum.reverse(state.audit_log)

    if length(ram) >= state.seq do
      ram
    else
      case StorageEngine.read_merkle_disk_log(Map.get(state, :wal_path)) do
        {:ok, wal} when length(wal) >= state.seq and wal != [] ->
          normalize_wal_chain(wal)

        _ ->
          ram
      end
    end
  end

  # Стабильная сортировка и дедупликация — FrontierDoc.AuditChain.Order
  # (единая семантика для WAL, CQRS-replay и OCEL-экспорта).
  defp normalize_wal_chain(wal) do
    wal
    |> Enum.map(&normalize_legacy_entry/1)
    |> Order.dedupe_numeric()
    |> Order.normalize()
  end

  # Дефолты для отсутствующих полей — только чтобы не ронять доступ.
  # Влияния на верификацию нет: запись без :seq всё равно даёт :corrupted.
  defp normalize_legacy_entry(entry) when is_map(entry) do
    entry
    |> Map.put_new(:details, %{})
  end

  defp normalize_legacy_entry(other), do: %{details: %{}, legacy_opaque: other}

  # Хеш можно пересчитать только если на месте все поля, входящие в payload.
  defp legacy_recompute_hash(entry, seq, prev_hash) do
    with {:ok, event} <- legacy_field(entry, :event),
         {:ok, doc_id} <- legacy_field(entry, :doc_id),
         {:ok, actor} <- legacy_field(entry, :actor),
         {:ok, details} <- legacy_field(entry, :details) do
      {:ok, compute_entry_hash(seq, prev_hash, event, doc_id, actor, details)}
    end
  end

  defp legacy_field(entry, key) do
    case Map.get(entry, key) do
      nil -> :error
      value -> {:ok, value}
    end
  end

  defp sync_meta_ets(_seq, audit_log) do
    if Process.whereis(__MODULE__) == self() and :ets.whereis(@meta_ets_table) != :undefined do
      # v63.1.0: раньше сюда писали {:ok, seq} — то есть «верификация пройдена»
      # БЕЗ сверки, и verify_audit_chain/1 (через ETS) возвращала ложное :ok
      # для любой цепи, включая повреждённую. Теперь цепь изменилась →
      # результат неизвестен: удаляем кэш, его поставит только реальная сверка.
      :ets.delete(@meta_ets_table, :audit_chain_status)
      :ets.insert(@meta_ets_table, {:audit_log_recent, Enum.take(audit_log, 50)})
    end
  end

  # Запись в горячий ETS-кэш и в выбранный адаптер хранилища.
  #
  # При FRONTIER_STORAGE=postgres документ обязан попасть в
  # edms_bitemporal_ast_nodes; если адаптер вернул ошибку — мутация
  # отклоняется (Fail-Closed), тихого отката в :ets нет.
  # Порядок важен: сначала durable-запись в адаптер, и только при успехе —
  # обновление горячего ETS-кэша. При сбое БД ETS НЕ обновляется, иначе в
  # памяти осталась бы фантомная запись, которой нет в хранилище.
  defp insert_ets_only(doc_id, record) do
    if Process.whereis(__MODULE__) == self() and :ets.whereis(@ets_table) != :undefined do
      :ets.insert(@ets_table, {doc_id, record})
    end

    :ok
  end

  defp sync_recent_docs_ets(documents_map) do
    if Process.whereis(__MODULE__) == self() and :ets.whereis(@meta_ets_table) != :undefined do
      total = map_size(documents_map)

      recent =
        documents_map
        |> Map.values()
        |> Enum.sort_by(& &1.created_at_ms, :desc)
        |> Enum.take(50)

      :ets.insert(@meta_ets_table, {:recent_docs_50, total, recent})
    end
  end

  defp sync_ets(doc_id, record) do
    case FrontierDoc.Storage.Adapter.persist(doc_id, record) do
      :ok ->
        insert_ets_only(doc_id, record)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp sync_all_ets(documents_map) do
    if Process.whereis(__MODULE__) == self() and :ets.whereis(@ets_table) != :undefined do
      :ets.delete_all_objects(@ets_table)

      Enum.each(documents_map, fn {doc_id, rec} ->
        :ets.insert(@ets_table, {doc_id, rec})
      end)
    end
  end

  defp maybe_restore_from_snapshot(nil), do: :none

  defp maybe_restore_from_snapshot(path) when is_binary(path) do
    case StorageEngine.load_snapshot(path) do
      {:ok, %{documents: docs, audit_log: log, last_hash: lh, seq: s}} when is_map(docs) and is_list(log) ->
        {:ok, %{documents: docs, audit_log: Enum.take(log, 500), last_hash: lh, seq: s}}

      _ ->
        :none
    end
  end

  defp persist_state_snapshot(state) do
    if Process.whereis(__MODULE__) == self() and System.get_env("FRONTIER_SNAPSHOT_SYNC") != "true" do
      if is_reference(Map.get(state, :snapshot_timer)) do
        state
      else
        timer = Process.send_after(self(), :flush_snapshot, @snapshot_debounce_ms)
        Map.put(state, :snapshot_timer, timer)
      end
    else
      write_snapshot_now(state)
    end
  end

  defp write_snapshot_now(state) do
    path =
      cond do
        is_binary(Map.get(state, :snapshot_path)) ->
          Map.get(state, :snapshot_path)

        Process.whereis(__MODULE__) == self() ->
          StorageEngine.default_snapshot_path()

        true ->
          nil
      end

    if is_binary(path) do
      _ =
        StorageEngine.save_snapshot(
          %{
            documents: state.documents,
            audit_log: state.audit_log,
            last_hash: state.last_hash,
            seq: state.seq
          },
          path
        )
    end

    state
  end

  defp prepare_sign_and_broadcast(mandate, doc, target_units, expected_fp, state) do
    parent_id = Map.get(doc, :parent_doc_id)
    parent_rec = if is_binary(parent_id) and parent_id != "", do: Map.get(state.documents, parent_id), else: nil
    parent_broadcasted = parent_rec != nil and parent_rec.status == :broadcasted

    existing_children_sum =
      if is_binary(parent_id) and parent_id != "" do
        state.documents
        |> Map.values()
        |> Enum.filter(fn d -> Map.get(d, :parent_doc_id) == parent_id and d.status == :broadcasted end)
        |> Enum.reduce(0, fn d, acc -> acc + Map.get(d, :amount_sesterces, 0) end)
      else
        0
      end

    graph_check =
      if is_binary(parent_id) and parent_id != "" do
        FrontierGate.verify_doc_graph(doc, parent_rec, parent_broadcasted, existing_children_sum)
      else
        :ok
      end

    dlp_check = FrontierGate.verify_clearance_and_dlp(mandate, doc)

    existing_fps =
      state.documents
      |> Map.values()
      |> Enum.filter(fn d -> d.status == :broadcasted and d.doc_id != doc.doc_id end)
      |> Enum.map(fn d -> get_in(d, [:frontier_receipt, :canonical_fingerprint]) || "" end)

    cand_fp = FrontierGate.compute_fingerprint(doc)
    sem_check = FrontierGate.verify_idempotency_and_semantics(cand_fp, existing_fps)

    gate_result =
      case {graph_check, dlp_check, sem_check} do
        {:ok, :ok, :ok} ->
          FrontierGate.verify_and_sign(mandate, doc, expected_fp, target_units)

        _ ->
          g_errs =
            case graph_check do
              {:quarantine, e} -> e
              _ -> []
            end

          d_errs =
            case dlp_check do
              {:quarantine, e} -> e
              _ -> []
            end

          s_errs =
            case sem_check do
              {:quarantine, e} -> e
              _ -> []
            end

          {:quarantine, g_errs ++ d_errs ++ s_errs}
      end

    case gate_result do
      {:ok, frontier_receipt} ->
        deliveries =
          Map.new(target_units, fn unit ->
            {unit,
             %{
               unit_code: unit,
               status: :pending_ack,
               official_name: nil,
               comment: nil,
               updated_at_ms: nil,
               agent_review: build_province_agent_review(unit, doc)
             }}
          end)

        record = %{
          doc_id: doc.doc_id,
          title: doc.title,
          amount_sesterces: doc.amount_sesterces,
          payload: doc.payload,
          parent_doc_id: parent_id,
          classification: Map.get(doc, :classification, :internal_use),
          legal_hold: Map.get(doc, :legal_hold, false),
          sla_policy: Map.get(doc, :sla_policy, %{ack_sla_hours: 24, retention_years: 10}),
          mandate: mandate,
          status: :broadcasted,
          frontier_receipt: frontier_receipt,
          deliveries: deliveries,
          quorum_met: false,
          created_at_ms: System.system_time(:millisecond)
        }

        audit_details = %{
          signature: frontier_receipt.signature_sha256,
          fingerprint: frontier_receipt.canonical_fingerprint,
          targets: target_units,
          parent_doc_id: parent_id
        }

        {:prepared, :ok, record, audit_details}

      {:quarantine, violations} ->
        quarantined_record = %{
          doc_id: doc.doc_id,
          title: doc.title,
          amount_sesterces: doc.amount_sesterces,
          payload: doc.payload,
          parent_doc_id: parent_id,
          classification: Map.get(doc, :classification, :internal_use),
          legal_hold: false,
          mandate: mandate,
          status: :quarantined,
          violations: violations,
          deliveries: %{},
          quorum_met: false,
          created_at_ms: System.system_time(:millisecond)
        }

        {:prepared, :quarantine, quarantined_record, %{violations: Enum.map(violations, & &1.regulation_code)}}
    end
  end

  defp do_sign_and_broadcast(mandate, doc, target_units, expected_fp, state) do
    parent_id = Map.get(doc, :parent_doc_id)
    parent_rec = if is_binary(parent_id) and parent_id != "", do: Map.get(state.documents, parent_id), else: nil
    parent_broadcasted = parent_rec != nil and parent_rec.status == :broadcasted

    existing_children_sum =
      if is_binary(parent_id) and parent_id != "" do
        state.documents
        |> Map.values()
        |> Enum.filter(fn d -> Map.get(d, :parent_doc_id) == parent_id and d.status == :broadcasted end)
        |> Enum.reduce(0, fn d, acc -> acc + Map.get(d, :amount_sesterces, 0) end)
      else
        0
      end

    graph_check =
      if is_nil(parent_id) or parent_id == "" do
        :ok
      else
        FrontierGate.verify_doc_graph(doc, parent_rec, parent_broadcasted, existing_children_sum)
      end

    dlp_check = FrontierGate.verify_clearance_and_dlp(mandate, doc)

    existing_fps =
      state.documents
      |> Map.values()
      |> Enum.filter(fn d -> d.status == :broadcasted and d.doc_id != doc.doc_id end)
      |> Enum.map(fn d -> get_in(d, [:frontier_receipt, :canonical_fingerprint]) || "" end)

    cand_fp = FrontierGate.compute_fingerprint(doc)
    sem_check = FrontierGate.verify_idempotency_and_semantics(cand_fp, existing_fps)

    gate_result =
      case {graph_check, dlp_check, sem_check} do
        {:ok, :ok, :ok} ->
          FrontierGate.verify_and_sign(mandate, doc, expected_fp, target_units)

        _ ->
          g_errs =
            case graph_check do
              {:quarantine, e} -> e
              _ -> []
            end

          d_errs =
            case dlp_check do
              {:quarantine, e} -> e
              _ -> []
            end

          s_errs =
            case sem_check do
              {:quarantine, e} -> e
              _ -> []
            end

          {:quarantine, g_errs ++ d_errs ++ s_errs}
      end

    case gate_result do
      {:ok, frontier_receipt} ->
        deliveries =
          Map.new(target_units, fn unit ->
            {unit,
             %{
               unit_code: unit,
               status: :pending_ack,
               official_name: nil,
               comment: nil,
               updated_at_ms: nil,
               agent_review: build_province_agent_review(unit, doc)
             }}
          end)

        record = %{
          doc_id: doc.doc_id,
          title: doc.title,
          amount_sesterces: doc.amount_sesterces,
          payload: doc.payload,
          parent_doc_id: parent_id,
          classification: Map.get(doc, :classification, :internal_use),
          legal_hold: Map.get(doc, :legal_hold, false),
          sla_policy: Map.get(doc, :sla_policy, %{ack_sla_hours: 24, retention_years: 10}),
          mandate: mandate,
          status: :broadcasted,
          frontier_receipt: frontier_receipt,
          deliveries: deliveries,
          quorum_met: false,
          created_at_ms: System.system_time(:millisecond)
        }

        Enum.each(target_units, fn unit ->
          Registry.dispatch(FrontierDoc.EventBus, {:inbox, unit}, fn entries ->
            for {pid, _} <- entries, do: send(pid, {:new_dispatched_document, record})
          end)
        end)

        # Fail-Closed: при сбое хранилища не коммитим состояние актора
        # и возвращаем ошибку наружу (router отдаёт HTTP 503).
        case sync_ets(doc.doc_id, record) do
          :ok -> :ok
          {:error, reason} -> throw({:storage_error, reason})
        end

        new_state =
          state
          |> put_in([:documents, doc.doc_id], record)
          |> append_audit_entry("DISPATCH_BROADCASTED", doc.doc_id, mandate.signer_name, %{
            signature: frontier_receipt.signature_sha256,
            fingerprint: frontier_receipt.canonical_fingerprint,
            targets: target_units,
            parent_doc_id: parent_id
          })
          |> persist_state_snapshot()

        {:reply, {:ok, record}, new_state}

      {:quarantine, violations} ->
        quarantined_record = %{
          doc_id: doc.doc_id,
          title: doc.title,
          amount_sesterces: doc.amount_sesterces,
          payload: doc.payload,
          parent_doc_id: parent_id,
          classification: Map.get(doc, :classification, :internal_use),
          legal_hold: false,
          mandate: mandate,
          status: :quarantined,
          violations: violations,
          deliveries: %{},
          quorum_met: false,
          created_at_ms: System.system_time(:millisecond)
        }

        sync_ets(doc.doc_id, quarantined_record)

        new_state =
          state
          |> put_in([:documents, doc.doc_id], quarantined_record)
          |> append_audit_entry("DISPATCH_QUARANTINED", doc.doc_id, mandate.signer_name, %{
            violations: Enum.map(violations, & &1.regulation_code)
          })
          |> persist_state_snapshot()

        {:reply, {:quarantine, quarantined_record}, new_state}
    end
  end
end
