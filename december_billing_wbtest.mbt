///|
test "explicit debit periods preserve first charges in currency minor units" {
  for
    (quote, debit) in [
      ("USD 10/month 一年扣两次", 6000L),
      ("USD 10/month 每六个月付费", 6000L),
      ("USD 10/month billed every six months", 6000L),
      ("USD 10/month paid twice a year", 6000L),
      ("USD 10/month 全年预收", 12000L),
    ] {
    guard compare_budget(quote, "USD 25/month", 1) is Ok(cost) else {
      fail("explicit debit period rejected: " + quote)
    }
    assert_eq(cost.first_charge_a, debit, msg=quote)
    assert_eq(cost.year_a, 12000L, msg=quote)
  }
}

///|
test "fixed budgets refuse unpriced fees, alternate terms and limited prices" {
  for
    quote in [
      "USD 10/month plus a required setup fee", "USD 10/month when bundled with a paid base plan",
      "USD 10/month No fixed price", "USD 10/month 仅前半年，后续另议",
      "USD 10/month 半年扣款与月付任选", "USD 10/month paid on a four-week cycle",
      "USD 10/month one-time fee",
    ] {
    assert_true(compare_budget(quote, "USD 25/month", 1) is Err(_), msg=quote)
  }
}

///|
test "flexible seat planning rejects caps and unsupported lock-in periods" {
  let demand = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15]
  for
    clause in [
      "with a six-month commitment", "up to five seats", "requires a minimum of twelve months",
    ] {
    let quote = "Pro USD 10/seat/month (" + clause + "); Pro USD 96/seat/year"
    assert_true(
      seat_problem(() => ignore(plan_seat_costs(quote, "Pro", demand))) != "",
      msg=quote,
    )
  }
}

///|
test "half-year labels distinguish debit period from monthly averaging" {
  let quote = "USD 60/席/半年"
  assert_eq(normalized_payment_months(normalize_price(quote)), Some(6))
  let changes = compare_quote_snapshots("Pro " + quote, "Pro USD 72/席/半年").changes
  assert_eq(changes.length(), 1)
  assert_true(describe_quote_change(changes[0]).contains("半年付"))
}

///|
test "budget honors explicit semiannual wording and one-year prepayment" {
  for
    suffix in [
      "按6个月一个账期付款", "collected at six-month intervals", "billed twice annually",
      "每半年自动付款",
    ] {
    let quote = "USD 10/seat/month " + suffix
    guard compare_budget(quote, "USD 96/seat/year", 2) is Ok(report) else {
      fail("explicit six-month payment was refused: " + quote)
    }
    assert_eq(report.first_charge_a, 12000L, msg=quote)
    assert_eq(report.year_a, 24000L, msg=quote)
  }
  guard compare_budget(
      "USD 10/seat/month; minimum one-year paid upfront", "USD 96/seat/year", 2,
    )
    is Ok(annual) else {
    fail("explicit prepayment was refused")
  }
  assert_eq(annual.first_charge_a, 24000L)
  assert_eq(annual.year_a, 24000L)
  for
    quote in [
      "USD 10/month not billed twice annually", "USD 10/month billed twice annually and billed monthly",
      "USD 10/month collected at six-month intervals but paid monthly",
    ] {
    assert_true(compare_budget(quote, "USD 96/year", 1) is Err(_), msg=quote)
  }
}

///|
test "budget refuses unknown compulsory add-ons and out-of-range seats" {
  for
    quote in [
      "USD 10/month plus mandatory hardware rental", "USD 10/month，另需购买客服服务",
      "USD 10/month (support contract sold separately and required)", "USD 10/month + a compulsory onboarding charge",
    ] {
    assert_true(compare_budget(quote, "USD 96/year", 1) is Err(_), msg=quote)
  }
  assert_true(
    compare_budget(
      "USD 10/month with optional hardware rental", "USD 96/year", 1,
    )
    is Ok(_),
  )
  for
    quote in [
      "USD 10/seat/month（限购五席）", "USD 10/seat/month（最多5席）",
    ] {
    assert_true(
      compare_budget(quote, "USD 96/seat/year", 6) is Err(_),
      msg=quote,
    )
  }
}
