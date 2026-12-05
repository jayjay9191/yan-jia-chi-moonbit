///|
/// 价格归一化：把不同写法的单档价格折算成可比的月均价。
/// 这是本项目的核心语义处理——核价结论由 MoonBit 算出来，不是 Python：
/// Python 只负责把 data/pricing.json 原样搬进 pricing_data.mbt（生成器），
/// 14 项校验、状态判定、过期判定与这里的归一化都在 MoonBit 里。
/// 归一化只处理“单档、单价、单周期”的价格原文；多档、按量、定制、
/// 免费档混写的一律明确拒绝并说明原因，绝不猜一个数出来。

///|
/// 货币：只认符号或代码能直接证明的 6 种；其余货币（CAD/AUD/SAR 等）
/// 记为 Other，不做汇率换算——汇率每天变，编一个就是假数据。
/// ¥ 同时是人民币与日元的符号：裸 ¥ 无法区分，见 normalize_price 的说明。
pub enum Currency {
  CNY
  USD
  EUR
  GBP
  JPY
  INR
  Other
}

///|
pub fn currency_code(c : Currency) -> String {
  match c {
    Currency::CNY => "CNY"
    Currency::USD => "USD"
    Currency::EUR => "EUR"
    Currency::GBP => "GBP"
    Currency::JPY => "JPY"
    Currency::INR => "INR"
    Currency::Other => "OTHER"
  }
}

///|
fn currency_eq(a : Currency, b : Currency) -> Bool {
  match (a, b) {
    (Currency::CNY, Currency::CNY) => true
    (Currency::USD, Currency::USD) => true
    (Currency::EUR, Currency::EUR) => true
    (Currency::GBP, Currency::GBP) => true
    (Currency::JPY, Currency::JPY) => true
    (Currency::INR, Currency::INR) => true
    _ => false
  }
}

///|
/// 归一化后的单档价格。月均价以“分”为单位取整（Int），避免浮点比较：
/// ¥990/年 → 8250 分/月；$200/年 → 1667 分/月（四舍五入）。
pub(all) struct NormalizedPrice {
  currency : Currency
  monthly_cents : Int32 // 月均价（分/¢），已四舍五入
  per_seat : Bool // 是否按席/按用户计价（月均价是“每席每月”）
  billed_annually : Bool // 是否按年付（月均价是年总价 / 12，或已是按年折算的月费率）
  original : String // 归一化前的价格原文
}

///|
/// 归一化结论：Free = 免费；Normalized = 折算成功；
/// CannotNormalize = 明确拒绝，reason 说明为什么（绝不猜数）。
pub enum NormalizeResult {
  Free
  Normalized(NormalizedPrice)
  CannotNormalize(String)
}

///|
/// 供 CLI 与黑盒测试用的公开读数（枚举构造子在包外只读，见 AGENTS.md）。
pub fn normalize_kind(r : NormalizeResult) -> String {
  match r {
    NormalizeResult::Free => "free"
    NormalizeResult::Normalized(_) => "normalized"
    NormalizeResult::CannotNormalize(_) => "cannot_normalize"
  }
}

///|
pub fn normalized_monthly_cents(r : NormalizeResult) -> Int32 {
  match r {
    NormalizeResult::Normalized(p) => p.monthly_cents
    _ => -1
  }
}

///|
pub fn normalized_currency_code(r : NormalizeResult) -> String {
  match r {
    NormalizeResult::Normalized(p) => currency_code(p.currency)
    _ => ""
  }
}

///|
pub fn normalized_per_seat(r : NormalizeResult) -> Bool {
  match r {
    NormalizeResult::Normalized(p) => p.per_seat
    _ => false
  }
}

///|
pub fn normalized_billed_annually(r : NormalizeResult) -> Bool {
  match r {
    NormalizeResult::Normalized(p) => p.billed_annually
    _ => false
  }
}

///|
/// Number of months covered by one debit of a known fixed-price subscription.
pub fn normalized_payment_months(r : NormalizeResult) -> Int32? {
  match r {
    Normalized(price) => Some(payment_months(price))
    _ => None
  }
}

///|
pub fn normalize_reason(r : NormalizeResult) -> String {
  match r {
    NormalizeResult::CannotNormalize(reason) => reason
    _ => ""
  }
}

///|
/// 月均价的可读写法，如 "USD 8.00/月"。
pub fn format_monthly(p : NormalizedPrice) -> String {
  let whole = p.monthly_cents / 100
  let frac = p.monthly_cents % 100
  let frac_str = if frac < 10 {
    "0" + frac.to_string()
  } else {
    frac.to_string()
  }
  currency_code(p.currency) + " " + whole.to_string() + "." + frac_str + "/月"
}

///|
/// 比较两档单价的月均价（同货币）：返回更便宜的月均价（分）；
/// 任一无法归一化或货币不同返回 -1（不做汇率换算）。
pub fn cheaper_monthly_cents(a : String, b : String) -> Int32 {
  match (normalize_price(a), normalize_price(b)) {
    (NormalizeResult::Normalized(pa), NormalizeResult::Normalized(pb)) =>
      match cheaper_monthly(pa, pb) {
        Some(c) => c.monthly_cents
        None => -1
      }
    _ => -1
  }
}

///|
/// 单档价格原文 → 月均价可读写法（如 "USD 8.00/月"）；
/// 无法归一化返回 ""。
pub fn format_monthly_of(s : String) -> String {
  match normalize_price(s) {
    NormalizeResult::Normalized(p) => format_monthly(p)
    _ => ""
  }
}

///|
/// 归一化单档价格原文。货币从符号或代码识别；¥ 同时是人民币与日元
/// 的符号，原文里没有 CNY/JPY 字样时无法区分，明确拒绝，不猜——
/// 工具记录走 normalize_tool_price，用记录的 currency 字段作准。
pub fn normalize_price(s : String) -> NormalizeResult {
  match precheck(s) {
    Some(r) => r
    None =>
      match detect_currency(s) {
        Ok(cur) => normalize_core(s, cur)
        Err(reason) => CannotNormalize(reason)
      }
  }
}

///|
/// 归一化单档价格原文，货币由调用方用代码指定
/// （"CNY"/"USD"/"EUR"/"GBP"/"JPY"/"INR"，其余记 Other）。
pub fn normalize_price_with_currency(
  s : String,
  code : String,
) -> NormalizeResult {
  match precheck(s) {
    Some(r) => r
    None => normalize_core(s, currency_from_code(code), allow_unmarked=true)
  }
}

///|
/// 归一化一条工具记录的付费价：货币以记录的 currency 字段为准
/// （人工核验时已按官网实测写死），价格原文走同一套解析与拒绝规则。
/// 未核验到的记录（paid_price 为空）直接拒绝，不编价格。
pub fn normalize_tool_price(t : ToolPricing) -> NormalizeResult {
  if t.paid_price == "" {
    CannotNormalize("未核验到：无价格可归一化")
  } else {
    normalize_price_with_currency(t.paid_price, t.currency)
  }
}

///|
/// 同一档位按月付与按年付的月均价之差，占按月价的整数百分比（四舍五入）。
/// 如 Basic $10/月 vs $8/月按年 → 20%。按月价 ≤ 0 时返回 0。
pub fn annual_saving_pct(
  monthly_cents : Int32,
  annual_monthly_cents : Int32,
) -> Int32 {
  saving_pct(monthly_cents.to_int64(), annual_monthly_cents.to_int64())
}

///|
fn saving_pct(baseline : Int64, candidate : Int64) -> Int32 {
  if baseline <= 0 || candidate < 0 || candidate >= baseline {
    0
  } else {
    (((baseline - candidate) * 100 + baseline / 2) / baseline).to_int()
  }
}

///|
/// 同货币下比较两档月均价，返回更便宜的那档；货币不同返回 None
/// （不做汇率换算）；月均价相等返回第一档。
pub fn cheaper_monthly(
  a : NormalizedPrice,
  b : NormalizedPrice,
) -> NormalizedPrice? {
  if !currency_eq(a.currency, b.currency) || a.per_seat != b.per_seat {
    None
  } else if a.monthly_cents <= b.monthly_cents {
    Some(a)
  } else {
    Some(b)
  }
}

///|
/// 口径对齐结论：Same = 价格口径一致；Different = 价格口径不同（reason 说明
/// 哪项不同）；CannotAlign = 无法判定（reason 说明哪一侧被拒绝，绝不猜）。
/// 判定标准：两侧都能归一化成功，且货币相同、月均价（整数分）相同、
/// 计费口径和年约月扣义务相同。年预付与否只通过月均价体现。
/// 同一档位按月付与按年付的月费率不同时判不同
/// （如 Midjourney Basic $10/月按月 vs $8/月按年），要比同一档位的
/// 不同付费周期用 annual_saving_pct。更细的计费单位（按次、按 token）
/// 都在按量拒绝里，根本进不了对齐。
pub enum AlignResult {
  Same
  Different(String)
  CannotAlign(String)
}

///|
/// 供 CLI 与黑盒测试用的公开读数（枚举构造子在包外只读，见 AGENTS.md）。
pub fn align_kind(r : AlignResult) -> String {
  match r {
    AlignResult::Same => "same"
    AlignResult::Different(_) => "different"
    AlignResult::CannotAlign(_) => "cannot_align"
  }
}

///|
pub fn align_reason(r : AlignResult) -> String {
  match r {
    AlignResult::Different(reason) => reason
    AlignResult::CannotAlign(reason) => reason
    AlignResult::Same => ""
  }
}

///|
/// 对齐两个价格字符串：比较价格口径，不证明套餐身份。任一侧无法归一化时直接拒绝
/// 判定并说明是哪一侧、为什么，绝不猜。
pub fn align_prices(a : String, b : String) -> AlignResult {
  for quote in [a, b] {
    if is_starting_quote(quote) || is_first_term_quote(quote) {
      return AlignResult::CannotAlign(
        "报价下限或首期价格不能作为固定订阅报价",
      )
    }
  }
  match (normalize_price(a), normalize_price(b)) {
    (NormalizeResult::Free, NormalizeResult::Free) => AlignResult::Same
    (NormalizeResult::Free, NormalizeResult::Normalized(_)) =>
      AlignResult::Different("一侧免费、一侧付费")
    (NormalizeResult::Normalized(_), NormalizeResult::Free) =>
      AlignResult::Different("一侧免费、一侧付费")
    (NormalizeResult::Normalized(pa), NormalizeResult::Normalized(pb)) =>
      if pa.currency is Currency::Other || pb.currency is Currency::Other {
        AlignResult::CannotAlign("至少一侧币种未明确，无法比较")
      } else if !currency_eq(pa.currency, pb.currency) {
        AlignResult::Different(
          "货币不同：\{currency_code(pa.currency)} 与 \{currency_code(pb.currency)}，不做汇率换算",
        )
      } else if (payment_months(pa) == 6) != (payment_months(pb) == 6) {
        AlignResult::Different("付款周期不同：一侧是半年扣款")
      } else if monthly_annual_commitment(pa) != monthly_annual_commitment(pb) {
        AlignResult::Different(
          "合约口径不同：一侧是年度承诺按月扣款",
        )
      } else if pa.monthly_cents != pb.monthly_cents {
        AlignResult::Different(
          "月均价不同：\{format_monthly(pa)} 与 \{format_monthly(pb)}",
        )
      } else if pa.per_seat != pb.per_seat {
        AlignResult::Different(
          "计费口径不同：一侧按席/按用户/按人计价，一侧不按人头计价",
        )
      } else {
        let (_, first_year) = subscription_cost(pa, 1)
        let (_, second_year) = subscription_cost(pb, 1)
        if first_year == second_year {
          AlignResult::Same
        } else {
          AlignResult::Different(
            "按原价计算全年金额分别为 \{first_year} 分与 \{second_year} 分",
          )
        }
      }
    (NormalizeResult::CannotNormalize(reason), _) =>
      AlignResult::CannotAlign("第一处价格无法归一化：" + reason)
    (_, NormalizeResult::CannotNormalize(reason)) =>
      AlignResult::CannotAlign("第二处价格无法归一化：" + reason)
  }
}

///|
let annual_prepayment_notes : Array[String] = [
  "minimum one-year paid upfront", "one-year paid upfront", "one year paid upfront",
  "paid one year upfront", "paid upfront for one year", "全年预付", "全年预收",
]

///|
/// 前置判定：返回 Some 表示结论已定（免费或明确拒绝），None 表示继续解析。
/// 顺序有讲究：多档/定制/按量先于免费——"免费版 + Pro $20/月"这种
/// 混写不能按免费算，也不能只取其中一个数，必须拒绝并让人拆分。
fn precheck(s : String) -> NormalizeResult? {
  let terms = billing_text(s)
  if s == "" {
    Some(CannotNormalize("空价格：无价格可归一化"))
  } else if terms
    .replace_all(old="；", new=";")
    .split(";")
    .drop(1)
    .any(note => !annual_prepayment_notes.contains(note.trim().to_owned())) ||
    s.contains("、") ||
    terms.contains(" or ") ||
    terms.contains("任选") {
    // 顿号 、 与英文 or 也是档位分隔符：真实记录里 36 条用 、分隔多档
    //（如 Power BI APV-0206）、2 条用 or（如 Nansen APV-0978），
    // 只取第一档会静默丢掉其余档位，必须拒绝。
    Some(CannotNormalize("多档套餐：请先指定档位再归一化"))
  } else if s.contains("定制") ||
    s.contains("联系销售") ||
    s.contains("询价") {
    Some(CannotNormalize("定制定价：无固定金额"))
  } else if s.contains("价待询") ||
    s.contains("价格待询") ||
    s.contains("价未公布") ||
    s.contains("金额待询") ||
    ["no fixed price", "price tbc", "price to be confirmed"].any(flag => {
      terms.contains(flag)
    }) {
    Some(CannotNormalize("价格待确认：无固定金额"))
  } else if s.contains("按量") ||
    s.contains("tokens") ||
    s.contains("token") ||
    s.contains("/次") ||
    s.contains("/1M") ||
    has_storage_meter(s) ||
    has_usage_meter(terms) {
    Some(CannotNormalize("按量计费：无固定月费"))
  } else if [
      "免费", "免费使用", "免费版", "免费套餐", "永久免费", "free",
      "free trial", "free plan", "free tier", "free forever", "forever free", "no charge",
    ].contains(billing_text(s)) {
    Some(Free)
  } else if s.contains("免费") && has_digit(s.to_array()) {
    Some(CannotNormalize("免费档与付费价混写：请拆分后归一化"))
  } else {
    None
  }
}

///|
fn has_storage_meter(raw : String) -> Bool {
  let text = " " + billing_text(raw)
  let units = ["kb", "kib", "mb", "mib", "gb", "gib", "tb", "tib"]
  for separator in ["/", " per ", "每"] {
    for denominator in text.split(separator).drop(1) {
      let unit = String::from_array(
        denominator
        .iter()
        .drop_while(c => {
          c.is_ascii_digit() || c.is_whitespace() || c == '.' || c == ','
        })
        .take_while(c => c.is_ascii_alphabetic())
        .to_array(),
      )
      if units.contains(unit) {
        return true
      }
    }
  }
  false
}

///|
fn has_usage_meter(text : String) -> Bool {
  has_period_unit(text, [
    "call", "calls", "request", "requests", "operation", "operations", "transaction",
    "transactions",
  ]) ||
  [
    "/api call", "/api request", " per api call", " per api request", "plus usage charges",
    "plus mandatory usage charges", "mandatory overages", "additional usage charges",
    "另计用量费", "另收用量费",
  ].any(marker => text.contains(marker))
}

///|
let price_codes : Array[String] = [
  "CAD", "AUD", "TWD", "HKD", "BRL", "CNY", "USD", "EUR", "GBP", "JPY", "INR", "SAR",
  "NZD", "SGD", "MXN",
]

///|
fn currency_amount_neighbor(ch : Char) -> Bool {
  ch.is_ascii_digit() || ['$', '€', '£', '¥', '₹'].contains(ch)
}

///|
fn currency_hints(
  s : String,
  bare_dollar~ : String = "USD",
  amount_bound~ : Bool = false,
) -> Array[String] {
  let chars = s.to_array()
  let hints : Array[String] = []
  for i in 0..<chars.length() {
    if i + 3 > chars.length() {
      break
    }
    if (i > 0 && chars[i - 1].is_ascii_alphabetic()) ||
      (i + 3 < chars.length() && chars[i + 3].is_ascii_alphabetic()) {
      continue
    }
    let code = String::from_array(chars[i:i + 3])
    if !price_codes.contains(code) || hints.contains(code) {
      continue
    }
    if amount_bound {
      // A code in prose such as "upload CAD" is not a currency amount.
      let mut left = i - 1
      let mut right = i + 3
      while left >= 0 && chars[left].is_whitespace() {
        left -= 1
      }
      while right < chars.length() && chars[right].is_whitespace() {
        right += 1
      }
      if !(left >= 0 && currency_amount_neighbor(chars[left])) &&
        !(right < chars.length() && currency_amount_neighbor(chars[right])) {
        continue
      }
    }
    hints.push(code)
  }
  for i, char in chars {
    if char != '$' {
      continue
    }
    let mut start = i
    while start > 0 && chars[start - 1].is_ascii_alphabetic() {
      start -= 1
    }
    let code = match String::from_array(chars[start:i]).to_upper() {
      "" => bare_dollar
      "US" | "USD" => "USD"
      "C" | "CA" | "CAD" => "CAD"
      "A" | "AU" | "AUD" => "AUD"
      "NT" | "TWD" => "TWD"
      "HK" | "HKD" => "HKD"
      "R" | "BRL" => "BRL"
      "NZ" | "NZD" => "NZD"
      "S" | "SG" | "SGD" => "SGD"
      "MX" | "MXN" => "MXN"
      _ => "unknown dollar currency"
    }
    if !hints.contains(code) {
      hints.push(code)
    }
  }
  for (mark, code) in [("€", "EUR"), ("£", "GBP"), ("₹", "INR")] {
    if s.contains(mark) && !hints.contains(code) {
      hints.push(code)
    }
  }
  hints
}

///|
/// A written code and a currency sign must describe the same currency.
fn detect_currency(s : String) -> Result[Currency, String] {
  let hints = currency_hints(s)
  if hints.length() > 1 ||
    (
      s.contains("¥") &&
      hints.length() == 1 &&
      hints[0] != "CNY" &&
      hints[0] != "JPY"
    ) {
    Err("币种标记冲突：请保留报价使用的单一币种")
  } else if hints.is_empty() {
    if s.contains("¥") {
      Err(
        "¥ 无法区分人民币与日元：请注明货币代码，或走工具记录的 currency 字段归一化",
      )
    } else {
      Err("未识别货币符号：价格里没有可识别的货币标记")
    }
  } else {
    Ok(currency_from_code(hints[0]))
  }
}

///|
fn currency_from_code(code : String) -> Currency {
  match code {
    "CNY" => Currency::CNY
    "USD" => Currency::USD
    "EUR" => Currency::EUR
    "GBP" => Currency::GBP
    "JPY" => Currency::JPY
    "INR" => Currency::INR
    _ => Currency::Other
  }
}

///|
/// 核心解析（precheck 已通过、货币已知）：校验单一金额，
/// 按计费周期折算月均价。金额为 0 即免费。
/// 周期判定：含 "/月"/"每月"/"按月"/"月付"/"/mo" 等按月标记 → 金额即月费；
/// 否则含 "/年"/"每年"/"按年"/"年付" 等按年标记 → 年总价 / 12；
/// 两者都没有 → 拒绝（不默认按月）。
/// "$8/月按年"含 "/月" 也含 "按年"：金额已是月费率，月均价即 $8，
/// billed_annually 记 true（按年付的月费率）。
fn normalize_core(
  s : String,
  cur : Currency,
  allow_unmarked~ : Bool = false,
) -> NormalizeResult {
  let terms = billing_text(s)
  if has_minimum_seat_purchase(s) || has_maximum_seat_purchase(terms) {
    return CannotNormalize(
      "报价有最低购席要求或席位上限，当前模型无法核算此类合同",
    )
  }
  if has_unpriced_obligation(terms) {
    return CannotNormalize(
      "报价还有未定的必付费用或基础订阅，无法核算首扣",
    )
  }
  if ["per active user", "per monthly active user", "/active user"].any(flag => {
      terms.contains(flag)
    }) ||
    has_period_unit(terms, [
      "device", "devices", "workspace", "workspaces", "team", "teams", "site", "sites",
      "project", "projects",
    ]) {
    return CannotNormalize("报价使用当前模型不支持的计价单位")
  }
  if has_multi_year_term(terms) {
    return CannotNormalize(
      "报价明确为多年合约，当前模型无法按一年或灵活月付核算",
    )
  }
  let semiannual = has_semiannual_payment(terms)
  let amount_text = without_semiannual_markers(s)
  if has_unsupported_billing(amount_text) {
    return CannotNormalize(
      "不支持该付款周期：请核对明确的订阅扣款周期",
    )
  }
  let cents = parse_amount_cents(amount_text.to_array(), allow_unmarked~)
  if cents < 0 {
    return CannotNormalize(
      "无金额数字或无法确认单一有效金额：请仅保留该档的明确价格",
    )
  }
  if has_negated_cadence(terms) ||
    (
      semiannual &&
      [
        "不按半年", "不支持半年", "不支持按半年", "并非半年",
        "并非按半年", "不是半年", "不是按半年", "不每半年", "不每六个月",
        "无需按半年", "无须按半年", "无需每半年", "无须每半年",
        "不必按半年", "无需每六个月", "未采用每半年", "不需要每半年",
      ].any(flag => terms.contains(flag))
    ) ||
    (
      semiannual &&
      semiannual_markers.any(marker => terms.contains("not " + marker))
    ) {
    return CannotNormalize(
      "付款周期不明确：报价否定了所列扣款周期",
    )
  }
  let rate_terms = without_denied_commitment(billing_text(amount_text))
  let monthly = is_monthly_period(rate_terms)
  let annual_term = has_annual_term(rate_terms)
  let monthly_payment = has_monthly_payment(rate_terms)
  let annual_payment = has_annual_payment(rate_terms)
  let annual_hint = annual_term ||
    annual_payment ||
    is_yearly_period(rate_terms)
  let yearly_rate = has_yearly_rate(rate_terms)
  if (monthly && (yearly_rate || (monthly_payment && annual_payment))) ||
    (
      semiannual &&
      (monthly_payment || annual_hint || (monthly && terms.contains("/半年")))
    ) ||
    has_joined_payment_cycles(rate_terms) {
    return CannotNormalize(
      "计费周期冲突：请区分金额对应周期和实际付款周期",
    )
  }
  if (monthly && annual_hint && !monthly_payment && !annual_payment) ||
    (!monthly && annual_term && !yearly_rate && !annual_payment) {
    return CannotNormalize(
      "付款周期不明确：有年度合约或费率提示，请注明按月扣款或全年预付",
    )
  }
  let headcount_unit = has_period_unit(rate_terms, [
      "seat", "seats", "user", "users", "member", "members", "person", "people",
      "license", "licenses",
    ]) ||
    rate_terms.contains("/席") ||
    rate_terms.contains("/用户") ||
    rate_terms.contains("/人")
  let account_unit = has_period_unit(rate_terms, ["account", "accounts"]) ||
    rate_terms.contains("/账户") ||
    rate_terms.contains("每账户")
  if headcount_unit && account_unit {
    return CannotNormalize(
      "计费单位冲突：请区分整包和按人头计费",
    )
  }
  if cents == 0 {
    return Free
  }
  let yearly = annual_hint && !monthly_payment
  let mut monthly_cents = 0
  if monthly {
    monthly_cents = cents
  } else if yearly {
    monthly_cents = cents / 12 + (if cents % 12 >= 6 { 1 } else { 0 })
  } else if semiannual {
    monthly_cents = cents / 6 + (if cents % 6 >= 3 { 1 } else { 0 })
  } else {
    return CannotNormalize(
      "未注明计费周期：无法判断是按月还是按年",
    )
  }
  let per_seat = headcount_unit ||
    (
      !account_unit &&
      (
        s.contains("席") ||
        s.contains("用户") ||
        s.contains("seat") ||
        s.contains("Seat")
      )
    )
  Normalized(NormalizedPrice::{
    currency: cur,
    monthly_cents,
    per_seat,
    billed_annually: yearly,
    original: s,
  })
}

///|
fn has_minimum_seat_purchase(raw : String) -> Bool {
  let text = billing_text(raw)
  if text.contains("minimum of ") &&
    has_period_unit(text, ["seat", "seats", "user", "users"]) {
    return true
  }
  if [
      "seat minimum", "seats minimum", "user minimum", "users minimum", "席起购",
      "人起购", "起购席位", "最低购席",
    ]
    .iter()
    .any(marker => text.contains(marker)) {
    return true
  }
  for
    marker in [
      "minimum ", "buy at least ", "purchase at least ", "最少", "至少购买",
      "最低",
    ] {
    for tail in text.split(marker).drop(1) {
      let clause = String::from_array(
        tail
        .iter()
        .take_while(ch => !",.;)），。；".contains_char(ch))
        .to_array(),
      )
      if [" seat", " user", " member", " license", "席", "用户", "人"]
        .iter()
        .any(unit => clause.contains(unit)) {
        return true
      }
    }
  }
  false
}

///|
fn has_maximum_seat_purchase(terms : String) -> Bool {
  [
    "up to ", "no more than ", "maximum ", "capped at ", "最多", "最高", "限购",
  ].any(marker => {
    terms
    .split(marker)
    .drop(1)
    .any(tail => {
      let clause = String::from_array(
        tail
        .iter()
        .take_while(c => !",.;)），。；".contains_char(c))
        .to_array(),
      )
      [" seat", " user", " member", " license", "席", "用户"].any(unit => {
        clause.contains(unit)
      })
    })
  })
}

///|
fn has_unpriced_obligation(terms : String) -> Bool {
  let supplemental = [
    "required", "mandatory", "must pay", "additional", "plus a", "另收", "必付",
    "需另付", "需付", "compulsory", "另需购买",
  ].any(flag => terms.contains(flag))
  let separate_fee = [
    " setup fee", " installation fee", " onboarding fee", " processing fee", " refundable deposit",
    "service fee", "hardware rental", "support contract", "onboarding charge", "开通费",
    "开户费", "安装费", "服务费", "押金", "客服服务",
  ].any(fee => terms.contains(fee))
  let included = [
    "including all mandatory fees", "all fees included", "已含服务费", "含全部费用",
  ].any(flag => terms.contains(flag))
  (supplemental && separate_fee && !included) ||
  [
    "when bundled with a paid", "requires a paid base", "requires a separate paid",
    "需另购基础", "需另订阅",
  ].any(flag => terms.contains(flag))
}

///|
fn has_unsupported_billing_word(text : String) -> Bool {
  let chars = text.to_array()
  let mut i = 0
  let mut previous = ""
  while i < chars.length() {
    let char = chars[i]
    if !char.is_ascii_alphabetic() {
      if !char.is_whitespace() && char != '-' {
        previous = ""
      }
      i += 1
      continue
    }
    let start = i
    while i < chars.length() && chars[i].is_ascii_alphabetic() {
      i += 1
    }
    let word = String::from_array(chars[start:i])
    if word == "quarterly" ||
      word == "semiannual" ||
      word == "semiannually" ||
      word == "bimonthly" ||
      word == "semimonthly" ||
      word == "biweekly" ||
      ["installment", "installments", "instalment", "instalments"].contains(
        word,
      ) ||
      (previous == "semi" && (word == "annual" || word == "annually")) ||
      ((previous == "semi" || previous == "bi") && word == "monthly") ||
      (previous == "bi" && word == "weekly") {
      return true
    }
    previous = word
  }
  false
}

///|
let payment_verbs : Array[String] = [
  "billed", "charged", "paid", "invoiced", "payable",
]

///|
let monthly_payment_phrases : Array[String] = [
  "monthly", "every month", "once a month", "every one month", "once every month",
]

///|
let annual_payment_phrases : Array[String] = [
  "annually", "yearly", "every year", "once a year", "every one year", "every twelve months",
  "once every twelve months",
]

///|
fn payment_clauses(text : String, prefix~ : String = "") -> Iter[StringView] {
  let padded = " " + text
  payment_verbs
  .iter()
  .flat_map(verb => padded.split(" " + prefix + verb + " ").drop(1))
}

///|
fn begins_payment_clause(clause : StringView, periods : Array[String]) -> Bool {
  periods
  .iter()
  .any(period => {
    match clause.strip_prefix(period) {
      Some(rest) =>
        !rest.iter().next().map(c => c.is_ascii_alphabetic()).unwrap_or(false)
      None => false
    }
  })
}

///|
fn positive_payment_clause(clause : StringView) -> StringView {
  match clause.strip_prefix("in advance ") {
    Some(rest) => rest
    None => clause.strip_prefix("upfront ").unwrap_or(clause)
  }
}

///|
fn has_negated_cadence(text : String) -> Bool {
  payment_clauses(text, prefix="not ").any(raw => {
    let clause = positive_payment_clause(raw)
    begins_payment_clause(clause, monthly_payment_phrases) ||
    begins_payment_clause(clause, annual_payment_phrases) ||
    begins_payment_clause(clause, semiannual_markers)
  })
}

///|
fn has_joined_payment_cycles(text : String) -> Bool {
  payment_clauses(text).any(raw => {
    let clause = positive_payment_clause(raw)
    guard clause.split_once(" and ") is Some((a, b)) else { return false }
    (
      begins_payment_clause(a, monthly_payment_phrases) &&
      begins_payment_clause(b, annual_payment_phrases)
    ) ||
    (
      begins_payment_clause(a, annual_payment_phrases) &&
      begins_payment_clause(b, monthly_payment_phrases)
    )
  })
}

///|
let semiannual_markers : Array[String] = [
  "分两次等额扣款，每半年一次", "每半年实际收款一次", "每半年统一扣款",
  "每半年扣款", "按半年扣款", "半年扣一次", "半年实际扣一次",
  "每半年自动付款", "按6个月一个账期付款", "按六个月一个账期付款",
  "一年扣两次", "半年一次结算", "每半年付一次", "每半年支付",
  "每六个月扣款", "每六个月支付", "每六个月付费", "每6个月扣款",
  "每 6 个月扣款", "预付半年", "按半年预付", "半年一付", "split into two equal semiannual payments",
  "billed every six months", "charged once every six months", "charged every six months",
  "paid every six months", "billed every 6 months", "paid twice a year", "paid half-yearly",
  "collected at six-month intervals", "billed twice annually", "paid semiannually",
  "paid semi-annually", "per six months", "/six months", "per 6 months", "/6 months",
  "/半年",
]

///|
fn has_semiannual_payment(terms : String) -> Bool {
  semiannual_markers.any(marker => terms.contains(marker))
}

///|
fn without_semiannual_markers(raw : String) -> String {
  semiannual_markers.fold(init=billing_text(raw), (text, marker) => {
    text.replace_all(old=marker, new=" ")
  })
}

///|
fn has_unsupported_billing(s : String) -> Bool {
  let text = billing_text(s)
  if has_unsupported_billing_word(text) ||
    has_period_unit(text, [
      "hour", "hours", "hr", "hrs", "day", "days", "week", "weeks", "wk", "wks",
    ]) {
    return true
  }
  if payment_clauses(text).any(raw => {
      let clause = positive_payment_clause(raw)
      begins_payment_clause(clause, [
        "every hour", "every day", "every week", "every other week", "every two weeks",
        "twice a year", "twice a month", "twice monthly", "twice yearly", "every half year",
        "weekly", "daily", "hourly",
      ]) ||
      (
        (clause.has_prefix("every ") || clause.has_prefix("once every ")) &&
        !begins_payment_clause(clause, monthly_payment_phrases) &&
        !begins_payment_clause(clause, annual_payment_phrases)
      )
    }) {
    return true
  }
  [
    "one-time fee", "one time fee", "four-week cycle", "four week cycle", "一次性费用",
    "every quarter", "per quarter", "/quarter", "/three months", "per three months",
    "every three months", "/3 months", "per 3 months", "every 3 months", "季付",
    "季度付", "按季计费", "按季度计费", "/季度", "每季扣款", "每季度扣款",
    "每季支付", "每季度支付", "每三个月扣款", "每3个月扣款",
    "/三个月", "/3个月", "半年付", "半年计费", "每半年扣款", "每半年支付",
    "/半年", "billed weekly", "charged weekly", "paid weekly", "weekly billing",
    "billed daily", "charged daily", "paid daily", "daily billing", "周付", "日付",
    "每周扣款", "每周支付", "每日扣款", "每日支付", "每天扣款",
    "每天支付", "每两周扣款", "每两周支付", "billed hourly", "charged hourly",
    "paid hourly", "hourly billing", "/小时", "按小时计费", "按小时收费",
    "每小时扣款", "每小时支付", "每小时付款",
  ]
  .iter()
  .any(marker => text.contains(marker))
}

///|
fn billing_text(raw : String) -> String {
  let text = StringBuilder::StringBuilder(capacity=raw.length())
  let mut pending_space = false
  for char in raw.to_lower() {
    if char.is_whitespace() {
      pending_space = !text.is_empty()
    } else {
      if pending_space {
        text.write_char(' ')
        pending_space = false
      }
      text.write_char(char)
    }
  }
  text.to_string()
}

///|
fn has_monthly_payment(s : String) -> Bool {
  s.contains("按月") ||
  s.contains("月付") ||
  s.contains("每月扣款") ||
  s.contains("每月支付") ||
  payment_clauses(s).any(clause => {
    begins_payment_clause(
      positive_payment_clause(clause),
      monthly_payment_phrases,
    )
  }) ||
  s.contains("monthly billing")
}

///|
fn is_monthly_period(s : String) -> Bool {
  s.contains("/月") ||
  s.contains("每月") ||
  has_monthly_payment(s) ||
  has_period_unit(s, ["mo", "mos", "month", "months"]) ||
  (
    !has_yearly_rate(s) &&
    (
      s.has_prefix("monthly ") ||
      s.trim_end(chars=" )）.。").has_suffix(" monthly")
    )
  )
}

///|
fn has_yearly_rate(s : String) -> Bool {
  s.contains("/年") ||
  s.contains("每年") ||
  has_period_unit(s, ["yr", "yrs", "year", "years"])
}

///|
fn has_period_unit(text : String, units : Array[String]) -> Bool {
  for separator in ["/", " per "] {
    for tail in text.split(separator).drop(1) {
      let word = String::from_array(
        tail
        .trim_start()
        .iter()
        .take_while(c => c.is_ascii_alphabetic())
        .to_array(),
      )
      if units.contains(word) {
        return true
      }
    }
  }
  false
}

///|
fn is_yearly_period(s : String) -> Bool {
  has_yearly_rate(s) ||
  s.contains("按年") ||
  s.contains("年付") ||
  s.contains("年缴") ||
  s.contains("yearly") ||
  s.contains("annual")
}

///|
fn has_multi_year_term(text : String) -> Bool {
  if [
      "两年合约", "两年合同", "两年承诺", "三年合约", "三年合同",
      "三年承诺", "多年合约", "多年合同", "多年承诺", "24个月承诺",
      "36个月承诺",
    ].any(marker => text.contains(marker)) {
    return true
  }
  let words = text.replace_all(old="-", new=" ").split(" ").to_array()
  for i in 0..<(words.length() - 2) {
    if ["year", "years"].contains(words[i + 1].to_owned()) &&
      ["commitment", "contract", "term", "subscription"].contains(
        words[i + 2].trim_end(chars="),.;").to_owned(),
      ) {
      let length = words[i].to_owned()
      if [
          "two", "three", "four", "five", "multi", "six", "seven", "eight", "nine",
          "ten",
        ].contains(length) ||
        (has_digit(length.to_array()) && length != "1" && length != "01") {
        return true
      }
    }
  }
  false
}

///|
fn has_annual_term(text : String) -> Bool {
  [
    "annual contract", "annual commitment", "annual plan", "annual subscription",
    "yearly contract", "yearly commitment", "yearly plan", "yearly subscription",
    "年度合约", "年度合同", "年度承诺", "年度订阅", "年度套餐",
    "按年签约", "按年承诺",
  ]
  .iter()
  .any(hint => text.contains(hint))
}

///|
fn has_annual_payment(text : String) -> Bool {
  text.trim_end(chars=" )）.。").has_suffix("按年") ||
  payment_clauses(text).any(clause => {
    begins_payment_clause(
      positive_payment_clause(clause),
      annual_payment_phrases,
    )
  }) ||
  [
    "按年计费", "按年扣款", "按年付款", "按年支付", "年付", "年缴",
    "全年预付", "全年预收", "upfront payment for the full year", "one-year prepaid",
    "annual billing", "yearly billing", "annual prepaid", "annual, prepaid", "annual paid upfront",
    "annual, paid upfront", "annual payment", "yearly payment",
  ]
  .iter()
  .any(hint => text.contains(hint)) ||
  (annual_prepayment_notes + ["prepaid for one year", "one year prepaid"])
  .iter()
  .any(hint => text.contains(hint) && !text.contains("not " + hint))
}

///|
fn without_denied_commitment(text : String) -> String {
  [
    "no annual contract", "no annual commitment", "annual commitment not required",
    "annual contract not required",
  ].fold(init=text, (terms, flag) => terms.replace_all(old=flag, new=" "))
}

///|
// The cash flow is monthly, but the seats are committed for a year.
fn payment_months(price : NormalizedPrice) -> Int32 {
  if price.billed_annually {
    12
  } else if has_semiannual_payment(billing_text(price.original)) {
    6
  } else {
    1
  }
}

///|
fn monthly_annual_commitment(price : NormalizedPrice) -> Bool {
  let text = without_denied_commitment(billing_text(price.original))
  payment_months(price) == 1 &&
  has_monthly_payment(text) &&
  (is_yearly_period(text) || has_annual_term(text))
}

///|
fn has_digit(chars : Array[Char]) -> Bool {
  for i in 0..<chars.length() {
    if chars[i].is_ascii_digit() {
      return true
    }
  }
  false
}

///|
/// 仅接受一个数字片段；额外数字可能是另一档价格、试用期或优惠。
// ponytail: 有多个数字的文本请先提取单档原价，避免猜测哪个数字是金额。
fn parse_amount_cents(
  chars : Array[Char],
  allow_unmarked~ : Bool = false,
) -> Int32 {
  let n = chars.length()
  let mut i = 0
  while i < n && !chars[i].is_ascii_digit() {
    i = i + 1
  }
  if i == n || (i > 0 && chars[i - 1] == '.') {
    return -1
  }
  // The sign may be before a symbol, before a currency code or next to the amount.
  let mut prefix = i
  let mut currency_prefix = false
  while prefix > 0 {
    prefix -= 1
    match chars[prefix] {
      '-' | '−' | '－' => return -1
      '$' | '€' | '£' | '¥' | '₹' => {
        currency_prefix = true
        while prefix > 0 && chars[prefix - 1].is_ascii_alphabetic() {
          prefix -= 1
        }
      }
      c if c.is_whitespace() => continue
      _ =>
        if prefix >= 2 &&
          (prefix == 2 || !chars[prefix - 3].is_ascii_alphabetic()) &&
          price_codes.contains(
            String::from_array(chars[prefix - 2:prefix + 1]).to_upper(),
          ) {
          currency_prefix = true
          prefix -= 2
        } else {
          prefix += 1
          break
        }
    }
  }
  let mut whole = 0
  let mut group = 0
  let mut grouped = false
  while i < n {
    let ch = chars[i]
    if ch.is_ascii_digit() {
      whole = whole * 10 + digit_value(ch)
      if whole > 21474836 {
        return -1
      }
      group = group + 1
    } else if ch == ',' && i + 1 < n && chars[i + 1].is_ascii_digit() {
      if (grouped && group != 3) || (!grouped && (group < 1 || group > 3)) {
        return -1
      }
      grouped = true
      group = 0
    } else {
      break
    }
    i = i + 1
  }
  if grouped && group != 3 {
    return -1
  }
  let mut fraction = 0
  if i + 1 < n && chars[i] == '.' && chars[i + 1].is_ascii_digit() {
    i = i + 1
    fraction = digit_value(chars[i]) * 10
    i = i + 1
    if i < n && chars[i].is_ascii_digit() {
      fraction = fraction + digit_value(chars[i])
      i = i + 1
    }
    if i < n && chars[i].is_ascii_digit() {
      if digit_value(chars[i]) >= 5 {
        fraction = fraction + 1
      }
      while i < n && chars[i].is_ascii_digit() {
        i = i + 1
      }
    }
  }
  let amount_end = i
  while i < n && chars[i].is_whitespace() {
    i += 1
  }
  let mut word_end = i
  while word_end < n && chars[word_end].is_ascii_alphabetic() {
    word_end += 1
  }
  let suffix = String::from_array(chars[i:word_end])
  let currency_suffix = price_codes.contains(suffix.to_upper()) ||
    (i < n && ['$', '€', '£', '¥', '₹'].contains(chars[i]))
  if !currency_prefix && !currency_suffix && !(allow_unmarked && prefix == 0) {
    return -1
  }
  if i < n &&
    ['%', '％', '‰', '¢', '+', '千', '万', '萬', '亿', '億'].contains(
      chars[i],
    ) {
    return -1
  }
  let unit = suffix.to_lower()
  if ["k", "m", "b", "bn", "t", "thousand", "million", "billion", "trillion"].contains(
      unit,
    ) ||
    (
      i == amount_end &&
      !currency_suffix &&
      (unit.has_prefix("k") || unit.has_prefix("m"))
    ) {
    return -1
  }
  while i < n {
    if chars[i].is_ascii_digit() {
      return -1
    }
    i = i + 1
  }
  let cents = whole * 100
  if fraction > 2147483647 - cents {
    -1
  } else {
    cents + fraction
  }
}

///|
pub(all) struct BudgetComparison {
  currency : String
  seats : Int32
  first_charge_a : Int64
  first_charge_b : Int64
  year_a : Int64
  year_b : Int64
}

///|
/// 两个明确订阅报价的预算。先用同一解析器验证币种和计费单位，
/// 年总价直接用原始金额，不从四舍五入的月均反推。
pub fn compare_budget(
  a : String,
  b : String,
  seats : Int32,
) -> Result[BudgetComparison, String] {
  compare_subscription(a, b, seats, false)
}

///|
/// 比较同一套餐的标准历史报价。套餐身份由来源确认。
pub fn compare_repricing(
  a : String,
  b : String,
  seats : Int32,
) -> Result[BudgetComparison, String] {
  for quote in [a, b] {
    let text = quote.to_lower()
    for
      flag in [
        "促销", "优惠", "折扣", "首月", "首年", "试用", "限时", "特价",
        "promo", "discount", "introductory", "trial", "coupon", "first month", "first year",
        "%",
      ] {
      if text.contains(flag) {
        return Err(
          "调价对比仅使用同一套餐的标准报价，请核实促销条件",
        )
      }
    }
  }
  compare_subscription(a, b, seats, true)
}

///|
fn is_starting_quote(quote : String) -> Bool {
  let text = billing_text(quote)
  text.has_suffix("起") ||
  text.has_suffix("+") ||
  [
    "起价", "起步", "起（", "起(", "起/月", "起/年", "starting at", "starts at",
    "from ", " and up", "at least", "+/", "+ per ", "≥", ">=",
  ]
  .iter()
  .any(flag => text.contains(flag))
}

///|
let first_term_markers : Array[String] = [
  "首月", "首年", "首期", "试用", "first month", "first year", "introductory",
  "trial", "for the first ", "for first ", "during the first ", "仅前半年", "后续另议",
  "renewal at market rate", "for six months", "for 6 months",
]

///|
fn is_first_term_quote(quote : String) -> Bool {
  let text = billing_text(quote)
  first_term_markers.iter().any(marker => text.contains(marker))
}

///|
fn compare_subscription(
  a : String,
  b : String,
  seats : Int32,
  same_cycle : Bool,
) -> Result[BudgetComparison, String] {
  if seats <= 0 || seats > 10000 {
    return Err("席位数须为 1 至 10000")
  }
  for quote in [a, b] {
    let text = quote.trim().to_owned().to_lower()
    if is_starting_quote(quote) {
      return Err("报价只给出下限，无法核算固定订阅成本")
    }
    if is_first_term_quote(quote) {
      return Err("报价仅适用于首期或试用，无法核算全年成本")
    }
    if text.contains("或") || text.contains(" or ") {
      return Err("报价列有备选金额或付款条件，请先选定一种")
    }
  }
  match (normalize_price(a), normalize_price(b)) {
    (Normalized(pa), Normalized(pb)) => {
      if !currency_eq(pa.currency, pb.currency) {
        return Err("币种不同或未明确，无法计算预算差")
      }
      if pa.per_seat != pb.per_seat {
        return Err("计费单位不同，无法计算预算差")
      }
      if same_cycle && payment_months(pa) != payment_months(pb) {
        return Err(
          "付款周期不同，调价须使用相同扣款周期的报价",
        )
      }
      if same_cycle &&
        monthly_annual_commitment(pa) != monthly_annual_commitment(pb) {
        return Err(
          "合约口径不同，调价须使用同样的年度承诺条件",
        )
      }
      if !pa.per_seat && seats != 1 {
        return Err(
          "两项均为整包价格，席位数请填 1；无法从报价推断整包人数上限",
        )
      }
      let (first_charge_a, year_a) = subscription_cost(pa, seats)
      let (first_charge_b, year_b) = subscription_cost(pb, seats)
      Ok({
        currency: currency_code(pa.currency),
        seats,
        first_charge_a,
        first_charge_b,
        year_a,
        year_b,
      })
    }
    (CannotNormalize(reason), _) => Err("报价 A：" + reason)
    (_, CannotNormalize(reason)) => Err("报价 B：" + reason)
    _ => Err("预算对比仅适用于两项明确的付费订阅")
  }
}

///|
fn subscription_cost(price : NormalizedPrice, seats : Int32) -> (Int64, Int64) {
  let rate_text = without_semiannual_markers(price.original)
  let amount = parse_amount_cents(rate_text.to_array()).to_int64() *
    seats.to_int64()
  let months = payment_months(price).to_int64()
  let first = if is_monthly_period(billing_text(rate_text)) {
    amount * months
  } else {
    amount
  }
  (first, first * (12L / months))
}
