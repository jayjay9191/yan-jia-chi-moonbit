///|
fn narrow_meter(
  tier : String,
  input~ : Int64 = 600L,
  output~ : Int64 = 2400L,
) -> TokenRateWindow {
  let first = {
    ..evidence_quote(capture="captured rate card"),
    tier,
    unit: Some(MillionInputTokens),
    billing: Some(Usage),
    amount_minor: Some(input),
  }
  {
    min_input_tokens: 0L,
    max_input_tokens: None,
    min_output_tokens: 0L,
    max_output_tokens: None,
    input: first,
    output: {
      ..first,
      unit: Some(MillionOutputTokens),
      amount_minor: Some(output),
    },
  }
}

///|
fn request_counts(
  input : Int64,
  output : Int64,
  requests~ : Int64 = 1L,
) -> TokenUsage {
  { input_tokens: input, output_tokens: output, requests, }
}

///|
fn estimate_error(action : () -> Unit raise QuoteObservationError) -> String {
  try {
    action()
    ""
  } catch {
    InvalidObservation(reason) => reason
  }
}

///|
fn estimate_unit(
  tariff : TokenRateWindow,
  request : TokenUsage,
) -> TokenCostEstimate raise QuoteObservationError {
  estimate_token_window_cost([tariff], [request])
}

///|
test "metered cost uses each usage direction with its own rate" {
  let result = estimate_unit(narrow_meter("normal"), request_counts(11L, 3L))
  assert_eq(
    (result.cost_millionths_minor, result.lines[0].tier),
    ("13800", "normal"),
  )
}

///|
test "metered cost multiplies the whole request by its repeat count" {
  let result = estimate_unit(
    narrow_meter("normal"),
    request_counts(2L, 4L, requests=7L),
  )
  assert_eq(result.cost_millionths_minor, "75600")
}

///|
test "metered cost retains separate line totals when workloads arrive out of size order" {
  let tariff = narrow_meter("normal")
  let result = estimate_token_window_cost([tariff], [
    request_counts(0L, 2L),
    request_counts(1L, 0L),
    request_counts(2L, 1L, requests=2L),
  ])
  assert_eq(result.lines.map(line => line.cost_millionths_minor), [
    "4800", "600", "7200",
  ])
  assert_eq(result.cost_millionths_minor, "12600")
}

///|
test "metered cost does not round away the charge for one token" {
  let result = estimate_unit(
    narrow_meter("single", input=1L),
    request_counts(1L, 0L),
  )
  assert_eq(result.cost_millionths_minor, "1")
}

///|
test "metered cost records zero-token workloads and does not invent a base charge" {
  let result = estimate_unit(
    narrow_meter("default"),
    request_counts(0L, 0L, requests=500L),
  )
  assert_eq(result.lines.length(), 1)
  assert_eq(result.cost_millionths_minor, "0")
}

///|
test "metered cost with no workload still carries verified tariff provenance" {
  let tariff = narrow_meter("default")
  let result = estimate_token_window_cost([tariff], [])
  assert_eq(
    (result.capture, result.source, result.observed_on),
    ("captured rate card", "https://example.com/pricing", "2026-11-20"),
  )
  assert_eq((result.cost_millionths_minor, result.lines.length()), ("0", 0))
}

///|
test "metered cost accepts a genuine zero rate in one usage direction" {
  let result = estimate_unit(
    narrow_meter("free-input", input=0L),
    request_counts(9223372036854775807L, 3L),
  )
  assert_eq(result.cost_millionths_minor, "7200")
}

///|
test "metered cost preserves precision beyond the signed-int64 range" {
  let tariff = narrow_meter("limit", input=9223372036854775807L, output=0L)
  let result = estimate_unit(
    tariff,
    request_counts(9223372036854775807L, 0L, requests=3L),
  )
  assert_eq(
    result.cost_millionths_minor,
    "255211775190703847542190723352697503747",
  )
}

///|
test "metered cost validates an empty rate schedule even with no workloads" {
  let reason = estimate_error(() => ignore(estimate_token_window_cost([], [])))
  assert_true(reason.contains("at least one rate window"))
}

///|
test "metered cost refuses a negative input token length" {
  let tariff = narrow_meter("normal")
  let reason = estimate_error(() => {
    ignore(estimate_unit(tariff, request_counts(-1L, 0L)))
  })
  assert_true(reason.contains("nonnegative"))
}

///|
test "metered cost refuses a negative output length outside otherwise valid bounds" {
  let reason = estimate_error(() => {
    ignore(estimate_unit(narrow_meter("normal"), request_counts(1L, -1L)))
  })
  assert_true(reason.contains("nonnegative"))
}

///|
test "metered cost refuses a zero request count instead of treating it as a rate gap" {
  let reason = estimate_error(() => {
    ignore(
      estimate_unit(narrow_meter("normal"), request_counts(0L, 0L, requests=0L)),
    )
  })
  assert_true(reason.contains("requests positive"))
}

///|
test "metered tariff refuses a negative minimum output length" {
  let tariff = { ..narrow_meter("first"), min_output_tokens: -1L, }
  let reason = estimate_error(() => {
    ignore(estimate_unit(tariff, request_counts(0L, 1L)))
  })
  assert_true(reason.contains("nonnegative, nonempty intervals"))
}

///|
test "metered tariff refuses an empty interval at a shared input boundary" {
  let tariff = {
    ..narrow_meter("first"),
    min_input_tokens: 5L,
    max_input_tokens: Some(5L),
  }
  let reason = estimate_error(() => {
    ignore(estimate_unit(tariff, request_counts(5L, 1L)))
  })
  assert_true(reason.contains("nonempty intervals"))
}

///|
test "metered tariff refuses a reversed output interval before inspecting workload" {
  let tariff = {
    ..narrow_meter("first"),
    min_output_tokens: 7L,
    max_output_tokens: Some(3L),
  }
  let reason = estimate_error(() => {
    ignore(estimate_token_window_cost([tariff], []))
  })
  assert_true(reason.contains("nonempty intervals"))
}

///|
test "metered tariff permits a shared rectangle edge with half-open intervals" {
  let low = { ..narrow_meter("low"), max_output_tokens: Some(4L), }
  let high = { ..narrow_meter("high", output=5000L), min_output_tokens: 4L, }
  let result = estimate_token_window_cost([high, low], [
    request_counts(0L, 3L),
    request_counts(0L, 4L),
  ])
  assert_eq(result.lines.map(line => (line.tier, line.cost_millionths_minor)), [
    ("low", "7200"),
    ("high", "20000"),
  ])
}

///|
test "metered tariff detects nested rectangles even when both begin at different output lengths" {
  let outer = {
    ..narrow_meter("outer"),
    max_input_tokens: Some(20L),
    max_output_tokens: Some(20L),
  }
  let inner = {
    ..narrow_meter("inner"),
    min_input_tokens: 10L,
    max_input_tokens: Some(14L),
    min_output_tokens: 4L,
    max_output_tokens: Some(6L),
  }
  let reason = estimate_error(() => {
    ignore(estimate_token_window_cost([inner, outer], []))
  })
  assert_true(reason.contains("overlap"))
}

///|
test "metered tariff detects an overlapping successor during sweep insertion" {
  let high = {
    ..narrow_meter("starts first"),
    min_output_tokens: 7L,
    max_output_tokens: Some(12L),
  }
  let low = {
    ..narrow_meter("starts later"),
    min_input_tokens: 10L,
    min_output_tokens: 2L,
    max_output_tokens: Some(8L),
  }
  let reason = estimate_error(() => {
    ignore(estimate_token_window_cost([high, low], []))
  })
  assert_true(reason.contains("overlap"))
}

///|
test "metered tariff distinguishes disjoint input slabs that share the output bounds" {
  let first = { ..narrow_meter("lower input"), max_input_tokens: Some(42L), }
  let second = { ..narrow_meter("upper input"), min_input_tokens: 42L, }
  let result = estimate_token_window_cost([second, first], [
    request_counts(41L, 1000L),
    request_counts(42L, 1000L),
  ])
  assert_eq(result.lines.map(line => line.tier), ["lower input", "upper input"])
}

///|
test "metered tariff reports the exact uncovered lengths when a schedule has a gap" {
  let low = { ..narrow_meter("before gap"), max_input_tokens: Some(10L), }
  let high = { ..narrow_meter("after gap"), min_input_tokens: 11L, }
  let reason = estimate_error(() => {
    ignore(
      estimate_token_window_cost([high, low], [
        request_counts(3L, 1L),
        request_counts(10L, 2L),
      ]),
    )
  })
  assert_eq(reason, "no token rate for input 10, output 2")
}

///|
test "metered tariff handles the last representable input size without rounding a cutoff" {
  let bound = 9223372036854775807L
  let low = { ..narrow_meter("ordinary"), max_input_tokens: Some(bound), }
  let high = {
    ..narrow_meter("last", input=1L, output=0L),
    min_input_tokens: bound,
  }
  let result = estimate_token_window_cost([low, high], [
    request_counts(bound, 0L),
  ])
  assert_eq(
    (result.lines[0].tier, result.cost_millionths_minor),
    ("last", "9223372036854775807"),
  )
}

///|
test "metered tariff refuses a rate card mixed across two public observation dates" {
  let window = narrow_meter("mixed")
  let bad = {
    ..window,
    output: { ..window.output, observed_on: "2026-11-21", },
  }
  assert_true(
    estimate_error(() => ignore(estimate_token_window_cost([bad], []))).contains(
      "share a complete capture",
    ),
  )
}

///|
test "metered tariff refuses two matching currency strings drawn from different scope entries" {
  let window = narrow_meter("mixed")
  let bad = {
    ..window,
    output: { ..window.output, scope: "corporate contract", },
  }
  assert_true(
    estimate_error(() => ignore(estimate_token_window_cost([bad], []))).contains(
      "share a complete capture",
    ),
  )
}

///|
test "metered tariff refuses a whitespace-only source capture identifier on both rates" {
  let window = narrow_meter("empty provenance")
  let bad = {
    ..window,
    input: { ..window.input, capture: "　", },
    output: { ..window.output, capture: "　", },
  }
  assert_true(
    estimate_error(() => ignore(estimate_token_window_cost([bad], []))).contains(
      "complete capture",
    ),
  )
}

///|
test "metered tariff refuses duplicate window labels padded with Unicode whitespace" {
  let low = { ..narrow_meter("regular"), max_input_tokens: Some(5L), }
  let high = { ..narrow_meter("　regular\u{a0}"), min_input_tokens: 5L, }
  assert_true(
    estimate_error(() => ignore(estimate_token_window_cost([low, high], []))).contains(
      "unique labels",
    ),
  )
}

///|
test "metered tariff requires the output unit in the output slot rather than applying input twice" {
  let window = narrow_meter("direction")
  let bad = {
    ..window,
    output: { ..window.output, unit: Some(MillionInputTokens), },
  }
  assert_true(
    estimate_error(() => ignore(estimate_token_window_cost([bad], []))).contains(
      "both input and output prices",
    ),
  )
}

///|
test "metered tariff will not substitute zero when a rate amount is absent" {
  let window = narrow_meter("missing rate")
  let bad = { ..window, input: { ..window.input, amount_minor: None, }, }
  assert_true(
    estimate_error(() => ignore(estimate_token_window_cost([bad], []))).contains(
      "both input and output prices",
    ),
  )
}

///|
test "metered band compatibility API requires a first cutoff at zero" {
  let sample = narrow_meter("first")
  let bad : TokenRateBand = {
    min_input_tokens: 1L,
    input: sample.input,
    output: sample.output,
  }
  let reason = estimate_error(() => ignore(estimate_token_cost([bad], [])))
  assert_true(reason.contains("start at zero input tokens"))
}

///|
test "cached metered cost keeps the sum of input, cache and output separate" {
  let window = narrow_meter("cached")
  let card : CachedTokenRateWindow = { window, cache_hit_minor: 125L, }
  let usage : CachedTokenUsage = {
    usage: request_counts(5L, 2L, requests=3L),
    cached_input_tokens: 2L,
  }
  let out = estimate_cached_token_window_cost([card], [usage]).cost
  assert_eq(
    (out.uncached_input, out.cache_hit, out.output, out.total),
    ("5400", "750", "14400", "20550"),
  )
}

///|
test "cached metered cost can bill a fully cached request without uncached input" {
  let card : CachedTokenRateWindow = {
    window: narrow_meter("warm"),
    cache_hit_minor: 50L,
  }
  let hit : CachedTokenUsage = {
    usage: request_counts(6L, 0L, requests=2L),
    cached_input_tokens: 6L,
  }
  let result = estimate_cached_token_window_cost([card], [hit]).cost
  assert_eq(
    (result.uncached_input, result.cache_hit, result.total),
    ("0", "600", "600"),
  )
}

///|
test "cached metered cost rejects a cache subset outside total input" {
  let card : CachedTokenRateWindow = {
    window: narrow_meter("warm"),
    cache_hit_minor: 50L,
  }
  let hit : CachedTokenUsage = {
    usage: request_counts(1L, 100L),
    cached_input_tokens: 2L,
  }
  assert_true(
    estimate_error(() => {
      ignore(estimate_cached_token_window_cost([card], [hit]))
    }).contains("between zero and total input"),
  )
}

///|
test "cached metered cost rejects a negative cache price on an otherwise zero workload" {
  let card : CachedTokenRateWindow = {
    window: narrow_meter("warm"),
    cache_hit_minor: -1L,
  }
  let reason = estimate_error(() => {
    ignore(estimate_cached_token_window_cost([card], []))
  })
  assert_true(reason.contains("cache-hit rate must be nonnegative"))
}

///|
test "precise metered rates preserve six fractional digits before multiplication" {
  assert_eq(precise_token_rate("0.000001"), 1L)
  assert_eq(precise_token_rate("0.012345"), 12345L)
}

///|
test "precise metered rates reject a decimal separator without digits" {
  assert_true(
    estimate_error(() => ignore(precise_token_rate("5."))).contains(
      "digits after the decimal",
    ),
  )
  assert_true(
    estimate_error(() => ignore(precise_token_rate(".5"))).contains(
      "nonnegative decimals",
    ),
  )
}

///|
test "precise metered rates reject exponential notation and a plus sign" {
  for value in ["1e-6", "+0.25"] {
    assert_true(
      estimate_error(() => ignore(precise_token_rate(value))).contains(
        "nonnegative decimals",
      ),
    )
  }
}

///|
test "precise metered rates distinguish the Int64 coefficient boundary by one unit" {
  assert_eq(precise_token_rate("9223372036854.775807"), 9223372036854775807L)
  assert_true(
    estimate_error(() => ignore(precise_token_rate("9223372036854.775808"))).contains(
      "fixed-point range",
    ),
  )
}

///|
test "precise metered output only removes trailing fractional zeros" {
  assert_eq(unscale_token_cost("20000"), "0.02")
  assert_eq(unscale_token_cost("1000000"), "1")
  assert_eq(unscale_token_cost("100010001"), "100.010001")
}

///|
test "precise cached cost reaches the six-digit monetary resolution without early rounding" {
  let base = narrow_meter("precise")
  let card : PreciseCachedTokenRateWindow = {
    window: {
      ..base,
      input: { ..base.input, amount_minor: None, },
      output: { ..base.output, amount_minor: None, },
    },
    input_rate_minor: "0.000001",
    cache_hit_rate_minor: "0.000002",
    output_rate_minor: "0.000003",
  }
  let usage : CachedTokenUsage = {
    usage: request_counts(4L, 2L, requests=2L),
    cached_input_tokens: 1L,
  }
  let result = estimate_precise_cached_token_window_cost([card], [usage]).cost
  assert_eq(
    (result.uncached_input, result.cache_hit, result.output, result.total),
    ("0.000006", "0.000004", "0.000012", "0.000022"),
  )
}
