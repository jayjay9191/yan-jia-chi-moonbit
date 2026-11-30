///|
test "verification threshold uses exact ratios at the inclusive boundary" {
  let all = @pricing.all_tools()
  let verified = all.filter(tool => {
    @pricing.status_text(tool.status) == "已核验"
  })
  let unchecked = all.filter(tool => {
    @pricing.status_text(tool.status) != "已核验"
  })
  let sample = verified[:13].to_owned()
  sample.append(unchecked[:7])
  assert_true(assess(sample, min_records=20, min_verified_percent=65).ready)
  assert_false(assess(sample, min_records=20, min_verified_percent=66).ready)
  assert_false(assess(sample, min_records=21, min_verified_percent=65).ready)
}

///|
test "duplicate rows and invalid acceptance thresholds are rejected" {
  let first = @pricing.all_tools()[0]
  let duplicate = assess([first, first], min_records=2, min_verified_percent=0)
  assert_false(duplicate.ready)
  assert_true(duplicate.issues.length() >= 2)
  assert_true(
    (Ok(assess([], min_records=0, min_verified_percent=101)) catch {
      e => Err(e)
    })
    is Err(_),
  )
  assert_false(assess([], min_records=0, min_verified_percent=0).ready)
}
