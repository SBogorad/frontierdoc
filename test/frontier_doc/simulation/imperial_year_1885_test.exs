defmodule FrontierDoc.Simulation.ImperialYear1885Test do
  @moduledoc """
  v0.2.0 Волна 2: симуляция 241 акта 1885 года.

  RED → GREEN: до появления ImperialYear1885 тест падает.
  """
  use ExUnit.Case, async: false

  alias FrontierDoc.Simulation.ImperialYear1885, as: Sim

  setup do
    Sim.reset()
    :ok
  end

  test "state: 241 событие, 12 месяцев, алиасы для UI" do
    {:ok, _} = Sim.run()
    {:ok, state} = Sim.state()

    assert state["schema_version"] == "frontierdoc_year1885_state_v1"
    assert state["total_events"] == 241
    assert state["delivered"] == 241
    assert state["blocked"] == 0
    assert map_size(state["months"]) == 12

    event = state["events"] |> hd()

    for key <- ~w(from_role to_role verdict block_reason department_layer urgency doc_kind archive_ref) do
      assert Map.has_key?(event, key), "нет алиаса #{key}"
    end

    assert event["verdict"] == event["expected_verdict"]
    assert event["block_reason"] == event["expected_block_reason"]
  end

  test "run: воспроизводимый прогон даёт ту же статистику" do
    assert {:ok, first} = Sim.run()
    assert first["delivered"] == 241
    assert first["blocked"] == 0

    Sim.reset()
    assert {:ok, second} = Sim.run()
    assert second["state_sha256"] == first["state_sha256"]
  end

  test "step: пошагово, та же итоговая статистика" do
    {:ok, before} = Sim.state()

    {:ok, after_one} = Sim.step()
    assert after_one["cursor"] == before["cursor"] + 1

    Enum.each(2..241, fn _ -> {:ok, _} = Sim.step() end)
    {:ok, final} = Sim.state()
    assert final["delivered"] == 241
    assert final["cursor"] == 241
  end

  test "reset возвращает к январю" do
    {:ok, _} = Sim.run()
    {:ok, state} = Sim.reset()
    assert state["cursor"] == 0
    assert state["month"] == 1
  end

  test "intervene governor: реальная доставка через messages/inbox" do
    assert {:ok, result} = Sim.intervene("governor", "Согласовать поручение №1")
    assert result["delivered_to"] == "minister_mps"
    assert result["message_id"] =~ "msg-"
    assert result["merkle_chain_status"] == ":ok"

    box = FrontierDoc.Messages.inbox("minister_mps", direction: "in")
    assert {:ok, inbox} = box
    assert Enum.any?(inbox.messages, &(&1["id"] == result["message_id"]))
  end

  test "негатив: подмена роли блокируется fail-closed" do
    assert {:error, :unauthorized_intervention} = Sim.intervene("railway_chief", "хак")
  end

  test "мутация: ранг ниже требуемого → INSUFFICIENT_RANK_CLASS" do
    assert {:ok, %{status: "blocked", reason: "INSUFFICIENT_RANK_CLASS"}} =
             Sim.evaluate_event(%{"required_min_class" => 4, "from_role" => "inspector", "role_class" => 8})
  end
end
