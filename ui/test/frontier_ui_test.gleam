import gleam/string
import gleeunit
import gleeunit/should
import routes

pub fn main() {
  gleeunit.main()
}

/// Значения по умолчанию экрана «Маршруты» пригодны для локального прогона.
pub fn route_defaults_are_usable_test() {
  should.equal(
    routes.validate_seed(routes.default_seed),
    Ok(routes.default_seed),
  )
  should.equal(routes.parse_runs(routes.default_runs), Ok(100))
  should.be_true(string.contains(routes.demo_model_json, "slaTargetMs"))
  should.be_true(string.contains(routes.demo_model_json, "Согласующий"))
}
