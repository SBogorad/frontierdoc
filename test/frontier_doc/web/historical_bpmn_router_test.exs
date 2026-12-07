defmodule FrontierDoc.Web.HistoricalBpmnRouterTest do
  @moduledoc """
  v66.5.0 (ТЗ №813, Контур 1): read-only маршруты исторических схем BPMN 2.0
  под ACL/RBAC v66.4.1.

  Проверяется: каталог (28 актов + 7 профилей), выдача XML с Content-Type
  application/xml и контрольной суммой SHA-256, JSON-конверт по `?format=json`,
  честные 404/400, доступ на чтение для роли `viewer` и 401 без токена.
  """
  use ExUnit.Case, async: false

  import Plug.Test
  import Plug.Conn

  alias FrontierDoc.BPMS.HistoricalCorrespondenceBpmnBuilder, as: Builder
  alias FrontierDoc.Web.Router

  # Инварианты безопасности, которые фиксирует этот модуль (каталог
  # FrontierDoc.Security.Invariants, гейт scripts/verify_security_invariants.py).
  @invariants ["AUTH-01", "BPMN-01", "S16-09"]

  @viewer_token "hist-bpmn-viewer-token"
  @tester_token "hist-bpmn-tester-token"
  @admin_token "hist-bpmn-admin-token"

  setup do
    prev_tokens = System.get_env("FRONTIERDOC_API_TOKENS")
    prev_required = Application.get_env(:frontier_doc, :require_api_auth)
    prev_anon = Application.get_env(:frontier_doc, :allow_anonymous_api)

    System.put_env(
      "FRONTIERDOC_API_TOKENS",
      "#{@viewer_token}:viewer,#{@tester_token}:tester,#{@admin_token}:admin"
    )

    Application.put_env(:frontier_doc, :require_api_auth, true)
    Application.put_env(:frontier_doc, :allow_anonymous_api, false)

    on_exit(fn ->
      case prev_tokens do
        nil -> System.delete_env("FRONTIERDOC_API_TOKENS")
        value -> System.put_env("FRONTIERDOC_API_TOKENS", value)
      end

      for {key, value} <- [
            {:require_api_auth, prev_required},
            {:allow_anonymous_api, prev_anon}
          ] do
        case value do
          nil -> Application.delete_env(:frontier_doc, key)
          other -> Application.put_env(:frontier_doc, key, other)
        end
      end
    end)

    :ok
  end

  defp get(path, token \\ @viewer_token) do
    conn = conn(:get, path)

    conn =
      if token, do: put_req_header(conn, "authorization", "Bearer #{token}"), else: conn

    Router.call(conn, [])
  end

  defp sha256_hex(binary), do: :crypto.hash(:sha256, binary) |> Base.encode16(case: :lower)

  test "каталог: 28 актов и 7 профилей, доступ на чтение для viewer" do
    conn = get("/api/bpms/historical/catalog")
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["count_acts"] == 28
    assert body["count_profiles"] == 7
    assert length(body["acts"]) == 28
    assert length(body["profiles"]) == 7
    assert body["bpmn_namespace"] == "http://www.omg.org/spec/BPMN/20100524/MODEL"
  end

  test "схема указа: application/xml, x-bpmn-sha256 совпадает с телом, XML валиден" do
    conn = get("/api/bpms/historical/3055/bpmn")
    assert conn.status == 200
    assert ["application/xml; charset=utf-8"] = get_resp_header(conn, "content-type")

    {:ok, built} = Builder.build(3055)
    assert conn.resp_body == built.xml
    assert get_resp_header(conn, "x-bpmn-sha256") == [sha256_hex(conn.resp_body)]
    assert get_resp_header(conn, "x-bpmn-pszri-number") == ["3055"]

    element = elem(:xmerl_scan.string(:binary.bin_to_list(conn.resp_body)), 0)
    assert elem(element, 1) == :definitions
  end

  test "все 28 указов через маршрут: 200 и SHA-256 совпадает с генератором" do
    for n <- Builder.pszri_numbers() do
      conn = get("/api/bpms/historical/#{n}/bpmn")
      assert conn.status == 200, "указ #{n}"
      {:ok, built} = Builder.build(n)
      assert conn.resp_body == built.xml
      assert get_resp_header(conn, "x-bpmn-sha256") == [built.sha256]
    end
  end

  test "?format=json: JSON-конверт с xml, sha256 и метаданными" do
    conn = get("/api/bpms/historical/14193/bpmn?format=json")
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["pszri_number"] == 14_193
    assert body["sha256"] == sha256_hex(body["xml"])
    assert body["source_ref"] =~ "urn:pszri:pszri3:"
    assert is_map(body["profile_params"])
    assert body["branches"] == ["SIGNATURE_ALLOWED", "INSUFFICIENT_TABEL_RANK"]
    assert body["bpmn_namespace"] == "http://www.omg.org/spec/BPMN/20100524/MODEL"
  end

  test "неизвестный номер — 404; мусорный нечисловой id — 400" do
    missing = get("/api/bpms/historical/999999/bpmn")
    assert missing.status == 404
    assert Jason.decode!(missing.resp_body)["error"] == "not_found"

    invalid = get("/api/bpms/historical/abc-def-123/bpmn")
    assert invalid.status == 400
    assert Jason.decode!(invalid.resp_body)["error"] == "invalid_pszri_number"
  end

  test "все 7 профилей каталога отдаются по detail-роуту: 200, валидный XML, x-bpmn-sha256" do
    {:ok, catalog} = Jason.decode(Builder.catalog_json())
    profile_ids = Enum.map(catalog["profiles"], & &1["profile_id"])

    assert length(profile_ids) == 7

    for id <- profile_ids do
      conn = get("/api/bpms/historical/#{id}/bpmn", @admin_token)
      assert conn.status == 200, "профиль #{id}: #{conn.status} #{conn.resp_body}"

      assert get_resp_header(conn, "content-type") |> hd() =~ "application/xml"

      [sha] = get_resp_header(conn, "x-bpmn-sha256")
      assert sha == :crypto.hash(:sha256, conn.resp_body) |> Base.encode16(case: :lower)
      assert conn.resp_body =~ "<definitions"
      assert {_doc, _rest} = :xmerl_scan.string(:binary.bin_to_list(conn.resp_body))
    end
  end

  test "без токена — 401 (аутентификация), с любой известной ролью — 200" do
    anon = get("/api/bpms/historical/catalog", nil)
    assert anon.status == 401

    for token <- [@viewer_token, @tester_token, @admin_token] do
      assert get("/api/bpms/historical/catalog", token).status == 200
    end
  end

  test "маршруты read-only: GET не создаёт мутаций (ACL-порог мутаций не применяется)" do
    # Порог мутаций v66.4.1 не должен отказывать на чтении даже роли viewer.
    conn = get("/api/bpms/historical/3055/bpmn", @viewer_token)
    assert conn.status == 200
    refute conn.resp_body =~ "ACL_ROLE_INSUFFICIENT"
  end
end
