import frontier_doc/doc_graph_boundary as dg
import gleeunit/should

pub fn no_parent_always_passes_test() {
  let assert Ok(amt) = dg.safe_amount(500)
  dg.verify_doc_graph(dg.NoParent, dg.CimConsignment, amt)
  |> should.equal(dg.CheckPassed)
}

pub fn all_three_graph_codes_reported_independently_test() {
  let assert Ok(p_amt) = dg.safe_amount(1000)
  let assert Ok(ex_amt) = dg.safe_amount(900)
  let assert Ok(c_amt) = dg.safe_amount(1200)
  let ctx = dg.ParentApproved("PAR-1", dg.CimConsignment, p_amt, ex_amt)

  let assert dg.RuleViolated(vs) =
    dg.verify_doc_graph(ctx, dg.CuiCapacity, c_amt)
  let codes = case vs {
    [a, b, c] -> [a.regulation_code, b.regulation_code, c.regulation_code]
    _ -> []
  }
  codes
  |> should.equal([
    "MOREQ-DOC-GRAPH",
    "UIC-IRS-30301-LINK",
    "UIC-IRS-30301-CUMULATIVE",
  ])
}

pub fn hierarchy_and_cumulative_without_single_cap_test() {
  let assert Ok(p_amt) = dg.safe_amount(1000)
  let assert Ok(ex_amt) = dg.safe_amount(900)
  let assert Ok(c_amt) = dg.safe_amount(200)
  let ctx = dg.ParentApproved("PAR-2", dg.CimConsignment, p_amt, ex_amt)

  let assert dg.RuleViolated(vs) =
    dg.verify_doc_graph(ctx, dg.CuiCapacity, c_amt)
  let codes = case vs {
    [a, b] -> [a.regulation_code, b.regulation_code]
    _ -> []
  }
  codes
  |> should.equal(["MOREQ-DOC-GRAPH", "UIC-IRS-30301-CUMULATIVE"])
}

pub fn metamorphic_order_split_cancelled_and_draft_children_test() {
  let assert Ok(p_amt) = dg.safe_amount(1000)
  let assert Ok(a100) = dg.safe_amount(100)
  let assert Ok(a900) = dg.safe_amount(900)
  let assert Ok(a500) = dg.safe_amount(500)
  let assert Ok(a300) = dg.safe_amount(300)

  let list_a = [
    dg.ExistingChild("C1", dg.ChildActive, a900),
    dg.ExistingChild("C2", dg.ChildCancelled, a500),
    dg.ExistingChild("C3", dg.ChildDraft, a300),
  ]
  let list_b = [
    dg.ExistingChild("C3", dg.ChildDraft, a300),
    dg.ExistingChild("C2", dg.ChildCancelled, a500),
    dg.ExistingChild("C1", dg.ChildActive, a900),
  ]
  let assert Ok(sum_a) = dg.sum_active_children(list_a)
  let assert Ok(sum_b) = dg.sum_active_children(list_b)
  dg.amount_to_int(sum_a) |> should.equal(900)
  dg.amount_to_int(sum_b) |> should.equal(900)

  let ctx = dg.ParentApproved("P", dg.CuiCapacity, p_amt, sum_a)
  dg.verify_doc_graph(ctx, dg.CimConsignment, a100)
  |> should.equal(dg.CheckPassed)

  let assert Ok(a101) = dg.safe_amount(101)
  let assert dg.RuleViolated([v]) =
    dg.verify_doc_graph(ctx, dg.CimConsignment, a101)
  v.regulation_code |> should.equal("UIC-IRS-30301-CUMULATIVE")
}

pub fn safe_amount_blocks_negative_and_above_2_53_test() {
  dg.safe_amount(-1) |> should.equal(Error(dg.NegativeAmount(-1)))
  dg.safe_amount(dg.max_js_safe_int + 1)
  |> should.equal(Error(dg.AmountExceedsJsSafeInt(dg.max_js_safe_int + 1)))
}
