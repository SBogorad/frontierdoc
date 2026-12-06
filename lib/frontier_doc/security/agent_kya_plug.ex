defmodule FrontierDoc.Security.AgentKyaPlug do
  @moduledoc """
  Plug проверки `agent_kya_v1` (спецификация №359, решение №358).

  Имя модуля и коды Fail-Closed соответствуют спецификации: KYA-F01..F06.
  Вставлен в пайплайн `FrontierDoc.Web.Router` после аутентификации.
  Обычные GET (без pii_token) проходят без подписи и остаются в access-логе;
  мутации и расчётные операции требуют валидного `X-Agent-Signature`.
  """

  import Plug.Conn
  alias FrontierDoc.Security.AgentSignature
  alias FrontierDoc.Security.T37CircuitBreaker
  alias FrontierDoc.Web.RouterHelpers

  @doc "Инициализация plug."
  def init(opts), do: opts

  @doc "Проверка подписи для защищённых операций."
  def call(%Plug.Conn{} = conn, _opts) do
    path = conn.path_info |> Enum.join("/") |> then(&("/" <> &1))
    operation? = AgentSignature.signed_operation?(path)

    # v66.4.1 (ТЗ №794, Контур 1): сброс KILL_SWITCH обязан оставаться
    # доступным при сработавшем автостопе — иначе 503 ниже блокирует сам
    # единственный способ снять KILL_SWITCH (маршалл-ловушка). Доступ к
    # /api/security/t37/reset закрыт ACL-плагом (роль не ниже admin) и
    # Ed25519-подписью владельца (OwnerSignature: nonce + timestamp ±60 с),
    # поэтому исключение из trip-гейта не ослабляет маршрут.
    reset_path? = path == "/api/security/t37/reset" and conn.method == "POST"

    cond do
      T37CircuitBreaker.tripped?() and operation? and conn.method != "GET" and not reset_path? ->
        RouterHelpers.json_resp(conn, 503, %{
          error: :t37_kill_switch,
          reason: T37CircuitBreaker.trip_reason(),
          reset: :human_signature_only
        })
        |> halt()

      not operation? or conn.method == "GET" ->
        conn

      RouterHelpers.verified_auth(conn)[:actor_kind] != :ai_agent ->
        conn

      true ->
        verify_agent(conn, path)
    end
  end

  defp verify_agent(conn, path) do
    headers =
      Map.new(AgentSignature.headers(), fn name ->
        {name,
         case Plug.Conn.get_req_header(conn, name) do
           [value | _] -> value
           _ -> nil
         end}
      end)

    opts = %{
      method: conn.method,
      path: path,
      body_hash: AgentSignature.body_hash(body(conn)),
      task_id: Map.get(headers, "x-agent-task-id")
    }

    case AgentSignature.verify(headers, opts) do
      :ok -> Plug.Conn.assign(conn, :agent_signature_verified, true)
      {:kill_switch, _code} -> kill_switch_resp(conn)
      {:error, code} -> fail_closed(conn, code)
    end
  end

  defp kill_switch_resp(conn) do
    _ = T37CircuitBreaker.report("INJ-F06")

    RouterHelpers.json_resp(conn, 503, %{
      error: :kill_switch,
      code: :kya_f03,
      action: :prt_f03,
      reset: :human_signature_only
    })
    |> halt()
  end

  defp fail_closed(conn, code) do
    RouterHelpers.json_resp(conn, 403, %{error: :agent_signature_invalid, code: code})
    |> halt()
  end

  defp body(conn) do
    case conn.assigns[:raw_body] do
      value when is_binary(value) -> value
      _ -> ""
    end
  end
end
