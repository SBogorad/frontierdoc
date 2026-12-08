defmodule FrontierDoc.Web.MessagesSseTest do
  @moduledoc """
  0.1.0: живой SSE-канал /api/messages/events — события send и ack доставляются подписчику.
  """
  use ExUnit.Case, async: false

  alias FrontierDoc.Messages
  alias FrontierDoc.Web.Router

  import Plug.Test, only: [conn: 2, conn: 3]

  setup do
    if Process.whereis(Messages) do
      :ets.delete_all_objects(:frontier_doc_messages_store)
    else
      {:ok, _} = Messages.start_link()
    end

    :ok
  end

  test "SSE frames=2 отдаёт message_sent и message_ack" do
    parent = self()

    task =
      Task.async(fn ->
        c = conn(:get, "/api/messages/events?frames=2")
        r = Router.call(c, [])
        send(parent, {:sse_done, r.status, r.resp_body})
      end)

    # Даём streaming-процессу время подписаться.
    Process.sleep(300)

    {:ok, m} = Messages.send_message("alice", "bob", "тема", "текст")
    {:ok, _} = Messages.ack(m["id"], "bob", "acked")

    assert_receive {:sse_done, 200, body}, 5_000
    assert body =~ "event: message"
    assert body =~ "message_sent"
    assert body =~ "message_ack"

    Task.shutdown(task, :brutal_kill)
  end
end
