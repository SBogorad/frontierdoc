defmodule FrontierDoc.Web.SiemRouteTest do
  use ExUnit.Case, async: false

  import Plug.Conn
  alias FrontierDoc.Web.Router

  @opts Application.compile_env(:frontier_doc, :router_opts, [])

  test "GET /api/audit/siem.jsonl отдаёт NDJSON с заголовками схемы" do
    conn = Plug.Test.conn(:get, "/api/audit/siem.jsonl") |> Router.call(@opts)

    assert conn.status == 200
    assert get_resp_header(conn, "content-type") |> hd() =~ "application/x-ndjson"
    assert get_resp_header(conn, "x-siem-schema") == ["siem_event_v1"]
    assert get_resp_header(conn, "x-siem-invalid") != []

    for line <- conn.resp_body |> String.trim_trailing() |> String.split("\n", trim: true) do
      event = Jason.decode!(line)
      assert event["schema_version"] == "siem_event_v1"
      assert map_size(event) == 10
    end
  end
end
