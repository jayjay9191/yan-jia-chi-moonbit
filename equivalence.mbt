///|
pub(all) struct PlanOffer {
  plan : String
  quote : String
  source : String
}

///|
pub(all) struct PlanClass {
  plan : String
  members : Array[PlanOffer]
  annual_saving : Int32?
}

///|
pub(all) struct PlanClassReport {
  classes : Array[PlanClass]
  issues : Array[String]
}

///|
/// Currency/seat must agree across billing options; same-cycle quotes must align.
/// ponytail: quadratic per-record audit; index pairs if records grow to thousands of offers.
pub fn audit_plan_classes(classes : Array[PlanClass]) -> Array[String] {
  let issues = []
  for i in 0..<classes.length() {
    let cls = classes[i]
    if cls.plan.trim().is_empty() || cls.members.is_empty() {
      issues.push("空套餐身份或空报价类：" + cls.plan)
    }
    for j in 0..<i {
      if classes[j].plan.trim() == cls.plan.trim() {
        issues.push("同一套餐被拆成多个类：" + cls.plan)
      }
    }
    for offer in cls.members {
      if offer.plan != cls.plan {
        issues.push("套餐身份冲突：" + cls.plan + " / " + offer.plan)
      }
      if is_starting_quote(offer.quote) {
        issues.push("报价下限，须核对固定金额：\{offer.quote}")
      } else if is_first_term_quote(offer.quote) {
        issues.push(
          "首期报价，须核对固定续费金额：\{offer.quote}",
        )
      } else if normalize_kind(normalize_price(offer.quote)) != "normalized" {
        issues.push("不可解析报价：" + offer.quote)
      }
      for j in 0..<i {
        if classes[j].members.any(other => {
            other.source == offer.source && other.quote == offer.quote
          }) {
          issues.push("同一写法落入两个类：" + offer.quote)
        }
      }
    }
    for a in 0..<cls.members.length() {
      for b in (a + 1)..<cls.members.length() {
        let left = cls.members[a].quote
        let right = cls.members[b].quote
        if is_starting_quote(left) ||
          is_starting_quote(right) ||
          is_first_term_quote(left) ||
          is_first_term_quote(right) {
          continue
        }
        match (normalize_price(left), normalize_price(right)) {
          (Normalized(pa), Normalized(pb)) => {
            let reason = if !currency_eq(pa.currency, pb.currency) {
              "币种不同"
            } else if pa.per_seat != pb.per_seat {
              "席位口径不同"
            } else if payment_months(pa) == payment_months(pb) &&
              monthly_annual_commitment(pa) == monthly_annual_commitment(pb) {
              let reason = align_reason(align_prices(left, right))
              let (_, year_a) = subscription_cost(pa, 1)
              let (_, year_b) = subscription_cost(pb, 1)
              if reason != "" || year_a == year_b {
                reason
              } else {
                "同一付款周期折算一年分别为 \{year_a} 分与 \{year_b} 分"
              }
            } else {
              ""
            }
            if reason != "" {
              issues.push("\{cls.plan}：\{left} / \{right}：\{reason}")
            }
          }
          _ => issues.push("类内报价不可解析：\{left} / \{right}")
        }
      }
    }
  }
  issues
}

///|
fn quote_start(fragment : String) -> Int32? {
  let mut price_start : Int32? = None
  let markers = ["C$", "A$", "NT$", "HK$", "R$", "$", "€", "£", "¥", "₹"]
  for code in price_codes {
    for sign in ["", "-", "−"] {
      markers.push(" " + sign + code + " ")
    }
  }
  for symbol in markers {
    if fragment.find(symbol) is Some(offset) {
      if price_start is None ||
        (price_start is Some(previous) && offset < previous) {
        price_start = Some(offset)
      }
    }
  }
  price_start
}

///|
fn starting_prefix(plan : String) -> Bool {
  let text = plan.to_lower()
  text.has_suffix("起价") ||
  text.has_suffix("起步") ||
  ["from", "starting at", "starts at", "at least"]
  .iter()
  .any(marker => {
    text == marker ||
    text.has_suffix(" " + marker) ||
    text.has_suffix("(" + marker) ||
    text.has_suffix("（" + marker)
  })
}

///|
fn first_term_prefix(plan : String) -> Bool {
  let text = plan.to_lower()
  first_term_markers.iter().any(marker => text.has_suffix(marker))
}

///|
// Learn the column order from an explicit pair in one named offer.
fn compact_billing_order(fragments : Array[String]) -> Bool? {
  let mut order = None
  for fragment in fragments {
    guard quote_start(fragment) is Some(start) else { continue }
    let plan = fragment.clamped_view(end=start).trim().to_owned()
    if plan.is_empty() ||
      starting_prefix(plan) ||
      first_term_prefix(plan) ||
      has_unsupported_billing(plan) ||
      has_storage_meter(plan) ||
      has_annual_term(billing_text(plan)) ||
      plan.has_suffix("-") ||
      plan.has_suffix("−") {
      continue
    }
    let pair = fragment
      .clamped_view(start~)
      .to_owned()
      .split("、")
      .map(part => part.trim().to_owned())
      .to_array()
    if pair.length() != 2 {
      continue
    }
    let first = pair[0]
    let second = pair[1]
    let a = normalize_price(first)
    let b = normalize_price(second)
    if is_starting_quote(first) ||
      is_starting_quote(second) ||
      is_first_term_quote(first) ||
      is_first_term_quote(second) ||
      normalize_kind(a) != "normalized" ||
      normalize_kind(b) != "normalized" {
      continue
    }
    let annual_first = normalized_billed_annually(a)
    if annual_first == normalized_billed_annually(b) ||
      !(first.has_suffix("/月按月") || first.has_suffix("/月按年")) ||
      !(second.has_suffix("/月按月") || second.has_suffix("/月按年")) {
      continue
    }
    if order is Some(previous) && previous != annual_first {
      return None
    }
    order = Some(annual_first)
  }
  order
}

///|
fn plan_and_seat_unit(prefix : String) -> (String, String) {
  let lower = prefix.to_lower()
  for
    unit in [
      " per seat", " per seats", " per user", " per users", " per member", " per members",
      " per person", " per license", " per licenses",
    ] {
    if lower.has_suffix(unit) {
      return (
        prefix
        .clamped_view(end=prefix.length() - unit.length())
        .trim()
        .to_owned(),
        " per seat",
      )
    }
  }
  (prefix, "")
}

///|
pub fn plan_classes(raw : String) -> PlanClassReport {
  let offers : Array[PlanOffer] = []
  let issues = []
  let fragments : Array[String] = []
  let lines = raw
    .replace_all(old="\r\n", new="\n")
    .replace_all(old="\r", new="\n")
  for line in lines.split("\n") {
    let line = line.trim().to_owned()
    if line.is_empty() {
      continue
    }
    let parts = line
      .replace_all(old=";", new="；")
      .split("；")
      .map(part => part.trim().to_owned())
      .to_array()
    while parts.length() > 1 && parts[parts.length() - 1].is_empty() {
      ignore(parts.pop())
    }
    for part in parts {
      fragments.push(part)
    }
  }
  if fragments.is_empty() {
    fragments.push("")
  }
  let compact_order = compact_billing_order(fragments)
  for fragment in fragments {
    if fragment.has_prefix("年付约省") {
      continue
    }
    guard quote_start(fragment) is Some(offset) else {
      issues.push("缺少命名套餐或可解析报价：" + fragment)
      continue
    }
    let raw_plan = fragment.clamped_view(end=offset).trim().to_owned()
    let (plan, qualification) = plan_and_seat_unit(raw_plan)
    if plan == "" {
      issues.push("报价缺少套餐身份：" + fragment)
      continue
    }
    if plan.has_suffix("-") || plan.has_suffix("−") {
      issues.push("无法确认有效价格：\{fragment}")
      continue
    }
    if has_unsupported_billing(plan) {
      issues.push(
        "不支持该付款周期：仅支持月付和年付订阅：\{fragment}",
      )
      continue
    }
    if has_minimum_seat_purchase(plan) {
      issues.push(
        "报价有最低购席要求，当前模型无法核算此类合同：\{fragment}",
      )
      continue
    }
    if has_storage_meter(plan) || has_usage_meter(billing_text(plan)) {
      issues.push("按量计费：无固定月费：\{fragment}")
      continue
    }
    if has_annual_term(billing_text(plan)) ||
      has_multi_year_term(billing_text(plan)) {
      issues.push("付款周期须与金额一并注明：\{fragment}")
      continue
    }
    if starting_prefix(plan) {
      issues.push("报价下限，须核对固定金额：\{fragment}")
      continue
    }
    if first_term_prefix(plan) {
      issues.push("首期报价，须核对固定续费金额：\{fragment}")
      continue
    }
    let price = fragment.clamped_view(start=offset).trim().to_owned()
    let quotes = price.split("、").map(s => s.trim().to_owned()).to_array()
    let compact = price.split("/").map(s => s.trim().to_owned()).to_array()
    if quotes.length() == 1 &&
      compact.length() == 2 &&
      compact[0].has_prefix("$") &&
      compact[1].has_prefix("$") {
      guard compact_order is Some(annual_first) else {
        issues.push("简写缺少一致的月付/年付顺序：\{fragment}")
        continue
      }
      quotes.clear()
      let monthly = if annual_first { compact[1] } else { compact[0] }
      let annual = if annual_first { compact[0] } else { compact[1] }
      quotes.push(monthly + "/月按月")
      quotes.push(annual + "/月按年")
    }
    if quotes.length() > 2 {
      issues.push("多档混写须逐档核对：" + fragment)
      continue
    }
    for unqualified in quotes {
      let quote = unqualified + qualification
      if is_starting_quote(unqualified) {
        issues.push("报价下限，须核对固定金额：\{fragment}")
      } else if is_first_term_quote(unqualified) {
        issues.push("首期报价，须核对固定续费金额：\{fragment}")
      } else if normalize_kind(normalize_price(quote)) == "normalized" {
        offers.push({ plan, quote, source: fragment, })
      } else {
        issues.push(
          "报价不可解析：\{fragment}：\{normalize_reason(normalize_price(quote))}",
        )
      }
    }
  }
  let groups : Map[String, Array[PlanOffer]] = Map([])
  let names : Array[String] = []
  for offer in offers {
    if groups.get(offer.plan) is Some(members) {
      members.push(offer)
    } else {
      groups[offer.plan] = [offer]
      names.push(offer.plan)
    }
  }
  let classes = []
  for plan in names {
    let members = groups[plan]
    let monthly = members
      .iter()
      .find_first(offer => {
        normalize_price(offer.quote) is Normalized(price) &&
        payment_months(price) == 1 &&
        !monthly_annual_commitment(price)
      })
    let annual = members
      .iter()
      .find_first(offer => {
        normalized_billed_annually(normalize_price(offer.quote))
      })
    let coherent = audit_plan_classes([{ plan, members, annual_saving: None, }]).is_empty()
    let saving = match (monthly, annual) {
      (Some(m), Some(a)) =>
        if coherent {
          match compare_budget(m.quote, a.quote, 1) {
            Ok(budget) => Some(saving_pct(budget.year_a, budget.year_b))
            Err(_) => None
          }
        } else {
          None
        }
      _ => None
    }
    classes.push({ plan, members, annual_saving: saving, })
  }
  for issue in audit_plan_classes(classes) {
    issues.push(issue)
  }
  { classes, issues, }
}

///|
pub(all) struct ClassSession {
  session : String
  class_count : Int32
  detail : String
}

///|
pub(all) struct ClassStability {
  sessions : Array[ClassSession]
  complete : Bool
  observed_stable : Bool
}

///|
fn session_options(
  classes : Array[PlanClass],
) -> Map[(String, Int32, Bool), (NormalizedPrice, String)] {
  let options = Map([])
  for cls in classes {
    for offer in cls.members {
      if normalize_price(offer.quote) is Normalized(price) {
        // A valid report has already checked that duplicate options agree exactly.
        let key = (
          cls.plan,
          payment_months(price),
          monthly_annual_commitment(price),
        )
        if !options.contains(key) {
          options[key] = (price, offer.source)
        }
      }
    }
  }
  options
}

///|
#derive(ToJson)
pub(all) struct QuoteChange {
  plan : String
  annual : Bool
  kind : String
  before_quote : String?
  after_quote : String?
  before_source : String?
  after_source : String?
  before_year : Int64?
  after_year : Int64?
  before_currency : String?
  after_currency : String?
  before_per_seat : Bool?
  after_per_seat : Bool?
  year_delta : Int64?
}

///|
#derive(ToJson)
pub(all) struct QuoteComparison {
  before_issues : Array[String]
  after_issues : Array[String]
  changes : Array[QuoteChange]
}

///|
fn diff_plan_options(
  before : Array[PlanClass],
  after : Array[PlanClass],
) -> Array[QuoteChange] {
  diff_option_maps(session_options(before), session_options(after)).0
}

///|
fn diff_option_maps(
  old : Map[(String, Int32, Bool), (NormalizedPrice, String)],
  current : Map[(String, Int32, Bool), (NormalizedPrice, String)],
) -> (Array[QuoteChange], Int32) {
  let keys = old.keys().collect()
  for key in current.keys() {
    if !old.contains(key) {
      keys.push(key)
    }
  }
  keys.sort()
  let differences : Array[QuoteChange] = []
  let mut comparable = 0
  for key in keys {
    let (plan, months, committed) = key
    let annual = months == 12
    let old_option = old.get(key)
    let mut new_option = current.get(key)
    // A single monthly option replaced by the other commitment basis is one
    // basis change. When both offers exist, match their exact contracts.
    if months == 1 {
      let alternative = (plan, months, !committed)
      if old_option is Some(_) &&
        new_option is None &&
        !old.contains(alternative) {
        new_option = current.get(alternative)
      } else if old_option is None &&
        old.contains(alternative) &&
        !current.contains(alternative) {
        continue
      }
    }
    let a = old_option.map(pair => pair.0)
    let b = new_option.map(pair => pair.0)
    let (kind, before_year, after_year) = match (a, b) {
      (Some(left), Some(right)) =>
        if !currency_eq(left.currency, right.currency) ||
          left.per_seat != right.per_seat ||
          monthly_annual_commitment(left) != monthly_annual_commitment(right) {
          ("basis-changed", None, None)
        } else {
          comparable += 1
          let (_, old_cost) = subscription_cost(left, 1)
          let (_, new_cost) = subscription_cost(right, 1)
          if old_cost == new_cost {
            continue
          }
          ("amount-changed", Some(old_cost), Some(new_cost))
        }
      (Some(_), None) => ("missing", None, None)
      (None, Some(_)) => ("added", None, None)
      (None, None) => continue
    }
    differences.push({
      plan,
      annual,
      kind,
      before_quote: a.map(price => price.original),
      after_quote: b.map(price => price.original),
      before_source: old_option.map(pair => pair.1),
      after_source: new_option.map(pair => pair.1),
      before_year,
      after_year,
      before_currency: a.map(price => currency_code(price.currency)),
      after_currency: b.map(price => currency_code(price.currency)),
      before_per_seat: a.map(price => price.per_seat),
      after_per_seat: b.map(price => price.per_seat),
      year_delta: match (before_year, after_year) {
        (Some(previous), Some(next)) => Some(next - previous)
        _ => None
      },
    })
  }
  (differences, comparable)
}

///|
/// Compare two independent fixed subscription quote snapshots without network or ledger access.
pub fn compare_quote_snapshots(
  before : String,
  after : String,
) -> QuoteComparison {
  let a = plan_classes(before)
  let b = plan_classes(after)
  let changes = if a.issues.is_empty() && b.issues.is_empty() {
    diff_plan_options(a.classes, b.classes)
  } else {
    []
  }
  { before_issues: a.issues, after_issues: b.issues, changes, }
}

///|
fn describe_quote_change(change : QuoteChange) -> String {
  let quote = change.after_quote.unwrap_or(change.before_quote.unwrap_or(""))
  let cycle = if change.annual {
    " 年付"
  } else if has_semiannual_payment(billing_text(quote)) {
    " 半年付"
  } else {
    " 月付"
  }
  let label = change.plan + cycle
  if change.before_year is Some(a) && change.after_year is Some(b) {
    return "\{label}：\{a} → \{b} 分/年"
  }
  label +
  (match change.kind {
    "missing" => "：本次原文未见"
    "added" => "：前次原文未见"
    _ if change.before_currency == change.after_currency &&
      change.before_per_seat == change.after_per_seat =>
      "：年约月扣义务变化，须核对"
    _ => "：币种或席位口径变化，须核对"
  })
}

///|
/// Inspect stored quotes only. A note saying "unchanged" cannot recreate a quote.
pub fn class_stability(tool : ToolPricing) -> ClassStability {
  let sessions = []
  let mut complete = tool.history.length() >= 2
  let mut observed_stable = true
  let mut baseline : Array[String]? = None
  let mut last_valid : Array[PlanClass]? = None
  let mut observed = 0
  let seen_sessions : Array[String] = []
  for index in observation_order(tool.history) {
    let event = tool.history[index]
    let session = event.session.trim().to_owned()
    let independent = !session.is_empty() &&
      !seen_sessions.contains(session) &&
      is_valid_date(event.date) &&
      is_valid_change(event.change)
    if independent {
      seen_sessions.push(session)
    }
    let cannot_observe = event.change == "下架" ||
      event.change == "未看到价"
    let quote = observed_quote_text(event)
    let report = plan_classes(quote)
    let valid = independent &&
      quote != "" &&
      report.issues.is_empty() &&
      !report.classes.is_empty()
    sessions.push({
      session: event.session,
      class_count: if valid {
        report.classes.length()
      } else {
        0
      },
      detail: if !independent {
        "会话重复、标识为空或日期/变动类型无效，不计为独立复核"
      } else if cannot_observe {
        "该会话标为" + event.change + "，不作为有效报价"
      } else if quote == "" {
        "缺少复核当时的价格原文，稳定性待核对"
      } else if valid {
        if last_valid is Some(previous) {
          let changes = diff_plan_options(previous, report.classes)
          if changes.is_empty() {
            "与前次独立原文逐套餐、逐付款周期核对，金额和口径一致"
          } else {
            let detail = join_strings(changes.map(describe_quote_change), "；")
            if event.change == "无变化" {
              "台账标为无变化，原文差异须复核：" + detail
            } else {
              detail
            }
          }
        } else if sessions.is_empty() {
          "套餐身份与类内报价已核对，作为首个可比快照"
        } else {
          "套餐身份与类内报价已核对，前次证据不可用"
        }
      } else {
        join_strings(report.issues, "；")
      },
    })
    if !valid {
      complete = false
      last_valid = None
      continue
    }
    last_valid = Some(report.classes)
    let names = report.classes.map(cls => cls.plan)
    names.sort()
    if baseline is Some(previous) {
      if names != previous {
        observed_stable = false
      }
    } else {
      baseline = Some(names)
    }
    observed += 1
  }
  { sessions, complete, observed_stable: observed_stable && observed >= 2, }
}

///|
fn observed_quote_text(event : HistoryEntry) -> String {
  if event.change == "下架" || event.change == "未看到价" {
    ""
  } else if event.new_price != "" {
    event.new_price
  } else if event.change == "无变化" {
    event.old_price
  } else {
    ""
  }
}

///|
#derive(ToJson)
pub(all) struct QuoteEvidenceSession {
  session : String
  date : String
  available : Bool
}

///|
#derive(ToJson)
pub(all) struct QuoteEvidenceLink {
  kind : String
  before_session : String
  after_session : String
  status : String
  comparable_options : Int32
  changes : Array[QuoteChange]
}

///|
#derive(ToJson)
pub(all) struct QuoteEvidenceChain {
  key : String
  source_url : String
  sessions : Array[QuoteEvidenceSession]
  links : Array[QuoteEvidenceLink]
}

///|
fn fixed_quote_options(
  raw : String,
) -> Map[(String, Int32, Bool), (NormalizedPrice, String)]? {
  let row = plan_classes(raw)
  if row.issues.is_empty() && !row.classes.is_empty() {
    Some(session_options(row.classes))
  } else {
    None
  }
}

///|
fn make_quote_evidence_link(
  kind : String,
  before_session : String,
  after_session : String,
  before : Map[(String, Int32, Bool), (NormalizedPrice, String)]?,
  after : Map[(String, Int32, Bool), (NormalizedPrice, String)]?,
) -> QuoteEvidenceLink {
  let (status, changes, comparable_options) = match (before, after) {
    (Some(a), Some(b)) => {
      let (changes, matched) = diff_option_maps(a, b)
      (
        if changes.is_empty() {
          "unchanged"
        } else {
          "changed"
        },
        changes,
        matched,
      )
    }
    _ => ("gap", [], 0)
  }
  { kind, before_session, after_session, status, comparable_options, changes, }
}

///|
/// Link adjacent observations without skipping gaps. Keep comparisons written
/// inside a single session distinct from independent observations across sessions.
pub fn quote_evidence_chain(tool : ToolPricing) -> QuoteEvidenceChain {
  let sessions = []
  let links = []
  let seen : Map[String, Bool] = Map([])
  let mut previous_id = ""
  let mut previous : Map[(String, Int32, Bool), (NormalizedPrice, String)]? = None
  for index in observation_order(tool.history) {
    let event = tool.history[index]
    let id = event.session.trim().to_owned()
    let independent = id != "" &&
      !seen.contains(id) &&
      is_valid_date(event.date) &&
      is_valid_change(event.change)
    let quote = observed_quote_text(event)
    let current = if independent {
      seen[id] = true
      fixed_quote_options(quote)
    } else {
      None
    }
    if !sessions.is_empty() {
      links.push(
        make_quote_evidence_link(
          "adjacent-sessions", previous_id, id, previous, current,
        ),
      )
    }
    if independent &&
      observed_quote_text(event) != "" &&
      event.old_price != "" &&
      event.new_price != "" {
      links.push(
        make_quote_evidence_link(
          "within-session",
          id,
          id,
          fixed_quote_options(event.old_price),
          current,
        ),
      )
    }
    sessions.push({
      session: id,
      date: event.date,
      available: current is Some(_),
    })
    previous = current
    previous_id = id
  }
  { key: tool.key, source_url: tool.pricing_url, sessions, links, }
}
