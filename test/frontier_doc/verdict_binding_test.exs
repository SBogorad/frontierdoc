defmodule FrontierDoc.VerdictBindingTest do
  use ExUnit.Case, async: false

  @moduledoc """
  SHA-bound verdict (Rex-style review loop): вердикт привязан к точным байтам
  рецензируемого текста. Изменение текста после SHIP → fail-closed.
  """

  @script Path.expand("../../scripts/verify_verdict_binding.py", __DIR__)

  defp run(args) do
    {out, rc} = System.cmd("python3", [@script | args], stderr_to_stdout: true)
    {out, rc}
  end

  test "sign → verify проходит, пока текст не изменился; после правки VERDICT_STALE" do
    dir = Path.join(System.tmp_dir!(), "verdict_binding_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    target = Path.join(dir, "plan.md")
    verdict = Path.join(dir, "verdict.json")

    File.write!(target, "План S-01: PostgreSQL ACID + WORM\n")

    {out, rc} = run(["sign", "--target", target, "--verdict", "SHIP", "--reviewer", "egida", "--out", verdict])
    assert rc == 0, out
    assert String.contains?(out, "SHIP")

    {out, rc} = run(["verify", "--verdict", verdict])
    assert rc == 0, out
    assert String.contains?(out, "текст не изменился")

    File.write!(target, "План S-01: PostgreSQL ACID + WORM\n+ векторный поиск\n")

    {out, rc} = run(["verify", "--verdict", verdict])
    assert rc == 2
    assert String.contains?(out, "VERDICT_STALE")

    File.rm_rf!(dir)
  end

  test "HOLD — допустимый вердикт, произвольный — нет" do
    dir = Path.join(System.tmp_dir!(), "verdict_val_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    target = Path.join(dir, "p.md")
    File.write!(target, "текст")

    {out, rc} = run(["sign", "--target", target, "--verdict", "HOLD", "--out", Path.join(dir, "h.json")])
    assert rc == 0, out

    {out, rc} = run(["sign", "--target", target, "--verdict", "MAYBE", "--out", Path.join(dir, "m.json")])
    assert rc == 2
    assert String.contains?(out, "SHIP или HOLD")

    File.rm_rf!(dir)
  end
end
