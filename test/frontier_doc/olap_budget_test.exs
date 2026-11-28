defmodule FrontierDoc.Simulation.OlapBudgetTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.Simulation.OlapBudget

  @valid %{
    slice_events: 100_000,
    n_trials: 10_000,
    elapsed_ms: 4_900,
    memory_bytes: 268_435_456
  }

  test "срез 10^5_events укладывается в пороги" do
    assert :ok = OlapBudget.check(@valid)
  end

  test "срез 100_001 событие — Fail-Closed до расчёта" do
    assert {:fail_closed, :slice_events_quota} =
             OlapBudget.check(%{@valid | slice_events: 100_001})
  end

  test "n_trials вне квоты 1000..10000 — Fail-Closed" do
    assert {:fail_closed, :n_trials_quota} = OlapBudget.check(%{@valid | n_trials: 10_001})
    assert {:fail_closed, :n_trials_quota} = OlapBudget.check(%{@valid | n_trials: 999})
  end

  test "таймаут 5 с и память 256 МиБ — жёсткие" do
    assert {:fail_closed, :deadline_exceeded} = OlapBudget.check(%{@valid | elapsed_ms: 5_001})
    assert {:fail_closed, :memory_quota} = OlapBudget.check(%{@valid | memory_bytes: 268_435_457})
  end

  test "неизвестное значение не считается нулём" do
    assert {:fail_closed, :slice_events_quota} = OlapBudget.check(%{@valid | slice_events: nil})
    assert {:fail_closed, :memory_quota} = OlapBudget.check(%{@valid | memory_bytes: nil})
    assert {:fail_closed, :invalid_params} = OlapBudget.check(nil)
  end

  test "дефолты совпадают с ратифицированными №358" do
    assert OlapBudget.deadline_ms() == 5_000
    assert OlapBudget.max_memory_bytes() == 268_435_456
    assert OlapBudget.timeout_result() == {:fail_closed, :deadline_exceeded}
  end
end
