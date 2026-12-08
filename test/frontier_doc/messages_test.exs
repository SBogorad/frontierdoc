defmodule FrontierDoc.MessagesTest do
  @moduledoc """
  0.1.0: живой сквозной обмен «А отправил → Б получил → Б ответил → А увидел».
  RED → GREEN: до появления FrontierDoc.Messages тест падает.
  """
  use ExUnit.Case, async: false

  alias FrontierDoc.Messages

  setup do
    # Изолируем глобальный GenServer: чистим таблицу между тестами.
    if Process.whereis(Messages) do
      :ets.delete_all_objects(:frontier_doc_messages_store)
    else
      {:ok, _} = Messages.start_link()
    end

    :ok
  end

  test "A → B → reply → A видит статус; изоляция чужих участников" do
    assert {:ok, sent} = Messages.send_message("alice", "bob", "Договор", "Привет, Борис")
    assert sent["from"] == "alice"
    assert sent["to"] == "bob"
    assert sent["status"] == "sent"
    assert is_binary(sent["id"])
    refute Map.has_key?(sent, "seq")

    assert {:ok, bob_box} = Messages.inbox("bob", direction: "in")
    assert Enum.any?(bob_box.messages, &(&1["id"] == sent["id"]))

    assert {:ok, alice_out} = Messages.inbox("alice", direction: "out")
    assert Enum.any?(alice_out.messages, &(&1["id"] == sent["id"]))

    assert {:ok, carol_box} = Messages.inbox("carol")
    assert carol_box.messages == []

    assert {:ok, replied} = Messages.ack(sent["id"], "bob", "replied", "Принял, спасибо")
    assert replied["status"] == "replied"
    assert replied["reply_to"] == sent["id"]

    assert {:ok, alice_after} = Messages.inbox("alice", since: sent["version"])
    assert [seen] = alice_after.messages
    assert seen["id"] == sent["id"]
    assert seen["status"] == "replied"

    assert {:error, :not_participant} = Messages.ack(sent["id"], "carol", "acked")
    assert {:error, :invalid_status} = Messages.ack(sent["id"], "alice", "bogus")
    assert {:error, :not_found} = Messages.ack("msg-nope", "alice", "acked")
  end

  test "live-подписка получает события send и ack" do
    Messages.subscribe(self())
    {:ok, m} = Messages.send_message("a", "b", "тема", "текст")
    assert_receive {:frontier_doc_message, %{type: "message_sent", id: id}}, 1_000
    assert id == m["id"]
    {:ok, _} = Messages.ack(id, "b", "acked")
    assert_receive {:frontier_doc_message, %{type: "message_ack", status: "acked"}}, 1_000
    Messages.unsubscribe(self())
  end

  test "cursor монотонен, since отсекает старые записи" do
    {:ok, m1} = Messages.send_message("a", "b", "1", "1")
    c1 = Messages.cursor()
    {:ok, _m2} = Messages.send_message("a", "b", "2", "2")

    assert {:ok, box} = Messages.inbox("b", since: c1)
    refute Enum.any?(box.messages, &(&1["id"] == m1["id"]))
    assert length(box.messages) == 1
    assert box.cursor >= c1
  end
end
