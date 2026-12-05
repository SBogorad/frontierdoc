defmodule FrontierDoc.Web.RegistryRouter do
  @moduledoc """
  S-01 DocumentRegistry HTTP (v66.3.0, ТЗ №673).

  Подключается одной строкой:
      forward "/api/registry", to: FrontierDoc.Web.RegistryRouter

  `GET  /api/registry/documents/:id/context`
  `POST /api/registry/documents/:id/transition`

  АНТИ-РЕГРЕССИЯ (№677): `actor_trust_level`, `role`, `mchd_003_fp` НЕ читаются
  из тела/заголовков — только из доверенного реестра `DocumentRegistry.get_actor/1`.
  При `FRONTIER_STORAGE=postgres` и отказе БД — строго 503.
  """

  use Plug.Router
  require Logger

  alias FrontierDoc.Registry.CommandLedger
  alias FrontierDoc.Registry.DocumentRegistry, as: Registry
  alias FrontierDoc.Registry.PostgresCommandStore

  plug(:match)
  plug(:dispatch)

  get "/documents/:id/context" do
    case Registry.get_context(id) do
      {:ok, ctx} -> send_json(conn, 200, ctx)
      {:error, reason, 503, msg} -> send_json(conn, 503, %{error: msg, reason: Atom.to_string(reason)})
    end
  end

  post "/documents/:id/transition" do
    command = command_from(conn)
    doc = doc_from(id, command)
    command_id = Map.get(command, :command_id, "")
    payload_sha256 = CommandLedger.payload_sha256(command)
    expected_version = Map.get(command, :expected_version)
    hash = payload_sha256

    case storage_backend() do
      :postgres ->
        # ACID Tier 3: захват ключа + домен-переход + версия в ОДНОЙ транзакции.
        case PostgresCommandStore.run(id, command_id, hash, expected_version, fn _tx, _ctx ->
               Registry.transition(doc, command)
             end) do
          {:ok, result} when is_map(result) -> send_json(conn, 200, result)
          {:error, reason, 409, code} -> send_json(conn, 409, %{error: code, reason: Atom.to_string(reason)})
          {:error, reason, 503, msg} -> send_json(conn, 503, %{error: msg, reason: Atom.to_string(reason)})
          {:error, reason} -> send_json(conn, 503, %{error: "RegistryUnavailable", reason: Atom.to_string(reason)})
        end

      :ets ->
        case CommandLedger.acquire(id, command_id, hash, expected_version) do
          {:replay, saved} ->
            send_json(conn, 200, Map.put(saved, "idempotent_replay", true))

          {:error, reason, 409, code} ->
            send_json(conn, 409, %{error: code, reason: Atom.to_string(reason)})

          {:error, reason, 400, code} ->
            send_json(conn, 400, %{error: code, reason: Atom.to_string(reason)})

          {:fresh, current_version} ->
            case Registry.transition(doc, command) do
              {:ok, result} ->
                CommandLedger.commit(id, command_id, result, current_version + 1)
                send_json(conn, 200, result)

              {:error, reason, 503, msg} ->
                CommandLedger.release(command_id)
                send_json(conn, 503, %{error: msg, reason: Atom.to_string(reason)})
            end
        end
    end
  end

  match _ do
    send_json(conn, 404, %{error: "not_found"})
  end

  # Доверенные поля (actor_trust_level/mchd_003_fp/role) намеренно НЕ берутся.
  defp command_from(conn) do
    body =
      case conn.body_params do
        map when is_map(map) -> map
        _ -> %{}
      end

    %{
      command_id: field(body, "command_id", ""),
      doc_id: field(body, "doc_id", ""),
      from_status: field(body, "from_status", "draft"),
      to_status: field(body, "to_status", ""),
      actor_id: field(body, "actor_id", ""),
      expected_context_sha256: field(body, "expected_context_sha256", ""),
      execution_plane: field(body, "execution_plane", "live_dispatch"),
      expected_version: field(body, "expected_version", nil)
    }
  end

  defp doc_from(id, command) do
    # В тестовом бэкенде документ берём из реестра; если его нет — строим
    # минимальный doc из команды (векторы задают вариант документа явно).
    case Registry.get_context(id) do
      {:ok, ctx} ->
        %{
          doc_id: id,
          status: ctx.parent_status,
          parent_doc_id: ctx.parent_doc_id,
          parent_amount: Map.get(ctx, :parent_amount, 0),
          amount: Map.get(ctx, :amount, 0),
          children: Map.get(ctx, :children, []),
          pii_token: Map.get(ctx, :pii_token, ""),
          parent_legal_hold: Map.get(ctx, :parent_legal_hold, false),
          active_mchd_003_fp: ctx.active_mchd_003_fp,
          cumulative_children_amount: ctx.cumulative_children_amount,
          context_sha256: Map.get(ctx, :context_sha256, "")
        }

      _ ->
        %{
          doc_id: id,
          status: command.from_status,
          parent_amount: 0,
          cumulative_children_amount: 0
        }
    end
  end

  # Ключи приходят строками из JSON: `Atom.to_string/1` на бинарном ключе
  # падал FunctionClauseError и превращал неполный JSON в HTTP 500.
  defp storage_backend do
    case String.downcase(System.get_env("FRONTIER_STORAGE", "ets")) do
      "postgres" -> :postgres
      _ -> :ets
    end
  end

  defp field(map, key, default) when is_atom(key),
    do: Map.get(map, key) || Map.get(map, Atom.to_string(key)) || default

  defp field(map, key, default) when is_binary(key), do: Map.get(map, key) || default

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json; charset=utf-8")
    |> send_resp(status, Jason.encode!(body))
  end
end
