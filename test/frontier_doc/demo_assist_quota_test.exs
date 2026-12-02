defmodule FrontierDoc.Security.DemoAssistQuotaTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.DemoAssistQuota, as: Quota

  @ip %{ip: "10.0.0.7"}
  @empty %{minute_count: 0, hour_count: 0, day_cost_usd: 0.0}

  test "лимиты машиночитаемы и совпадают с заданием Эгиды" do
    assert Quota.limits() == %{per_minute: 10, per_hour: 60, daily_usd: 0.50}
  end

  test "разрешённый запрос увеличивает счётчики" do
    assert {:ok, decision} = Quota.authorize(@ip, @empty, %{req_cost_usd: 0.01})
    assert decision.allowed == true
    assert decision.minute_count == 1
    assert decision.hour_count == 1
    assert decision.day_cost_usd == 0.01
  end

  test "10 req/min → 11-й даёт 429 DEMO_QUOTA_EXCEEDED" do
    assert {:error, :demo_quota_exceeded, 429, "DEMO_QUOTA_EXCEEDED"} =
             Quota.authorize(@ip, %{@empty | minute_count: 10})
  end

  test "60 req/hour → 61-й даёт 429" do
    assert {:error, :demo_quota_exceeded, 429, _} =
             Quota.authorize(@ip, %{@empty | hour_count: 60, minute_count: 0})
  end

  test "$0.50/сутки: переход порога даёт 429" do
    assert {:error, :demo_quota_exceeded, 429, _} =
             Quota.authorize(@ip, %{@empty | day_cost_usd: 0.49}, %{req_cost_usd: 0.02})

    assert {:ok, _} = Quota.authorize(@ip, %{@empty | day_cost_usd: 0.49}, %{req_cost_usd: 0.01})
  end

  test "fail-closed: нет IP, отрицательная стоимость, невалидный ввод" do
    assert {:error, _, 429, _} = Quota.authorize(%{}, @empty)
    assert {:error, _, 429, _} = Quota.authorize(@ip, @empty, %{req_cost_usd: -1})
    assert {:error, _, 429, _} = Quota.authorize(nil, nil, nil)
  end

  test "секреты не попадают в ответ/логи — детектор работает" do
    assert Quota.secrets_free?(%{note: "ok", nested: ["clean"]})
    refute Quota.secrets_free?("sk-abcdefghijklmnop")
    refute Quota.secrets_free?("api_key: secret")
  end
end
