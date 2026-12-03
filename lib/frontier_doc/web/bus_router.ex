defmodule FrontierDoc.Web.BusRouter do
  @moduledoc """
  v66.2.3 (хотфикс по №668/№669): реальные HTTP-ручки шины решений.

  Подключается в `FrontierDoc.Web.Router`:
      forward "/api/bus", to: FrontierDoc.Web.BusRouter

  `POST /api/bus/events` — детерминированная проверка подписанного события
  (AuthBusVerifier + InteropBusReferee, REF-07/08/09, BUS-06).
  `GET /api/bus/ws-ticket` — билет для Phoenix Presence совместной доски.

  Канон подписи (без циклической зависимости из №668):
    * x-actor, x-timestamp, x-nonce, x-signature — ТОЛЬКО из реальных
      HTTP-заголовков `conn.req_headers`, никогда из JSON-тела;
    * body_sha256 = SHA-256 сырого HTTP-тела, в котором нет полей подписи;
    * каноническая строка `v1\nMETHOD\nPATH\nACTOR\nTS\nNONCE\nBODY_SHA256`,
      PATH для билета — единый `/api/bus/ws-ticket`.

  Fail-closed: 401 / 503, 200 только на валидной подписи. src/ не трогается.
  """

  use Plug.Router
  require Logger

  alias FrontierDoc.Security.AuthBusVerifier, as: Auth
  alias FrontierDoc.Security.InteropBusReferee, as: Referee

  @events_path "/api/bus/events"
  @ticket_path "/api/bus/ws-ticket"

  plug(:read_raw_body)
  plug(:match)
  plug(:dispatch)

  @doc "Канонический путь билета (единый для роутера и подписи)."
  @spec ticket_path() :: String.t()
  def ticket_path, do: @ticket_path

  @doc "Проверяет событие: метаданные из заголовков, хеш по сырому телу."
  @spec handle_event(map(), map(), String.t()) :: map()
  def handle_event(headers, payload, raw_body)
      when is_map(headers) and is_map(payload) and is_binary(raw_body) do
    now = System.system_time(:second)
    h = stringify_keys(headers)
    p = stringify_keys(payload)

    req = %{
      method: "POST",
      path: @events_path,
      actor_id: fetch(h, "x-actor", fetch(p, "actor_id", "")),
      timestamp: fetch(h, "x-timestamp", ""),
      nonce: fetch(h, "x-nonce", ""),
      body_sha256: raw_body_sha(raw_body),
      signature: fetch(h, "x-signature", "")
    }

    keys = key_registry()
    auth_result = Auth.authorize(req, keys, now)

    ctx = %{
      actor_id: req.actor_id,
      signature_valid: match?({:ok, _}, auth_result),
      # v66.2.3 (№668): метаданные ключа — из заголовков (тело может быть
      # прочитано до Plug.Parsers для расчёта body_sha256, и JSON-парс пустой).
      ed25519_pub_b64: fetch(h, "x-pub-b64", fetch(p, "ed25519_pub_b64", "")),
      fingerprint_sha256: fetch(h, "x-fingerprint", fetch(p, "fingerprint_sha256", "")),
      key_status: fetch(h, "x-key-status", fetch(p, "key_status", "revoked")),
      key_role: fetch(h, "x-key-role", fetch(p, "key_role", "cloud")),
      bridge_only: fetch(h, "x-bridge-only", to_string(fetch(p, "bridge_only", false))) == "true",
      now_unix_sec: now,
      request_unix_sec: parse_int(req.timestamp),
      key_registry_available: keys != :unavailable,
      nonce_replayed: false,
      kind: fetch(p, "kind", "claim")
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
    result = handle_event(headers_map(conn), conn.body_params || %{}, raw_body(conn))
    send_json(conn, result.status, Map.drop(result, [:status]))
  end

  get "/ws-ticket" do
    headers = headers_map(conn)
    now = System.system_time(:second)
    raw = raw_body(conn)

    req = %{
      method: "GET",
      path: @ticket_path,
      actor_id: fetch(headers, "x-actor", ""),
      timestamp: fetch(headers, "x-timestamp", ""),
      nonce: fetch(headers, "x-nonce", ""),
      body_sha256: raw_body_sha(raw),
      signature: fetch(headers, "x-signature", "")
    }

    keys = key_registry()

    case Auth.authorize(req, keys, now) do
      {:ok, auth} ->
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

      {:error, :stale_timestamp, status, _} ->
        send_json(conn, status, %{accepted: false, code: "STALE_TIMESTAMP"})

      {:error, :replay_detected, status, _} ->
        send_json(conn, status, %{accepted: false, code: "REPLAY_DETECTED"})

      {:error, code, status, _} ->
        send_json(conn, status, %{accepted: false, code: Atom.to_string(code)})
    end
  end

  match _ do
    send_json(conn, 404, %{error: "not_found"})
  end

  defp read_raw_body(conn, _opts) do
    case Map.fetch(conn.assigns, :raw_body) do
      {:ok, body} when is_binary(body) -> Plug.Conn.assign(conn, :bus_raw_body, body)
      _ -> Plug.Conn.assign(conn, :bus_raw_body, "")
    end
  end

  defp raw_body(conn), do: Map.get(conn.assigns, :bus_raw_body, "")

  defp raw_body_sha(raw) when is_binary(raw),
    do: :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)

  # Реестр ключей вне репозитория; отсутствие файла — честный 503, не 200 OK.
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

  defp headers_map(conn) do
    case conn.req_headers do
      list when is_list(list) -> Map.new(list) |> stringify_keys()
      map when is_map(map) -> stringify_keys(map)
      _ -> %{}
    end
  end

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
