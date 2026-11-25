# FrontierDoc v57.1 — Воспроизводимый нагрузочный стенд BEAM/Elixir на десятки тысяч соединений.
# Проверяет реальную масштабируемость одного узла OTP (10 000 -> 50 000 одновременных
# легковесных подписчиков SSE/PubSub и рассылку событий цикла совещания) с замером RAM и p99.
#
# Запуск на VPS или локальной машине:
#   elixir scripts/beam_concurrency_bench.exs --connections 10000 --rounds 5
#   elixir scripts/beam_concurrency_bench.exs --connections 50000 --rounds 3 --json-out bench_50k.json

defmodule FrontierDoc.BeamConcurrencyBench do
  @moduledoc false

  def parse_args(argv) do
    {opts, _, _} =
      OptionParser.parse(argv,
        strict: [connections: :integer, rounds: :integer, json_out: :string]
      )

    %{
      connections: Keyword.get(opts, :connections, 10_000),
      rounds: Keyword.get(opts, :rounds, 5),
      json_out: Keyword.get(opts, :json_out, nil)
    }
  end

  defp subscriber_loop(parent) do
    receive do
      {:broadcast, seq, sent_us} ->
        now_us = System.monotonic_time(:microsecond)
        send(parent, {:ack, seq, now_us - sent_us})
        subscriber_loop(parent)

      :stop ->
        :ok
    end
  end

  defp percentile(sorted, p) do
    n = length(sorted)
    if n == 0 do
      0.0
    else
      idx = min(max(round(Float.ceil(n * p)) - 1, 0), n - 1)
      Enum.at(sorted, idx) / 1000.0
    end
  end

  def run(%{connections: count, rounds: rounds, json_out: json_out}) do
    :erlang.garbage_collect()
    mem_before = :erlang.memory(:total)
    parent = self()

    t_spawn_0 = System.monotonic_time(:microsecond)
    pids =
      for _ <- 1..count do
        spawn(fn -> subscriber_loop(parent) end)
      end
    t_spawn_1 = System.monotonic_time(:microsecond)
    spawn_ms = Float.round((t_spawn_1 - t_spawn_0) / 1000.0, 2)

    mem_after = :erlang.memory(:total)
    delta_bytes = max(mem_after - mem_before, 0)
    bytes_per_conn = if count > 0, do: div(delta_bytes, count), else: 0

    round_metrics =
      for r <- 1..rounds do
        sent_us = System.monotonic_time(:microsecond)
        Enum.each(pids, fn pid -> send(pid, {:broadcast, r, sent_us}) end)

        latencies =
          for _ <- 1..count do
            receive do
              {:ack, ^r, dt_us} -> dt_us
            after
              30_000 -> -1
            end
          end

        delivered = Enum.count(latencies, &(&1 >= 0))
        sorted = latencies |> Enum.filter(&(&1 >= 0)) |> Enum.sort()
        total_ms = Float.round((System.monotonic_time(:microsecond) - sent_us) / 1000.0, 2)

        %{
          round: r,
          delivered: delivered,
          dropped: count - delivered,
          total_fanout_ms: total_ms,
          p50_ms: Float.round(percentile(sorted, 0.50), 2),
          p95_ms: Float.round(percentile(sorted, 0.95), 2),
          p99_ms: Float.round(percentile(sorted, 0.99), 2),
          max_ms: Float.round(percentile(sorted, 1.00), 2)
        }
      end

    Enum.each(pids, fn pid -> send(pid, :stop) end)

    max_p99 = round_metrics |> Enum.map(& &1.p99_ms) |> Enum.max(fn -> 0.0 end)
    total_dropped = round_metrics |> Enum.map(& &1.dropped) |> Enum.sum()

    report = %{
      schema: "frontierdoc.beam_concurrency_bench.v1",
      otp_release: to_string(:erlang.system_info(:otp_release)),
      schedulers_online: :erlang.system_info(:schedulers_online),
      connections: count,
      rounds: rounds,
      spawn_ms: spawn_ms,
      memory_delta_mb: Float.round(delta_bytes / (1024 * 1024), 2),
      bytes_per_connection: bytes_per_conn,
      max_p99_ms: max_p99,
      total_dropped: total_dropped,
      status: if(total_dropped == 0, do: "PASS", else: "FAIL"),
      rounds_detail: round_metrics
    }

    IO.puts("=== FrontierDoc BEAM Concurrency Benchmark ===")
    IO.puts("Connections: #{count} | Rounds: #{rounds} | Schedulers: #{report.schedulers_online}")
    IO.puts("Spawn time: #{spawn_ms} ms | RAM delta: #{report.memory_delta_mb} MB (#{bytes_per_conn} B/conn)")
    IO.puts("Worst p99 fan-out latency: #{max_p99} ms | Dropped: #{total_dropped} | Status: #{report.status}")

    if json_out do
      json = encode_json(report)
      File.write!(json_out, json <> "\n")
      IO.puts("JSON report saved to: #{json_out}")
    end

    if total_dropped > 0, do: System.halt(1)
  end

  defp encode_json(val) when is_map(val) do
    inner =
      val
      |> Enum.map(fn {k, v} -> "\"#{k}\":#{encode_json(v)}" end)
      |> Enum.join(",")
    "{#{inner}}"
  end

  defp encode_json(val) when is_list(val) do
    "[" <> Enum.map_join(val, ",", &encode_json/1) <> "]"
  end

  defp encode_json(val) when is_binary(val), do: "\"#{String.replace(val, "\"", "\\\"")}\""
  defp encode_json(val) when is_integer(val) or is_float(val), do: to_string(val)
  defp encode_json(val) when is_boolean(val), do: to_string(val)
  defp encode_json(nil), do: "null"
end

FrontierDoc.BeamConcurrencyBench.parse_args(System.argv())
|> FrontierDoc.BeamConcurrencyBench.run()
