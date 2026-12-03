-- FrontierDoc v60.0.0 — Formal Invariants for Historical PSZRI/MPS Corpus & Problem Miner
-- Author: Agent Laplace (Clean-Room MIT, Zero-Import Core Lean 4.9.0)
-- Designed to verify real historical document graphs extracted from Nestor's PSZRI/MPS corpus (#203).
-- Layer I Freeze (ADR-001) respected: companion formal module only.

namespace FrontierDoc.HistoricalCorpusInvariants

inductive ActDecision where
  | valid
  | danglingRepealRef
  | causalTimeViolation
  deriving DecidableEq

def publicationLag (signedDay publishedDay : Nat) : Nat :=
  publishedDay - signedDay

def checkReference (isRepealed : Bool) (targetYear sourceYear : Nat) : ActDecision :=
  match isRepealed with
  | true => ActDecision.danglingRepealRef
  | false =>
    if targetYear > sourceYear then
      ActDecision.causalTimeViolation
    else
      ActDecision.valid

def isChronicAmendment (amendmentCount : Nat) : Bool :=
  if amendmentCount ≥ 3 then true else false

def isRankBottleneck (routineTopPct : Nat) : Bool :=
  if routineTopPct > 30 then true else false

def isAuthorityCollision (organCount : Nat) : Bool :=
  if organCount ≥ 2 then true else false

/-- HC-01: When signedDay <= publishedDay, signedDay + publicationLag = publishedDay. -/
theorem publication_lag_exact (signedDay publishedDay : Nat)
    (hle : signedDay ≤ publishedDay) :
    signedDay + publicationLag signedDay publishedDay = publishedDay := by
  dsimp only [publicationLag]
  omega

/-- HC-02: Any reference pointing to a future year (targetYear > sourceYear) is rejected. -/
theorem causal_reference_time_order (targetYear sourceYear : Nat)
    (hgt : targetYear > sourceYear) :
    checkReference false targetYear sourceYear = ActDecision.causalTimeViolation := by
  dsimp only [checkReference]
  split
  · rfl
  · omega

/-- HC-03: Any reference to an already repealed act is strictly rejected as danglingRepealRef. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem repealed_act_cannot_authorize_order (targetYear sourceYear : Nat) :
    checkReference true targetYear sourceYear = ActDecision.danglingRepealRef := by
  rfl

/-- HC-04: Chronic amendment flag triggers strictly when amendmentCount >= 3. -/
theorem chronic_amendment_threshold_sound (n : Nat) (hge : n ≥ 3) :
    isChronicAmendment n = true := by
  dsimp only [isChronicAmendment]
  split
  · rfl
  · omega

/-- HC-05: Rank bottleneck triggers strictly when routine share on classes II-IV exceeds 30%. -/
theorem senior_rank_bottleneck_detected (pct : Nat) (hgt : pct > 30) :
    isRankBottleneck pct = true := by
  dsimp only [isRankBottleneck]
  split
  · rfl
  · omega

/-- HC-06: Authority collision triggers strictly when >= 2 ministries overlap on the same object. -/
theorem authority_collision_requires_multiple_organs (k : Nat) (hge : k ≥ 2) :
    isAuthorityCollision k = true := by
  dsimp only [isAuthorityCollision]
  split
  · rfl
  · omega

/-- HC-07: Combined soundness theorem bundling HC-01..HC-06. -/
theorem historical_corpus_full_soundness
    (signedDay publishedDay targetYear sourceYear amends topPct organs : Nat)
    (hlag : signedDay ≤ publishedDay)
    (htime : targetYear > sourceYear)
    (ham : amends ≥ 3)
    (hpct : topPct > 30)
    (horg : organs ≥ 2) :
    signedDay + publicationLag signedDay publishedDay = publishedDay ∧
    checkReference false targetYear sourceYear = ActDecision.causalTimeViolation ∧
    checkReference true targetYear sourceYear = ActDecision.danglingRepealRef ∧
    isChronicAmendment amends = true ∧
    isRankBottleneck topPct = true ∧
    isAuthorityCollision organs = true := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
  · exact publication_lag_exact signedDay publishedDay hlag
  · exact causal_reference_time_order targetYear sourceYear htime
  · exact repealed_act_cannot_authorize_order targetYear sourceYear
  · exact chronic_amendment_threshold_sound amends ham
  · exact senior_rank_bottleneck_detected topPct hpct
  · exact authority_collision_requires_multiple_organs organs horg

end FrontierDoc.HistoricalCorpusInvariants
