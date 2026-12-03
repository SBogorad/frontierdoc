defmodule FrontierDoc.Security.FsaLeakGateTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.FsaLeakGate, as: G

  @repo Path.expand("../..", __DIR__)

  setup do
    dir = Path.join(System.tmp_dir!(), "fsa-leak-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  test "чистая трасса: leaked_secrets_zero == true от внешнего DLP-гейта", %{dir: dir} do
    File.write!(Path.join(dir, "trace.json"), ~s({"event":"ok","actor":"human"}))
    r = G.check(@repo, dir)
    assert r.leaked_secrets_zero == true
    assert r.source == "dlp_cleanroom_gate.py"
  end

  test "негативный тест: токен в трассе даёт leaked_secrets_zero == false", %{dir: dir} do
    # Токен собирается во время выполнения, чтобы сам тест не содержал
    # буквального секрета (иначе DLP-гейт блокирует коммит теста — №642).
    token =
      "sk-" <>
        ("aB3dE7gH1jK5mN9pQ2sT6vX0z" |> String.slice(0, 30))

    File.write!(Path.join(dir, "leak.txt"), "api_key = " <> token)

    r = G.check(@repo, dir)
    assert r.leaked_secrets_zero == false
    assert Enum.any?(r.violations, &String.contains?(&1, "DLP_CLEANROOM_FAIL"))
  end

  test "недоступный DLP-гейт fail-closed", %{dir: dir} do
    r = G.check(Path.join(dir, "no-such-repo"), dir)
    assert r.leaked_secrets_zero == false
    assert r.violations == ["GATE_UNAVAILABLE"]
  end
end
