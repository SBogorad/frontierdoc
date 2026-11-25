defmodule FrontierDoc.DeadlineRiskForecaster do
  @moduledoc """
  Stochastic Deadline Risk Forecaster & Safe Reassignment Engine (v58.0.0).

  Complements `FrontierDoc.PreMeetingAnalyzer` (which audits existing blockers)
  by forecasting slip probabilities 3..14 days ahead using:
  - Exact integer basis-point risk scoring formally verified in `formal/DeadlineRiskInvariants.lean` (`DR-01..DR-07`).
  - Reproducible deterministic Monte Carlo simulation (64-bit xorshift PRNG, zero external deps).
  - Cascade delay propagation over task dependency DAGs.
  - Safe reassignment recommendations strictly respecting the 85% (`8500` bp) utilization cap.

  100% Clean-Room MIT. Zero PII. Layer I (`src/*.gleam`) untouched.
  """

  @max_safe_load_bp 8500
  @high_risk_threshold_bp 6000
  @default_trials 200
  @default_seed 58_000_001

  @type task_input :: %{
          required(:id) => String.t(),
          required(:assignee) => String.t(),
          required(:remaining_work_days) => non_neg_integer(),
          required(:remaining_calendar_days) => non_neg_integer(),
          optional(:task_load_bp) => non_neg_integer(),
          optional(:depends_on) => [String.t()],
          optional(:optimistic_days) => non_neg_integer(),
          optional(:pessimistic_days) => non_neg_integer()
        }

  @type assignee_loads :: %{optional(String.t()) => non_neg_integer()}

  @doc """
  Exact integer risk score in basis points `[0, 10000]`.
  Mirrors `FrontierDoc.DeadlineRiskInvariants.riskScoreBp` (`DR-01..DR-04`).
  """
  @spec risk_score_bp(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def risk_score_bp(0, _remaining_days, _load_bp), do: 0
  def risk_score_bp(_remaining_work, 0, _load_bp), do: 10_000

  def risk_score_bp(remaining_work, remaining_days, load_bp)
      when remaining_work > 0 and remaining_days > 0 do
    raw = div(remaining_work * 5000, remaining_days) + div(load_bp, 2)
    min(10_000, raw)
  end

  @doc """
  Safe reassignment gate (`DR-06`): true iff `target_load_bp + task_load_bp <= 8500`.
  """
  @spec can_reassign?(non_neg_integer(), non_neg_integer()) :: boolean()
  def can_reassign?(target_load_bp, task_load_bp) do
    target_load_bp + task_load_bp <= @max_safe_load_bp
  end

  @doc """
  Forecasts slip risk, cascade delays, Monte Carlo P50/P90 completion days,
  and safe reassignment candidates for a portfolio of tasks.

  Options:
  - `:trials` — number of Monte Carlo trials (default `200`).
  - `:seed` — deterministic PRNG seed (default `58_000_001`).
  - `:high_risk_threshold_bp` — threshold for flagging at-risk tasks (default `6000`, i.e. 60%).
  """
  @spec forecast([task_input()], assignee_loads(), keyword()) :: map()
  def forecast(tasks, assignee_loads \\ %{}, opts \\ []) when is_list(tasks) do
    trials = Keyword.get(opts, :trials, @default_trials)
    seed = Keyword.get(opts, :seed, @default_seed)
    threshold_bp = Keyword.get(opts, :high_risk_threshold_bp, @high_risk_threshold_bp)

    task_map = Map.new(tasks, fn t -> {t.id, t} end)
    ordered_ids = topo_order(tasks)

    {forecasts_by_id, _final_seed} =
      Enum.reduce(ordered_ids, {%{}, seed}, fn id, {acc, cur_seed} ->
        task = Map.fetch!(task_map, id)
        load_bp = Map.get(assignee_loads, task.assignee, 0)
        rem_work = Map.get(task, :remaining_work_days, 0)
        rem_cal = Map.get(task, :remaining_calendar_days, 0)

        deps = Map.get(task, :depends_on, [])

        upstream_delay =
          deps
          |> Enum.map(fn dep_id ->
            case Map.get(acc, dep_id) do
              nil -> 0
              dep_res -> dep_res.expected_total_slip_days
            end
          end)
          |> Enum.max(fn -> 0 end)

        base_bp = risk_score_bp(rem_work, rem_cal, load_bp)

        {mc_slip_prob_bp, p50_days, p90_days, local_slip_days, next_seed} =
          monte_carlo_task(task, load_bp, trials, cur_seed)

        total_slip_days = upstream_delay + local_slip_days

        combined_bp =
          cond do
            rem_work == 0 -> 0
            rem_cal == 0 -> 10_000
            true -> min(10_000, max(base_bp, mc_slip_prob_bp))
          end

        entry = %{
          id: id,
          assignee: task.assignee,
          assignee_load_bp: load_bp,
          deterministic_risk_bp: base_bp,
          monte_carlo_risk_bp: mc_slip_prob_bp,
          combined_risk_bp: combined_bp,
          p50_completion_days: p50_days + upstream_delay,
          p90_completion_days: p90_days + upstream_delay,
          upstream_delay_days: upstream_delay,
          local_slip_days: local_slip_days,
          expected_total_slip_days: total_slip_days,
          at_risk: combined_bp >= threshold_bp
        }

        {Map.put(acc, id, entry), next_seed}
      end)

    task_forecasts = Enum.map(tasks, fn t -> Map.fetch!(forecasts_by_id, t.id) end)
    at_risk_tasks = Enum.filter(task_forecasts, & &1.at_risk)

    reassignments = suggest_reassignments(tasks, forecasts_by_id, assignee_loads)

    %{
      status: if(at_risk_tasks == [], do: :on_track, else: :slip_risk_detected),
      total_tasks: length(tasks),
      at_risk_count: length(at_risk_tasks),
      max_risk_bp: task_forecasts |> Enum.map(& &1.combined_risk_bp) |> Enum.max(fn -> 0 end),
      max_cascade_slip_days:
        task_forecasts |> Enum.map(& &1.expected_total_slip_days) |> Enum.max(fn -> 0 end),
      task_forecasts: task_forecasts,
      reassignment_suggestions: reassignments,
      trials: trials,
      seed: seed,
      cap_bp: @max_safe_load_bp
    }
  end

  @doc """
  Suggests safe reassignments for at-risk tasks whose current assignee is overloaded
  or above risk threshold, strictly enforcing the 85% (`8500` bp) cap (`DR-06`).
  """
  @spec suggest_reassignments([task_input()], map(), assignee_loads()) :: [map()]
  def suggest_reassignments(tasks, forecasts_by_id, assignee_loads) do
    candidates = Map.keys(assignee_loads)

    {suggestions, _updated_loads} =
      Enum.reduce(tasks, {[], assignee_loads}, fn task, {acc, loads} ->
        fc = Map.fetch!(forecasts_by_id, task.id)
        task_load_bp = Map.get(task, :task_load_bp, 1000)

        if fc.at_risk and task.remaining_work_days > 0 do
          best_target =
            candidates
            |> Enum.reject(&(&1 == task.assignee))
            |> Enum.filter(fn person ->
              cur = Map.get(loads, person, 0)
              can_reassign?(cur, task_load_bp) and cur + task_load_bp < Map.get(loads, task.assignee, 0)
            end)
            |> Enum.min_by(fn person -> Map.get(loads, person, 0) end, fn -> nil end)

          case best_target do
            nil ->
              {acc, loads}

            target ->
              target_before = Map.get(loads, target, 0)
              target_after = target_before + task_load_bp
              source_before = Map.get(loads, task.assignee, 0)
              source_after = max(0, source_before - task_load_bp)

              new_loads =
                loads
                |> Map.put(target, target_after)
                |> Map.put(task.assignee, source_after)

              new_risk_bp =
                risk_score_bp(task.remaining_work_days, task.remaining_calendar_days, target_after)

              suggestion = %{
                task_id: task.id,
                from_assignee: task.assignee,
                to_assignee: target,
                task_load_bp: task_load_bp,
                target_load_before_bp: target_before,
                target_load_after_bp: target_after,
                risk_before_bp: fc.deterministic_risk_bp,
                risk_after_bp: new_risk_bp
              }

              {[suggestion | acc], new_loads}
          end
        else
          {acc, loads}
        end
      end)

    Enum.reverse(suggestions)
  end

  # --- Internal deterministic Monte Carlo & DAG helpers ---

  defp monte_carlo_task(%{remaining_work_days: 0}, _load_bp, _trials, seed) do
    {0, 0, 0, 0, seed}
  end

  defp monte_carlo_task(%{remaining_work_days: w, remaining_calendar_days: 0}, _load_bp, _trials, seed)
       when w > 0 do
    {10_000, w, w, w, seed}
  end

  defp monte_carlo_task(task, load_bp, trials, seed) do
    m = task.remaining_work_days
    o = Map.get(task, :optimistic_days, max(1, div(m * 8, 10)))
    p_base = Map.get(task, :pessimistic_days, max(m + 1, div(m * 15, 10)))
    # Congestion inflation when load approaches/exceeds 85%
    congestion_extra = if load_bp >= 7000, do: div((load_bp - 6500) * m, 5000), else: 0
    p = max(m, p_base + congestion_extra)
    deadline = task.remaining_calendar_days

    {samples, slips, next_seed} =
      Enum.reduce(1..max(1, trials), {[], 0, seed}, fn _, {s_acc, slip_acc, st} ->
        {u1, st1} = next_uniform_bp(st)
        {u2, st2} = next_uniform_bp(st1)
        # Triangular-like symmetric sum of two uniforms in [0, 10000]
        tri_bp = div(u1 + u2, 2)
        duration = sample_pert_days(o, m, p, tri_bp)
        new_slips = if duration > deadline, do: slip_acc + 1, else: slip_acc
        {[duration | s_acc], new_slips, st2}
      end)

    sorted = Enum.sort(samples)
    n = length(sorted)
    p50 = Enum.at(sorted, div(n, 2), m)
    p90 = Enum.at(sorted, min(n - 1, div(n * 9, 10)), p)
    slip_prob_bp = min(10_000, div(slips * 10_000, max(1, n)))
    local_slip_days = max(0, p50 - deadline)

    {slip_prob_bp, p50, p90, local_slip_days, next_seed}
  end

  defp sample_pert_days(o, m, p, tri_bp) do
    if tri_bp <= 5000 do
      o + div((m - o) * tri_bp, 5000)
    else
      m + div((p - m) * (tri_bp - 5000), 5000)
    end
  end

  # Deterministic 64-bit xorshift* PRNG returning integer in [0, 10000]
  defp next_uniform_bp(state) do
    import Bitwise
    s0 = if state == 0, do: 0x9E3779B97F4A7C15, else: state
    s1 = bxor(s0, bsr(s0, 12)) &&& 0xFFFFFFFFFFFFFFFF
    s2 = bxor(s1, bsl(s1, 25)) &&& 0xFFFFFFFFFFFFFFFF
    s3 = bxor(s2, bsr(s2, 27)) &&& 0xFFFFFFFFFFFFFFFF
    {rem(s3, 10_001), s3}
  end

  # Kahn-style topological order (falls back cleanly if cycle exists; cycles are audited by PreMeetingAnalyzer)
  defp topo_order(tasks) do
    ids = Enum.map(tasks, & &1.id)
    id_set = MapSet.new(ids)

    deps_map =
      Map.new(tasks, fn t ->
        valid_deps =
          t
          |> Map.get(:depends_on, [])
          |> Enum.filter(&MapSet.member?(id_set, &1))

        {t.id, valid_deps}
      end)

    do_topo(ids, deps_map, MapSet.new(), [])
  end

  defp do_topo([], _deps_map, _done, acc), do: Enum.reverse(acc)

  defp do_topo(remaining, deps_map, done, acc) do
    ready =
      Enum.filter(remaining, fn id ->
        deps_map
        |> Map.fetch!(id)
        |> Enum.all?(&MapSet.member?(done, &1))
      end)

    case ready do
      [] ->
        # Fallback order if cyclic graph is passed directly
        Enum.reverse(acc) ++ remaining

      [next | _] ->
        do_topo(List.delete(remaining, next), deps_map, MapSet.put(done, next), [next | acc])
    end
  end
end
