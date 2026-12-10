defmodule FrontierDoc.Web.Handlers.Messages do
  @moduledoc """
  HTTP-обмен сообщениями между двумя живыми участниками (0.1.0).

  SEC-MSG-01/02 (2026-12-10): `from`, `actor` и `participant` выводятся
  ИСКЛЮЧИТЕЛЬНО из server-side identity токена (`authenticated_subject`).
  Поля тела, query `participant` и заголовок `x-participant` never не являются
  источником полномочий: если они заданы, они лишь сверяются с claim и при
  расхождении дают 403 `actor_mismatch`. Токен без participant-claim не может
  отправлять, читать и подтверждать сообщения (403 `participant_unmapped`).
  """

  import Plug.Conn
  import FrontierDoc.Web.RouterHelpers

  alias FrontierDoc.Messages

  @doc "POST /api/messages/send"
  def send(conn) do
    params = body_params(conn)

    with {:ok, actor} <- authenticated_participant(conn),
         :ok <- check_claim(params, "from", actor),
         :ok <- check_participant_header(conn, actor),
         {:ok, to} <- fetch_string(params, "to"),
         {:ok, subject} <- fetch_string(params, "subject"),
         {:ok, body} <- fetch_string(params, "body"),
         {:ok, message} <- Messages.send_message(actor, to, subject, body, attachments: attachments(params)) do
      json_resp(conn, 201, %{message: message})
    else
      {:error, :missing, field} -> json_resp(conn, 422, %{error: "missing_field", field: field})
      {:error, :participant_unmapped} -> json_resp(conn, 403, %{error: "participant_unmapped"})
      {:error, :actor_mismatch} -> json_resp(conn, 403, %{error: "actor_mismatch"})
      {:error, reason} -> json_resp(conn, 422, %{error: inspect(reason)})
    end
  end

  @doc "GET /api/messages/inbox"
  def inbox(conn) do
    conn = fetch_query_params(conn)

    with {:ok, participant} <- authenticated_participant(conn),
         :ok <- check_query_participant(conn, participant) do
      opts = [
        direction: Map.get(conn.query_params, "direction", "all"),
        since: parse_int(Map.get(conn.query_params, "since", "0"))
      ]

      case Messages.inbox(participant, opts) do
        {:ok, result} -> json_resp(conn, 200, result)
        {:error, reason} -> json_resp(conn, 422, %{error: inspect(reason)})
      end
    else
      {:error, :participant_unmapped} -> json_resp(conn, 403, %{error: "participant_unmapped"})
      {:error, :actor_mismatch} -> json_resp(conn, 403, %{error: "actor_mismatch"})
    end
  end

  @doc "POST /api/messages/:id/ack"
  def ack(conn) do
    conn = fetch_query_params(conn)
    id = conn.path_params["id"]
    params = body_params(conn)
    status = Map.get(params, "status") || conn.query_params["status"] || "delivered"

    with {:ok, actor} <- authenticated_participant(conn),
         :ok <- check_claim(params, "actor", actor),
         :ok <- check_participant_header(conn, actor),
         {:ok, updated} <- Messages.ack(id, actor, to_string(status), Map.get(params, "reply")) do
      json_resp(conn, 200, %{message: updated})
    else
      {:error, :participant_unmapped} -> json_resp(conn, 403, %{error: "participant_unmapped"})
      {:error, :actor_mismatch} -> json_resp(conn, 403, %{error: "actor_mismatch"})
      {:error, reason} -> json_resp(conn, 404, %{error: inspect(reason)})
    end
  end

  @doc "GET /api/messages/events — живой SSE-канал событий send/ack (frames=N для тестов)."
  def events(conn) do
    conn =
      conn
      |> fetch_query_params()
      |> put_resp_content_type("text/event-stream")
      |> put_resp_header("cache-control", "no-cache")
      |> put_resp_header("access-control-allow-origin", "*")
      |> send_chunked(200)

    frames =
      case Map.get(conn.query_params, "frames", "0") do
        "0" -> :infinity
        raw -> String.to_integer(raw)
      end

    Messages.subscribe(self())
    result = stream_events(conn, frames, 0)
    Messages.unsubscribe(self())
    result
  end

  defp stream_events(conn, limit, n) when n < limit do
    receive do
      {:frontier_doc_message, event} ->
        chunk = "event: message\ndata: " <> Jason.encode!(event) <> "\n\n"

        case chunk(conn, chunk) do
          {:ok, conn} -> stream_events(conn, limit, n + 1)
          {:error, _} -> conn
        end
    after
      15_000 ->
        case chunk(conn, ": keepalive\n\n") do
          {:ok, conn} -> stream_events(conn, limit, n)
          {:error, _} -> conn
        end
    end
  end

  defp stream_events(conn, _limit, _n), do: conn

  defp body_params(conn) do
    case conn.body_params do
      %Plug.Conn.Unfetched{} -> %{}
      body when is_map(body) -> body
      _ -> %{}
    end
  end

  defp fetch_string(params, key) do
    case Map.get(params, key) do
      v when is_binary(v) and byte_size(v) > 0 -> {:ok, v}
      _ -> {:error, :missing, key}
    end
  end

  defp attachments(params) do
    case Map.get(params, "attachments") do
      list when is_list(list) -> Enum.filter(list, &is_binary/1)
      _ -> []
    end
  end

  # Единственный источник участника — серверный token claim.
  defp authenticated_participant(conn) do
    case conn.assigns[:authenticated_subject] do
      subject when is_binary(subject) and byte_size(subject) > 0 -> {:ok, subject}
      _ -> {:error, :participant_unmapped}
    end
  end

  # Клиентские поля не назначают личность; они только обязаны совпасть с ней.
  defp check_claim(params, field, actor) do
    case Map.get(params, field) do
      nil -> :ok
      ^actor -> :ok
      _ -> {:error, :actor_mismatch}
    end
  end

  defp check_participant_header(conn, actor) do
    case get_req_header(conn, "x-participant") do
      [] -> :ok
      [^actor] -> :ok
      _ -> {:error, :actor_mismatch}
    end
  end

  defp parse_int(nil), do: 0
  defp parse_int(v) when is_binary(v), do: String.to_integer(v)
  defp parse_int(v) when is_integer(v), do: v

  defp check_query_participant(conn, actor) do
    case Map.get(conn.query_params, "participant") do
      nil -> :ok
      "" -> :ok
      ^actor -> :ok
      _ -> {:error, :actor_mismatch}
    end
  end
end
