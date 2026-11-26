defmodule FrontierDoc.MixProject do
  use Mix.Project

  @app :frontier_doc

  def project do
    [
      app: @app,
      version: File.read!("VERSION") |> String.trim(),
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      prune_code_paths: false,
      # Gleam собирает модули в build/dev/erlang/<app>/ebin — добавляем их в code path.
      elixirc_paths: ["lib", "build/dev/erlang/frontier_rules/ebin", "build/dev/erlang/gleam_stdlib/ebin"],
      aliases: aliases(),
      deps: deps(),
      releases: releases()
    ]
  end

  def application do
    [
      extra_applications: [:logger, :crypto],
      mod: {FrontierDoc.Application, []}
    ]
  end

  defp releases do
    [
      frontier_doc: [
        include_executables_for: [:unix],
        applications: [runtime_tools: :permanent]
      ]
    ]
  end

  defp deps do
    [
      {:gleam_stdlib, "~> 1.1", hex: "gleam_stdlib", app: false, compile: false, runtime: false},
      # P0 CVE fix (EEF-CVE-2026-133555 in db_connection 2.10.2)
      {:db_connection, ">= 2.10.3", override: true, optional: true},
      {:bandit, "~> 1.5"},
      {:plug, "~> 1.16"},
      {:jason, "~> 1.4"},
      # Tier 3: драйвер PostgreSQL. Необязательный — при FRONTIER_STORAGE=ets
      # (по умолчанию) и отсутствии БД приложение работает как раньше.
      {:postgrex, "~> 0.19", optional: true}
    ]
  end

  defp aliases do
    [
      # Gleam 1.19 сам компилирует модули в .beam внутри build/dev/erlang/<app>/ebin,
      # поэтому отдельный шаг erlc больше не нужен — достаточно положить ebin в code path.
      "compile.gleam": fn _ ->
        {output, status} = System.cmd("gleam", ["build", "--target", "erlang"], stderr_to_stdout: true)
        IO.write(output)
        if status != 0, do: Mix.raise("Ошибка компиляции ядра Gleam")

        # 1) Кладём .beam ядра в ebin приложения: без этого `mix release`
        #    соберёт архив без Gleam-модулей, и вызовы упадут в рантайме.
        app_ebin = Path.join([Mix.Project.build_path(), "lib", "#{@app}", "ebin"])
        File.mkdir_p!(app_ebin)

        for dir <- ["build/dev/erlang/frontier_rules/ebin", "build/dev/erlang/gleam_stdlib/ebin"] do
          Code.prepend_path(Path.expand(dir))

          dir
          |> Path.expand()
          |> File.ls!()
          |> Enum.filter(&String.ends_with?(&1, ".beam"))
          |> Enum.each(fn beam ->
            File.cp!(Path.join(dir, beam), Path.join(app_ebin, beam))
          end)
        end
      end,
      compile: ["compile.gleam", "compile"],
      test: ["compile.gleam", "test"]
    ]
  end
end
