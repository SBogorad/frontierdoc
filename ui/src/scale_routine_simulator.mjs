// FrontierDoc v56.0.0 — Офлайн-симулятор масштаба снятия рутины и ViewModel экрана «Мой день без рутины».
// Clean-Room, MIT, 0 внешних зависимостей. Работает поверх FrontierPotentialGuard.

export const SCALE_PRESETS = [1000, 10000, 100000, 500000, 700000];
export const DEFAULT_WORKDAYS_PER_YEAR = 247;
export const DEFAULT_WORKDAYS_PER_MONTH = 21;
export const DEFAULT_HOURLY_RATE_RUB = 1200;

function clamp(val, min, max, fallback) {
  const n = Number(val);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(Math.max(n, min), max);
}

export function formatRuMetric(value, unit) {
  const v = Number(value) || 0;
  if (v >= 1e9) return `${(v / 1e9).toFixed(2).replace(".", ",")} млрд ${unit}`;
  if (v >= 1e6) return `${(v / 1e6).toFixed(2).replace(".", ",")} млн ${unit}`;
  if (v >= 1e3) return `${(v / 1e3).toFixed(1).replace(".", ",")} тыс. ${unit}`;
  return `${Math.round(v)} ${unit}`;
}

export function simulateEnterpriseScale(options = {}) {
  const employees = Math.round(clamp(options.employees, 100, 1000000, 10000));
  const savedRoutineMinPerDay = clamp(options.savedRoutineMinPerDay, 0, 360, 60);
  const workdaysPerYear = Math.round(clamp(options.workdaysPerYear, 1, 365, DEFAULT_WORKDAYS_PER_YEAR));
  const hourlyRateRub = clamp(options.hourlyRateRub, 100, 50000, DEFAULT_HOURLY_RATE_RUB);
  const adoptionRate = clamp(options.adoptionRate, 0.1, 1.0, 1.0);

  const activeEmployees = Math.round(employees * adoptionRate);
  const savedHoursPerDay = Math.round((activeEmployees * savedRoutineMinPerDay) / 60 * 100) / 100;
  const savedHoursPerMonth = Math.round(savedHoursPerDay * DEFAULT_WORKDAYS_PER_MONTH * 100) / 100;
  const savedHoursPerYear = Math.round(savedHoursPerDay * workdaysPerYear * 100) / 100;

  const savedRubPerDay = Math.round(savedHoursPerDay * hourlyRateRub);
  const savedRubPerMonth = Math.round(savedHoursPerMonth * hourlyRateRub);
  const savedRubPerYear = Math.round(savedHoursPerYear * hourlyRateRub);
  const fteEquivalentFreed = Math.round((savedHoursPerDay / 8) * 10) / 10;

  return {
    employees,
    active_employees: activeEmployees,
    saved_routine_min_per_day: savedRoutineMinPerDay,
    workdays_per_year: workdaysPerYear,
    hourly_rate_rub: hourlyRateRub,
    adoption_rate: adoptionRate,
    saved_hours_per_day: savedHoursPerDay,
    saved_hours_per_month: savedHoursPerMonth,
    saved_hours_per_year: savedHoursPerYear,
    saved_rub_per_day: savedRubPerDay,
    saved_rub_per_month: savedRubPerMonth,
    saved_rub_per_year: savedRubPerYear,
    fte_equivalent_freed: fteEquivalentFreed,
    formatted: {
      hours_day: formatRuMetric(savedHoursPerDay, "ч"),
      hours_month: formatRuMetric(savedHoursPerMonth, "ч"),
      hours_year: formatRuMetric(savedHoursPerYear, "ч"),
      rub_day: formatRuMetric(savedRubPerDay, "₽"),
      rub_month: formatRuMetric(savedRubPerMonth, "₽"),
      rub_year: formatRuMetric(savedRubPerYear, "₽"),
      fte: formatRuMetric(fteEquivalentFreed, "FTE"),
    },
  };
}

export function buildDayPlanViewModel(guard, rawProfile, tasks, teamProfiles = [], scaleOptions = {}) {
  if (!guard || typeof guard.recommendTasks !== "function") {
    throw new Error("FrontierPotentialGuard is required");
  }
  const profile = guard.sanitizeProfile(rawProfile);
  const plan = guard.recommendTasks(profile, tasks);

  const routineProbe = guard.evaluateAssignment(profile, {
    id: "probe-routine",
    category: "routine",
    duration_min: 20,
    urgent: false,
  });

  const overloadProbe = guard.evaluateAssignment(
    Object.assign({}, profile, { assigned_min: plan.projected_assigned_min }),
    {
      id: "probe-extra-core",
      category: "core",
      duration_min: 60,
      urgent: false,
    }
  );

  const fairness = guard.checkTeamFairness(teamProfiles);
  const loadRatio = Math.round((plan.projected_assigned_min / profile.daily_capacity_min) * 10000) / 10000;
  const loadPercent = Math.round(loadRatio * 100);
  const capPercent = Math.round(profile.max_load_ratio * 100);

  const scale = simulateEnterpriseScale(
    Object.assign(
      { savedRoutineMinPerDay: plan.saved_routine_min || 60 },
      scaleOptions
    )
  );

  return {
    version: "56.0.0",
    profile,
    plan,
    load_ratio: loadRatio,
    load_percent: loadPercent,
    cap_percent: capPercent,
    overloaded: plan.projected_assigned_min > plan.safe_cap_min,
    focus_guard_status: routineProbe,
    extra_load_probe: overloadProbe,
    team_fairness: fairness,
    scale_impact: scale,
  };
}
