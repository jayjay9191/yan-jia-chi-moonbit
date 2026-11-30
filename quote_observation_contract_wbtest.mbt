///|
fn evidence_quote(capture~ : String = "old") -> QuoteObservation {
  {
    capture,
    observed_on: "2026-11-20",
    source: "https://example.com/pricing",
    product: "example-product",
    plan: "Team",
    currency: "USD",
    unit: Some(Seat),
    billing: Some(Monthly),
    tier: "flat",
    scope: "public",
    amount_minor: Some(2500L),
  }
}

///|
fn new_evidence_quote() -> QuoteObservation {
  {
    ..evidence_quote(capture="new"),
    observed_on: "2026-11-21",
    amount_minor: Some(2800L),
  }
}

///|
fn quote_error(before : QuoteObservation, after : QuoteObservation) -> String {
  try {
    ignore(compare_quote_observations(before, after))
    ""
  } catch {
    InvalidObservation(reason) => reason
  }
}

///|
test "attributed quote retains capture IDs with a verified minor-unit increase" {
  let result = compare_quote_observations(
    evidence_quote(),
    new_evidence_quote(),
  )
  assert_eq((result.before_capture, result.after_capture), ("old", "new"))
  assert_eq(
    (result.status, result.reasons, result.delta_minor),
    ("comparable", [], Some(300L)),
  )
}

///|
test "attributed quote identifies a reduction without converting it to unsigned money" {
  let old = evidence_quote()
  let new = { ..new_evidence_quote(), amount_minor: Some(1800L), }
  assert_eq(compare_quote_observations(old, new).delta_minor, Some(-700L))
}

///|
test "attributed quote supports independently captured on the same calendar day" {
  let old = evidence_quote()
  let new = { ..old, capture: "second check same day", }
  let result = compare_quote_observations(old, new)
  assert_eq((result.status, result.delta_minor), ("comparable", Some(0L)))
}

///|
test "attributed quote preserves a documented zero price and deltas at Int64 scale" {
  let old = { ..evidence_quote(), amount_minor: Some(9223372036854775807L), }
  let new = { ..new_evidence_quote(), amount_minor: Some(0L), }
  assert_eq(
    compare_quote_observations(old, new).delta_minor,
    Some(-9223372036854775807L),
  )
  assert_eq(
    compare_quote_observations({ ..new, observed_on: old.observed_on, }, old).delta_minor,
    Some(9223372036854775807L),
  )
}

///|
test "attributed quote with a padded Unicode capture is still the same observation" {
  let old = evidence_quote()
  let new = { ..new_evidence_quote(), capture: "　old\u{a0}", }
  let result = compare_quote_observations(old, new)
  assert_eq(
    (result.status, result.reasons, result.delta_minor),
    ("evidence-gap", ["independent_capture"], None),
  )
}

///|
test "attributed quote treats a Unicode whitespace-only plan as missing evidence" {
  let new = { ..new_evidence_quote(), plan: "　\u{a0}", }
  let result = compare_quote_observations(evidence_quote(), new)
  assert_eq((result.status, result.reasons), ("evidence-gap", ["plan"]))
}

///|
test "attributed quote treats a blank wide-space capture as missing provenance" {
  let new = { ..new_evidence_quote(), capture: "　", }
  let result = compare_quote_observations(evidence_quote(), new)
  assert_eq(result.reasons, ["capture"])
}

///|
test "attributed quote captures retain meaningful internal spaces" {
  let old = { ..evidence_quote(), capture: "capture 1", }
  let new = { ..new_evidence_quote(), capture: "capture1", }
  assert_eq(compare_quote_observations(old, new).status, "comparable")
}

///|
test "attributed quote does not compare different products despite identical tier names" {
  let new = { ..new_evidence_quote(), product: "other product", }
  let result = compare_quote_observations(evidence_quote(), new)
  assert_eq(
    (result.status, result.reasons, result.delta_minor),
    ("scope-mismatch", ["product"], None),
  )
}

///|
test "attributed quote reports currency mismatch without exchange-rate inference" {
  let new = { ..new_evidence_quote(), currency: "EUR", }
  assert_eq(compare_quote_observations(evidence_quote(), new).reasons, [
    "currency",
  ])
}

///|
test "attributed quote separates region scope even under the same ISO currency" {
  let new = { ..new_evidence_quote(), scope: "another tax region", }
  let result = compare_quote_observations(evidence_quote(), new)
  assert_eq((result.status, result.reasons), ("scope-mismatch", ["scope"]))
}

///|
test "attributed quote treats different monthly renewal tiers as incomparable" {
  let new = { ..new_evidence_quote(), tier: "introductory", }
  assert_eq(compare_quote_observations(evidence_quote(), new).reasons, ["tier"])
}

///|
test "attributed quote does not multiply an annual amount into a monthly comparison" {
  let new = { ..new_evidence_quote(), billing: Some(Annual), }
  let result = compare_quote_observations(evidence_quote(), new)
  assert_eq((result.reasons, result.delta_minor), (["billing"], None))
}

///|
test "attributed quote account and per-seat billing differ even under a shared cycle" {
  let new = { ..new_evidence_quote(), unit: Some(Account), }
  assert_eq(compare_quote_observations(evidence_quote(), new).reasons, ["unit"])
}

///|
test "attributed quote treats input and output token rates as different units" {
  let old = {
    ..evidence_quote(),
    unit: Some(MillionInputTokens),
    billing: Some(Usage),
  }
  let new = {
    ..new_evidence_quote(),
    unit: Some(MillionOutputTokens),
    billing: Some(Usage),
  }
  assert_eq(compare_quote_observations(old, new).reasons, ["unit"])
}

///|
test "attributed quote gives missing scope precedence over known plan mismatch" {
  let new = { ..new_evidence_quote(), plan: "Other", scope: "", }
  let result = compare_quote_observations(evidence_quote(), new)
  assert_eq((result.status, result.reasons), ("evidence-gap", ["scope"]))
}

///|
test "attributed quote reports multiple gaps in field order without inventing a default" {
  let new = {
    ..new_evidence_quote(),
    product: "",
    currency: "",
    capture: "",
    observed_on: "",
    source: "",
    unit: None,
    billing: None,
    amount_minor: None,
  }
  let result = compare_quote_observations(evidence_quote(), new)
  assert_eq(result.reasons, [
    "product", "currency", "capture", "observed_on", "source", "unit", "billing",
    "amount_minor",
  ])
  assert_eq(result.delta_minor, None)
}

///|
test "attributed quote allows a zero price while an omitted amount stays a gap" {
  let new = { ..new_evidence_quote(), amount_minor: None, }
  assert_eq(compare_quote_observations(evidence_quote(), new).reasons, [
    "amount_minor",
  ])
  let zero = { ..new, amount_minor: Some(0L), }
  assert_eq(
    compare_quote_observations(evidence_quote(), zero).delta_minor,
    Some(-2500L),
  )
}

///|
test "attributed quote refuses reversed dates even if both captures exist" {
  let first = evidence_quote()
  let last = { ..new_evidence_quote(), observed_on: "2026-11-19", }
  assert_eq(
    quote_error(first, last),
    "after observation date precedes before observation",
  )
}

///|
test "attributed quote rejects a nonexistent calendar date" {
  let new = { ..new_evidence_quote(), observed_on: "2100-02-29", }
  assert_true(quote_error(evidence_quote(), new).contains("valid date"))
}

///|
test "attributed quote rejects negative minor units before attempting a price move" {
  let new = { ..new_evidence_quote(), amount_minor: Some(-1L), }
  assert_true(quote_error(evidence_quote(), new).contains("nonnegative"))
}

///|
test "attributed quote rejects a lowercase currency code rather than guessing currency" {
  let new = { ..new_evidence_quote(), currency: "usd", }
  assert_true(quote_error(evidence_quote(), new).contains("uppercase"))
}

///|
test "attributed quote rejects numeric or non-ASCII currency characters" {
  for currency in ["US1", "ＵＳＤ"] {
    let new = { ..new_evidence_quote(), currency, }
    assert_true(quote_error(evidence_quote(), new).contains("currency"))
  }
}

///|
test "attributed quote excludes cleartext pricing references" {
  let new = { ..new_evidence_quote(), source: "http://example.com/pricing", }
  assert_true(quote_error(evidence_quote(), new).contains("HTTPS"))
}

///|
test "attributed quote requires an authority even when a URL has a path" {
  let new = { ..new_evidence_quote(), source: "https:///pricing", }
  assert_true(quote_error(evidence_quote(), new).contains("host"))
}

///|
test "attributed quote requires an authority before a query-only reference" {
  let new = { ..new_evidence_quote(), source: "https://?plan=Team", }
  assert_true(quote_error(evidence_quote(), new).contains("host"))
}

///|
test "attributed quote refuses user-info components in the source authority" {
  let new = {
    ..new_evidence_quote(),
    source: "https://alias@example.com/pricing",
  }
  assert_true(quote_error(evidence_quote(), new).contains("no credentials"))
}

///|
test "attributed quote permits an at-sign in a source path, separate from the authority" {
  let new = {
    ..new_evidence_quote(),
    source: "https://example.com/@product/pricing",
  }
  let result = compare_quote_observations(evidence_quote(), new)
  assert_eq(result.status, "comparable")
}

///|
test "attributed quote rejects unencoded Unicode whitespace in a source URL" {
  let new = {
    ..new_evidence_quote(),
    source: "https://example.com/pricing　page",
  }
  assert_true(quote_error(evidence_quote(), new).contains("HTTPS"))
}

///|
test "attributed quote accepts changes in a public source path after migration" {
  let new = {
    ..new_evidence_quote(),
    source: "https://pricing.example.com/team?v=2",
  }
  assert_eq(
    compare_quote_observations(evidence_quote(), new).delta_minor,
    Some(300L),
  )
}

///|
test "attributed quote refuses token units with an account subscription period" {
  let new = { ..new_evidence_quote(), unit: Some(MillionInputTokens), }
  assert_true(
    quote_error(evidence_quote(), new).contains(
      "usage billing requires a token unit",
    ),
  )
}

///|
test "attributed quote refuses usage billing for an account without a meter" {
  let new = {
    ..new_evidence_quote(),
    unit: Some(Account),
    billing: Some(Usage),
  }
  assert_true(quote_error(evidence_quote(), new).contains("token unit"))
}
