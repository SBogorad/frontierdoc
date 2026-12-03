/-
  FrontierDoc v66.2.1 (ADR-008 Step A) — Executable Lean 4 Reference Model for `doc_graph_frontier`
  Designed for differential testing against compiled Gleam (`priv/ui/offline_rules.js`)
  across all 181 `DG-E-001..DG-E-181` cases in `parity_corpus.json`.
-/
namespace FrontierDoc.ExecutableDocGraph

inductive DocKind where
  | cuiCapacity
  | cimConsignment
  | irsSettlement
  | other
  deriving DecidableEq, Repr

structure DocGraphInput where
  parentBroadcasted : Bool
  parentKind : DocKind
  parentAmount : Int
  childKind : DocKind
  childAmount : Int
  existingChildrenTotal : Int
  deriving DecidableEq, Repr

def hierarchyValid (parent child : DocKind) : Bool :=
  match parent, child with
  | DocKind.cuiCapacity, DocKind.cimConsignment => true
  | DocKind.cuiCapacity, DocKind.irsSettlement => true
  | DocKind.cimConsignment, DocKind.irsSettlement => true
  | _, _ => false

def verifyDocGraph (inp : DocGraphInput) : List String :=
  let c1 :=
    if !inp.parentBroadcasted || !hierarchyValid inp.parentKind inp.childKind then
      ["MOREQ-DOC-GRAPH"]
    else []
  let c2 :=
    if inp.existingChildrenTotal + inp.childAmount > inp.parentAmount then
      ["UIC-IRS-30301-CUMULATIVE"]
    else []
  let c3 :=
    if inp.childAmount > inp.parentAmount then
      ["UIC-IRS-30301-LINK"]
    else []
  c1 ++ c2 ++ c3

/-- Soundness theorem connecting the executable model to cumulative overflow rejection. -/
-- @verifies FrontierDoc.Frontiers.DocGraph.verify_parent_exists_and_approved/5
theorem exec_model_emits_cumulative_on_overflow
    (inp : DocGraphInput)
    (h_over : inp.existingChildrenTotal + inp.childAmount > inp.parentAmount) :
    "UIC-IRS-30301-CUMULATIVE" ∈ verifyDocGraph inp := by
  unfold verifyDocGraph
  have h_gt : decide (inp.existingChildrenTotal + inp.childAmount > inp.parentAmount) = true :=
    decide_eq_true h_over
  simp [h_gt]

end FrontierDoc.ExecutableDocGraph
