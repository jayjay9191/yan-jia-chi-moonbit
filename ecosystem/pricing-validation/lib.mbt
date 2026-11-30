///|
#derive(Debug)
pub suberror AssessmentError {
  InvalidThreshold(String)
}

///|
pub(all) struct Assessment {
  total : Int32
  verified : Int32
  partial : Int32
  unverified : Int32
  missing_records : Int32
  missing_verified : Int32
  issues : Array[String]
  ready : Bool
}

///|
/// Checks data integrity and computes the shortfall against the desired size
/// and verified proportion. Partial observations are excluded from the numerator.
pub fn assess(
  data : Array[@pricing.ToolPricing],
  min_records~ : Int32,
  min_verified_percent~ : Int32,
) -> Assessment raise AssessmentError {
  if min_records < 0 || min_verified_percent < 0 || min_verified_percent > 100 {
    raise InvalidThreshold(
      "record target must be nonnegative and percent must be 0 through 100",
    )
  }
  let total = data.length()
  let verified = @pricing.verified_count(data)
  let partial = @pricing.partial_count(data)
  let unverified = @pricing.unverified_count(data)
  let target_total = if min_records > total { min_records } else { total }
  let needed = ((
    target_total.to_int64() * min_verified_percent.to_int64() + 99L
  ) /
  100L).to_int()
  let missing_records = target_total - total
  let missing_verified = if needed > verified { needed - verified } else { 0 }
  let issues = @pricing.validate_tools(data)
  {
    total,
    verified,
    partial,
    unverified,
    missing_records,
    missing_verified,
    issues,
    ready: total > 0 &&
    missing_records == 0 &&
    missing_verified == 0 &&
    issues.is_empty(),
  }
}
