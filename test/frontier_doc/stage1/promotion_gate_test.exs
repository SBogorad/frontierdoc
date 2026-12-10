defmodule FrontierDoc.Stage1.PromotionGateTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Stage1.Store
  alias FrontierDoc.Web.Router

  setup do
    Store.reset()
    {:ok, _owner} = Store.register(%{"user_id" => "u-owner", "login" => "owner", "password" => "password1", "role" => "owner"})
    {:ok, session} = Store.create_session("u-owner")
    %{headers: csrf_headers(session)}
  end

  defp csrf_headers(session) do
    [
      {"cookie", "frontierdoc_session=#{session.id}; frontierdoc_csrf=#{session.csrf_token}"},
      {"x-csrf-token", session.csrf_token}
    ]
  end

  defp request(path, method, params, headers) do
    Enum.reduce(headers, conn(method, path, Jason.encode!(params)), fn {name, value}, acc ->
      Plug.Conn.put_req_header(acc, name, value)
    end)
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> Router.call([])
  end

  defp verdicts(overrides \\ %{}) do
    Map.merge(%{
      "legal_63fz_mchd003" => "PASS",
      "privacy_152fz_dlp" => "PASS",
      "infosec_acl_isolation" => "PASS",
      "s16_process_graph_integrity" => "WARN",
      "t4_resource_quotas" => "PASS"
    }, overrides)
  end

  defp create(headers, overrides \\ %{}), do: request("/api/promotion-gate/requests", :post, %{"verdicts" => verdicts(overrides)}, headers)

  defp code(conn), do: Jason.decode!(conn.resp_body)["error"]["code"]

  test "create and read request", %{headers: headers} do
    conn = create(headers)
    assert conn.status == 201

    data = Jason.decode!(conn.resp_body)["data"]
    assert data["state"] == "panel_passed_awaiting_human_signoff"

    read = request("/api/promotion-gate/requests/#{data["request_id"]}", :get, %{}, headers)
    assert read.status == 200
    assert Jason.decode!(read.resp_body)["data"]["human_signoff_required"] == true
  end

  test "hard veto blocks signoff", %{headers: headers} do
    conn = create(headers, %{"legal_63fz_mchd003" => "BLOCK"})
    assert conn.status == 201

    request_id = Jason.decode!(conn.resp_body)["data"]["request_id"]
    assert Store.promotion(request_id).state == "promotion_blocked"

    sign = request("/api/promotion-gate/requests/#{request_id}/human-signoff", :post, %{"mchd_003" => "fp-1"}, headers)

    assert sign.status == 403
    assert code(sign) == "PROMOTION_HARD_VETO:legal_63fz_mchd003"
  end

  test "signoff needs mchd mandate", %{headers: headers} do
    conn = create(headers)
    request_id = Jason.decode!(conn.resp_body)["data"]["request_id"]

    sign = request("/api/promotion-gate/requests/#{request_id}/human-signoff", :post, %{}, headers)

    assert sign.status == 403
    assert code(sign) == "HUMAN_SIGNOFF_REQUIRED"
  end

  test "human signoff promotes", %{headers: headers} do
    conn = create(headers)
    request_id = Jason.decode!(conn.resp_body)["data"]["request_id"]

    sign = request("/api/promotion-gate/requests/#{request_id}/human-signoff", :post, %{"mchd_003" => "fp-1"}, headers)

    assert sign.status == 200
    data = Jason.decode!(sign.resp_body)["data"]
    assert data["state"] == "promoted_to_corporate_sed"
    assert data["human_signoff"]["signed_by"] == "u-owner"
  end

  test "ai signoff forbidden", %{headers: headers} do
    {:ok, agent} = Store.issue_bearer("u-owner", "u-owner", 5)
    conn = create(headers)
    request_id = Jason.decode!(conn.resp_body)["data"]["request_id"]

    sign = request("/api/promotion-gate/requests/#{request_id}/human-signoff", :post, %{"mchd_003" => "fp-1"}, [{"authorization", "Bearer #{agent.token}"}])

    assert sign.status == 403
    assert code(sign) == "AI_CANNOT_PROMOTE"
  end

  test "incomplete validators block signoff", %{headers: headers} do
    conn = request("/api/promotion-gate/requests", :post, %{"verdicts" => %{"legal_63fz_mchd003" => "PASS"}}, headers)
    assert conn.status == 201

    request_id = Jason.decode!(conn.resp_body)["data"]["request_id"]
    assert Store.promotion(request_id).state == "panel_review_in_progress"

    sign = request("/api/promotion-gate/requests/#{request_id}/human-signoff", :post, %{"mchd_003" => "fp-1"}, headers)

    assert sign.status == 422
    assert code(sign) == "VALIDATORS_INCOMPLETE"
  end

  test "invalid verdict rejected", %{headers: headers} do
    conn = create(headers, %{"privacy_152fz_dlp" => "MAYBE"})

    assert conn.status == 422
    assert code(conn) == "INVALID_VERDICT"
  end
end
