///|
fn main {
  let result = try! @validation.assess(
    @pricing.all_tools(),
    min_records=1200,
    min_verified_percent=65,
  )
  println(
    "total=\{result.total}, verified=\{result.verified}, partial=\{result.partial}, unverified=\{result.unverified}",
  )
  println(
    "missing_records=\{result.missing_records}, missing_verified=\{result.missing_verified}",
  )
  println("issues=\{result.issues.length()}, ready=\{result.ready}")
}
