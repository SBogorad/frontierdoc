defmodule FrontierDoc.Security.T37CircuitBreakerTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.T37CircuitBreaker

  setup do
    :ok = T37CircuitBreaker.reset(true)
    :ok
  end

  test "одиночный сигнал не вызывает автостоп" do
    assert :ok = T37CircuitBreaker.report("SLICE_REJECTED", 1_000_000)
    refute T37CircuitBreaker.tripped?()
  end

  test "серия из 5 сигналов за окно вызывает KILL_SWITCH" do
    for n <- 1..5 do
      result = T37CircuitBreaker.report("INJ-F02", 1_000_000 + n * 1_000)
      if n < 5, do: assert(:ok = result), else: assert({:trip, reason} = result)
    end

    assert T37CircuitBreaker.tripped?()
    assert T37CircuitBreaker.trip_reason().action == :kill_switch
    assert T37CircuitBreaker.trip_reason().reset == :human_signature_only
    assert T37CircuitBreaker.kill_switch_code() == :prt_f03
  end

  test "сигналы вне окна не суммируются" do
    T37CircuitBreaker.report("INJ-F06", 1_000_000)
    assert :ok = T37CircuitBreaker.report("INJ-F06", 2_000_000)
    refute T37CircuitBreaker.tripped?()
  end

  test "постороннее событие игнорируется" do
    for n <- 1..10 do
      assert :ok = T37CircuitBreaker.report("DOC_CREATED", 1_000_000 + n)
    end

    refute T37CircuitBreaker.tripped?()
  end

  test "сброс требует подписи человека" do
    assert {:error, :human_signature_required} = T37CircuitBreaker.reset(false)
    trip_series()
    assert T37CircuitBreaker.tripped?()
    assert :ok = T37CircuitBreaker.reset(true)
    refute T37CircuitBreaker.tripped?()
  end

  test "после trip повторные сигналы не перезаписывают причину" do
    {:trip, first} = trip_series()
    assert {:trip, second} = T37CircuitBreaker.report("INJ-F06", 1_100_000)
    assert second == first
  end

  defp trip_series do
    Enum.reduce(1..5, nil, fn n, acc ->
      case T37CircuitBreaker.report("SLICE_REJECTED", 1_000_000 + n * 100) do
        {:trip, reason} -> reason
        :ok -> acc
      end
    end)
    |> then(fn
      nil -> flunk("expected trip")
      reason -> {:trip, reason}
    end)
  end
end
