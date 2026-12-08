defmodule FrontierDoc.Messages do
  @moduledoc """
  Серверный обмен сообщениями/документами между двумя живыми участниками (0.1.0).

  Хранение: ETS (named table `FrontierDoc.Messages`) + GenServer, который
  синхронно присваивает последовательный id, версию и HLC-метку, рассылает
  ` {:frontier_doc_message, event}` подписчикам (лёгкий live-канал для
  `/api/events/stream`) и ведёт счётчик `since` для опроса.

  Контракт сообщения `frontierdoc_message_v1` (строго):
    id, from, to, subject, body, attachments, status, created_at, updated_at,
    reply_to, ack_at, version.

  Никаких новых зависимостей: ETS + GenServer + Jason из проекта.
  """

  use GenServer

  @table :frontier_doc_messages_store
  @event :frontier_doc_message
  @known_statuses ["sent", "delivered", "replied", "acked"]

  @doc "Запуск под приложением."
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    ensure_table()
    {:ok, %{seq: next_seq(), subscribers: MapSet.new()}}
  end

  @doc "Отправить сообщение: from → to. Возвращает полную запись."
  def send_message(from, to, subject, body, opts \\ [])
      when is_binary(from) and is_binary(to) and is_binary(subject) and is_binary(body) do
    call({:send, from, to, subject, body, opts})
  end

  @doc "Входящие/исходящие участника; since — только изменения после seq."
  def inbox(participant, opts \\ []) when is_binary(participant) do
    call({:inbox, participant, opts})
  end

  @doc "Подтвердить / ответить: status = delivered | replied | acked."
  def ack(id, participant, status, reply_body \\ nil)
      when is_binary(id) and is_binary(participant) and is_binary(status) do
    call({:ack, id, participant, status, reply_body})
  end

  @doc "Подписка на live-события (для SSE); событие приходит в process mailbox."
  def subscribe(pid \\ self()) when is_pid(pid), do: call({:subscribe, pid})
  def unsubscribe(pid \\ self()) when is_pid(pid), do: call({:unsubscribe, pid})

  @doc "Монотонный счётчик изменений для опроса `?since=`."
  def cursor, do: call(:cursor)

  @doc "Список допустимых статусов."
  def known_statuses, do: @known_statuses

  defp call(req), do: GenServer.call(__MODULE__, req, 10_000)

  @impl true
  def handle_call(:cursor, _from, state), do: {:reply, state.seq, state}

  def handle_call({:subscribe, pid}, _from, state) do
    {:reply, :ok, %{state | subscribers: MapSet.put(state.subscribers, pid)}}
  end

  def handle_call({:unsubscribe, pid}, _from, state) do
    {:reply, :ok, %{state | subscribers: MapSet.delete(state.subscribers, pid)}}
  end

  def handle_call({:send, from, to, subject, body, opts}, _from, state) do
    now = DateTime.utc_now() |> DateTime.truncate(:millisecond) |> DateTime.to_iso8601()
    seq = state.seq + 1
    suffix = :crypto.strong_rand_bytes(4) |> Base.encode16(case: :lower)
    id = "msg-" <> Integer.to_string(seq) <> "-" <> suffix

    record = %{
      "id" => id,
      "from" => from,
      "to" => to,
      "subject" => subject,
      "body" => body,
      "attachments" => Keyword.get(opts, :attachments, []),
      "status" => "sent",
      "created_at" => now,
      "updated_at" => now,
      "reply_to" => nil,
      "ack_at" => nil,
      "version" => seq,
      "seq" => seq
    }

    :ets.insert(@table, {id, record, seq})
    notify(state.subscribers, %{type: "message_sent", id: id, seq: seq, from: from, to: to})
    {:reply, {:ok, public(record)}, %{state | seq: seq}}
  end

  def handle_call({:inbox, participant, opts}, _from, state) do
    since = Keyword.get(opts, :since, 0)
    direction = Keyword.get(opts, :direction, "all")

    records =
      :ets.select(@table, [{{:_, :"$1", :"$2"}, [], [{{:"$2", :"$1"}}]}])

    records =
      Enum.filter(records, fn {_seq, r} ->
        in_scope?(r, participant, direction) and Map.get(r, "seq", 0) > since
      end)

    records = Enum.sort_by(records, fn {seq, _} -> seq end)

    {:reply,
     {:ok,
      %{
        participant: participant,
        since: since,
        cursor: state.seq,
        messages: Enum.map(records, fn {_, r} -> public(r) end)
      }}, state}
  end

  def handle_call({:ack, id, participant, status, reply_body}, _from, state) do
    result =
      case :ets.lookup(@table, id) do
        [{^id, record, _seq}] when status in @known_statuses ->
          authorized = record["from"] == participant or record["to"] == participant
          reply_target = if record["to"] == participant, do: record["from"], else: record["to"]

          updated =
            record
            |> Map.put("status", status)
            |> Map.put("ack_at", DateTime.utc_now() |> DateTime.truncate(:millisecond) |> DateTime.to_iso8601())
            |> Map.put("reply_to", if(is_binary(reply_body), do: id, else: nil))
            |> Map.put("version", state.seq + 1)
            |> Map.put("seq", state.seq + 1)

          if authorized do
            :ets.insert(@table, {id, updated, updated["seq"]})

            notify(state.subscribers, %{
              type: "message_ack",
              id: id,
              seq: updated["seq"],
              status: status,
              from: participant,
              to: reply_target
            })

            {:ok, public(updated)}
          else
            {:error, :not_participant}
          end

        [_] ->
          {:error, :invalid_status}

        [] ->
          {:error, :not_found}
      end

    seq = if match?({:ok, _}, result), do: state.seq + 1, else: state.seq
    {:reply, result, %{state | seq: seq}}
  end

  defp in_scope?(r, participant, "in"), do: r["to"] == participant
  defp in_scope?(r, participant, "out"), do: r["from"] == participant
  defp in_scope?(r, participant, _), do: r["to"] == participant or r["from"] == participant

  defp notify(subscribers, event) do
    Enum.each(subscribers, fn pid ->
      if Process.alive?(pid), do: send(pid, {@event, event})
    end)
  end

  defp public(record), do: Map.delete(record, "seq")

  defp ensure_table do
    case :ets.whereis(@table) do
      :undefined -> :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
      _ -> :ok
    end
  rescue
    ArgumentError -> :ok
  end

  defp next_seq do
    case :ets.whereis(@table) do
      :undefined -> 0
      _ -> :ets.select(@table, [{{:_, :_, :"$1"}, [], [:"$1"]}]) |> Enum.max(fn -> 0 end)
    end
  rescue
    _ -> 0
  end
end
