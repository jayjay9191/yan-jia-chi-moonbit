///|
#derive(Debug)
pub suberror PricingAnalysisError {
  InvalidAnalysis(String)
}

///|
pub(all) struct TrajectoryEvent {
  date : String
  session : String
  change : String
  percent : Int64?
  level : String
  detail : String
  needs_review : Bool
}

///|
pub(all) struct TrajectoryReport {
  key : String
  name : String
  events : Array[TrajectoryEvent]
  status : String
}

///|
pub fn trajectory_categories() -> Array[String] {
  ["无变化", "新档位", "涨价", "降价", "下架", "未看到价"]
}

///|
fn movement_contradicts(change : String, delta : Int64) -> Bool {
  (change == "涨价" && delta <= 0L) || (change == "降价" && delta >= 0L)
}

///|
/// Compare only single-tier quotes with matching currency, seat and billing terms.
fn history_movement(event : HistoryEntry) -> (Int64?, Bool, String) {
  // Reuse original charge precision rather than rounded monthly cents.
  match compare_repricing(event.old_price, event.new_price, 1) {
    Ok(cost) => {
      let delta = cost.year_b - cost.year_a
      if movement_contradicts(event.change, delta) {
        return (
          None,
          true,
          "声明的变动方向与金额不一致，须逐档核对",
        )
      }
      let base = cost.year_a
      let magnitude = if delta < 0L { -delta } else { delta }
      let rounded = (magnitude * 100L + base / 2L) / base
      let percent = if delta < 0L { -rounded } else { rounded }
      let major = delta * 100L >= base * 50L || delta * 100L <= -base * 30L
      (
        Some(percent),
        major,
        "单档同口径变化\{percent}%（四舍五入）；分级使用未舍入幅度",
      )
    }
    Err(reason) =>
      (
        None,
        true,
        "多档、按量或单价不可解析/不可比，幅度须逐档核对：" +
        reason,
      )
  }
}

///|
fn observation_order(history : Array[HistoryEntry]) -> Array[Int32] {
  // Stable tie-breaking retains the recorded order of same-day sessions.
  let dates = history.map(event => {
    if is_valid_date(event.date) {
      date_to_days(event.date)
    } else {
      2147483647
    }
  })
  let order = Array::makei(history.length(), i => i)
  order.sort_by((a, b) => {
    let date_order = dates[a].compare(dates[b])
    if date_order == 0 {
      a.compare(b)
    } else {
      date_order
    }
  })
  order
}

///|
let delisted_status = "已下架，停止复核，保留历史"

///|
let unobserved_status = "数据不可观测，降级为未核验"

///|
fn event_observed_price(event : HistoryEntry) -> Bool {
  let price = event.new_price
  event.change != "未看到价" &&
  event.change != "下架" &&
  price.iter().any(ch => ch.is_ascii_digit()) &&
  (
    !currency_hints(price).is_empty() ||
    price.contains("¥") ||
    price.contains("kr") ||
    price.contains("AC") ||
    is_rate_only_price(price)
  )
}

///|
pub fn analyze_trajectory(
  tool : ToolPricing,
) -> TrajectoryReport raise PricingAnalysisError {
  for event in tool.history {
    if !is_valid_date(event.date) || !is_valid_change(event.change) {
      raise InvalidAnalysis(
        "轨迹日期或变动类型不合法：" + tool.key,
      )
    }
  }
  let order = observation_order(tool.history)
  let events = []
  let mut missing = 0
  let mut status = "保留原核验状态"
  let seen_sessions : Array[String] = []
  for index in order {
    let event = tool.history[index]
    let session = trim_evidence_field(event.session).to_owned()
    let independent = !session.is_empty() && !seen_sessions.contains(session)
    let observed = event_observed_price(event)
    if independent {
      seen_sessions.push(session)
      if event.change == "未看到价" {
        missing += 1
      } else if observed || event.change == "下架" {
        missing = 0
      }
    }
    let (percent, needs_review, detail) = if !independent {
      (
        None,
        true,
        "会话重复或缺少标识，未计为独立观测，须核对原始记录",
      )
    } else if event.change == "涨价" || event.change == "降价" {
      history_movement(event)
    } else {
      (None, false, event.change)
    }
    let archive_only = status == delisted_status && !observed
    let level = if !independent {
      "复核会话待核对"
    } else if event.change == "下架" || archive_only {
      delisted_status
    } else if missing >= 2 {
      unobserved_status
    } else if needs_review && percent is Some(_) {
      "大幅变动，重点复核"
    } else if needs_review {
      "幅度待核对，重点复核"
    } else {
      "常规复核"
    }
    status = if !independent || archive_only {
      status
    } else if event.change == "下架" {
      delisted_status
    } else if missing >= 2 {
      unobserved_status
    } else if !observed {
      status
    } else {
      "保留原核验状态"
    }
    events.push({
      date: event.date,
      session: event.session,
      change: event.change,
      percent,
      level,
      detail,
      needs_review,
    })
  }
  { key: tool.key, name: tool.name, events, status, }
}

///|
pub(all) struct TrajectorySummary {
  counts : Array[Int32]
  review : Array[TrajectoryReport]
}

///|
fn largest_movement(report : TrajectoryReport) -> Int64 {
  report.events.fold(init=-1L, (largest, event) => {
    let magnitude = match event.percent {
      Some(n) => if n < 0L { -n } else { n }
      None => -1L
    }
    if magnitude > largest {
      magnitude
    } else {
      largest
    }
  })
}

///|
pub fn trajectory_summary(
  tools : Array[ToolPricing],
) -> TrajectorySummary raise PricingAnalysisError {
  let categories = trajectory_categories()
  let counts = Array::make(categories.length(), 0)
  let review = []
  for tool in tools {
    let report = analyze_trajectory(tool)
    for event in report.events {
      for i in 0..<categories.length() {
        if event.change == categories[i] {
          counts[i] += 1
        }
      }
    }
    if report.events.any(e => e.needs_review) {
      review.push(report)
    }
  }
  review.sort_by((a, b) => {
    let movement = largest_movement(b).compare(largest_movement(a))
    if movement == 0 {
      a.key.compare(b.key)
    } else {
      movement
    }
  })
  { counts, review, }
}

///|
pub(all) struct RecheckItem {
  key : String
  name : String
  verified_at : String
  score : Int32
  reason : String
}

///|
fn trajectory_history_as_of(
  tool : ToolPricing,
  cutoff : String,
) -> Array[HistoryEntry] {
  tool.history.filter(event => {
    !is_valid_date(event.date) || event.date <= cutoff
  })
}

///|
/// A delisted quote is kept for evidence but is not due for a price refresh.
pub fn is_quote_archived(tool : ToolPricing, today : Int32) -> Bool {
  let history = trajectory_history_as_of(tool, days_to_date(today))
  let report = Some(analyze_trajectory({ ..tool, history, })) catch {
    _ => None
  }
  report is Some(result) && result.status == delisted_status
}

///|
/// Queue includes delisted records for archive triage, never fresh-price verification.
pub fn recheck_queue(
  tools : Array[ToolPricing],
  today : Int32,
) -> Array[RecheckItem] {
  let items = []
  let cutoff = days_to_date(today)
  for tool in tools {
    let history = trajectory_history_as_of(tool, cutoff)
    // The current row can have a later verification date with no retained previous date.
    let verified_at = if is_valid_date(tool.verified_at) &&
      tool.verified_at > cutoff {
      ""
    } else {
      tool.verified_at
    }
    let age = days_since_verified(verified_at, today)
    let reasons = []
    let mut score = if age < 0 { 3650 } else { age }
    reasons.push(if age < 0 { "日期待核对" } else { "距核验\{age}天" })
    if history.any(e => {
        e.change == "涨价" || e.change == "降价" || e.change == "下架"
      }) {
      score += 100
      reasons.push("有调价或下架历史")
    }
    let trajectory = Some(analyze_trajectory({ ..tool, history, })) catch {
      _ => None
    }
    let unobservable = trajectory is Some(report) &&
      report.status == unobserved_status
    if tool.status is Unverified || unobservable {
      score += 50
      reasons.push("未核验")
    }
    if trajectory is Some(report) && report.status == delisted_status {
      reasons.push("已下架，仅核对存档状态，停止报价复核")
    }
    if unobservable {
      reasons.push("数据不可观测，须恢复价格证据")
    }
    if trajectory is None {
      reasons.push("轨迹不合法，须核对日期和变动类型")
    }
    items.push({
      key: tool.key,
      name: tool.name,
      verified_at,
      score,
      reason: join_strings(reasons, "；"),
    })
  }
  items.sort_by((a, b) => {
    let score_order = b.score.compare(a.score)
    if score_order == 0 {
      a.key.compare(b.key)
    } else {
      score_order
    }
  })
  items.iter().take(20).to_array()
}

///|
#derive(ToJson)
pub(all) struct ReviewAssignment {
  key : String
  name : String
  pricing_url : String
  scheduled_on : String
  review_by : String?
  reason : String
}

///|
#derive(ToJson)
pub(all) struct ReviewAgenda {
  due_count : Int32
  gap_count : Int32
  archive_count : Int32
  deferred_count : Int32
  late_count : Int32
  assignments : Array[ReviewAssignment]
}

///|
/// Schedule due observations by review deadline and stable record key.
/// Invalid evidence or future verification dates get manual review first.
pub fn recheck_agenda(
  tools : Array[ToolPricing],
  start_date : String,
  end_date : String,
  daily_capacity : Int32,
  include_gaps~ : Bool = false,
) -> ReviewAgenda raise PricingAnalysisError {
  let start = date_to_days(start_date)
  let end = date_to_days(end_date)
  if start < 0 || end < start || daily_capacity < 1 {
    raise InvalidAnalysis(
      "复核计划需要有效起止日期和正整数的每日容量",
    )
  }
  let ids : Map[String, Bool] = Map([])
  let due : Array[(Int32?, ToolPricing)] = []
  let gaps : Array[ToolPricing] = []
  let mut archive_count = 0
  for tool in tools {
    if ids.contains(tool.key) {
      raise InvalidAnalysis("复核记录键重复：" + tool.key)
    }
    ids[tool.key] = true
    let history = trajectory_history_as_of(tool, start_date)
    let trajectory = Some(analyze_trajectory({ ..tool, history, })) catch {
      _ => None
    }
    if trajectory is Some(report) && report.status == delisted_status {
      archive_count += 1
      continue
    }
    let verified = date_to_days(tool.verified_at)
    let unobservable = trajectory is Some(report) &&
      report.status == unobserved_status
    if trajectory is None || verified < 0 || verified > start {
      due.push((None, tool))
    } else if verified + STALE_DAYS <= end {
      due.push((Some(verified + STALE_DAYS), tool))
    } else if include_gaps &&
      (unobservable || !(tool.status is Verified)) &&
      !tool.pricing_url.is_empty() &&
      tool.reachable == "能打开" {
      gaps.push(
        if unobservable {
          { ..tool, status: Unverified, }
        } else {
          tool
        },
      )
    }
  }
  due.sort_by((a, b) => {
    let by_deadline = a.0.unwrap_or(-1).compare(b.0.unwrap_or(-1))
    if by_deadline == 0 {
      a.1.key.compare(b.1.key)
    } else {
      by_deadline
    }
  })
  gaps.sort_by((a, b) => {
    let a_priority = if a.status is VerifiedPartial { 0 } else { 1 }
    let b_priority = if b.status is VerifiedPartial { 0 } else { 1 }
    if a_priority == b_priority {
      a.key.compare(b.key)
    } else {
      a_priority.compare(b_priority)
    }
  })
  let slots = (end - start + 1).to_int64() * daily_capacity.to_int64()
  let candidates = due.length() + gaps.length()
  let amount = candidates.to_int64().min(slots).to_int()
  let mut late_count = 0
  let assignments = Array::makei(amount, i => {
    let (deadline, tool) = if i < due.length() {
      due[i]
    } else {
      (None, gaps[i - due.length()])
    }
    let day = start + i / daily_capacity
    if deadline is Some(date) && day > date {
      late_count += 1
    }
    {
      key: tool.key,
      name: tool.name,
      pricing_url: tool.pricing_url,
      scheduled_on: days_to_date(day),
      review_by: deadline.map(days_to_date),
      reason: if i >= due.length() {
        "evidence-gap"
      } else if deadline is None {
        "manual-evidence"
      } else {
        "review-due"
      },
    }
  })
  {
    due_count: due.length(),
    gap_count: gaps.length(),
    archive_count,
    deferred_count: candidates - amount,
    late_count,
    assignments,
  }
}
