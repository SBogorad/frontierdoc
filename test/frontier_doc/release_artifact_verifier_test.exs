defmodule FrontierDoc.Security.ReleaseArtifactVerifierTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.ReleaseArtifactVerifier, as: V

  @app "priv/ui/app.js"
  @map "priv/ui/map/imperial-map.html"
  @sha String.duplicate("a", 64)
  @other String.duplicate("b", 64)

  test "список артефактов включает карту и app.js" do
    assert @map in V.artifacts()
    assert @app in V.artifacts()
  end

  test "совпадающие хеши дают ok" do
    assert {:ok, r} = V.verify(@map, @sha, @sha, @sha)
    assert r.ok? and r.sha256 == @sha
  end

  test "старая карта из №556 — расхождение хеша блокируется" do
    assert {:error, :artifact_mismatch, msg} = V.verify(@map, @other, @other, @sha)
    assert String.contains?(msg, "actual=")
  end

  test "отсутствующий/битый хеш fail-closed" do
    assert {:error, _, _} = V.verify(@app, "not-a-sha", @sha, @sha)
    assert {:error, _, _} = V.verify(@app, nil, @sha, @sha)
  end

  test "verify_all требует оба артефакта" do
    good = %{@app => {@sha, @sha, @sha}, @map => {@sha, @sha, @sha}}
    assert {:ok, [_, _]} = V.verify_all(good)
    assert {:error, _, msg} = V.verify_all(%{@app => {@sha, @sha, @sha}})
    assert String.contains?(msg, "imperial-map.html")
  end

  test "verdict ошибки даёт unavailable — подпись блокируется" do
    v = V.verdict({:error, :artifact_mismatch, "x"})
    assert v.verdict == :unavailable
    refute FrontierDoc.Security.VerdictV1.sign_allowed?(v)
  end
end
