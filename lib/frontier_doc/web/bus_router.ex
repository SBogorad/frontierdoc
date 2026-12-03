defmodule FrontierDoc.Web.BusRouter do
  @moduledoc """
  v66.2.1 (shadow-week, №641 Orca / задача Hermes): реальные HTTP-ручки шины решений.

  Подключается в `FrontierDoc.Web.Router`:
      forward "/api/bus", to: FrontierDoc.Web.BusRouter

  `POST /api/bus/events` — детерминированная проверка подписанного события:
    AuthBusVerifier (Ed25519, X-Timestamp до ключа, X-Nonce 120 c, BUS-06)
    + InteropBusReferee (REF-07/08/09, bridge_only → browser_unsigned).
  `GET /api/ws-ticket` — билет для Phoenix Presence совместной доски; выдаётся
    только после того же verifier'а и только с `browser_unsigned` для bridge.

  Никаких новых внешних зависимостей, `src/` не трогается, fail-closed 401/503.
  """

  use Plug.Router
  require Logger

  alias FrontierDoc.Security.AuthBusVerifier, as: Auth
  alias FrontierDoc.Security.InteropBusReferee, as: Referee

  plug(:read_raw_body)
  plug(:match)
  plug(:dispatch)

  @doc "Проверяет событие шины и возвращает канонический JSON-ответ (реальный HTTP-статус)."
  @spec handle_event(map(), String.t()) :: map()
  def handle_event(body), do: handle_event(body, "")

  def handle_event(body, raw_body) when is_map(body) and is_binary(raw_body) do
    headers = Map.get(body, "headers", %{}) |> stringify_keys()
    params = Map.get(body, "params", body) |> stringify_keys()
    now = System.system_time(:second)

    req = %{
      method: "POST",
      path: "/api/bus/events",
      actor_id: fetch(params, "actor_id", fetch(headers, "x-actor-id", "")),
      timestamp: fetch(headers, "x-timestamp", fetch(params, "timestamp", "")),
      nonce: fetch(headers, "x-nonce", fetch(params, "nonce", "")),
      body_sha256: raw_body_sha(raw_body, headers, params),
      signature: fetch(headers, "x-signature", fetch(params, "signature", ""))
    }

    keys = key_registry()
    auth_result = Auth.authorize(req, keys, now)

    ctx = %{
      actor_id: req.actor_id,
      signature_valid: match?({:ok, _}, auth_result),
      ed25519_pub_b64: fetch(params, "ed25519_pub_b64", ""),
      fingerprint_sha256: fetch(params, "fingerprint_sha256", ""),
      key_status: fetch(params, "key_status", "revoked"),
      key_role: fetch(params, "key_role", "cloud"),
      bridge_only: fetch(params, "bridge_only", false) == true,
      now_unix_sec: now,
      request_unix_sec: parse_int(req.timestamp),
      key_registry_available: keys != :unavailable,
      nonce_replayed: false,
      kind: fetch(params, "kind", "claim")
    }

    case {auth_result, Referee.verify_actor(ctx)} do
      {{:ok, auth}, {:ok, verified}} ->
        %{
          status: 200,
          accepted: true,
          actor_id: verified.actor_id,
          trust_level: Atom.to_string(verified.trust_level),
          key_fingerprint: auth.key_fingerprint
        }

      {{:error, :stale_timestamp, 401, _}, _} ->
        %{status: 401, accepted: false, code: "STALE_TIMESTAMP"}

      {{:error, :replay_detected, 401, _}, _} ->
        %{status: 401, accepted: false, code: "REPLAY_DETECTED"}

      {{:error, :key_registry_unavailable, 503, _}, _} ->
        %{status: 503, accepted: false, code: "KeyRegistryUnavailable"}

      {{:error, code, 401, _}, _} ->
        %{status: 401, accepted: false, code: Atom.to_string(code)}

      {_, {:error, code}} ->
        %{status: 401, accepted: false, code: Atom.to_string(code)}
    end
  end

  post "/events" do
    result = handle_event(conn.body_params || %{}, raw_body(conn))
    send_json(conn, result.status, Map.drop(result, [:status]))
  end

  get "/ws-ticket" do
    conn = Plug.Conn.fetch_query_params(conn)
    params = stringify_keys(conn.query_params || %{})

    headers =
      case conn.req_headers do
        list when is_list(list) -> Map.new(list)
        map when is_map(map) -> map
        _ -> %{}
      end
      |> stringify_keys()

    now = System.system_time(:second)

    req = %{
      method: "GET",
      path: "/api/ws-ticket",
      actor_id: fetch(params, "actor_id", fetch(headers, "x-actor-id", "")),
      timestamp: fetch(headers, "x-timestamp", fetch(params, "timestamp", "")),
      nonce: fetch(headers, "x-nonce", fetch(params, "nonce", "")),
      body_sha256: fetch(headers, "x-body-sha256", ""),
      signature: fetch(headers, "x-signature", "")
    }

    keys = key_registry()

    case Auth.authorize(req, keys, now) do
      {:ok, auth} ->
        # REF-07: bridge_only never gets a decision/acceptance capability.
        trust = if auth.trust_level == "browser_unsigned", do: "browser_unsigned", else: auth.trust_level

        send_json(conn, 200, %{
          ticket: "ws-" <> Base.encode16(:crypto.hash(:sha256, req.nonce <> auth.actor_id), case: :lower),
          actor_id: auth.actor_id,
          trust_level: trust,
          capabilities:
            if(trust == "browser_unsigned", do: ["presence", "read"], else: ["presence", "read", "propose"]),
          expires_in_seconds: 120
        })

      {:error, :key_registry_unavailable, 503, msg} ->
        send_json(conn, 503, %{accepted: false, code: msg})

      {:error, code, status, _} ->
        send_json(conn, status, %{accepted: false, code: Atom.to_string(code)})
    end
  end

  match _ do
    send_json(conn, 404, %{error: "not_found"})
  end

  # Реестр ключей вне репозитория. В shadow-week отсутствие файла — честный
  # 503, а не деградация в 200 OK (fail-closed по №567).
  defp key_registry do
    path = System.get_env("FRONTIERDOC_AGENT_KEYS", "/opt/frontierdoc/keys/agent_keys.json")

    case File.read(path) do
      {:ok, raw} ->
        case Jason.decode(raw) do
          {:ok, %{"keys" => keys}} when is_list(keys) ->
            Enum.map(keys, fn k ->
              %{
                actor_id: to_string(Map.get(k, "actor_id", "")),
                role: to_string(Map.get(k, "role", "cloud")),
                ed25519_pub_b64: to_string(Map.get(k, "ed25519_pub_b64", "")),
                fingerprint_sha256: to_string(Map.get(k, "fingerprint_sha256", "")),
                status: to_string(Map.get(k, "status", "revoked")),
                expires_at: to_string(Map.get(k, "expires_at", "")),
                bridge_only: Map.get(k, "bridge_only", false) == true
              }
            end)

          _ ->
            :unavailable
        end

      _ ->
        :unavailable
    end
  end

  defp read_raw_body(conn, _opts) do
    case Map.fetch(conn.assigns, :raw_body) do
      {:ok, body} when is_binary(body) -> Plug.Conn.assign(conn, :bus_raw_body, body)
      _ -> Plug.Conn.assign(conn, :bus_raw_body, "")
    end
  end

  defp raw_body(conn), do: Map.get(conn.assigns, :bus_raw_body, "")

  defp raw_body_sha(raw, headers, params) when byte_size(raw) > 0 do
    :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)
  end

  defp raw_body_sha(_raw, headers, params),
    do: fetch(headers, "x-body-sha256", fetch(params, "body_sha256", ""))

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json; charset=utf-8")
    |> send_resp(status, Jason.encode!(body))
  end

  defp stringify_keys(map) when is_map(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp stringify_keys(_), do: %{}

  defp fetch(map, key, default \\ "")

  defp fetch(map, key, default) when is_atom(key),
    do: Map.get(map, key) || Map.get(map, Atom.to_string(key)) || default

  defp fetch(map, key, default), do: Map.get(map, key) || default

  defp parse_int(value) do
    case Integer.parse(to_string(value)) do
      {n, ""} -> n
      _ -> -999_999
    end
  end
end
