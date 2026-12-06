defmodule FrontierDoc.Web.AclRbacT37Test do
  @moduledoc """
  v66.4.1 (ТЗ №794, Контур 1): негативные тесты RBAC/ACL, крипто-верификации
  сброса KILL_SWITCH и Content-Security-Policy. RED->GREEN на каждый дефект из
  модели угроз Zed (2026-12-06-zed-security-threat-model.md):

    1. «RBAC отсутствует… любой валидный токен сбрасывает демо-состояние и
       меняет админ-флаги»            -> обычный токен на админ-роут: 403;
    2. «Сброс KILL_SWITCH по булеву полю» -> human_signed:true без подписи: 403;
       валидная подпись владельца: 200; replay nonce: 403;
    3. «Stored XSS… CSP нет»           -> заголовок CSP обязателен на консоли.

  Тесты мутируют env и глобальные ETS (роль T37, nonce-таблица) — async: false,
  очистка в on_exit.
  """
  use ExUnit.Case, async: false

  import Plug.Test
  import Plug.Conn

  alias FrontierDoc.Security.OwnerSignature

  # Инварианты безопасности, которые фиксирует этот модуль (каталог
  # FrontierDoc.Security.Invariants, гейт scripts/verify_security_invariants.py).
  @invariants [
    "ACL-01",
    "ACL-02",
    "ACL-03",
    "OWN-01",
    "OWN-02",
    "OWN-03",
    "OWN-04",
    "OWN-05",
    "OWN-06",
    "CSP-01",
    "T37-01",
    "OWN-07"
  ]
  alias FrontierDoc.Security.T37CircuitBreaker
  alias FrontierDoc.Web.AclPlug
  alias FrontierDoc.Web.Router

  @admin_token "acl-test-admin-token"
  @builder_token "acl-test-builder-token"
  @tester_token "acl-test-tester-token"
  @ghost_token "acl-test-ghost-token"
  @viewer_token "acl-test-viewer-token"
  @gallia_token "acl-test-gallia-token"
  @owner_key_id "owner-key-2026"
  @owner_id "owner-sergey-v"
  @t37_path "/api/security/t37/reset"

  setup do
    seed = :crypto.strong_rand_bytes(32)
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519, seed)

    prev_tokens = System.get_env("FRONTIERDOC_API_TOKENS")
    prev_owner_keys = Application.get_env(:frontier_doc, :owner_keys)
    prev_required = Application.get_env(:frontier_doc, :require_api_auth)
    prev_anon = Application.get_env(:frontier_doc, :allow_anonymous_api)

    System.put_env(
      "FRONTIERDOC_API_TOKENS",
      "#{@admin_token}:admin,#{@builder_token}:builder,#{@tester_token}:tester,#{@ghost_token}:ghost,#{@viewer_token}:viewer,#{@gallia_token}:gallia"
    )

    Application.put_env(:frontier_doc, :require_api_auth, true)
    Application.put_env(:frontier_doc, :allow_anonymous_api, false)

    Application.put_env(:frontier_doc, :owner_keys, [
      %{
        "owner_id" => @owner_id,
        "key_id" => @owner_key_id,
        "status" => "active",
        "public_key_b64" => Base.encode64(pub),
        "expires_at" => "2099-01-01T00:00:00Z"
      }
    ])

    on_exit(fn ->
      # Сброс глобального состояния: триггер T37 и потреблённые nonce не должны
      # протекать в другие тесты (ExUnit рандомизирует порядок).
      for table <- [:frontier_doc_t37_signals, :frontier_doc_owner_nonces] do
        if :ets.whereis(table) != :undefined, do: :ets.delete_all_objects(table)
      end

      restore_env("FRONTIERDOC_API_TOKENS", prev_tokens)
      restore_app_env(:frontier_doc, :owner_keys, prev_owner_keys)
      restore_app_env(:frontier_doc, :require_api_auth, prev_required)
      restore_app_env(:frontier_doc, :allow_anonymous_api, prev_anon)
    end)

    %{pub: pub, priv: priv}
  end

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)

  defp restore_app_env(app, key, nil), do: Application.delete_env(app, key)
  defp restore_app_env(app, key, value), do: Application.put_env(app, key, value)

  # ─── Хелперы подписи и запросов ────────────────────────────────────────────

  defp random_nonce, do: :crypto.strong_rand_bytes(16) |> Base.encode16(case: :lower)

  defp owner_headers(ctx, opts \\ %{}) do
    ts =
      case Map.get(opts, :timestamp) do
        nil -> DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
        other -> other
      end

    nonce = Map.get(opts, :nonce, random_nonce())
    body = Map.get(opts, :body, "{}")
    key_id = Map.get(opts, :key_id, @owner_key_id)

    msg =
      OwnerSignature.message(
        "POST",
        @t37_path,
        ts,
        nonce,
        OwnerSignature.body_hash(body)
      )

    sig =
      if Map.get(opts, :garbage_signature, false) do
        Base.encode64(:crypto.strong_rand_bytes(64))
      else
        :crypto.sign(:eddsa, :none, msg, [ctx.priv, :ed25519]) |> Base.encode64()
      end

    %{
      "x-owner-key-id" => key_id,
      "x-owner-timestamp" => ts,
      "x-owner-nonce" => nonce,
      "x-owner-signature" => sig
    }
  end

  defp api_call(method, path, opts \\ %{}) do
    conn =
      conn(method, path, Map.get(opts, :body, "{}"))
      |> put_req_header("content-type", Map.get(opts, :content_type, "application/json"))

    conn =
      case Map.get(opts, :token) do
        nil -> conn
        token -> put_req_header(conn, "authorization", "Bearer #{token}")
      end

    Enum.reduce(Map.get(opts, :headers, %{}), conn, fn {k, v}, acc ->
      put_req_header(acc, k, v)
    end)
    |> Router.call([])
  end

  defp decode(conn), do: Jason.decode!(conn.resp_body)

  # ─── 1. ACL/RBAC: обычный токен на админ- и критических маршрутах -> 403 ──

  test "ACL: builder-токен на сброс демо-состояния получает 403 ACL_ROLE_INSUFFICIENT",
       %{priv: _priv} do
    conn = api_call(:post, "/api/demo/reset", %{token: @builder_token})
    assert conn.status == 403
    body = decode(conn)
    assert body["code"] == "ACL_ROLE_INSUFFICIENT"
    assert body["required_role"] == "admin"
    assert body["actual_role"] == "builder"
  end

  test "ACL: tester-токен на админ-флаги и governance получает 403", %{priv: _priv} do
    flags = api_call(:post, "/api/admin/feature_flags", %{token: @tester_token})
    assert flags.status == 403
    assert decode(flags)["code"] == "ACL_ROLE_INSUFFICIENT"

    gov = api_call(:get, "/api/admin/governance", %{token: @tester_token})
    assert gov.status == 403
  end

  test "ACL: неизвестная роль токена — fail-closed 403 (уровень 0)", %{priv: _priv} do
    conn = api_call(:post, "/api/demo/reset", %{token: @ghost_token})
    assert conn.status == 403
    body = decode(conn)
    assert body["actual_role"] == "ghost"
  end

  test "ACL: админ-роль проходит позитивный контроль (сброс демо-состояния 200)", %{
    priv: _priv
  } do
    conn = api_call(:post, "/api/demo/reset", %{token: @admin_token})
    assert conn.status == 200
    assert decode(conn)["result"] == "demo_reset_complete"
  end

  test "ACL: валидная подпись владельца НЕ заменяет admin-роль на t37/reset", ctx do
    headers = owner_headers(ctx)

    conn =
      api_call(:post, @t37_path, %{token: @builder_token, headers: headers, body: "{}"})

    assert conn.status == 403
    assert decode(conn)["code"] == "ACL_ROLE_INSUFFICIENT"
  end

  test "ACL: unit — иерархия ролей и порог защищённых маршрутов", %{priv: _priv} do
    assert AclPlug.role_level("owner") > AclPlug.role_level("admin")
    assert AclPlug.role_level("admin") >= 40
    assert AclPlug.role_level("ghost") == 0
    assert AclPlug.protected_min_level("/api/admin/governance") == 40
    assert AclPlug.protected_min_level("/api/demo/reset") == 40
    assert AclPlug.protected_min_level(@t37_path) == 40
    # "/api/adminX" не должен захватываться префиксом "/api/admin".
    assert AclPlug.protected_min_level("/api/adminX") == nil
    assert AclPlug.protected_min_level("/api/documents") == nil
  end

  # ─── 1b. Вариант A (аудит F1): порог ВСЕХ мутаций (POST/PUT/PATCH/DELETE) ──

  defp dispatch_body do
    Jason.encode!(%{
      "role_id" => "caesar",
      "doc_id" => "ACL-FLOOR-DOC-#{System.unique_integer([:positive])}",
      "title" => "Директива под порогом мутаций",
      "amount_sesterces" => 100_000,
      "target_units" => ["PROV-GALLIA"]
    })
  end

  test "F1: viewer-токен на мутацию (/api/dispatch) -> 403 mutation_floor" do
    conn = api_call(:post, "/api/dispatch", %{token: @viewer_token, body: dispatch_body()})
    assert conn.status == 403
    body = decode(conn)
    assert body["code"] == "ACL_ROLE_INSUFFICIENT"
    assert body["scope"] == "mutation_floor"
    assert body["required_role"] == "tester"
    assert body["actual_role"] == "viewer"
  end

  test "F1: неизвестная роль на мутацию -> 403 fail-closed" do
    conn = api_call(:post, "/api/dispatch", %{token: @ghost_token, body: dispatch_body()})
    assert conn.status == 403
    body = decode(conn)
    assert body["scope"] == "mutation_floor"
    assert body["actual_role"] == "ghost"
  end

  test "F1: tester и gallia проходят порог мутаций (200)" do
    for token <- [@tester_token, @gallia_token] do
      conn = api_call(:post, "/api/dispatch", %{token: token, body: dispatch_body()})
      assert conn.status == 200
    end
  end

  test "F1: чтение (GET) порогом не ограничено — viewer получает 200" do
    conn = api_call(:get, "/api/state", %{token: @viewer_token})
    assert conn.status == 200
  end

  test "F1: unit — уровни явных ролей против порога мутаций" do
    assert AclPlug.mutation_min_level() == 20

    for role <- ~w(gallia laplace zed droid agent_zed tester builder admin owner) do
      assert AclPlug.role_level(role) >= AclPlug.mutation_min_level(),
             "роль #{role} должна проходить порог мутаций"
    end

    assert AclPlug.role_level("viewer") < AclPlug.mutation_min_level()
    assert AclPlug.role_level("ghost") == 0
  end

  # ─── 2. KILL_SWITCH: доверие human_signed исключено, подпись владельца ─────

  test "T37: human_signed:true без подписи владельца -> 403 (булево поле не доверяется)",
       %{priv: _priv} do
    conn =
      api_call(:post, @t37_path, %{
        token: @admin_token,
        body: ~s({"human_signed": true})
      })

    assert conn.status == 403
    body = decode(conn)
    assert body["error"] == "owner_signature_required"
    assert body["reset"] == "human_signature_only"
  end

  test "T37: валидная подпись зарегистрированного ключа владельца -> 200", ctx do
    conn = api_call(:post, @t37_path, %{token: @admin_token, headers: owner_headers(ctx)})
    assert conn.status == 200
    body = decode(conn)
    assert body["status"] == "reset"
    assert body["by"] == "human_owner"
  end

  test "T37: повторное использование nonce -> 403 owner_nonce_replay", ctx do
    nonce = random_nonce()
    headers = owner_headers(ctx, %{nonce: nonce})

    first = api_call(:post, @t37_path, %{token: @admin_token, headers: headers})
    assert first.status == 200

    replay = api_call(:post, @t37_path, %{token: @admin_token, headers: headers})
    assert replay.status == 403
    assert decode(replay)["error"] == "owner_nonce_replay"
  end

  test "T37: timestamp вне окна ±60 с -> 403 owner_clock_skew", ctx do
    stale =
      DateTime.utc_now()
      |> DateTime.add(-120, :second)
      |> DateTime.truncate(:second)
      |> DateTime.to_iso8601()

    headers = owner_headers(ctx, %{timestamp: stale})
    conn = api_call(:post, @t37_path, %{token: @admin_token, headers: headers})
    assert conn.status == 403
    assert decode(conn)["error"] == "owner_clock_skew"
  end

  test "T37: неизвестный key_id -> 403 owner_key_unknown", ctx do
    headers = owner_headers(ctx, %{key_id: "owner-key-unknown"})
    conn = api_call(:post, @t37_path, %{token: @admin_token, headers: headers})
    assert conn.status == 403
    assert decode(conn)["error"] == "owner_key_unknown"
  end

  test "T37: мусорная подпись (64 случайных байта) -> 403 owner_signature_invalid", ctx do
    headers = owner_headers(ctx, %{garbage_signature: true})
    conn = api_call(:post, @t37_path, %{token: @admin_token, headers: headers})
    assert conn.status == 403
    assert decode(conn)["error"] == "owner_signature_invalid"
  end

  test "T37: сработавший KILL_SWITCH не блокирует сброс по валидной подписи", ctx do
    now = System.system_time(:millisecond)

    trip =
      Enum.reduce_while(1..5, nil, fn i, _acc ->
        case T37CircuitBreaker.report("SLICE_REJECTED", now + i) do
          {:trip, reason} -> {:halt, reason}
          :ok -> {:cont, nil}
        end
      end)

    assert trip != nil
    assert T37CircuitBreaker.tripped?()

    # До фикса (маршалл-ловушка) AgentKyaPlug давал 503 на сам reset.
    conn = api_call(:post, @t37_path, %{token: @admin_token, headers: owner_headers(ctx)})
    assert conn.status == 200
    assert decode(conn)["status"] == "reset"
    refute T37CircuitBreaker.tripped?()
  end

  test "T37: revoked-ключ владельца отклоняется (unit, owner_key_revoked)", ctx do
    Application.put_env(:frontier_doc, :owner_keys, [
      %{
        "owner_id" => @owner_id,
        "key_id" => @owner_key_id,
        "status" => "revoked",
        "public_key_b64" => Base.encode64(ctx.pub)
      }
    ])

    headers = owner_headers(ctx)

    assert {:error, :owner_key_revoked} =
             OwnerSignature.verify(headers, %{
               method: "POST",
               path: @t37_path,
               body_hash: OwnerSignature.body_hash("{}")
             })
  end

  test "T37: канонический payload и коды верификации (unit)", ctx do
    assert OwnerSignature.message("POST", @t37_path, "TS", "NONCE", "HASH") ==
             "POST\n#{@t37_path}\nTS\nNONCE\nHASH"

    assert OwnerSignature.body_hash("") ==
             :crypto.hash(:sha256, "") |> Base.encode16(case: :lower)

    # Пустые заголовки -> owner_signature_required (1 условие = 1 код).
    assert {:error, :owner_signature_required} =
             OwnerSignature.verify(%{}, %{method: "POST", path: @t37_path})

    codes = OwnerSignature.failure_codes()
    assert :owner_nonce_replay in codes
    assert :owner_clock_skew in codes
  end

  # ─── Аудит собственного кода (v66.4.1, RED->GREEN на fail-open) ──────────────

  test "T37 audit F2: запись реестра без явного status — fail-closed, не active", ctx do
    Application.put_env(:frontier_doc, :owner_keys, [
      %{
        "owner_id" => @owner_id,
        "key_id" => @owner_key_id,
        "public_key_b64" => Base.encode64(ctx.pub)
      }
    ])

    headers = owner_headers(ctx)

    assert {:error, :owner_key_revoked} =
             OwnerSignature.verify(headers, %{
               method: "POST",
               path: @t37_path,
               body_hash: OwnerSignature.body_hash("{}")
             })
  end

  test "T37 audit F3: явный пустой реестр владельцев НЕ откатывается на файл", ctx do
    path = Path.join(System.tmp_dir!(), "owner_keys_#{System.unique_integer([:positive])}.json")

    File.write!(
      path,
      Jason.encode!(%{
        "owners" => [
          %{
            "owner_id" => @owner_id,
            "key_id" => @owner_key_id,
            "status" => "active",
            "public_key_b64" => Base.encode64(ctx.pub)
          }
        ]
      })
    )

    prev = System.get_env("FRONTIERDOC_OWNER_KEYS")
    System.put_env("FRONTIERDOC_OWNER_KEYS", path)

    # Явное «ключей нет» от оператора: источник истины — пустой список.
    Application.put_env(:frontier_doc, :owner_keys, [])

    on_exit(fn ->
      File.rm(path)
      restore_env("FRONTIERDOC_OWNER_KEYS", prev)
    end)

    assert OwnerSignature.registry() == []

    assert {:error, :owner_key_unknown} =
             OwnerSignature.verify(owner_headers(ctx), %{
               method: "POST",
               path: @t37_path,
               body_hash: OwnerSignature.body_hash("{}")
             })
  end

  test "T37 audit F4: тело сверх лимита (raw_body не прочитано) -> 403 fail-closed", ctx do
    big = String.duplicate("a", 12_000_001)

    # Подпись валидна для ПУСТОГО тела; тело запроса прочитать не удалось.
    headers = owner_headers(ctx, %{body: ""})

    conn =
      api_call(:post, @t37_path, %{
        token: @admin_token,
        body: big,
        headers: headers,
        content_type: "text/plain"
      })

    assert conn.status == 403
    assert decode(conn)["error"] == "owner_signature_required"
  end

  # ─── 3. CSP: заголовок обязателен на ответах веб-консоли ───────────────────

  test "CSP: консоль (/) и SPA (/app) отдают строгий Content-Security-Policy", %{
    priv: _priv
  } do
    for path <- ["/", "/app"] do
      conn = api_call(:get, path)
      [csp] = get_resp_header(conn, "content-security-policy")

      # Директивы из ТЗ №794 — Presence и обязательный набор.
      assert csp =~ "default-src 'self'"
      assert csp =~ "object-src 'none'"
      assert csp =~ "base-uri 'self'"
      assert csp =~ "frame-ancestors 'none'"
      assert csp =~ "connect-src 'self'"
      assert csp =~ "worker-src 'self'"
      # Допустимый параметр локального WASM (CSP3, вместо unsafe-eval).
      assert csp =~ "'wasm-unsafe-eval'"
      # Никаких внешних CDN: в заголовке нет ни одного http(s)-источника.
      refute csp =~ "http://"
      refute csp =~ "https://"
    end
  end

  test "CSP: заголовок присутствует и на API-ответах (единая точка — plug :cors)", %{
    priv: _priv
  } do
    conn = api_call(:get, "/healthz")
    [csp] = get_resp_header(conn, "content-security-policy")
    assert csp =~ "default-src 'self'"
  end

  # ─── OWN-07: срок жизни ключа владельца (v66.5.1, хвост №810) ──────────────

  defp put_owner_keys(ctx, extra) do
    Application.put_env(:frontier_doc, :owner_keys, [
      Map.merge(
        %{
          "owner_id" => @owner_id,
          "key_id" => @owner_key_id,
          "status" => "active",
          "public_key_b64" => Base.encode64(ctx.pub)
        },
        extra
      )
    ])
  end

  test "OWN-07: ключ с истёкшим expires_at -> 403 owner_key_expired", ctx do
    put_owner_keys(ctx, %{"expires_at" => "2020-01-01T00:00:00Z"})

    conn = api_call(:post, @t37_path, %{token: @admin_token, headers: owner_headers(ctx)})
    assert conn.status == 403
    assert decode(conn)["error"] == "owner_key_expired"
  end

  test "OWN-07: запись без expires_at -> 403 owner_key_no_expiry (fail-closed)", ctx do
    put_owner_keys(ctx, %{})

    conn = api_call(:post, @t37_path, %{token: @admin_token, headers: owner_headers(ctx)})
    assert conn.status == 403
    assert decode(conn)["error"] == "owner_key_no_expiry"
  end

  test "OWN-07: битый expires_at -> 403 owner_key_expiry_invalid", ctx do
    put_owner_keys(ctx, %{"expires_at" => "не дата"})

    conn = api_call(:post, @t37_path, %{token: @admin_token, headers: owner_headers(ctx)})
    assert conn.status == 403
    assert decode(conn)["error"] == "owner_key_expiry_invalid"
  end

  test "OWN-07: граница — в момент expires_at ключ уже недействителен", ctx do
    put_owner_keys(ctx, %{"expires_at" => "2030-01-01T00:00:00Z"})
    {:ok, exp, _} = DateTime.from_iso8601("2030-01-01T00:00:00Z")
    exp_ms = DateTime.to_unix(exp, :millisecond)

    # Timestamp запроса равен моменту истечения: окно ±60 с соблюдено, и
    # единственное проверяемое условие — срок жизни ключа.
    ts = DateTime.from_unix!(exp_ms, :millisecond) |> DateTime.to_iso8601()
    headers = owner_headers(ctx, %{timestamp: ts})
    opts = %{body_hash: OwnerSignature.body_hash("{}"), now_ms: exp_ms}

    # Ровно в момент истечения — уже недействителен.
    assert {:error, :owner_key_expired} = OwnerSignature.verify(headers, opts)

    # За миллисекунду до — действителен (nonce при отказе не потребляется).
    assert :ok = OwnerSignature.verify(headers, %{opts | now_ms: exp_ms - 1})
  end

  test "OWN-07: unix-миллисекунды тоже принимаются", ctx do
    put_owner_keys(ctx, %{"expires_at" => 4_102_444_800_000})

    conn = api_call(:post, @t37_path, %{token: @admin_token, headers: owner_headers(ctx)})
    assert conn.status == 200
  end
end
