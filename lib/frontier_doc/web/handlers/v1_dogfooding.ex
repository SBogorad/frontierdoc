defmodule FrontierDoc.Web.Handlers.V1Dogfooding do
  @moduledoc """
  v57.0.0 Слой II: реестр документации (dogfooding), ветки обсуждений и
  SSE-поток событий. Доверие SDP и авторство комментариев проверяются
  сервером (`V57TrustGuard`), клиентские поля `author_kind` / `signature`
  в запросе не влияют на решение.

  Вынесен из `FrontierDoc.Web.Router` (v63, Hermes, шаг 3 разрезки) без
  изменения URL, методов, статус-кодов и формата ответов.
  WebRTC-роуты (`/api/v1/webrtc/*`) остаются в роутере.
  """
  import Plug.Conn
  import FrontierDoc.Web.RouterHelpers
  alias FrontierDoc.DogfoodingHub

  @doc "GET /api/v1/dogfooding/documents — реестр документации с фильтром по статусу."
  def documents(conn) do
    conn = fetch_query_params(conn)
    status = to_string(Map.get(conn.query_params, "status", "all"))

    json_resp(conn, 200, %{
      documents: DogfoodingHub.list_documents(DogfoodingHub, status)
    })
  end

  @doc "POST /api/v1/dogfooding/documents — регистрация документа в реестре."
  def register_document(conn) do
    case DogfoodingHub.register_document(DogfoodingHub, conn.body_params || %{}) do
      {:ok, doc} -> json_resp(conn, 201, %{document: doc})
      {:error, reason} -> json_resp(conn, 400, %{error: Atom.to_string(reason)})
    end
  end

  @doc "GET /api/v1/dogfooding/documents/:doc_id/discussions — ветка обсуждения документа."
  def discussions(conn) do
    comments = DogfoodingHub.list_comments(DogfoodingHub, conn.path_params["doc_id"])

    json_resp(conn, 200, %{comments: comments})
  end

  @doc "POST /api/v1/dogfooding/documents/:doc_id/discussions — комментарий; author_kind формируется сервером из bearer-роли."
  def add_discussion(conn) do
    # author_kind формируется сервером из bearer-роли, подмена в JSON игнорируется.
    verified_auth = verified_auth(conn)
    raw = Map.put(conn.body_params || %{}, "doc_id", conn.path_params["doc_id"])

    case DogfoodingHub.add_comment(DogfoodingHub, verified_auth, raw) do
      {:ok, comment} -> json_resp(conn, 201, %{comment: comment})
      {:error, reason} -> json_resp(conn, 400, %{error: Atom.to_string(reason)})
    end
  end

  @doc "POST /api/v1/dogfooding/diagnostics — запись диагностики с клиента."
  def diagnostics(conn) do
    case DogfoodingHub.submit_diagnostic(DogfoodingHub, conn.body_params || %{}) do
      {:ok, record} -> json_resp(conn, 201, %{diagnostic: record})
    end
  end

  @doc "GET /api/v1/dogfooding/events/stream — SSE-поток событий реестра (frames=N — N кадров, затем закрытие)."
  def events_stream(conn) do
    conn = fetch_query_params(conn)
    :ok = DogfoodingHub.subscribe(DogfoodingHub, self())

    conn =
      conn
      |> put_resp_content_type("text/event-stream")
      |> put_resp_header("cache-control", "no-cache")
      |> put_resp_header("connection", "keep-alive")
      |> send_chunked(200)

    stream_dogfooding_sse(conn, parse_int(conn.query_params["frames"], 3))
  end

  defp stream_dogfooding_sse(conn, 0), do: conn

  defp stream_dogfooding_sse(conn, remaining) do
    receive do
      {:dogfooding_event, kind, payload} ->
        frame =
          "event: dogfooding\ndata: " <>
            Jason.encode!(%{event: Atom.to_string(kind), payload: payload}) <> "\n\n"

        case chunk(conn, frame) do
          {:ok, conn} -> stream_dogfooding_sse(conn, remaining - 1)
          {:error, _} -> conn
        end
    after
      30_000 ->
        case chunk(conn, ": keepalive\n\n") do
          {:ok, conn} -> stream_dogfooding_sse(conn, remaining)
          {:error, _} -> conn
        end
    end
  end
end
