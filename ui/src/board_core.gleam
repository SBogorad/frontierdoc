//// v54: автономный движок маршрутов board-core (Rust/WASM).
//// Слой I не трогается: модуль используется только для проектирования и
//// моделирования маршрутов, а не для финального контроля документов.

@external(javascript, "./board_core_ffi.mjs", "init_board_core")
pub fn init_board_core(on_done: fn(String) -> Nil) -> Nil

@external(javascript, "./board_core_ffi.mjs", "validate_bpmn")
pub fn validate_bpmn(model_json: String, on_done: fn(String) -> Nil) -> Nil

@external(javascript, "./board_core_ffi.mjs", "run_bpmn")
pub fn run_bpmn(model_json: String, on_done: fn(String) -> Nil) -> Nil

@external(javascript, "./board_core_ffi.mjs", "simulate_bpmn_seed_string")
pub fn simulate_bpmn_seed_string(
  model_json: String,
  seed: String,
  runs: Int,
  on_done: fn(String) -> Nil,
) -> Nil

@external(javascript, "./board_core_ffi.mjs", "export_bpmn_xml")
pub fn export_bpmn_xml(
  model_json: String,
  file_name: String,
  on_done: fn(String) -> Nil,
) -> Nil

@external(javascript, "./board_core_ffi.mjs", "import_bpmn_xml")
pub fn import_bpmn_xml(on_done: fn(String) -> Nil) -> Nil
