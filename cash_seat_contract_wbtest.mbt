///|
fn seat_standard() -> String {
  "Pro $10/用户/月；Pro $96/用户/年"
}

///|
fn seat_pair() -> Array[Array[Int32]] {
  [Array::make(12, 2), Array::make(12, 8)]
}

///|
fn seat_problem(action : () -> Unit raise PricingAnalysisError) -> String {
  try {
    action()
    ""
  } catch {
    InvalidAnalysis(reason) => reason
  }
}

///|
fn budget_message(a : String, b : String, seats~ : Int32 = 1) -> String {
  match compare_budget(a, b, seats) {
    Ok(_) => ""
    Err(reason) => reason
  }
}

///|
test "cash comparison keeps the exact annual charge instead of multiplying rounded monthly values" {
  let result = compare_budget(
    "USD 10.01/member/month", "USD 120.05/member/year", 3,
  ).unwrap()
  assert_eq(
    (result.first_charge_a, result.year_a, result.first_charge_b, result.year_b),
    (3003L, 36036L, 36015L, 36015L),
  )
}

///|
test "cash comparison supports the largest documented seat count exactly" {
  let result = compare_budget(
    "USD 10/member/month", "USD 96/member/year", 10000,
  ).unwrap()
  assert_eq(
    (result.seats, result.year_a, result.year_b),
    (10000, 120000000L, 96000000L),
  )
}

///|
test "cash comparison rejects the first seat count above the budget boundary" {
  assert_true(
    budget_message("USD 10/month", "USD 96/year", seats=10001).contains(
      "1 至 10000",
    ),
  )
}

///|
test "cash comparison refuses unmatched account and per-seat scopes" {
  let reason = budget_message("USD 10/member/month", "USD 96/year")
  assert_true(reason.contains("计费单位不同"))
}

///|
test "cash comparison does not multiply the price of a multi-seat account bundle" {
  let reason = budget_message("USD 10/month", "USD 96/year", seats=2)
  assert_true(reason.contains("整包价格"))
}

///|
test "cash comparison does not infer an exchange rate from a shared decimal format" {
  let reason = budget_message("EUR 10/month", "USD 96/year")
  assert_true(reason.contains("币种不同"))
}

///|
test "cash comparison refuses public starting prices with no fixed total" {
  let reason = budget_message("USD 10/month starting at", "USD 96/year")
  assert_true(reason.contains("只给出下限"))
}

///|
test "cash comparison refuses a first term when later renewals are unknown" {
  let reason = budget_message("USD 10/month only first month", "USD 96/year")
  assert_true(reason.contains("首期或试用"))
}

///|
test "cash comparison refuses alternatives even when the two charges have identical currency" {
  let reason = budget_message("USD 10/month or USD 96/year", "USD 96/year")
  assert_true(reason.contains("备选金额或付款条件"))
}

///|
test "historical repricing refuses coupon eligibility as evidence of a tariff reduction" {
  let response = compare_repricing("USD 10/month", "USD 8/month coupon", 1)
  assert_true(response is Err(reason) && reason.contains("促销条件"))
}

///|
test "historical repricing keeps monthly and annual renewal events separate" {
  let response = compare_repricing("USD 10/month", "USD 120/year", 1)
  assert_true(response is Err(reason) && reason.contains("付款周期不同"))
}

///|
test "historical repricing preserves standard-rate differences for the same annual charge scope" {
  let out = compare_repricing("USD 96/member/year", "USD 97.01/member/year", 2).unwrap()
  assert_eq(
    (out.year_a, out.year_b, out.year_b - out.year_a),
    (19200L, 19402L, 202L),
  )
}

///|
test "seat optimizer for an empty year's demand commits zero annual and monthly seats" {
  let result = plan_seat_costs(seat_standard(), "Pro", Array::make(12, 0))
  assert_eq(
    (result.annual_seats, result.monthly_only, result.best_total),
    (0, 0L, 0L),
  )
  assert_eq(result.monthly_seats, Array::make(12, 0))
}

///|
test "seat optimizer commits a stable floor and fills one isolated high-demand month" {
  let demand = Array::make(12, 2)
  demand[7] = 5
  let result = plan_seat_costs(seat_standard(), "Pro", demand)
  assert_eq(
    (
      result.annual_seats,
      result.monthly_only,
      result.annual_only,
      result.best_total,
    ),
    (2, 27000L, 48000L, 22200L),
  )
  assert_eq(result.monthly_seats[7], 3)
}

///|
test "seat optimizer does not commit annual seats to a single peak month" {
  let demand = Array::make(12, 0)
  demand[11] = 20
  let result = plan_seat_costs(seat_standard(), "Pro", demand)
  assert_eq((result.annual_seats, result.best_total), (0, 20000L))
}

///|
test "seat optimizer chooses smallest reserve when nine months exactly break even" {
  let quote = "Pro $10/用户/月；Pro $90/用户/年"
  let demand = [3, 3, 3, 3, 3, 3, 3, 3, 3, 0, 0, 0]
  let result = plan_seat_costs(quote, "Pro", demand)
  assert_eq((result.annual_seats, result.best_total), (0, 27000L))
}

///|
test "seat optimizer adds the next annual seat when a fractional threshold is exceeded" {
  let quote = "Pro $10/用户/月；Pro $90.01/用户/年"
  let demand = [3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 0, 0]
  let result = plan_seat_costs(quote, "Pro", demand)
  assert_eq((result.annual_seats, result.best_total), (3, 27003L))
}

///|
test "seat optimizer does not sort the caller's demand array and stores an independent copy" {
  let demand = [7, 1, 4, 4, 2, 1, 3, 2, 1, 4, 5, 2]
  let original = demand.copy()
  let result = plan_seat_costs(seat_standard(), "Pro", demand)
  assert_eq(demand, original)
  demand[0] = 0
  assert_eq(result.seat_demand, original)
}

///|
test "seat optimizer accepts maximum monthly demand without 32-bit cost overflow" {
  let result = plan_seat_costs(seat_standard(), "Pro", Array::make(12, 1000000))
  assert_eq((result.annual_seats, result.best_total), (1000000, 9600000000L))
}

///|
test "seat optimizer refuses a single negative month without clipping demand" {
  let months = Array::make(12, 1)
  months[5] = -1
  assert_true(
    seat_problem(() => ignore(plan_seat_costs(seat_standard(), "Pro", months))).contains(
      "12 个月",
    ),
  )
}

///|
test "seat optimizer refuses a missing month rather than treating it as zero" {
  let invalid = Array::make(11, 2)
  assert_true(
    seat_problem(() => ignore(plan_seat_costs(seat_standard(), "Pro", invalid))).contains(
      "12 个月",
    ),
  )
}

///|
test "seat optimizer requires the named plan even when quotes for another plan are complete" {
  assert_true(
    seat_problem(() => {
      ignore(plan_seat_costs(seat_standard(), "Enterprise", Array::make(12, 1)))
    }).contains("套餐缺少"),
  )
}

///|
test "seat risk refuses one scenario because regret ranking compares alternatives" {
  assert_true(
    seat_problem(() => {
      ignore(plan_seat_risk(seat_standard(), "Pro", [Array::make(12, 1)]))
    }).contains("2 至 16"),
  )
}

///|
test "seat risk accepts exactly sixteen distinct input scenarios" {
  let scenarios = Array::makei(16, i => Array::make(12, i))
  let result = plan_seat_risk(seat_standard(), "Pro", scenarios)
  assert_eq(result.scenarios.length(), 16)
  assert_eq(
    result.worst_regret,
    result.scenarios.fold(init=0L, (n, row) => n.max(row.regret)),
  )
}

///|
test "seat risk rejects negative reserve budget before reporting a feasible optimum" {
  assert_true(
    seat_problem(() => {
      ignore(
        plan_seat_risk(seat_standard(), "Pro", seat_pair(), annual_budget=-1L),
      )
    }).contains("预算不能为负数"),
  )
}

///|
test "seat risk rejects negative monthly overflow capacity" {
  assert_true(
    seat_problem(() => {
      ignore(
        plan_seat_risk(seat_standard(), "Pro", seat_pair(), monthly_cap=-1),
      )
    }).contains("补位上限不能为负数"),
  )
}

///|
test "seat risk rejects a negative regret cap even when capacity is feasible" {
  assert_true(
    seat_problem(() => {
      ignore(
        plan_seat_risk(seat_standard(), "Pro", seat_pair(), regret_limit=-1L),
      )
    }).contains("成本上限不能为负数"),
  )
}

///|
test "seat risk with no monthly capacity reserves exactly the maximum scenario demand" {
  let result = plan_seat_risk(
    seat_standard(),
    "Pro",
    seat_pair(),
    monthly_cap=0,
  )
  assert_eq((result.annual_seats, result.annual_commitment), (8, 76800L))
  assert_eq(result.scenarios.map(row => row.peak_monthly_seats), [0, 0])
}

///|
test "seat risk reports the first cent below the minimum feasible cash commitment" {
  let reason = seat_problem(() => {
    ignore(
      plan_seat_risk(
        seat_standard(),
        "Pro",
        seat_pair(),
        monthly_cap=6,
        annual_budget=19199L,
      ),
    )
  })
  assert_true(reason.contains("最多可预留 1 席"))
  assert_true(reason.contains("至少需预留 2 席"))
}

///|
test "seat risk exposes every minimizing reserve when both exact costs tie" {
  let tied = "Pro $10/用户/月；Pro $120/用户/年"
  let rows = [Array::make(12, 4), Array::make(12, 4)]
  let result = plan_seat_risk(tied, "Pro", rows)
  assert_eq(
    (result.annual_seats, result.max_optimal_annual_seats, result.worst_regret),
    (0, 4, 0L),
  )
}

///|
test "seat risk rejects a mismatched count of scenario weights" {
  let reason = seat_problem(() => {
    ignore(
      plan_seat_risk(seat_standard(), "Pro", seat_pair(), scenario_weights=[1]),
    )
  })
  assert_true(reason.contains("权重"))
}

///|
test "seat risk refuses missing base weights for a tail objective" {
  let reason = seat_problem(() => {
    ignore(plan_seat_risk(seat_standard(), "Pro", seat_pair(), tail_weight=1))
  })
  assert_true(reason.contains("须提供情景权重"))
}

///|
test "seat risk rejects a tail strictly larger than the weighted population" {
  let reason = seat_problem(() => {
    ignore(
      plan_seat_risk(
        seat_standard(),
        "Pro",
        seat_pair(),
        scenario_weights=[2, 3],
        tail_weight=6,
      ),
    )
  })
  assert_true(reason.contains("不超过情景权重总和"))
}

///|
test "seat risk rejects a stress profile with a different conserved population" {
  let reason = seat_problem(() => {
    ignore(
      plan_seat_risk(
        seat_standard(),
        "Pro",
        seat_pair(),
        scenario_weights=[2, 3],
        tail_weight=2,
        stress_weights=[3, 3],
      ),
    )
  })
  assert_true(reason.contains("权重的总和须相同"))
}

///|
test "seat risk omits every weighted result when the regret allowance is infeasible" {
  let result = plan_seat_risk(
    seat_standard(),
    "Pro",
    seat_pair(),
    scenario_weights=[2, 3],
    tail_weight=2,
    stress_weights=[3, 2],
    regret_limit=0L,
  )
  assert_true(result.allowance.unwrap().feasible_seats is None)
  assert_true(result.weighted_plan is None)
  assert_true(result.tail_plan is None)
  assert_true(result.stress_tail_plan is None)
}

///|
test "cash comparison collects the full year for explicit upfront payment" {
  let monthly = "USD 20/month"
  for
    quote in [
      "USD 10/month paid one year upfront", "USD 10/month prepaid for one year",
      "USD 10/month (one year paid upfront)",
    ] {
    let result = compare_budget(quote, monthly, 1).unwrap()
    assert_eq((result.first_charge_a, result.year_a), (12000L, 12000L))
  }
  let monthly_quote = "USD 10/month, not paid one year upfront"
  let result = compare_budget(monthly_quote, monthly, 1).unwrap()
  assert_eq((result.first_charge_a, result.year_a), (1000L, 12000L))
  assert_true(
    compare_budget(
      "USD 10/month paid one year upfront, billed monthly", monthly, 1,
    )
    is Err(_),
  )
  for
    quote in [
      "USD 10/month charged twice a year", "USD 10/month paid every half year",
    ] {
    assert_true(compare_budget(quote, monthly, 1) is Err(_))
  }
}

///|
test "seat budgets reject a minimum purchase the model cannot price" {
  let demand = Array::make(12, 1)
  let monthly = "USD 10/seat/month (minimum five seats)"
  let annual = "USD 96/seat/year (minimum five seats)"
  let quotes = "Pro " + monthly + "; Pro " + annual
  assert_true(
    seat_problem(() => ignore(plan_seat_costs(quotes, "Pro", demand))).contains(
      "最低购席",
    ),
  )
  assert_true(
    seat_problem(() => ignore(plan_seat_risk(quotes, "Pro", [demand, demand]))).contains(
      "最低购席",
    ),
  )
  assert_true(
    budget_message(monthly, "USD 20/seat/month").contains("最低购席"),
  )
  assert_true(
    budget_message("USD 10/seat/month (minimum 5 seats)", "USD 20/seat/month").contains(
      "最低购席",
    ),
  )
  let prefixed_quote = "Pro (minimum five seats) USD 10/seat/month; Pro USD 96/seat/year"
  assert_true(
    seat_problem(() => ignore(plan_seat_costs(prefixed_quote, "Pro", demand))).contains(
      "最低购席",
    ),
  )
  assert_true(
    normalize_kind(normalize_price("USD 10/month includes at least five seats")) ==
    "normalized",
  )
}
