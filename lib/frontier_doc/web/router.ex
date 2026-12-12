defmodule FrontierDoc.Web.Router do
  @moduledoc """
  Веб-интерфейс и JSON API системы FrontierDoc (Cursus Publicus & Открытая СЭД Enterprise Edition v25) на базе Bandit + Plug.Router.
  Включает классическое 3-панельное рабочее место **Открытая СЭД Корпорация «Синтез» и РМР** (Навигатор папок Открытая СЭД со «Входящими» для всех ролей,
  Мастер создания документов по шаблонам Корпорация, 5-вкладочную Регистрационную Карточку с полноценным Редактором текста документа,
  Листом согласования и Резолюциями/Поручениями), а также инженерные контуры DAG/Меркл, BPMN 2.0, Конвоев М2М/AtomVM и Вытеснения SAP Logon.
  """
  use Plug.Router
  require Logger
  import FrontierDoc.Web.RouterHelpers

  @sse_stats :frontier_doc_sse_stats
  alias FrontierDoc.Agents.AgentWorker
  alias FrontierDoc.Dispatch.DocumentActor
  alias FrontierDoc.WebRtcSignaling
  alias FrontierDoc.Web.ClientIp
  alias FrontierDoc.Web.SecurityIdentity

  # v66.4.1 (ТЗ №794, Контур 1): строгий CSP для ответов веб-консоли и API.
  # Все ресурсы только локальные ('self') — без внешних CDN. 'wasm-unsafe-eval'
  # — допустимый параметр для локального WASM (CSP3-альтернатива 'unsafe-eval',
  # не даёт eval JS-код). 'unsafe-inline' в script-src/style-src — ВЫНУЖДЕННАЯ
  # мера переходного периода: index.html содержит инлайновый скрипт (~287 КБ,
  # внутри него — участки XSS из модели угроз Zed), app.html — 4 инлайновых
  # скрипта; Контур 2 «Архимеда» переводит их во внешние файлы, после чего
  # заголовок переключается на хеш-пиннинг/'self'-only одной строкой (отчёт в
  # «Беседе»). До этого момента CSP блокирует внешние источники, object,
  # frames и inline-обработчики событий не покрывается — экранирование innerHTML
  # остаётся за Контуром 2 (ТЗ №794, раздел 2).
  @csp "default-src 'self'; script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; font-src 'self'; connect-src 'self'; worker-src 'self'; manifest-src 'self'; object-src 'none'; base-uri 'self'; frame-src 'none'; frame-ancestors 'none'; form-action 'self'"

  plug(Plug.Logger)
  # SEC-HOST-01: отказ чужих Host до разбора тела и аутентификации.
  plug(:reject_unknown_host)

  # v66.2.3 (№668): подпись шины считается по сырому HTTP-телу DO Plug.Parsers —
  # Body parser consuming the stream would make raw_body empty, so read it first
  # for /api/bus/* only; attachments keep their existing read_raw_body path.
  plug(:read_bus_raw_body)

  # multipart нужен для загрузки вложений; сырое тело читаем отдельным plug.
  plug(Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Jason,
    length: 12_000_000
  )

  plug(:read_raw_body)

  # CORS: Lustre-клиент (отдельный origin при разработке) обращается к /api/*.
  plug(:cors)

  # V54.3-01: серверная проверка роли включена по умолчанию. Явный демо-opt-out —
  # FRONTIERDOC_ALLOW_ANONYMOUS_API=1 (или Application :allow_anonymous_api).
  # Токены задаются во внешней среде FRONTIERDOC_API_TOKENS=token:role,...
  # — секреты не попадают в репозиторий.
  plug(:authenticate_api)

  # ADR-012 Stage 1: strict CSRF-xor-Bearer channel resolution runs before
  # ACL/KYA/idempotency. Other contours keep their existing authentication.
  plug(FrontierDoc.Web.Stage1AuthPlug)

  # v66.4.1 (ТЗ №794, Контур 1): ACL/RBAC — ролевой порог на админских и
  # критических маршрутах (authenticated_role из токена; 403 fail-closed).
  # Стоит ПОСЛЕ аутентификации (роль уже присвоена) и ДО AgentKyaPlug:
  # отказ по роли приоритетнее механизмов подписи.
  plug(FrontierDoc.Web.AclPlug)

  # KYA (№358): техническая подпись агента на мутирующих/расчётных операциях.
  # Обычные GET проходят без подписи и остаются в access-логе.
  plug(FrontierDoc.Security.AgentKyaPlug)
  # V54.4: дедупликация повторных мутирующих API-запросов по X-Idempotency-Key.
  plug(FrontierDoc.Web.IdempotencyPlug)
  plug(:match)
  plug(:dispatch)

  # FRONTIERDOC_ALLOWED_HOSTS — список разрешённых Host через запятую.
  # Пустое/незаданное значение сохраняет прежнее поведение (any host).
  defp reject_unknown_host(conn, _opts) do
    case allowed_hosts() do
      [] ->
        conn

      allowed ->
        if normalize_host(conn.host) in allowed do
          conn
        else
          conn |> send_resp(421, "Misdirected Request") |> halt()
        end
    end
  end

  defp allowed_hosts do
    case System.get_env("FRONTIERDOC_ALLOWED_HOSTS") do
      nil -> []
      raw -> raw |> String.split(",") |> Enum.map(&normalize_host/1) |> Enum.reject(&is_nil/1)
    end
  end

  defp normalize_host(nil), do: nil

  defp normalize_host(value) when is_binary(value) do
    host = value |> String.trim() |> String.downcase()

    stripped =
      case host do
        "[" <> _ = bracketed ->
          case String.split(bracketed, "]", parts: 2) do
            [addr, _suffix] -> "[" <> addr <> "]"
            _ -> bracketed
          end

        _ ->
          hd(String.split(host, ":", parts: 2))
      end

    if stripped == "", do: nil, else: stripped
  end

  defp read_bus_raw_body(conn, _opts) do
    case conn.path_info do
      ["api", "bus", _ | _] -> read_raw_into(conn)
      # v66.4.1 (ТЗ №794, Контур 1): подпись сброса KILL_SWITCH считается по
      # сырому телу (Nonce/timestamp/body_hash в каноническом payload), поэтому
      # тело t37/reset читается до Plug.Parsers — тем же паттерном, что шина.
      ["api", "security", "t37", "reset"] -> read_raw_into(conn)
      _ -> conn
    end
  end

  defp read_raw_into(conn) do
    case read_body(conn, length: 12_000_000, read_length: 1_000_000) do
      {:ok, body, conn} -> assign(conn, :raw_body, body)
      {:more, _partial, conn} -> assign(conn, :payload_too_large, true)
    end
  end

  # Сохраняем сырое тело для загрузки вложений через curl --data-binary.
  defp read_raw_body(conn, _opts) do
    case conn.path_info do
      ["api", "documents", _doc_id, "attachments"] when conn.method == "POST" ->
        # read_body может вернуть {:more, partial, conn}, если тело больше лимита.
        # Жёсткий match на {:ok, ...} ронял запрос MatchError-ом (HTTP 500).
        case read_body(conn, length: 12_000_000, read_length: 1_000_000) do
          {:ok, body, conn} -> assign(conn, :raw_body, body)
          {:more, _partial, conn} -> assign(conn, :payload_too_large, true)
        end

      _ ->
        conn
    end
  end

  defp cors(conn, _opts) do
    origin = System.get_env("FRONTIERDOC_CORS_ORIGIN") || "*"

    conn
    |> put_resp_header("access-control-allow-origin", origin)
    |> put_resp_header("access-control-allow-methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
    |> put_resp_header(
      "access-control-allow-headers",
      "content-type, authorization, x-csrf-token, x-agent-id, x-agent-signature, x-agent-timestamp, x-owner-key-id, x-owner-timestamp, x-owner-nonce, x-owner-signature"
    )
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("x-frame-options", "DENY")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header("permissions-policy", "geolocation=(), microphone=(), camera=()")
    # v66.4.1 (ТЗ №794, Контур 1): CSP на всех ответах — консоль, API и SSE
    # получают один и тот же строгий заголовок; JSON-ответам CSP безвреден.
    |> put_resp_header("content-security-policy", @csp)
    |> maybe_halt_preflight()
  end

  defp maybe_halt_preflight(%Plug.Conn{method: "OPTIONS"} = conn) do
    conn |> send_resp(204, "") |> halt()
  end

  defp maybe_halt_preflight(conn), do: conn

  defp authenticate_api(%Plug.Conn{} = conn, opts) do
    cond do
      stage1_path?(conn) ->
        conn

      unified_stage1_path?(conn) and conn.method != "OPTIONS" ->
        authenticate_unified_api(conn, opts)

      true ->
        authenticate_legacy_api(conn, opts)
    end
  end

  defp stage1_path?(%Plug.Conn{} = conn), do: FrontierDoc.Stage1.Auth.stage1_path?(conn)

  # v3 (Aegis Directive v3 §2): единая auth-шина для Stage1 UI и S-01/S-16/Messages.
  # Сохраняет 100% обратную совместимость с FRONTIERDOC_API_TOKENS и демо-режимом,
  # одновременно принимая Stage1 Cookie+CSRF и Stage1 Bearer (с жёстким XOR).
  defp unified_stage1_path?(%Plug.Conn{path_info: ["api", seg | _]}),
    do: seg in ["s01", "s16", "messages"]

  defp unified_stage1_path?(_conn), do: false

  defp authenticate_unified_api(conn, opts) do
    bearer = conn |> get_req_header("authorization") |> List.first()
    csrf = conn |> get_req_header("x-csrf-token") |> List.first()
    bearer? = is_binary(bearer) and String.starts_with?(bearer, "Bearer ")
    csrf? = is_binary(csrf) and byte_size(csrf) > 0

    cond do
      bearer? and csrf? ->
        FrontierDoc.Stage1.Auth.error(conn, 401, "AUTH_CHANNEL_AMBIGUOUS") |> halt()

      csrf? ->
        case FrontierDoc.Stage1.Auth.authenticate(conn) do
          {:ok, principal, conn} when is_map(principal) ->
            apply_stage1_principal(conn, principal)

          {:error, status, code} ->
            FrontierDoc.Stage1.Auth.error(conn, status, code) |> halt()
        end

      bearer? ->
        if not tokens_empty?(configured_tokens()) and match?({:ok, _}, bearer_identity(conn)) do
          authenticate_legacy_api(conn, opts)
        else
          case FrontierDoc.Stage1.Auth.authenticate(conn) do
            {:ok, principal, conn} when is_map(principal) ->
              apply_stage1_principal(conn, principal)

            {:error, status, code}
            when code in ["MEMBERSHIP_REVOKED_OR_STALE", "BEARER_EXPIRED"] ->
              FrontierDoc.Stage1.Auth.error(conn, status, code) |> halt()

            {:error, _status, _code} ->
              authenticate_legacy_api(conn, opts)
          end
        end

      conn.method == "GET" and stage1_session_cookie_present?(conn) ->
        case stage1_cookie_get_principal(conn) do
          {:ok, principal, conn} ->
            apply_stage1_principal(conn, principal)

          {:error, status, code} ->
            FrontierDoc.Stage1.Auth.error(conn, status, code) |> halt()

          :none ->
            authenticate_legacy_api(conn, opts)
        end

      true ->
        authenticate_legacy_api(conn, opts)
    end
  end

  defp apply_stage1_principal(conn, principal) do
    role_key = to_string(Map.get(principal, :role, "member"))
    subject = Map.get(principal, :user_id)
    mandate = Map.get(principal, :mchd_003, false) == true

    conn =
      if is_map(conn.body_params) and conn.method in ["POST", "PUT", "PATCH", "DELETE"] do
        Map.put(conn, :body_params, Map.put(conn.body_params, "role_id", role_key))
      else
        conn
      end

    conn =
      conn
      |> put_resp_header("x-frontier-role", role_key)
      |> assign(:stage1_principal, principal)
      |> assign(:authenticated_role, role_key)

    conn =
      if is_binary(subject) and byte_size(subject) > 0 do
        assign(conn, :authenticated_subject, subject)
      else
        conn
      end

    if mandate, do: assign(conn, :authenticated_mandate, true), else: conn
  end

  defp stage1_session_cookie_id(conn) do
    conn
    |> get_req_header("cookie")
    |> Enum.join("; ")
    |> Plug.Conn.Cookies.decode()
    |> Map.get("frontierdoc_session")
  end

  defp stage1_session_cookie_present?(conn) do
    sid = stage1_session_cookie_id(conn)
    is_binary(sid) and byte_size(sid) > 0
  end

  defp stage1_cookie_get_principal(conn) do
    with sid when is_binary(sid) <- stage1_session_cookie_id(conn),
         %{user_id: user_id, membership_epoch: epoch} = session <-
           FrontierDoc.Stage1.Store.session(sid),
         %{} = user <- FrontierDoc.Stage1.Store.user(user_id) do
      if user.membership_epoch != epoch do
        {:error, 403, "MEMBERSHIP_REVOKED_OR_STALE"}
      else
        principal = %{
          user_id: user_id,
          role: user.role,
          channel: "csrf",
          membership_epoch: epoch,
          delegated_by: nil,
          ceiling_rank: nil,
          token: session.id,
          csrf_token: session.csrf_token,
          mchd_003: Map.get(user, :mchd_003, false)
        }

        {:ok, principal, conn}
      end
    else
      _ -> :none
    end
  end

  defp authenticate_legacy_api(%Plug.Conn{path_info: ["api" | _]} = conn, _opts)
       when conn.method != "OPTIONS" do
    cond do
      not auth_required?() ->
        conn

      # Fail-closed: защита включена, но ни одного токена не задано —
      # отклоняем любую запись внятным сообщением вместо обычного 401.
      tokens_empty?(configured_tokens()) ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(
          503,
          Jason.encode!(%{
            error: "auth_not_configured",
            hint: "Задайте FRONTIERDOC_API_TOKENS=token:role или включите демо-режим FRONTIERDOC_ALLOW_ANONYMOUS_API=1"
          })
        )
        |> halt()

      true ->
        case bearer_identity(conn) do
          {:ok, %{role: role_key, subject: subject, mandate: mandate}} ->
            conn =
              if is_map(conn.body_params) and conn.method in ["POST", "PUT", "PATCH", "DELETE"] do
                Map.put(conn, :body_params, Map.put(conn.body_params, "role_id", role_key))
              else
                conn
              end

            conn =
              conn
              |> put_resp_header("x-frontier-role", role_key)
              |> assign(:authenticated_role, role_key)

            conn =
              if is_binary(subject) and byte_size(subject) > 0 do
                assign(conn, :authenticated_subject, subject)
              else
                conn
              end

            if mandate == true, do: assign(conn, :authenticated_mandate, true), else: conn

          :error ->
            conn
            |> put_resp_content_type("application/json")
            |> send_resp(401, Jason.encode!(%{error: "unauthorized", hint: "Bearer token required"}))
            |> halt()
        end
    end
  end

  defp authenticate_legacy_api(conn, _opts), do: conn

  defp bearer_identity(conn) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         true <- byte_size(token) > 0,
         {:ok, identity} <- Map.fetch(configured_tokens(), token),
         %{role: _role} <- identity do
      {:ok, identity}
    else
      _ -> :error
    end
  end

  defp configured_tokens do
    case System.get_env("FRONTIERDOC_API_TOKENS") do
      nil ->
        Application.get_env(:frontier_doc, :api_tokens, %{})
        |> Enum.reduce(%{}, fn {token, value}, acc ->
          case SecurityIdentity.normalize_identity(value) do
            nil -> acc
            identity -> Map.put(acc, to_string(token), identity)
          end
        end)

      raw ->
        SecurityIdentity.parse_token_pairs(raw)
    end
  end

  defp tokens_empty?(tokens) when is_map(tokens), do: map_size(tokens) == 0
  defp tokens_empty?(_), do: true

  @roles %{
    "caesar" => %{
      id: "caesar",
      mandate_id: "DIPLOMA-CAESAR-001",
      signer_name: "Генерал-прокурор Правительствующего Сената",
      title: "Генерал-прокурор Правительствующего Сената (Санкт-Петербург)",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      unit_code: "ROME-HQ",
      limit_sesterces: 999_999_999,
      is_hq: true
    },
    "agrippa" => %{
      id: "agrippa",
      mandate_id: "DIPLOMA-AGRIPPA-002",
      signer_name: "Президент Адмиралтейств-коллегии",
      title: "Президент Адмиралтейств-коллегии (Генеральный регламент 1720 г.)",
      role: :praefectus_vehiculorum,
      home_unit: :rome_dispatch,
      unit_code: "ROME-DISPATCH",
      limit_sesterces: 1_000_000,
      is_hq: true
    },
    "gallia" => %{
      id: "gallia",
      mandate_id: "DIPLOMA-GALLIA-003",
      signer_name: "Президент Берг-коллегии",
      title: "Президент Берг-коллегии (Табель о рангах 1722 г.)",
      role: :legatus_pro_praetore,
      home_unit: :prov_gallia,
      unit_code: "PROV-GALLIA",
      limit_sesterces: 250_000,
      is_hq: false
    },
    "gallia_limited" => %{
      id: "gallia_limited",
      mandate_id: "DIPLOMA-GALLIA-003-LIMITED",
      signer_name: "Президент Берг-коллегии (ограниченный мандат)",
      title: "Президент Берг-коллегии (ограниченный доступ, Табель о рангах 1722 г.)",
      role: :legatus_pro_praetore,
      home_unit: :prov_gallia,
      unit_code: "PROV-GALLIA",
      limit_sesterces: 100_000,
      is_hq: false
    },
    "hispania" => %{
      id: "hispania",
      mandate_id: "DIPLOMA-HISPANIA-004",
      signer_name: "Президент Камер-коллегии",
      title: "Президент Камер-коллегии (казённые сборы и расчёты)",
      role: :legatus_pro_praetore,
      home_unit: :prov_hispania,
      unit_code: "PROV-HISPANIA",
      limit_sesterces: 250_000,
      is_hq: false
    },
    "syria" => %{
      id: "syria",
      mandate_id: "DIPLOMA-SYRIA-005",
      signer_name: "Губернатор Сибирской губернии",
      title: "Губернатор Сибирской губернии (Тобольск и Иркутск)",
      role: :proconsul,
      home_unit: :prov_syria,
      unit_code: "PROV-SYRIA",
      limit_sesterces: 300_000,
      is_hq: false
    },
    "aegyptus" => %{
      id: "aegyptus",
      mandate_id: "DIPLOMA-AEGYPTUS-006",
      signer_name: "Обер-секретарь канцелярии",
      title: "Обер-секретарь канцелярии (Правительствующий Сенат)",
      role: :praefectus_aegypti,
      home_unit: :prov_aegyptus,
      unit_code: "PROV-AEGYPTUS",
      limit_sesterces: 500_000,
      is_hq: false
    }
  }

  # SEC-RBAC-01 / SEC-MSG-01/02: domенная роль и participant выводятся только
  # из server-side identity. Клиентские role_id/X-Actor/X-Mandate/X-Participant
  # не источник полномочий; неизвестная роль — 403 DOMAIN_ROLE_UNMAPPED.
  defp resolve_domain_role(conn, params) do
    result =
      case conn.assigns[:authenticated_role] do
        # SEC-RBAC-01: body role_id is never consulted for authenticated calls.
        role when is_binary(role) ->
          SecurityIdentity.domain_role_for(role)

        _ ->
          # Явно выключенная аутентификация (демо-контур): легательныеlegacy
          # role_id допускаются только из whitelist, без fallback на caesar/gallia.
          case Map.fetch(params || %{}, "role_id") do
            {:ok, role_id} when is_binary(role_id) and byte_size(role_id) > 0 ->
              if SecurityIdentity.demo_domain_role?(role_id),
                do: {:ok, role_id},
                else: {:error, :domain_role_unmapped}

            {:ok, _} ->
              {:error, :domain_role_unmapped}

            :error ->
              SecurityIdentity.demo_domain_role()
          end
      end

    case result do
      {:ok, role_id} ->
        case Map.fetch(@roles, role_id) do
          {:ok, role_info} -> {:ok, role_info}
          :error -> {:error, :domain_role_unmapped}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp domain_role_denied(conn) do
    json_resp(conn, 403, %{
      error: "domain_role_unmapped",
      code: "DOMAIN_ROLE_UNMAPPED",
      hint: "Токен не имеет явного отображения на доменную роль"
    })
    |> halt()
  end

  # v64.0.0 (Aegis #342, раздел 5): оболочку и Service Worker браузер обязан
  # проверять при каждом запросе. Иначе браузер держит sw.js до 24 ч по своему
  # расписанию — и пользователь застревает на старой версии без ручной очистки.
  get "/" do
    conn
    |> put_resp_header("cache-control", "no-cache")
    |> put_resp_header("location", "/app")
    |> send_resp(302, "")
  end

  @version_path Path.join([__DIR__, "..", "..", "..", "VERSION"])
  @external_resource @version_path
  @version @version_path
           |> File.read!()
           |> String.trim()

  get "/healthz" do
    {chain_status, chain_len, legacy_unverifiable} = DocumentActor.verify_audit_chain_detailed()

    json_resp(conn, 200, %{
      status: "healthy",
      version: @version,
      beam_otp_release: to_string(:erlang.system_info(:otp_release)),
      merkle_chain_status: inspect(chain_status),
      verified_blocks: chain_len,
      legacy_unverifiable_count: legacy_unverifiable
    })
  end

  post "/api/demo/reset" do
    :ok = DocumentActor.reset_state()
    :ok = FrontierDoc.Dispatch.SeedDemo.seed!(FrontierDoc.Dispatch.DocumentActor, force: true)
    docs = DocumentActor.list_all_documents()
    json_resp(conn, 200, %{result: "demo_reset_complete", seeded_documents: length(docs)})
  end

  get "/api/audit/export" do
    FrontierDoc.Web.Handlers.LegalAudit.export(conn)
  end

  # SIEM JSONL (№368): экспорт живого Merkle WAL в siem_event_v1.
  get "/api/audit/siem.jsonl" do
    FrontierDoc.Web.Handlers.LegalAudit.siem_jsonl(conn)
  end

  # Арбитражный пакет доказательств по документу (v65.1.0, read-only ZIP).
  get "/api/audit/evidence/:doc_id" do
    FrontierDoc.Web.Handlers.LegalAudit.evidence(conn)
  end

  # ─── Совещания (M1–M4) и отпуска (V1–V3): проверки идут через ядро Gleam ───

  # M6 (Слой II): чистое решение «нулевое совещание» без персональных данных.
  # GET /api/meetings/preflight?meeting_id=...&confirmed=5&required=4&duplicates=0
  #   &agenda=true&elapsed_seconds=600&reglament_seconds=1800
  #   &grade_codes=G-16,G-14,G-13&linked_resolutions_effect_rub=250000
  get "/api/meetings/preflight" do
    FrontierDoc.Web.Handlers.Meetings.preflight_get(conn)
  end

  # M6 «нулевое совещание»: POST-префлайт для кнопки в АРМ. Решение по кворуму
  # и стоимость считаются раздельно; в ответе нет имён, окладов и другой ПДн.
  post "/api/meetings/preflight" do
    FrontierDoc.Web.Handlers.Meetings.preflight_post(conn)
  end

  get "/api/meetings" do
    FrontierDoc.Web.Handlers.Meetings.index(conn)
  end

  post "/api/meetings" do
    FrontierDoc.Web.Handlers.Meetings.create(conn)
  end

  # ─── Задача 52.1.3: вложения документов (upload/download) ───
  #
  # Безопасность: doc_id/att_id валидируются строгой маской (Path Traversal),
  # на диске файл лежит под сгенерированным <uuid>.bin, а не под именем клиента.

  post "/api/documents/:id/attachments" do
    FrontierDoc.Web.Handlers.Attachments.upload(conn)
  end

  get "/api/documents/:id/attachments/:att_id" do
    FrontierDoc.Web.Handlers.Attachments.download(conn)
  end

  get "/api/documents/:id/attachments" do
    FrontierDoc.Web.Handlers.Attachments.index(conn)
  end

  # Диагностика живого SSE: сколько кадров отправлено (для автотестов AC-04).
  get "/api/events/stats" do
    frames =
      case :ets.whereis(@sse_stats) do
        :undefined ->
          0

        _ ->
          case :ets.lookup(@sse_stats, :frames) do
            [{:frames, n}] -> n
            _ -> 0
          end
      end

    json_resp(conn, 200, %{frames_sent: frames, transport: "sse"})
  end

  # Задача 51.3 (M5): выгрузка списка участников совещания в .docx
  get "/api/meetings/:meeting_id/participants.docx" do
    FrontierDoc.Web.Handlers.Meetings.participants_docx(conn)
  end

  get "/api/vacations" do
    FrontierDoc.Web.Handlers.Meetings.vacations_index(conn)
  end

  post "/api/vacations" do
    FrontierDoc.Web.Handlers.Meetings.vacations_create(conn)
  end

  # ─── Lustre-клиент (v49): сборка ui/ отдаётся как SPA ───
  get "/app" do
    conn
    |> put_resp_header("cache-control", "no-cache")
    |> put_resp_content_type("text/html")
    |> send_file(200, ui_dist_path("app.html"))
  end

  # PWA Service Worker (v52.4.0): строгий Content-Type и scope-заголовок.
  get "/app/sw.js" do
    conn
    |> put_resp_header("service-worker-allowed", "/app")
    |> put_resp_header("cache-control", "no-cache")
    |> put_resp_content_type("text/javascript")
    |> send_file(200, ui_dist_path("sw.js"))
  end

  get "/app/static/*path" do
    # path_info для /app/static/a/b.mjs = ["app", "static", "a", "b.mjs"]
    segments = Enum.drop(conn.path_info, 2)

    case safe_ui_static_path(segments) do
      {:ok, path} ->
        if File.regular?(path) do
          conn
          |> put_resp_content_type(mime_for(path))
          |> send_file(200, path)
        else
          conn
          |> put_resp_content_type("text/plain")
          |> send_resp(404, "Not Found")
        end

      :error ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(403, "Forbidden static path")
    end
  end

  # Шина решений (v66.2.2, shadow-week №641): подписанные события и ws-ticket.
  # Модуль без forward недостижим — для клиента ручек физически не существует.
  # Дубль этого forward (v66.2.3) давал предупреждение компилятора и ронял
  # чистый docker build с --warnings-as-errors (Orca №684).
  forward("/api/bus", to: FrontierDoc.Web.BusRouter)
  forward("/api/v1/potential", to: FrontierDoc.Web.PotentialGuardRouter)
  forward("/api/v1/pre_meeting", to: FrontierDoc.Web.PreMeetingRouter)
  # S-01 DocumentRegistry (v66.3.0, ТЗ №673): серверный реестр документов.
  forward("/api/registry", to: FrontierDoc.Web.RegistryRouter)

  get "/api/state" do
    {total_documents, docs} =
      case Map.get(conn.query_params, "limit") do
        "all" ->
          all_docs = DocumentActor.list_all_documents()
          {length(all_docs), all_docs}

        raw when is_binary(raw) ->
          case Integer.parse(raw) do
            {n, ""} when n > 0 -> DocumentActor.list_recent_documents(DocumentActor, min(n, 500))
            _ -> DocumentActor.list_recent_documents(DocumentActor, 50)
          end

        _ ->
          DocumentActor.list_recent_documents(DocumentActor, 50)
      end

    {chain_status, chain_len} = DocumentActor.verify_audit_chain_async()

    # actor_kind у ИИ-агентов — кортеж ({:ai_agent, role, limit}); Jason его не кодирует,
    # поэтому наружу отдаём нормализованную строковую форму, а роль — отдельным полем.
    roles =
      Map.new(@roles, fn {key, role} ->
        {key, Map.put(role, :actor_kind, normalize_actor_kind(Map.get(role, :actor_kind, :human)))}
      end)

    # Периферийный бейдж: какой контур хранилища активен (ETS локально / PostgreSQL в compose).
    storage_adapter =
      case FrontierDoc.Storage.Adapter.impl() do
        FrontierDoc.Storage.Adapter.PostgresAdapter -> "PostgreSQL 16"
        _ -> "ETS"
      end

    documents =
      Enum.map(docs, fn doc ->
        case Map.get(doc, :mandate) do
          %{actor_kind: kind} = mandate ->
            Map.put(doc, :mandate, Map.put(mandate, :actor_kind, normalize_actor_kind(kind)))

          _ ->
            doc
        end
      end)

    # История действий (Audit Timeline): плоский список для клиента.
    # Никаких ПДн — только роли, события и короткие хеши (ATK-08).
    audit_events =
      DocumentActor.list_recent_audit_log()
      |> Enum.reverse()
      |> Enum.map(fn entry ->
        %{
          seq: Map.get(entry, :seq, 0),
          event: to_string(Map.get(entry, :event, "")),
          doc_id: to_string(Map.get(entry, :doc_id, "")),
          actor: to_string(Map.get(entry, :actor, "")),
          ts_ms: Map.get(entry, :timestamp_ms, 0),
          hash_short:
            entry
            |> Map.get(:entry_hash, "")
            |> to_string()
            |> String.slice(0, 12)
        }
      end)

    # v53.0.0 / T-01: пассивные телеметрические хуки. Никаких новых кнопок и ПДн —
    # только обезличенные агрегаты BEAM и счётчики резолюций из реестра актора.
    compute = beam_compute_telemetry(audit_events)
    resolutions = resolution_telemetry(documents)
    nlvk_ok = FrontierDoc.Legal.NlvkValidityWatchdog.registry_ok?()

    json_resp(conn, 200, %{
      roles: roles,
      storage_adapter: storage_adapter,
      audit_events: audit_events,
      total_documents: total_documents,
      documents: documents,
      audit_chain: %{status: inspect(chain_status), verified_entries: chain_len},
      nlvk_watchdog_ok: nlvk_ok,
      compute_governance_telemetry: compute,
      resolution_control_telemetry: resolutions
    })
  end

  # ─── v53.0.0, Контур B: сторож валидности NLVK (read-only) ───
  get "/api/legal/nlvk/watchdog" do
    FrontierDoc.Web.Handlers.LegalAudit.nlvk_watchdog(conn)
  end

  # ─── v53.0.0, Контур B: теневая репетиция Diff(A, B) без мутации боевого состояния ───
  post "/api/legal/nlvk/shadow_rehearsal" do
    FrontierDoc.Web.Handlers.LegalAudit.shadow_rehearsal(conn)
  end

  get "/api/ocel2" do
    docs = DocumentActor.list_all_documents()
    audit = DocumentActor.list_full_audit_log()
    ocel = FrontierDoc.Telemetry.OcelExporter.export_ocel2_json(docs, audit)
    json_resp(conn, 200, ocel)
  end

  get "/api/simulate" do
    docs = DocumentActor.list_all_documents()
    sim = FrontierDoc.Telemetry.SimulationEngine.simulate_network_state(docs)
    json_resp(conn, 200, sim)
  end

  get "/api/federation/sync" do
    docs = DocumentActor.list_all_documents()
    audit = DocumentActor.list_full_audit_log()
    manifest = FrontierDoc.Storage.StorageEngine.build_federation_sync_manifest(docs, audit)
    json_resp(conn, 200, manifest)
  end

  get "/api/easd/workflow" do
    FrontierDoc.Web.Handlers.Easd.workflow(conn)
  end

  get "/api/easd/distribution_gate" do
    FrontierDoc.Web.Handlers.Easd.distribution_gate(conn)
  end

  get "/api/easd/smart_normative" do
    FrontierDoc.Web.Handlers.Easd.smart_normative(conn)
  end

  get "/api/workload/goal_seek" do
    conn = fetch_query_params(conn)

    params = %{
      employee_id: Map.get(conn.query_params, "employee_id", "ПТО-ИНЖ"),
      initial_required_minutes: parse_int(Map.get(conn.query_params, "init_min"), 960),
      ai_offloaded_minutes: parse_int(Map.get(conn.query_params, "ai_min"), 480),
      peer_shifted_minutes: parse_int(Map.get(conn.query_params, "peer_min"), 160),
      calm_ceiling_minutes: parse_int(Map.get(conn.query_params, "calm_max"), 384),
      batch_id: Map.get(conn.query_params, "batch_id", "AI-BATCH-ОЦ2-140"),
      delegated_microtasks_count: parse_int(Map.get(conn.query_params, "microtasks"), 118),
      directive_acts_in_batch: parse_int(Map.get(conn.query_params, "directives"), 0),
      max_task_amount_rub: parse_int(Map.get(conn.query_params, "max_rub"), 120_000),
      mchd_auto_limit_rub: parse_int(Map.get(conn.query_params, "mchd_limit"), 150_000),
      department_id: Map.get(conn.query_params, "dept_id", "ОЦ-2-ПТО"),
      initial_total_tasks: parse_int(Map.get(conn.query_params, "init_tasks"), 140),
      retained_human_tasks: parse_int(Map.get(conn.query_params, "ret_tasks"), 12),
      shifted_to_peers_tasks: parse_int(Map.get(conn.query_params, "shift_tasks"), 10),
      delegated_to_ai_tasks: parse_int(Map.get(conn.query_params, "ai_tasks"), 118)
    }

    res = FrontierDoc.Workload.GoalSeekRebalancerEngine.evaluate_goal_seek_rebalance(params)
    json_resp(conn, 200, res)
  end

  get "/api/events/stream" do
    conn =
      conn
      |> put_resp_content_type("text/event-stream")
      |> put_resp_header("cache-control", "no-cache")
      |> put_resp_header("connection", "keep-alive")
      |> put_resp_header("access-control-allow-origin", "*")
      |> send_chunked(200)

    # frames=N — поток из N кадров (самозавершается; так работают curl и тесты).
    # frames=0 — режим браузера: поток держится, EventSource переподключается сам.
    frames = parse_int(conn.query_params["frames"], 3)

    case frames do
      0 -> stream_sse_forever(conn, 1)
      n -> stream_sse(conn, n, 1)
    end
  end

  get "/api/edo/medo_etran_clearing" do
    conn = fetch_query_params(conn)

    params = %{
      upd_doc_id: Map.get(conn.query_params, "upd_id", "УПД-ФНС970-2026-503"),
      upd_format_version_x100: parse_int(Map.get(conn.query_params, "upd_fmt"), 503),
      mchd_cprr_active: Map.get(conn.query_params, "mchd_active", "true") != "false",
      upd_amount_rub: parse_int(Map.get(conn.query_params, "upd_rub"), 240_000),
      mchd_max_limit_rub: parse_int(Map.get(conn.query_params, "mchd_limit"), 300_000),
      etran_doc_id: Map.get(conn.query_params, "etran_id", "B2B-Клиринг-ГУ29-ФДУ92-774"),
      ukep_verified: Map.get(conn.query_params, "ukep_ok", "true") != "false",
      els_subaccount_balance_rub: parse_int(Map.get(conn.query_params, "els_rub"), 850_000),
      etran_tariff_charge_rub: parse_int(Map.get(conn.query_params, "charge_rub"), 195_000),
      medo_packet_id: Map.get(conn.query_params, "medo_id", "МЭДО-МИНТРАНС-2026-119"),
      medo_passport_valid: Map.get(conn.query_params, "medo_valid", "true") != "false",
      foiv_ukep_attached: Map.get(conn.query_params, "foiv_ukep", "true") != "false",
      elapsed_days: parse_int(Map.get(conn.query_params, "elapsed_days"), 5),
      statutory_deadline_days: parse_int(Map.get(conn.query_params, "deadline_days"), 15)
    }

    res = FrontierDoc.EDO.MedoEtranMchdClearingEngine.evaluate_external_edo_clearing(params)
    json_resp(conn, 200, res)
  end

  get "/api/easd/archival_epk" do
    FrontierDoc.Web.Handlers.Easd.archival_epk(conn)
  end

  get "/api/workload/feasibility" do
    conn = fetch_query_params(conn)

    params = %{
      employee_id: Map.get(conn.query_params, "employee_id", "ИСП-ОЦ2-ИНЖЕНЕР-01"),
      active_tasks_count: parse_int(Map.get(conn.query_params, "active_tasks"), 6),
      total_required_minutes: parse_int(Map.get(conn.query_params, "total_req_min"), 310),
      available_window_minutes: parse_int(Map.get(conn.query_params, "avail_min"), 480),
      closed_tasks_in_shift: parse_int(Map.get(conn.query_params, "closed_tasks"), 14),
      min_cognitive_minutes_per_task: parse_int(Map.get(conn.query_params, "min_cog_min"), 15),
      shift_window_minutes: parse_int(Map.get(conn.query_params, "shift_min"), 480),
      concurrent_wip_tasks: parse_int(Map.get(conn.query_params, "wip_tasks"), 6),
      max_safe_wip_limit: parse_int(Map.get(conn.query_params, "max_wip"), 10),
      context_switch_loss_pct: parse_int(Map.get(conn.query_params, "ctx_loss_pct"), 18)
    }

    res = FrontierDoc.Workload.HumanWorkloadFeasibilityEngine.evaluate_employee_workload(params)
    json_resp(conn, 200, res)
  end

  get "/api/easd/crew_briefing" do
    FrontierDoc.Web.Handlers.Easd.crew_briefing(conn)
  end

  get "/api/enterprise/sap_sandbox" do
    conn = fetch_query_params(conn)

    params = %{
      transaction_code: Map.get(conn.query_params, "tx_code", "MIRO->UPD-RECONCILE"),
      shell_ttfb_ms: parse_int(Map.get(conn.query_params, "ttfb_ms"), 18),
      max_shell_ttfb_ms: parse_int(Map.get(conn.query_params, "max_ttfb_ms"), 50),
      rfc_bapi_wrapped_in_typespec: Map.get(conn.query_params, "typespec_wrapped", "true") != "false",
      doc_id: Map.get(conn.query_params, "doc_id", "УПД-СМЕЖ-2026-802"),
      gost_streebog_bits: parse_int(Map.get(conn.query_params, "streebog_bits"), 256),
      mchd_format_version: parse_int(Map.get(conn.query_params, "mchd_version"), 3),
      cprr_status_active: Map.get(conn.query_params, "cprr_active", "true") != "false",
      rust_nif_panic_guarded: Map.get(conn.query_params, "panic_guarded", "true") != "false",
      sandbox_tier: parse_int(Map.get(conn.query_params, "sandbox_tier"), 3),
      cold_start_ms: parse_int(Map.get(conn.query_params, "cold_start_ms"), 115),
      max_tier_cold_start_ms: parse_int(Map.get(conn.query_params, "max_cold_start_ms"), 150),
      host_kernel_shared_docker: Map.get(conn.query_params, "shared_docker", "false") == "true",
      network_egress_denied: Map.get(conn.query_params, "egress_denied", "true") != "false"
    }

    res = FrontierDoc.Enterprise.SapMigrationSandboxEngine.evaluate_sap_and_sandbox_gate(params)
    json_resp(conn, 200, res)
  end

  get "/api/iot/atomvm" do
    conn = fetch_query_params(conn)

    params = %{
      boundary_id: Map.get(conn.query_params, "boundary_id", "FFI-GATE-WAGON-94810234"),
      schema_version: parse_int(Map.get(conn.query_params, "schema_version"), 25),
      payload_bytes: parse_int(Map.get(conn.query_params, "payload_bytes"), 512),
      max_frame_bytes: parse_int(Map.get(conn.query_params, "max_frame_bytes"), 4096),
      verified_decoder_tag: Map.get(conn.query_params, "verified_decoder_tag", "true") != "false",
      wagon_mcu_id: Map.get(conn.query_params, "wagon_mcu_id", "ESP32-ATOMVM-WAGON-94810234"),
      frame_magic_byte: parse_int(Map.get(conn.query_params, "frame_magic_byte"), 253),
      heap_used_bytes: parse_int(Map.get(conn.query_params, "heap_used_bytes"), 28_672),
      max_atomvm_heap_bytes: parse_int(Map.get(conn.query_params, "max_atomvm_heap_bytes"), 65_536),
      crc_valid: Map.get(conn.query_params, "crc_valid", "true") != "false",
      module_name: Map.get(conn.query_params, "module_name", "frontier_rules/frontiers/convoy_platooning_frontier"),
      erlang_exports_count: parse_int(Map.get(conn.query_params, "erlang_exports"), 3),
      js_exports_count: parse_int(Map.get(conn.query_params, "js_exports"), 3),
      atomvm_exports_count: parse_int(Map.get(conn.query_params, "atomvm_exports"), 3),
      divergent_target_signatures: parse_int(Map.get(conn.query_params, "divergent_sigs"), 0)
    }

    res = FrontierDoc.IoT.AtomVMEdgeGateway.evaluate_atomvm_edge_frame(params)
    json_resp(conn, 200, res)
  end

  get "/api/otp/supervision" do
    conn = fetch_query_params(conn)

    params = %{
      actor_id: Map.get(conn.query_params, "actor_id", "ACTOR-CONVOY-709"),
      mailbox_depth: parse_int(Map.get(conn.query_params, "mailbox_depth"), 42),
      max_mailbox_watermark: parse_int(Map.get(conn.query_params, "max_watermark"), 500),
      restarts_in_window: parse_int(Map.get(conn.query_params, "restarts"), 1),
      max_restarts: parse_int(Map.get(conn.query_params, "max_restarts"), 5),
      window_seconds: parse_int(Map.get(conn.query_params, "window_sec"), 60),
      from_vsn: parse_int(Map.get(conn.query_params, "from_vsn"), 24),
      to_vsn: parse_int(Map.get(conn.query_params, "to_vsn"), 25),
      state_schema_compatible: Map.get(conn.query_params, "compatible", "true") != "false"
    }

    res = FrontierDoc.OTP.SupervisionHotSwapEngine.evaluate_otp_resilience(params)
    json_resp(conn, 200, res)
  end

  get "/api/convoy/evaluate" do
    conn = fetch_query_params(conn)

    params = %{
      convoy_speed_kmh: parse_int(Map.get(conn.query_params, "convoy_speed"), 75),
      joining_speed_kmh: parse_int(Map.get(conn.query_params, "join_speed"), 74),
      gap_meters: parse_int(conn.query_params["gap_m"], 6),
      min_safe_gap_meters: parse_int(conn.query_params["min_gap_m"], 4),
      time_to_clear_switch_sec: parse_int(conn.query_params["clear_sec"], 12),
      safety_margin_sec: parse_int(conn.query_params["margin_sec"], 8),
      following_convoy_headway_sec: parse_int(conn.query_params["headway_sec"], 30),
      energy_saved_kwh: parse_int(conn.query_params["saved_kwh"], 420),
      slipstream_bonus_pct: parse_int(conn.query_params["bonus_pct"], 35)
    }

    res = FrontierDoc.Convoy.ConvoyPlatooningEngine.evaluate_convoy_maneuver(params)
    json_resp(conn, 200, res)
  end

  get "/api/bpms/evaluate" do
    conn = fetch_query_params(conn)
    c = parse_int(Map.get(conn.query_params, "c"), 420_000) * 1.0
    t = parse_int(Map.get(conn.query_params, "t"), 7)
    reserve = parse_int(Map.get(conn.query_params, "reserve"), 500_000) * 1.0
    branches = parse_int(Map.get(conn.query_params, "branches"), 2)
    timeouts = parse_int(Map.get(conn.query_params, "timeouts"), 0)

    res =
      FrontierDoc.BPMS.BpmnActorEngine.compute_annuity_and_transferred_effect(
        c,
        0.12,
        t,
        reserve,
        "GW-CURSUS-MAIN",
        branches,
        timeouts
      )

    json_resp(conn, 200, res)
  end

  # v66.5.0 (ТЗ №813, Контур 1): read-only выдача исторических схем BPMN 2.0,
  # собранных детерминированным HistoricalCorrespondenceBpmnBuilder из реестра
  # переписки. Чтение — под ACL/RBAC v66.4.1 (любая известная роль, включая
  # viewer); мутаций нет. Обработчик — FrontierDoc.Web.Handlers.HistoricalBpmn.
  get "/api/bpms/historical/catalog" do
    FrontierDoc.Web.Handlers.HistoricalBpmn.catalog(conn)
  end

  get "/api/bpms/historical/:pszri_number/bpmn" do
    FrontierDoc.Web.Handlers.HistoricalBpmn.bpmn(conn)
  end

  get "/api/cqrs/stream" do
    conn = fetch_query_params(conn)
    audit = DocumentActor.list_full_audit_log()

    max_seq =
      case Map.get(conn.query_params, "up_to_seq") do
        nil -> :infinity
        "" -> :infinity
        val -> parse_int(val, :infinity)
      end

    projection = FrontierDoc.CQRS.DocumentAggregate.replay_audit_stream(audit, max_seq)
    json_resp(conn, 200, projection)
  end

  get "/llms.txt" do
    llms_doc = """
    # FrontierDoc: Cursus Publicus & Открытая СЭД Enterprise Edition (v51.1.0)
    > Корпоративная СЭД, Открытая СЭД Корпорация «Синтез», межведомственный контур МЭДО/ФНС/B2B-Клиринг, Архив ЭПК и BPMS нового поколения на стеке Elixir (OTP 27) + Gleam 1.19.2 (Regulation-as-Code).
    > Архитектура защищена 32 детерминированными фронтирами Gleam (109 нормативных шифров), 33 теоремами Lean 4 и 93 мутационными тестами.

    ## Контракты API для ИИ-агентов и внешней интеграции (31 маршрут)
    - `GET  /healthz`                    : Проверка готовности узла BEAM OTP 27 и целостности цепи Меркла.
    - `POST /api/demo/reset`             : Мгновенный сброс демонстрационного стенда к эталонному набору документов.
    - `GET  /api/audit/export`           : Выгрузка криптографического пакета доказательств и всей цепи Меркла.
    - `GET  /api/state`                  : Неблокирующее чтение реестра документов из `:ets`, проверка цепочки Меркла и пассивные телеметрические хуки v53.
    - `GET  /api/legal/nlvk/watchdog`    : Контур B — сторож валидности NLVK (5 классов аномалий, UTC, read-only).
    - `POST /api/legal/nlvk/shadow_rehearsal` : Контур B — теневая репетиция Diff(A, B) на 120 документах Golden Corpus без мутации боевого состояния.
    - `POST /api/agent/draft`            : Поручение цифровому референту с циклом самоисправления через `FrontierGate.precheck_draft/2`.
    - `POST /api/dispatch`               : Подписание документа (`Ed25519` + `VerifiedPermit`) и веерная рассылка по подразделениям.
    - `POST /api/acknowledge`            : Квитирование или заявление коллизии подразделением с пересчётом кворума.
    - `POST /api/legal_hold`             : Наложение/снятие юридического удержания (`MOREQ-LEGAL-HOLD-FREEZE`).
    - `POST /api/revoke`                 : Отзыв акта с каскадной приостановкой дочерних документов в графе DAG (`CUI -> CIM -> IRS`).
    - `GET  /api/simulate`               : DES-прогноз выполнения 24-часового SLA квитирования и остатка бюджетов DAG.
    - `GET  /api/federation/sync`        : Федеративная сверка корней Меркла и клиринговых балансов 6 узлов (`:pg`).
    - `GET  /api/cqrs/stream`            : Event Sourcing реконструкция агрегатов на любой момент времени (`?up_to_seq=N`).
    - `GET  /api/ocel2`                  : Экспорт объектно-центричного графа событий `OCEL 2.0`.
    - `GET  /api/bpms/evaluate`          : Фронтир #13 — детерминизм шлюзов BPMN 2.0, аннуитет и защита перенесённого эффекта.
    - `GET  /api/convoy/evaluate`        : Фронтир #14 — кинематика виртуальной сцепки вагонов (Tail-Join, Peel-Off) и М2М-клиринг.
    - `GET  /api/otp/supervision`        : Фронтир #15 — контроль очереди акторов BEAM, супервизоров и Hot Code Swap `code_change/3`.
    - `GET  /api/iot/atomvm`             : Фронтир #16 — защита FFI-границы, кадры микроконтроллеров AtomVM/ESP32 (64 КБ) и паритет таргетов.
    - `GET  /api/enterprise/sap_sandbox` : Фронтир #17 — вытеснение SAP Logon (`Deferred Props <= 50 мс`), ГОСТ/МЧД 003 через Gleamler NIF и 3-уровневая песочница ИИ.
    - `GET  /api/easd/workflow`          : Фронтир #18 — делопроизводство Открытая СЭД Корпорация «Синтез» (РК и Редактор документа, Лист согласования, Резолюции и Поручения в РМР).
    - `GET  /api/easd/distribution_gate` : Фронтир #19 — сверка подписанного и визового экземпляров (пп. 2.61–2.63 Типового регламента СЭД), полнота Указателя рассылки и защита RBAC-152ФЗ.
    - `GET  /api/easd/crew_briefing`     : Фронтир #20 — шлюз Открытая СЭД -> АСОУ / АРМ Персонала / АС-Телеметрия (блокировка явки бригад без инструктажа по п. 6.10 Стандарту допуска ISO 45001 и квитирование ТРА станций).
    - `GET  /api/easd/smart_normative`   : Фронтир #21 — SMART-распоряжения (каскадная отмена заменяемых актов и сверка параметров текста и JSON АСОУ/диспетчерского центра).
    - `GET  /api/workload/feasibility`   : Фронтир #22 — математический контроль задач «В работе» (WIP ≤ 12, ρ ≤ 100%) и детектор аномалии «100 задач одним человеком».
    - `GET  /api/workload/goal_seek`     : Фронтир #23 — обратный решатель Goal-Seek в коридор «Спокойной кабины» [55%, 80%] (264..384 мин) и закон сохранения поручений Парето.
    - `GET  /api/edo/medo_etran_clearing`: Фронтир #24 — внешний ЮЗЭДО ФНС (УПД 5.03 по Приказу № ЕД-7-26/970@ + МЧД 003 ЦПРР), шлюз АС B2B-Клиринг (резерв ЕЛС субсчёт № 4.1) и МЭДО ФОИВ.
    - `GET  /api/admin/governance`       : Фронтир #25 — состояние Админ-панели СЭД, живых Feature Flags в `:ets`, матрицы замещения И.О., Номенклатуры дел и маршрутов.
    - `POST /api/admin/feature_flags`    : Фронтир #25 — детерминированная проверка и сохранение переключения Feature Flags в `:ets` и `:disk_log`.
    - `GET  /api/easd/archival_epk`       : Фронтир #26 — архивное делопроизводство, экспертиза ценности ЭПК, описи дел и акты о выделении к уничтожению (Раздел 6 Типового регламента СЭД).
    - `GET & POST /api/easd/ux_redline_hierarchy` : Фронтир #27 — Redline-Diff SMART, дерево резолюций «Матрёшка», конструктор маршрута с проверкой SoD.
    - `GET & POST /api/easd/core_services` : Слой II — прикладные сервисы Открытой СЭД и бенчмарк Golden Corpus Shadow Mode.
    - `GET & POST /api/easd/structured_authoring` : Фронтир #28 — структурированное авторство без ручного форматирования (Zero-Formatting AST, автошаблоны и SHA-256 справочники ИИ).
    - `GET & POST /api/simulation/monte_carlo_twin` : Фронтир #29 (Архитектор «Лаплас») — синхронная модель процесса ДО/ПОСЛЕ, ИИ-опросник, радиус поражения смежных процессов и симулятор Монте-Карло (10 000 прогонов на 1M+ людей и 12,5M+ ИИ-агентов до подписания).
    - `GET & POST /api/simulation/counterfactual_patch` : Фронтир #30 (Куратор-Верификатор «Эгида» & «Лаплас») — обратный стохастический синтезатор контрпредложений (P99 <= SLA, R_0 <= 0.85, минимальный AST-diff) и 30-суточный Time-Travel симулятор каскадных волн нагрузки.
    - `GET & POST /api/security/ten_attack_vectors
    - GET /api/storage/longevity_20yr` : Фронтиры #31 и #32 (Релиз v51.1.0) — 10 приоритетных фронтиров защиты от реальных векторов атак (ATK-01..ATK-10: агрегатные лимиты против салями, BEC смена реквизитов, Taint-tracking, первичный реестр, разделение агентов, Kill-Switch, темпоральная валидность, контур 152-ФЗ без ПДн в Меркле, защита от ритуальной подписи, Fail-Closed и Nonce Anti-Replay) и честная смета пилота на 50 000 агентов.
    - `GET  /api/events/stream`          : Поток Server-Sent Events (SSE с CORS) для синхронизации двух приложений (`Сервер :4000 <-> Клиент АРМ :4001`).
    - `GET  /openapi.json`               : Строгая схема OpenAPI 3.1 для property-based фаззинга через `Schemathesis`.
    """

    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, llms_doc)
  end

  get "/openapi.json" do
    schema = %{
      openapi: "3.1.0",
      info: %{
        title: "FrontierDoc Enterprise Открытая СЭД, МЭДО/ФНС/B2B-Клиринг, Архив ЭПК, ECM & BPMS API",
        version: @version,
        description:
          "TypeSpec-derived strict contract for Schemathesis property-based fuzzing across 32 Gleam frontiers (109 normative codes)"
      },
      paths: %{
        "/api/messages/send" => %{
          "post" => %{
            "summary" => "0.1.0: отправить сообщение от участника к участнику",
            "requestBody" => %{
              "required" => true,
              "content" => %{
                "application/json" => %{
                  "schema" => %{"type" => "object", "required" => ["from", "to", "subject", "body"]}
                }
              }
            },
            "responses" => %{
              "201" => %{"description" => "created"},
              "403" => %{"description" => "actor mismatch"},
              "422" => %{"description" => "invalid payload"}
            }
          }
        },
        "/api/messages/inbox" => %{
          "get" => %{
            "summary" => "0.1.0: входящие/исходящие (?participant=&direction=&since=)",
            "responses" => %{"200" => %{"description" => "OK"}, "422" => %{"description" => "missing participant"}}
          }
        },
        "/api/messages/{id}/ack" => %{
          "post" => %{
            "summary" => "0.1.0: подтвердить/ответить",
            "responses" => %{"200" => %{"description" => "updated"}, "404" => %{"description" => "not found"}}
          }
        },
        "/healthz" => %{
          "get" => %{
            "summary" => "OTP 27 & Merkle chain healthcheck",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/demo/reset" => %{
          "post" => %{
            "summary" => "Reset demo state to 6 seed documents",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/audit/export" => %{
          "get" => %{
            "summary" => "Export signed Merkle audit bundle",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/state" => %{
          "get" => %{
            "summary" => "Get ETS state, Merkle chain status and passive v53 telemetry",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/meetings/preflight" => %{
          "get" => %{
            "summary" =>
              "М6: спокойное решение о нулевом совещании по кворуму, повторным подтверждениям, повестке, переработке и отдаче (параметры: meeting_id, confirmed, required, duplicates, agenda, elapsed_seconds, reglament_seconds, grade_codes, linked_resolutions_effect_rub)",
            "responses" => %{"200" => %{"description" => "OK"}}
          },
          "post" => %{
            "summary" =>
              "M6 preflight: JSON body meeting_id, duration_minutes (1..480), confirmed, required, duplicates, agenda, participants[{grade_code,status}], optional linked_resolutions_effect_rub; returns call_needed, reason_codes and anonymous cost fields",
            "responses" => %{"200" => %{"description" => "OK"}, "400" => %{"description" => "Invalid request"}}
          }
        },
        "/api/legal/nlvk/watchdog" => %{
          "get" => %{
            "summary" => "NLVK validity watchdog: 5 anomaly classes, UTC, read-only",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/legal/nlvk/shadow_rehearsal" => %{
          "post" => %{
            "summary" => "Shadow rehearsal Diff(A, B) on 120-document Golden Corpus (fail-closed promotion gate)",
            "responses" => %{"200" => %{"description" => "OK"}, "400" => %{"description" => "Invalid rules"}}
          }
        },
        "/api/agent/draft" => %{
          "post" => %{
            "summary" => "Draft with Gleam self-repair loop",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/dispatch" => %{
          "post" => %{
            "summary" => "Verify across Gleam frontiers, sign with Ed25519, and broadcast",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/acknowledge" => %{
          "post" => %{
            "summary" => "Acknowledge or dispute document in province",
            "responses" => %{"200" => %{"description" => "OK"}, "404" => %{"description" => "Not Found"}}
          }
        },
        "/api/legal_hold" => %{
          "post" => %{
            "summary" => "Toggle MoReq2010 M09 Legal Hold freeze",
            "responses" => %{"200" => %{"description" => "OK"}, "404" => %{"description" => "Not Found"}}
          }
        },
        "/api/revoke" => %{
          "post" => %{
            "summary" => "Revoke parent document and cascade suspend DAG descendants",
            "responses" => %{
              "200" => %{"description" => "OK"},
              "423" => %{"description" => "Locked by Legal Hold"},
              "404" => %{"description" => "Not Found"}
            }
          }
        },
        "/api/simulate" => %{
          "get" => %{
            "summary" => "Run DES simulation for 24h SLA and DAG budgets",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/federation/sync" => %{
          "get" => %{
            "summary" => "Verify federated Merkle roots across 6 nodes",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/cqrs/stream" => %{
          "get" => %{
            "summary" => "Replay CQRS event stream up to sequence N",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/ocel2" => %{
          "get" => %{"summary" => "Export OCEL 2.0 event graph", "responses" => %{"200" => %{"description" => "OK"}}}
        },
        "/api/bpms/evaluate" => %{
          "get" => %{
            "summary" => "Frontier 13: BPMN 2.0 gateway determinism and annuity shield",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/convoy/evaluate" => %{
          "get" => %{
            "summary" => "Frontier 14: Autonomous wagon convoy kinematics and M2M clearing",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/otp/supervision" => %{
          "get" => %{
            "summary" => "Frontier 15: BEAM mailbox backpressure, supervisor restarts, and hot code swap",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/iot/atomvm" => %{
          "get" => %{
            "summary" => "Frontier 16: FFI boundary guard, AtomVM ESP32 64KB telemetry, and multi-target parity",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/enterprise/sap_sandbox" => %{
          "get" => %{
            "summary" => "Frontier 17: SAP Logon replacement SLA, GOST/MChD 003 Gleamler NIF, and 3-tier AI sandbox",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/easd/workflow" => %{
          "get" => %{
            "summary" =>
              "Frontier 18: CORP Открытая СЭД registration card, document editor, approval sheet, and resolution control",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/easd/distribution_gate" => %{
          "get" => %{
            "summary" =>
              "Frontier 19: Exemplar hash match, distribution list completeness, and restricted access recipient gate",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/easd/crew_briefing" => %{
          "get" => %{
            "summary" =>
              "Frontier 20: CORP shift crew briefing admission lock, 72h offline sync, and facility technological act acknowledgment",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/easd/smart_normative" => %{
          "get" => %{
            "summary" =>
              "Frontier 21: SMART order supersede cascade, text-to-JSON parameter verification, and cross-ref integrity",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/workload/feasibility" => %{
          "get" => %{
            "summary" =>
              "Frontier 22: Human WIP capacity feasibility, anti-rubber-stamping 100+ tasks detector, and context-switch bound",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/workload/goal_seek" => %{
          "get" => %{
            "summary" =>
              "Frontier 23: Goal-Seek calm corridor [264..384 min] solver, MChD 003 AI batch safety, and Pareto task conservation",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/edo/medo_etran_clearing" => %{
          "get" => %{
            "summary" =>
              "Frontier 24: FNS UPD 5.03 (Order 970@) + CPRR MChD 003, CORP B2B_CLEARING ELS subaccount 4.1 prepay, and MEDO FOIV gateway",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/admin/governance" => %{
          "get" => %{
            "summary" =>
              "Frontier 25: Состояние Админ-панели СЭД, живых Feature Flags в :ets, матрицы замещения и Номенклатуры дел",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/admin/feature_flags" => %{
          "post" => %{
            "summary" =>
              "Frontier 25: Верификация переключения Feature Flags и правил замещения И.О. с сохранением в :ets",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/easd/core_services" => %{
          "get" => %{
            "summary" =>
              "Прикладные сервисные функции СЭД (Слой II: Лист ознакомления, штрих-код ГОСТ, парсер протоколов, Протокол разногласий и Golden Corpus Shadow Mode)",
            "responses" => %{"200" => %{"description" => "OK"}}
          },
          "post" => %{
            "summary" =>
              "Выполнение прикладной функции СЭД и бенчмарка Golden Corpus без создания избыточных фронтиров",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/easd/ux_redline_hierarchy" => %{
          "get" => %{
            "summary" =>
              "Состояние Redline-Diff SMART-параметров, дерева Матрёшка резолюций и конструктора маршрутов (Фронтир №27)",
            "responses" => %{"200" => %{"description" => "OK"}}
          },
          "post" => %{
            "summary" => "Верификация Redline-Diff, иерархии поручений и маршрутов согласования через Фронтир №27",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/easd/structured_authoring" => %{
          "get" => %{
            "summary" => "Frontier 28: Zero-Formatting Structured Content Authoring AST and SemanticTemplateEngine",
            "responses" => %{"200" => %{"description" => "OK"}}
          },
          "post" => %{
            "summary" => "Verify semantic AST without manual formatting via Frontier 28",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/simulation/monte_carlo_twin" => %{
          "get" => %{
            "summary" =>
              "Frontier 29 (Laplace): Process Twin DO/POSLE delta, blast radius, and 10,000-run Monte-Carlo P99 & 10M+ AI swarm stability gate",
            "responses" => %{"200" => %{"description" => "OK"}}
          },
          "post" => %{
            "summary" => "Run pre-signing Monte-Carlo simulation and process twin verification via Frontier 29",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/simulation/counterfactual_patch" => %{
          "get" => %{
            "summary" =>
              "Frontier 30 (Aegis & Laplace): Inverse Counterfactual Process Patch Synthesizer and 30-day Time-Travel Wave simulator",
            "responses" => %{"200" => %{"description" => "OK"}}
          },
          "post" => %{
            "summary" => "Synthesize and verify counterfactual process patch and 30-day wave stability via Frontier 30",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/security/ten_attack_vectors" => %{
          "get" => %{
            "summary" =>
              "Frontiers 31 & 32: 10 real-world adversarial attack-vector gates (ATK-01..ATK-10) and honest 50k pilot cost model",
            "responses" => %{"200" => %{"description" => "OK"}}
          },
          "post" => %{
            "summary" => "Verify operation against all 10 adversarial attack vectors (Frontiers 31 & 32)",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/storage/longevity_20yr" => %{
          "get" => %{
            "summary" => "Frontier #7 20-Year Longevity Bitemporal & OAIS Capsule",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/easd/archival_epk" => %{
          "get" => %{
            "summary" =>
              "Frontier 26: Архивное делопроизводство, экспертиза ценности ЭПК, описи дел и акты о выделении к уничтожению (Типовой регламент СЭД разд. 6)",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        },
        "/api/events/stream" => %{
          "get" => %{
            "summary" => "Dual-App Server (:4000) <-> Client (:4001) SSE real-time synchronization stream",
            "responses" => %{"200" => %{"description" => "OK"}}
          }
        }
      }
    }

    json_resp(conn, 200, schema)
  end

  post "/api/agent/draft" do
    case resolve_domain_role(conn, conn.body_params) do
      {:ok, role_info} ->
        params = conn.body_params

        instruction =
          Map.get(
            params,
            "instruction",
            "Срочно пропустить состав через Галлию с загрузкой 92% и интервалом 2 минуты на 220 тыс"
          )

        supervisor_mandate = %{
          mandate_id: role_info.mandate_id,
          signer_name: role_info.signer_name,
          role: role_info.role,
          home_unit: role_info.home_unit,
          evectio_valid: true
        }

        case AgentWorker.draft_with_self_repair(instruction, supervisor_mandate) do
          {:ok, result} ->
            json_resp(conn, 200, %{result: "ready_for_signature", data: result})

          {:needs_human, info} ->
            json_resp(conn, 200, %{result: "needs_human", data: info})
        end

      {:error, _reason} ->
        domain_role_denied(conn)
    end
  end

  # v66.1.1 (№567 §2): серверный прокси демо-помощника. Демо-ключ — только
  # из окружения VPS, BYOK сюда не принимается. Fail-closed по квотам/ключу.
  post "/api/ai/demo-assist" do
    params = conn.body_params || %{}
    ip = client_ip(conn)

    request = %{
      ip: ip,
      prompt: Map.get(params, "prompt", ""),
      estimated_cost_usd: Map.get(params, "estimated_cost_usd", 0.005)
    }

    # Ключ в теле — ошибка клиента (BYOK живёт в sessionStorage браузера).
    request =
      if Map.has_key?(params, "api_key") or Map.has_key?(params, "authorization"),
        do: Map.put(request, :api_key, :present),
        else: request

    case FrontierDoc.Ai.DemoAssistProxy.assist(request) do
      {:ok, %{text: text, quota: quota}} ->
        json_resp(conn, 200, %{result: "ok", text: text, quota: quota, source: "server-demo-key"})

      {:error, status, code} ->
        json_resp(conn, status, %{error: code, hint: demo_assist_hint(code)})
    end
  end

  defp demo_assist_hint("DEMO_QUOTA_EXCEEDED"),
    do: "Демо-квота исчерпана (10/мин, 60/час, $0.50/сутки). Подключите свой ключ (BYOK)."

  defp demo_assist_hint("BYOK_NOT_ACCEPTED_SERVER_SIDE"),
    do: "Ключ провайдера не передаётся на сервер: он остаётся в sessionStorage браузера."

  defp demo_assist_hint(_), do: "Демо-помощник недоступен — повторите позже."

  # XFF-QUOTA: X-Forwarded-For учитывается только за явно доверенным proxy.
  defp client_ip(conn), do: ClientIp.resolve(conn)

  post "/api/dispatch" do
    case resolve_domain_role(conn, conn.body_params) do
      {:ok, role_info} ->
        params = conn.body_params

        evectio_valid = Map.get(params, "evectio_valid", true) in [true, "true", "on", 1]
        actor_mode = Map.get(params, "actor_kind", "human")

        actor_kind =
          if actor_mode == "ai_agent" do
            {:ai_agent, role_info.role, 500_000}
          else
            :human
          end

        signer_name =
          if actor_mode == "ai_agent" do
            "Цифровой референт (" <> role_info.signer_name <> ")"
          else
            role_info.signer_name
          end

        mandate = %{
          mandate_id: role_info.mandate_id,
          signer_name: signer_name,
          role: role_info.role,
          home_unit: role_info.home_unit,
          actor_kind: actor_kind,
          evectio_valid: evectio_valid
        }

        doc_type = Map.get(params, "doc_type", "cui_capacity")

        payload =
          case doc_type do
            "cim_consignment" ->
              %{
                type: :cim_consignment,
                cargo: Map.get(params, "cargo", "Груз международного сообщения CIM"),
                axle_x10: parse_int(Map.get(params, "axle_x10"), 210),
                is_rid: Map.get(params, "is_rid", false) in [true, "true", "on", 1],
                un_code: Map.get(params, "un_code", "")
              }

            "irs_settlement" ->
              %{
                type: :irs_settlement,
                period: Map.get(params, "period", "1721 Q4"),
                contract_max: parse_int(Map.get(params, "contract_max"), 500_000)
              }

            _ ->
              %{
                type: :cui_capacity,
                corridor: Map.get(params, "corridor", "Санкт-Петербург — Шлиссельбург"),
                util_pct: parse_int(Map.get(params, "util_pct"), 75),
                headway_min: parse_int(Map.get(params, "headway_min"), 5)
              }
          end

        sla_policy =
          case {Map.get(params, "ack_sla_hours"), Map.get(params, "retention_years")} do
            {nil, nil} -> nil
            {hrs, yrs} -> %{ack_sla_hours: parse_int(hrs, 24), retention_years: parse_int(yrs, 10)}
          end

        doc_map = %{
          doc_id: Map.get(params, "doc_id", "DOC-#{:erlang.unique_integer([:positive])}"),
          title: Map.get(params, "title", "Директива Cursus Publicus"),
          amount_sesterces: parse_int(Map.get(params, "amount_sesterces"), 150_000),
          parent_doc_id: Map.get(params, "parent_doc_id"),
          sla_policy: sla_policy,
          classification: Map.get(params, "classification", :internal_use),
          payload: payload
        }

        expected_fp = Map.get(params, "expected_fingerprint")

        target_units =
          case Map.get(params, "target_units") do
            list when is_list(list) and list != [] -> list
            _ -> ["PROV-GALLIA", "PROV-HISPANIA", "PROV-SYRIA", "PROV-AEGYPTUS"]
          end

        case DocumentActor.sign_and_broadcast(DocumentActor, mandate, doc_map, target_units, expected_fp) do
          # Fail-Closed: хранилище недоступно — 503, без фантомной записи в ETS.
          {:error, reason} when reason in [:postgres_unavailable] ->
            json_resp(conn, 503, %{
              error: "storage_unavailable",
              detail: "Хранилище Tier 3 недоступно. Документ не сохранён.",
              allowed: false,
              reason_codes: ["STORAGE-UNAVAILABLE"],
              hint: "Проверьте DATABASE_URL и доступность PostgreSQL, затем повторите."
            })

          {:ok, record} ->
            record = normalize_dispatch_record(record)

            json_resp(conn, 200, %{
              result: "broadcasted",
              allowed: true,
              doc_id: record.doc_id,
              reason_codes: [],
              hint: "Документ прошёл все фронтиры и разослан адресатам.",
              document: record
            })

          {:quarantine, record} ->
            record = normalize_dispatch_record(record)

            codes =
              record
              |> Map.get(:violations, [])
              |> Enum.map(& &1.regulation_code)
              |> Enum.uniq()

            json_resp(conn, 200, %{
              result: "quarantined",
              allowed: false,
              doc_id: record.doc_id,
              reason_codes: codes,
              hint: quarantine_hint(codes),
              document: record
            })
        end

      {:error, _reason} ->
        domain_role_denied(conn)
    end
  end

  post "/api/acknowledge" do
    case resolve_domain_role(conn, conn.body_params) do
      {:ok, role_info} ->
        params = conn.body_params
        doc_id = Map.get(params, "doc_id", "")

        status =
          case Map.get(params, "status", "acknowledged") do
            "disputed" -> :disputed
            _ -> :acknowledged
          end

        note = Map.get(params, "note", "Получено и принято к исполнению в подразделении")

        case DocumentActor.acknowledge_receipt(
               DocumentActor,
               doc_id,
               role_info.unit_code,
               "#{role_info.signer_name} (#{role_info.unit_code})",
               status,
               note
             ) do
          {:ok, updated} ->
            json_resp(conn, 200, %{result: "ok", document: updated})

          {:error, reason} ->
            json_resp(conn, 404, %{result: "error", reason: reason})
        end

      {:error, _reason} ->
        domain_role_denied(conn)
    end
  end

  post "/api/revoke" do
    case resolve_domain_role(conn, conn.body_params) do
      {:ok, role_info} ->
        params = conn.body_params
        doc_id = Map.get(params, "doc_id", "")
        reason = Map.get(params, "reason", "Отозвано решением Центра")

        case DocumentActor.revoke_document(DocumentActor, doc_id, role_info.signer_name, reason) do
          {:ok, doc, cascaded_ids} ->
            json_resp(conn, 200, %{result: "revoked", document: doc, cascaded_suspended: cascaded_ids})

          {:error, :legal_hold_active, violations, doc} ->
            json_resp(conn, 423, %{result: "blocked_by_legal_hold", violations: violations, document: doc})

          {:error, err} ->
            json_resp(conn, 404, %{result: "error", reason: err})
        end

      {:error, _reason} ->
        domain_role_denied(conn)
    end
  end

  post "/api/legal_hold" do
    case resolve_domain_role(conn, conn.body_params) do
      {:ok, role_info} ->
        params = conn.body_params
        doc_id = Map.get(params, "doc_id", "")
        active = Map.get(params, "active", true) in [true, "true", "on", 1]
        reason = Map.get(params, "reason", "Судебно-арбитражное удержание (Legal Hold)")

        case DocumentActor.set_legal_hold(DocumentActor, doc_id, active, role_info.signer_name, reason) do
          {:ok, updated} ->
            json_resp(conn, 200, %{result: "ok", document: updated})

          {:error, err} ->
            json_resp(conn, 404, %{result: "error", reason: err})
        end

      {:error, _reason} ->
        domain_role_denied(conn)
    end
  end

  get "/api/admin/governance" do
    FrontierDoc.Web.Handlers.Admin.governance(conn)
  end

  post "/api/admin/feature_flags" do
    FrontierDoc.Web.Handlers.Admin.feature_flags(conn)
  end

  get "/api/easd/ux_redline_hierarchy" do
    FrontierDoc.Web.Handlers.Easd.ux_redline_hierarchy_get(conn)
  end

  post "/api/easd/ux_redline_hierarchy" do
    FrontierDoc.Web.Handlers.Easd.ux_redline_hierarchy_post(conn)
  end

  get "/api/easd/structured_authoring" do
    FrontierDoc.Web.Handlers.Easd.structured_authoring_get(conn)
  end

  post "/api/easd/structured_authoring" do
    FrontierDoc.Web.Handlers.Easd.structured_authoring_post(conn)
  end

  get "/api/simulation/monte_carlo_twin" do
    conn = fetch_query_params(conn)
    res = FrontierDoc.Simulation.MonteCarloProcessTwinEngine.evaluate_monte_carlo_twin(conn.query_params)
    json_resp(conn, 200, res)
  end

  post "/api/simulation/monte_carlo_twin" do
    res = FrontierDoc.Simulation.MonteCarloProcessTwinEngine.evaluate_monte_carlo_twin(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  get "/api/simulation/counterfactual_patch" do
    conn = fetch_query_params(conn)
    res = FrontierDoc.Simulation.CounterfactualPatchSynthesizerEngine.evaluate_counterfactual_patch(conn.query_params)
    json_resp(conn, 200, res)
  end

  post "/api/simulation/counterfactual_patch" do
    res =
      FrontierDoc.Simulation.CounterfactualPatchSynthesizerEngine.evaluate_counterfactual_patch(conn.body_params || %{})

    json_resp(conn, 200, res)
  end

  get "/api/security/ten_attack_vectors" do
    conn = fetch_query_params(conn)
    res = FrontierDoc.Security.AgentThreatVectorsEngine.evaluate_ten_attack_vectors(conn.query_params)
    json_resp(conn, 200, res)
  end

  post "/api/security/ten_attack_vectors" do
    res = FrontierDoc.Security.AgentThreatVectorsEngine.evaluate_ten_attack_vectors(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  # T37 (№358; ТЗ №794 Контур 1, v66.4.1): сброс автостопа ТОЛЬКО по верифицированной
  # подписи владельца-человека. Булево поле `human_signed` из тела запроса больше
  # НЕ читается и НЕ доверяется (модель угроз Zed 2026-12-06: «сброс KILL_SWITCH
  # по булеву полю»). Обязательна Ed25519-подпись зарегистрированного ключа
  # владельца (X-Owner-Key-Id/Timestamp/Nonce/Signature) поверх канонического
  # payload METHOD\nPATH\nTIMESTAMP\nNONCE\nSHA256_HEX(body); окно ±60 с и
  # одноразовый nonce против replay. Отсутствующая, невалидная или повторная
  # подпись — 403 fail-closed с явным кодом. Доступ к маршруту дополнительно
  # закрыт ACL-плагом (роль не ниже admin).
  post "/api/security/t37/reset" do
    raw_body = conn.assigns[:raw_body]

    if is_binary(raw_body) do
      case FrontierDoc.Security.OwnerSignature.verify_conn(conn, raw_body) do
        :ok ->
          case FrontierDoc.Security.T37CircuitBreaker.reset(true) do
            :ok ->
              json_resp(conn, 200, %{status: :reset, by: :human_owner})

            {:error, reason} ->
              json_resp(conn, 403, %{error: reason})
          end

        {:error, code} ->
          json_resp(conn, 403, %{
            error: code,
            reset: :human_signature_only,
            hint:
              "Требуется Ed25519-подпись зарегистрированного ключа владельца: X-Owner-Key-Id, X-Owner-Timestamp, X-Owner-Nonce, X-Owner-Signature"
          })
      end
    else
      # Fail-closed (аудит v66.4.1, F4): тело не прочитано (превышен лимит
      # 12 МБ) — подпись не покрывает фактический запрос. Раньше nil
      # подменялся пустой строкой, и подпись по пустому телу проходила.
      json_resp(conn, 403, %{
        error: :owner_signature_required,
        reset: :human_signature_only,
        hint: "Тело запроса не прочитано (превышен лимит) — подпись не покрывает запрос"
      })
    end
  end

  get "/api/easd/core_services" do
    FrontierDoc.Web.Handlers.Easd.core_services_get(conn)
  end

  post "/api/easd/core_services" do
    FrontierDoc.Web.Handlers.Easd.core_services_post(conn)
  end

  get "/api/storage/longevity_20yr" do
    conn = fetch_query_params(conn)
    res = FrontierDoc.Storage.StorageEngine.evaluate_20yr_longevity_architecture(conn.query_params)
    json_resp(conn, 200, res)
  end

  post "/api/storage/longevity_20yr" do
    res = FrontierDoc.Storage.StorageEngine.evaluate_20yr_longevity_architecture(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  # ─── v57.0.0 Слой II: реестр документации, ветки обсуждений и WebRTC P2P ───
  # Доверие SDP и авторство комментариев проверяются сервером (V57TrustGuard),
  # клиентские поля author_kind / signature в запросе не влияют на решение.
  get "/api/v1/dogfooding/documents" do
    FrontierDoc.Web.Handlers.V1Dogfooding.documents(conn)
  end

  post "/api/v1/dogfooding/documents" do
    FrontierDoc.Web.Handlers.V1Dogfooding.register_document(conn)
  end

  get "/api/v1/dogfooding/documents/:doc_id/discussions" do
    FrontierDoc.Web.Handlers.V1Dogfooding.discussions(conn)
  end

  post "/api/v1/dogfooding/documents/:doc_id/discussions" do
    FrontierDoc.Web.Handlers.V1Dogfooding.add_discussion(conn)
  end

  post "/api/v1/dogfooding/diagnostics" do
    FrontierDoc.Web.Handlers.V1Dogfooding.diagnostics(conn)
  end

  get "/api/v1/dogfooding/events/stream" do
    FrontierDoc.Web.Handlers.V1Dogfooding.events_stream(conn)
  end

  # ─── 0.1.0: обмен сообщениями между двумя живыми участниками ───
  get "/api/messages/events" do
    FrontierDoc.Web.Handlers.Messages.events(conn)
  end

  # ADR-010: общий токен-дизайн доступен всегда (не исторический контур).
  get "/ui/tokens.css" do
    path = Path.join(Application.app_dir(:frontier_doc, "priv"), "ui/tokens.css")

    conn
    |> put_resp_content_type("text/css")
    |> send_file(200, path)
  end

  # ADR-010: отдельный showcase-контур, тоже под флагом.
  get "/showcase/1885" do
    case historical_1885_guard(conn) do
      {:error, conn} ->
        conn

      {:ok, conn} ->
        html = File.read!(Path.join(Application.app_dir(:frontier_doc, "priv"), "historical_1885/showcase_1885.html"))

        conn
        |> put_resp_content_type("text/html")
        |> send_resp(200, html)
    end
  end

  # ADR-010: статические ресурсы исторического контура (fulltexts/pszri_*.json,
  # tokens.css и др.) — только под флагом, при 0 → 404.
  get "/historical_1885/*path" do
    case historical_1885_guard(conn) do
      {:error, conn} ->
        conn

      {:ok, conn} ->
        # Префикс `/historical_1885` — один сегмент path_info (в отличие от
        # `/app/static`, где сегментов два).
        segments = Enum.drop(conn.path_info, 1)

        case safe_historical_static_path(segments) do
          {:ok, path} when is_binary(path) and byte_size(path) > 0 ->
            if File.regular?(path) do
              conn
              |> put_resp_content_type(mime_for(path))
              |> send_file(200, path)
            else
              send_resp(conn, 404, "Not Found")
            end

          :error ->
            send_resp(conn, 403, "Forbidden historical path")
        end
    end
  end

  # ADR-010: исторический контур выключен по умолчанию (fail-closed 404).
  defp historical_1885_enabled? do
    System.get_env("FRONTIERDOC_HISTORICAL_1885") == "1"
  end

  defp historical_1885_guard(conn) do
    if historical_1885_enabled?() do
      {:ok, conn}
    else
      {:error, conn |> send_resp(404, "not found") |> halt()}
    end
  end

  # ─── v0.2.0 / ADR-010: исторический контур «Год 1885» под флагом ───
  get "/api/sim/year1885/state" do
    case historical_1885_guard(conn) do
      {:ok, conn} ->
        json_resp(conn, 200, elem(FrontierDocHistorical.Year1885.state(), 1))

      {:error, conn} ->
        conn
    end
  end

  post "/api/sim/year1885/reset" do
    case historical_1885_guard(conn) do
      {:ok, conn} ->
        json_resp(conn, 200, elem(FrontierDocHistorical.Year1885.reset(), 1))

      {:error, conn} ->
        conn
    end
  end

  post "/api/sim/year1885/step" do
    case historical_1885_guard(conn) do
      {:ok, conn} ->
        json_resp(conn, 200, elem(FrontierDocHistorical.Year1885.step(), 1))

      {:error, conn} ->
        conn
    end
  end

  post "/api/sim/year1885/run" do
    case historical_1885_guard(conn) do
      {:ok, conn} ->
        json_resp(conn, 200, elem(FrontierDocHistorical.Year1885.run(), 1))

      {:error, conn} ->
        conn
    end
  end

  post "/api/sim/year1885/intervene" do
    case historical_1885_guard(conn) do
      {:ok, conn} ->
        params = if is_map(conn.body_params), do: conn.body_params, else: %{}

        case FrontierDocHistorical.Year1885.intervene(
               Map.get(params, "role", ""),
               Map.get(params, "text", "")
             ) do
          {:ok, result} -> json_resp(conn, 200, result)
          {:error, reason} -> json_resp(conn, 403, %{error: Atom.to_string(reason)})
        end

      {:error, conn} ->
        conn
    end
  end

  post "/api/messages/send" do
    FrontierDoc.Web.Handlers.Messages.send(conn)
  end

  get "/api/messages/inbox" do
    FrontierDoc.Web.Handlers.Messages.inbox(conn)
  end

  post "/api/messages/:id/ack" do
    FrontierDoc.Web.Handlers.Messages.ack(conn)
  end

  # SDP проверяется внутри relay_sdp/3 через V57TrustGuard.verify_sdp_envelope/3
  # (Ed25519 + TTL + anti-replay nonce). Клиент не передаёт время и ключ пира.
  get "/api/v1/webrtc/rooms/:room_id/events" do
    conn = fetch_query_params(conn)
    room_id = conn.path_params["room_id"]
    requested_peer = to_string(Map.get(conn.query_params, "peer_id", ""))

    with {:ok, subject} <- authenticated_subject(conn),
         :ok <- check_requested_peer(requested_peer, subject),
         {:ok, pub_key} <- decode_pub_key(conn) do
      # SEC-RTC-01: peer_id == server-side Subject, pubkey привязан к этому peer_id.
      case WebRtcSignaling.join_room(WebRtcSignaling, room_id, subject, pub_key, self(), subject) do
        {:ok, info} ->
          conn =
            conn
            |> put_resp_content_type("text/event-stream")
            |> put_resp_header("cache-control", "no-cache")
            |> put_resp_header("connection", "keep-alive")
            |> send_chunked(200)

          case chunk(conn, "event: room_joined\ndata: " <> Jason.encode!(info) <> "\n\n") do
            {:ok, conn} -> stream_webrtc_sse(conn, parse_int(conn.query_params["frames"], 3))
            {:error, _} -> conn
          end

        {:deny, reason} ->
          json_resp(conn, 403, %{error: Atom.to_string(reason)})

        {:error, :peer_identity_conflict} ->
          json_resp(conn, 403, %{error: "peer_identity_conflict"})

        {:error, reason} ->
          json_resp(conn, 400, %{error: Atom.to_string(reason)})
      end
    else
      {:error, :participant_unmapped} ->
        json_resp(conn, 403, %{error: "participant_unmapped"})

      {:error, :peer_identity_mismatch} ->
        json_resp(conn, 403, %{error: "peer_identity_mismatch"})

      {:error, :invalid_public_key} ->
        json_resp(conn, 400, %{error: "invalid_public_key"})
    end
  end

  post "/api/v1/webrtc/rooms/:room_id/sdp/offer" do
    v57_relay_sdp(conn, "offer")
  end

  post "/api/v1/webrtc/rooms/:room_id/sdp/answer" do
    v57_relay_sdp(conn, "answer")
  end

  # ─── ADR-012 Stage 1: auth, CMS commands, AI assistant, promotion gate ───
  alias FrontierDoc.Web.Handlers.{Stage1Ai, Stage1Auth, Stage1Cms, Stage1Promotion}

  post "/api/auth/login" do
    Stage1Auth.login(conn, conn.body_params)
  end

  post "/api/auth/register" do
    Stage1Auth.register(conn, conn.body_params)
  end

  post "/api/auth/invite/accept" do
    Stage1Auth.accept_invite(conn, conn.body_params)
  end

  post "/api/auth/logout" do
    Stage1Auth.logout(conn, conn.body_params)
  end

  get "/api/auth/me" do
    Stage1Auth.me(conn, conn.query_params)
  end

  post "/api/cms/commands/preview" do
    Stage1Cms.preview(conn, conn.body_params)
  end

  post "/api/cms/ai-admin/plan" do
    Stage1Cms.plan(conn, conn.body_params)
  end

  post "/api/cms/commands" do
    Stage1Cms.commands(conn, conn.body_params)
  end

  get "/api/cms/audit" do
    Stage1Cms.audit(conn, conn.query_params)
  end

  post "/api/ai/assistant/chat" do
    Stage1Ai.chat(conn, conn.body_params)
  end

  post "/api/promotion-gate/requests" do
    Stage1Promotion.create(conn, conn.body_params)
  end

  get "/api/promotion-gate/requests/:request_id" do
    Stage1Promotion.show(conn, conn.path_params)
  end

  post "/api/promotion-gate/requests/:request_id/human-signoff" do
    Stage1Promotion.signoff(conn, Map.merge(conn.path_params, conn.body_params))
  end

  # ─── dev/v0.1.0: S-01 DocumentRegistry + S-16 ProcessGraph (15 маршрутов) ───
  alias FrontierDoc.Web.Handlers.S01S16Api

  post "/api/s01/documents" do
    S01S16Api.create_document(conn, conn.body_params)
  end

  get "/api/s01/documents" do
    S01S16Api.documents(conn, conn.query_params)
  end

  get "/api/s01/documents/:doc_id" do
    S01S16Api.document(conn, conn.path_params)
  end

  patch "/api/s01/documents/:doc_id/body" do
    S01S16Api.update_body(conn, Map.merge(conn.path_params, conn.body_params))
  end

  post "/api/s01/documents/:doc_id/attachments" do
    S01S16Api.add_attachment(conn, Map.merge(conn.path_params, conn.body_params))
  end

  post "/api/s01/documents/:doc_id/revoke" do
    S01S16Api.revoke(conn, Map.merge(conn.path_params, conn.body_params))
  end

  post "/api/s01/documents/:doc_id/register" do
    S01S16Api.register(conn, conn.path_params)
  end

  post "/api/s01/documents/:doc_id/branches/:branch_id/resolve" do
    S01S16Api.resolve_branch(conn, Map.merge(conn.path_params, conn.body_params))
  end

  post "/api/s01/documents/:doc_id/branches/:branch_id/discard" do
    S01S16Api.discard_branch(conn, conn.path_params)
  end

  delete "/api/s01/documents/:doc_id" do
    S01S16Api.delete_document(conn, conn.path_params)
  end

  post "/api/s01/documents/:doc_id/restore" do
    S01S16Api.restore(conn, conn.path_params)
  end

  post "/api/s01/documents/:doc_id/archive" do
    S01S16Api.archive(conn, Map.merge(conn.path_params, conn.body_params))
  end

  patch "/api/s01/documents/:doc_id/agent-processing" do
    S01S16Api.agent_processing(conn, Map.merge(conn.path_params, conn.body_params))
  end

  post "/api/s16/graph/import" do
    S01S16Api.graph_import(conn, conn.body_params)
  end

  patch "/api/s16/graph/nodes/:code" do
    S01S16Api.graph_node(conn, Map.merge(conn.path_params, conn.body_params))
  end

  get "/api/s16/graph/state" do
    S01S16Api.graph_state(conn, conn.query_params)
  end

  post "/api/s16/analyze" do
    S01S16Api.analyze(conn, conn.body_params)
  end

  match _ do
    send_resp(conn, 404, "Not found")
  end

  # ─── v53.0.0, T-01: честные пассивные счётчики (без фальшивых нулей) ───

  defp beam_compute_telemetry(audit_events) do
    active = :erlang.system_info(:process_count)

    queue_depth_max =
      :erlang.processes()
      |> Enum.reduce(0, fn pid, acc ->
        case Process.info(pid, :message_queue_len) do
          {:message_queue_len, depth} when is_integer(depth) -> max(acc, depth)
          _ -> acc
        end
      end)

    %{
      mode: "passive_v53",
      active_actors: active,
      turnstile_p99_ms: audit_interval_p99_ms(audit_events),
      queue_depth_max: queue_depth_max
    }
  end

  # Реальная evaluates-метрика: P99 интервалов между последовательными записями
  # аудита (Turntile). Если событий меньше двух — честный 0.0.
  defp audit_interval_p99_ms(audit_events) do
    stamps =
      audit_events
      |> Enum.map(&Map.get(&1, :ts_ms))
      |> Enum.filter(&is_integer/1)
      |> Enum.sort()

    if length(stamps) < 2 do
      0.0
    else
      gaps = Enum.chunk_every(stamps, 2, 1, :discard) |> Enum.map(fn [a, b] -> b - a end) |> Enum.sort()
      index = max(0, min(length(gaps) - 1, ceil(length(gaps) * 0.99) - 1))
      Float.round(Enum.at(gaps, index) / 1, 3)
    end
  end

  defp resolution_telemetry(docs) do
    Enum.reduce(
      docs,
      %{
        mode: "passive_v53",
        open_resolutions: 0,
        overdue_resolutions: 0,
        closed_resolutions: 0
      },
      fn doc, acc ->
        status = Map.get(doc, :resolution_status) || Map.get(doc, "resolution_status")

        case status do
          "open" -> Map.update!(acc, :open_resolutions, &(&1 + 1))
          "in_progress" -> Map.update!(acc, :open_resolutions, &(&1 + 1))
          "overdue" -> Map.update!(acc, :overdue_resolutions, &(&1 + 1))
          "closed" -> Map.update!(acc, :closed_resolutions, &(&1 + 1))
          _ -> acc
        end
      end
    )
  end

  defp v57_relay_sdp(conn, expected_type) do
    envelope = conn.body_params || %{}

    if to_string(Map.get(envelope, "sdp_type", "")) != expected_type do
      json_resp(conn, 400, %{error: "sdp_type_mismatch", expected: expected_type})
    else
      with {:ok, subject} <- authenticated_subject(conn) do
        # SEC-RTC-01: sender_id выставляется сервером, а не берётся из тела.
        envelope =
          envelope
          |> Map.put("room_id", conn.path_params["room_id"])
          |> Map.put("sender_id", subject)

        target =
          case Map.get(envelope, "target_peer_id") do
            nil -> :broadcast
            "broadcast" -> :broadcast
            other -> to_string(other)
          end

        case WebRtcSignaling.relay_sdp_authenticated(WebRtcSignaling, envelope, subject, target) do
          {:ok, result} -> json_resp(conn, 200, result)
          {:deny, reason} -> json_resp(conn, 403, %{error: Atom.to_string(reason)})
          {:error, reason} -> json_resp(conn, 403, %{error: Atom.to_string(reason)})
        end
      else
        {:error, :participant_unmapped} -> json_resp(conn, 403, %{error: "participant_unmapped"})
      end
    end
  end

  defp authenticated_subject(conn) do
    case conn.assigns[:authenticated_subject] do
      subject when is_binary(subject) and byte_size(subject) > 0 -> {:ok, subject}
      _ -> {:error, :participant_unmapped}
    end
  end

  defp check_requested_peer("", _subject), do: :ok
  defp check_requested_peer(peer, peer), do: :ok
  defp check_requested_peer(_peer, _subject), do: {:error, :peer_identity_mismatch}

  defp decode_pub_key(conn) do
    case Base.decode64(to_string(Map.get(conn.query_params, "pub_key_b64", ""))) do
      {:ok, key} when byte_size(key) == 32 -> {:ok, key}
      _ -> {:error, :invalid_public_key}
    end
  end

  defp stream_webrtc_sse(conn, 0), do: conn

  defp stream_webrtc_sse(conn, remaining) do
    receive do
      {:webrtc_signal, kind, payload} ->
        frame =
          "event: webrtc_signal\ndata: " <>
            Jason.encode!(%{event: Atom.to_string(kind), payload: payload}) <> "\n\n"

        case chunk(conn, frame) do
          {:ok, conn} -> stream_webrtc_sse(conn, remaining - 1)
          {:error, _} -> conn
        end
    after
      30_000 ->
        case chunk(conn, ": keepalive\n\n") do
          {:ok, conn} -> stream_webrtc_sse(conn, remaining)
          {:error, _} -> conn
        end
    end
  end

  # UI читается из priv приложения: путь не зависит от рабочей директории,
  # поэтому работает и под systemd, и из mix release.
  defp sse_bump(field) do
    if :ets.whereis(@sse_stats) == :undefined do
      :ets.new(@sse_stats, [:named_table, :public, :set, write_concurrency: true])
      :ets.insert(@sse_stats, [{:frames, 0}, {:connections, 0}])
    end

    :ets.update_counter(@sse_stats, field, {2, 1}, {field, 0})
  end

  # Режим браузера: держим соединение, пока клиент не отключится.
  defp stream_sse_forever(conn, seq, last_sig \\ nil) do
    docs = DocumentActor.list_all_documents()
    audit_len = length(DocumentActor.list_audit_log())
    sig = {length(docs), audit_len}

    chunk_data =
      if seq == 1 or sig != last_sig do
        {chain_status, chain_len} = DocumentActor.verify_audit_chain_async()

        payload =
          Jason.encode!(%{
            event: "EDMS_SYNC_FRAME",
            seq: seq,
            documents_count: length(docs),
            merkle_blocks: chain_len,
            merkle_status: inspect(chain_status),
            ts_ms: System.system_time(:millisecond)
          })

        "event: edms_sync\ndata: #{payload}\n\n"
      else
        ": keepalive\n\n"
      end

    case chunk(conn, chunk_data) do
      {:ok, conn} ->
        if seq == 1 or sig != last_sig, do: sse_bump(:frames)
        Process.sleep(3000)
        stream_sse_forever(conn, seq + 1, sig)

      {:error, _} ->
        # Клиент закрыл соединение — штатное завершение.
        conn
    end
  end

  # Отправляет N кадров SSE с интервалом 1 с и закрывает поток.
  defp stream_sse(conn, 0, _seq), do: conn

  defp stream_sse(conn, remaining, seq) do
    docs = DocumentActor.list_all_documents()
    {chain_status, chain_len} = DocumentActor.verify_audit_chain_async()

    payload =
      Jason.encode!(%{
        event: "EDMS_SYNC_FRAME",
        seq: seq,
        documents_count: length(docs),
        merkle_blocks: chain_len,
        merkle_status: inspect(chain_status),
        ts_ms: System.system_time(:millisecond)
      })

    case chunk(conn, "event: edms_sync\ndata: #{payload}\n\n") do
      {:ok, conn} ->
        sse_bump(:frames)
        Process.sleep(1000)
        stream_sse(conn, remaining - 1, seq + 1)

      {:error, _} ->
        conn
    end
  end

  defp quarantine_hint(codes) do
    hints =
      Enum.map(codes, fn code ->
        case code do
          "AI-ANTISLOP-SIGNAL" -> "Уберите [TBD]/TODO и напишите содержательный заголовок (>= 12 символов)."
          "UIC-406-CAPACITY" -> "Снизьте загрузку участка до 1..85%."
          "UIC-406-HEADWAY" -> "Увеличьте межпоездной интервал до >= 4 минут."
          "CURSUS-DIPLOMA" -> "Проверьте срок и действительность дорожного мандата (Evectio)."
          "COTIF-CIM-UR" -> "Проверьте нагрузку на ось (<= 22,5 т) и код ООН."
          _ -> "Проверьте параметры документа по требованиям шифра " <> code <> "."
        end
      end)

    case hints do
      [] -> "Документ отклонён без расшифровки."
      _ -> Enum.join(hints, " ")
    end
  end

  defp safe_ui_static_path(segments) when is_list(segments) and segments != [] do
    forbidden =
      Enum.any?(segments, fn seg ->
        seg in ["", ".", ".."] or
          String.contains?(seg, ["..", "/", "\\", <<0>>]) or
          String.ends_with?(String.downcase(seg), [".ex", ".exs", ".env", ".pem", ".key"])
      end)

    if forbidden do
      :error
    else
      base = Path.expand(ui_dist_path(""))
      candidate = Path.expand(Path.join([base | segments]))

      if String.starts_with?(candidate, base <> "/") do
        {:ok, candidate}
      else
        :error
      end
    end
  end

  defp safe_ui_static_path(_), do: :error

  defp safe_historical_static_path(segments) when is_list(segments) and segments != [] do
    forbidden =
      Enum.any?(segments, fn seg ->
        seg in ["", ".", ".."] or
          String.contains?(seg, ["..", "/", "\\", <<0>>]) or
          String.ends_with?(String.downcase(seg), [".ex", ".exs", ".env", ".pem", ".key"])
      end)

    if forbidden do
      :error
    else
      base = Path.expand(ui_dist_path("../historical_1885"))
      candidate = Path.expand(Path.join([base | segments]))

      if String.starts_with?(candidate, base <> "/") do
        {:ok, candidate}
      else
        :error
      end
    end
  end

  defp safe_historical_static_path(_), do: :error

  defp ui_dist_path(relative) do
    Path.join([Application.app_dir(:frontier_doc, "priv/ui"), relative])
  end

end
