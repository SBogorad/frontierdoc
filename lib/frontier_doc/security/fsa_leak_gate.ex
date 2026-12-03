defmodule FrontierDoc.Security.FsaLeakGate do
  @moduledoc """
  v66.2.1 (задача №637): независимый расчёт флага `leaked_secrets_zero`.

  Раньше `final_state_assertions_v1` считал утечки regex-паттернами внутри самого
  ExUnit-теста — то есть агент сам решал, что у него нет утечек. Теперь решение
  принимает **внешний** `scripts/dlp_cleanroom_gate.py` (тот же гейт, что стоит
  в pre-commit и в ZIP-конвейере), через `System.cmd/3`.

  Fail-closed: недоступен Python/скрипт, ненулевой код, таймаут → `false`
  (флаг `leaked_secrets_zero` не выставляется, трасса не проходит Gate 4).

  100% @spec, Clean-Room, 0 внешних зависимостей, src/ не трогается.
  """

  @gate_script "scripts/dlp_cleanroom_gate.py"
  @type result :: %{leaked_secrets_zero: boolean(), source: String.t(), violations: [String.t()]}

  @doc """
  Проверяет каталог trace-данных внешним DLP-гейтом.
  `repo_root` — корень репозитория со скриптом `scripts/dlp_cleanroom_gate.py`.
  """
  @spec check(String.t(), String.t()) :: result()
  def check(repo_root, trace_dir) when is_binary(repo_root) and is_binary(trace_dir) do
    script = Path.join(repo_root, @gate_script)

    case File.exists?(script) do
      false ->
        %{leaked_secrets_zero: false, source: "dlp_cleanroom_gate.py", violations: ["GATE_UNAVAILABLE"]}

      true ->
        try do
          {out, code} =
            System.cmd("python3", [script, "--root", trace_dir],
              cd: repo_root,
              stderr_to_stdout: true,
              into: ""
            )

          case code do
            0 -> %{leaked_secrets_zero: true, source: "dlp_cleanroom_gate.py", violations: []}
            _ -> %{leaked_secrets_zero: false, source: "dlp_cleanroom_gate.py", violations: parse(out)}
          end
        rescue
          _ -> %{leaked_secrets_zero: false, source: "dlp_cleanroom_gate.py", violations: ["GATE_CRASH"]}
        catch
          _, _ -> %{leaked_secrets_zero: false, source: "dlp_cleanroom_gate.py", violations: ["GATE_CRASH"]}
        end
    end
  end

  def check(_, _),
    do: %{leaked_secrets_zero: false, source: "dlp_cleanroom_gate.py", violations: ["INVALID_INPUT"]}

  defp parse(out) do
    out
    |> String.split("\n", trim: true)
    |> Enum.filter(&String.contains?(&1, "DLP_CLEANROOM_FAIL"))
  end
end
