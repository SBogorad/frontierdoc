defmodule FrontierDoc.Dispatch.DocumentActorReadCacheTest do
  use ExUnit.Case, async: false
  alias FrontierDoc.Dispatch.DocumentActor

  test "verify_audit_chain/0 matches full cryptographic verification via lock-free ETS cache" do
    # Гарантируем совпадение быстрого O(1) чтения из :ets с полной криптопроверкой цепи
    fast_result = DocumentActor.verify_audit_chain()
    full_result = DocumentActor.verify_audit_chain_full()
    assert fast_result == full_result
    assert match?({:ok, len} when is_integer(len) and len >= 0, fast_result)
  end

  test "concurrent verify_audit_chain/0 reads do not block or timeout under burst load" do
    tasks =
      for _ <- 1..200 do
        Task.async(fn -> DocumentActor.verify_audit_chain() end)
      end

    results = Enum.map(tasks, &Task.await(&1, 2_000))
    assert length(results) == 200
    assert Enum.all?(results, fn {status, _len} -> status == :ok end)
  end
end
