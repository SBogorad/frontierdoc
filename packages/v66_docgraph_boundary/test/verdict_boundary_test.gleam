import frontier_doc/verdict_boundary as vb
import gleam/list
import gleeunit/should

pub fn full_profile_clean_allows_sign_and_honest_banner_test() {
  let all_passed =
    vb.sign_profile_modules()
    |> list.map(vb.ModulePassed)
  let v = vb.aggregate_profile_verdict(True, all_passed, vb.GleamRuntime)

  vb.sign_allowed(v) |> should.equal(True)
  vb.verdict_kind_attr(v) |> should.equal("clean")
  vb.verdict_source_attr(vb.GleamRuntime) |> should.equal("gleam-runtime")
  vb.verdict_source_attr(vb.BeamRuntime) |> should.equal("beam-runtime")

  let assert vb.Clean(cov, _) = v
  vb.format_coverage_banner(cov)
  |> should.equal("13 из 13 профильных (ядро: 32)")
}

pub fn fail_closed_on_unavailable_incomplete_and_undecided_test() {
  let u = vb.aggregate_profile_verdict(False, [], vb.GleamRuntime)
  vb.sign_allowed(u) |> should.equal(False)
  vb.verdict_kind_attr(u) |> should.equal("unavailable")

  let inc =
    vb.aggregate_profile_verdict(
      True,
      [vb.ModulePassed("doc_graph_frontier")],
      vb.BeamRuntime,
    )
  vb.sign_allowed(inc) |> should.equal(False)
  vb.verdict_kind_attr(inc) |> should.equal("incomplete")

  let undecided_list =
    vb.sign_profile_modules()
    |> list.map(fn(m) {
      case m {
        "doc_graph_frontier" -> vb.ModuleUndecided(m)
        _ -> vb.ModulePassed(m)
      }
    })
  let und = vb.aggregate_profile_verdict(True, undecided_list, vb.GleamRuntime)
  vb.sign_allowed(und) |> should.equal(False)
  vb.verdict_kind_attr(und) |> should.equal("incomplete")
}
