defmodule FrontierDoc.Ai.DemoAssistProxyTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Ai.DemoAssistProxy
  alias FrontierDoc.Security.DemoAssistQuota

  setup do
    DemoAssistProxy.ensure_table()
    saved = {System.get_env("FRONTIER_DEMO_AI_KEY"), System.get_env("FRONTIER_DEMO_AI_URL")}
    System.delete_env("FRONTIER_DEMO_AI_KEY")
    System.delete_env("FRONTIER_DEMO_AI_URL")

    on_exit(fn ->
      {key, url} = saved

      if key,
        do: System.put_env("FRONTIER_DEMO_AI_KEY", key),
        else: System.delete_env("FRONTIER_DEMO_AI_KEY")

      if url,
        do: System.put_env("FRONTIER_DEMO_AI_URL", url),
        else: System.delete_env("FRONTIER_DEMO_AI_URL")
    end)

    :ok
  end

  test "политика квот: 10/мин, 60/час, $0.50/сутки" do
    assert %{per_minute: 10, per_hour: 60, daily_usd: 0.50} = DemoAssistQuota.limits()
  end

  test "без ключа в окружении — 503 DEMO_KEY_UNAVAILABLE (fail-closed)" do
    assert {:error, 503, "DEMO_KEY_UNAVAILABLE"} =
             DemoAssistProxy.assist(%{ip: "10.0.0.1", prompt: "тест"})
  end

  test "ключ есть, но апстрим не задан — 503 DEMO_UPSTREAM_UNAVAILABLE" do
    System.put_env("FRONTIER_DEMO_AI_KEY", "sk-demo-not-real")

    assert {:error, 503, "DEMO_UPSTREAM_UNAVAILABLE"} =
             DemoAssistProxy.assist(%{ip: "10.0.0.2", prompt: "тест"})
  end

  test "BYOK-ключ в теле отвергается до чтения окружения" do
    assert {:error, 400, "BYOK_NOT_ACCEPTED_SERVER_SIDE"} =
             DemoAssistProxy.assist(%{ip: "10.0.0.3", prompt: "тест", api_key: "sk-user"})
  end

  test "минутная квота: 10 запросов проходят, 11-й — 429" do
    ip = "10.1.0.#{:rand.uniform(200)}"

    results = for _ <- 1..10, do: DemoAssistProxy.consume_quota(ip, 0.0)
    assert Enum.all?(results, &match?({:ok, _}, &1))

    assert {:error, 429, "DEMO_QUOTA_EXCEEDED"} = DemoAssistProxy.consume_quota(ip, 0.0)
  end

  test "суточный потолок $0.50: превышение даёт 429" do
    ip = "10.2.0.#{:rand.uniform(200)}"

    # 5 запросов по $0.10 = $0.50 — ровно потолок, проходят.
    for _ <- 1..5, do: assert({:ok, _} = DemoAssistProxy.consume_quota(ip, 0.10))

    # Далее любая ненулевая стоимость выводит за $0.50.
    assert {:error, 429, "DEMO_QUOTA_EXCEEDED"} = DemoAssistProxy.consume_quota(ip, 0.01)
  end

  test "невалидный IP не расходует квоту и не пропускается" do
    assert {:error, 429, "DEMO_QUOTA_EXCEEDED"} = DemoAssistProxy.consume_quota("", 0.0)
  end
end
