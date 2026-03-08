## test_tick_system.gd
## GUT unit tests for TickSystem.
##
## Run via: GUT panel in editor, or `godot --headless -s addons/gut/gut_cmdln.gd`
## Requires: GUT addon installed at addons/gut/
##
## Covers:
##   - register / deregister lifecycle
##   - is_registered / get_registered_ids queries
##   - dispatch calls handlers with correct (tick, delta) args
##   - dispatch calls multiple handlers in registration order
##   - duplicate registration is silently skipped (no crash)
##   - deregistering an unknown id is silently skipped (no crash)
extends GutTest

# ─────────────────────────────────────────────────────────────────────────────
#  SETUP / TEARDOWN
# ─────────────────────────────────────────────────────────────────────────────

var _sut : TickSystem  # System Under Test

func before_each() -> void:
	_sut = TickSystem.new()
	_sut.name = "TickSystem_Test"
	add_child(_sut)

func after_each() -> void:
	_sut.queue_free()
	_sut = null

# ─────────────────────────────────────────────────────────────────────────────
#  REGISTRATION TESTS
# ─────────────────────────────────────────────────────────────────────────────

func test_register_makes_system_discoverable() -> void:
	_sut.register("alpha", _noop_handler)
	assert_true(_sut.is_registered("alpha"),
		"is_registered() should return true after register()")

func test_unregistered_system_returns_false() -> void:
	assert_false(_sut.is_registered("ghost"),
		"Unknown system ID should return false")

func test_deregister_removes_handler() -> void:
	_sut.register("beta", _noop_handler)
	_sut.deregister("beta")
	assert_false(_sut.is_registered("beta"),
		"is_registered() should return false after deregister()")

func test_deregister_unknown_id_does_not_crash() -> void:
	# Should log a warning internally but not throw
	_sut.deregister("nonexistent_system")
	pass_test("deregister of unknown id should not crash")

func test_duplicate_register_is_silently_skipped() -> void:
	_sut.register("gamma", _noop_handler)
	_sut.register("gamma", _noop_handler)  # Second call should warn, not add
	var ids := _sut.get_registered_ids()
	assert_eq(ids.size(), 1,
		"Duplicate register should not add a second entry")

func test_get_registered_ids_returns_all_registered() -> void:
	_sut.register("sys_a", _noop_handler)
	_sut.register("sys_b", _noop_handler)
	_sut.register("sys_c", _noop_handler)
	var ids := _sut.get_registered_ids()
	assert_eq(ids.size(), 3, "Should return 3 registered IDs")
	assert_true("sys_a" in ids, "IDs should contain sys_a")
	assert_true("sys_b" in ids, "IDs should contain sys_b")
	assert_true("sys_c" in ids, "IDs should contain sys_c")

func test_get_registered_ids_empty_when_none_registered() -> void:
	var ids := _sut.get_registered_ids()
	assert_eq(ids.size(), 0, "No systems registered — IDs list should be empty")

# ─────────────────────────────────────────────────────────────────────────────
#  DISPATCH TESTS
# ─────────────────────────────────────────────────────────────────────────────

var _last_tick_number : int   = -1
var _last_delta       : float = -1.0

func _capture_handler(tick_number: int, delta: float) -> void:
	_last_tick_number = tick_number
	_last_delta       = delta

func test_dispatch_passes_correct_tick_number() -> void:
	_sut.register("capture", _capture_handler)
	_sut.dispatch(42, 0.05)
	assert_eq(_last_tick_number, 42,
		"Handler should receive the exact tick number passed to dispatch()")

func test_dispatch_passes_correct_delta() -> void:
	_sut.register("capture_delta", _capture_handler)
	_sut.dispatch(1, 0.05)
	assert_almost_eq(_last_delta, 0.05, 0.0001,
		"Handler should receive the exact delta passed to dispatch()")

func test_dispatch_does_not_call_handler_when_none_registered() -> void:
	_sut.dispatch(1, 0.05)  # Should not crash with zero handlers
	pass_test("dispatch with no handlers should not crash")

func test_dispatch_does_not_call_deregistered_handler() -> void:
	_sut.register("temp", _capture_handler)
	_sut.deregister("temp")
	_last_tick_number = -99  # Sentinel — should stay -99
	_sut.dispatch(7, 0.05)
	assert_eq(_last_tick_number, -99,
		"Deregistered handler must not be called by dispatch()")

# ─────────────────────────────────────────────────────────────────────────────
#  ORDERING TEST
## Verifies handlers are called in the order they were registered.
# ─────────────────────────────────────────────────────────────────────────────

var _call_order : Array[String] = []

func _order_handler_a(_t: int, _d: float) -> void: _call_order.append("a")
func _order_handler_b(_t: int, _d: float) -> void: _call_order.append("b")
func _order_handler_c(_t: int, _d: float) -> void: _call_order.append("c")

func test_dispatch_calls_handlers_in_registration_order() -> void:
	_call_order.clear()
	_sut.register("a", _order_handler_a)
	_sut.register("b", _order_handler_b)
	_sut.register("c", _order_handler_c)
	_sut.dispatch(1, 0.05)
	assert_eq(_call_order, ["a", "b", "c"],
		"Handlers must be dispatched in registration order")

func test_dispatch_respects_order_after_deregister() -> void:
	_call_order.clear()
	_sut.register("a2", _order_handler_a)
	_sut.register("b2", _order_handler_b)
	_sut.register("c2", _order_handler_c)
	_sut.deregister("b2")  # Remove the middle one
	_sut.dispatch(1, 0.05)
	assert_eq(_call_order, ["a", "c"],
		"After deregistering b, only a and c should be called in order")

# ─────────────────────────────────────────────────────────────────────────────
#  TICK RATE SIMULATION TEST
## Simulates 1 second of 20 TPS ticks via the accumulator pattern used in
## ServerMain, verifying TickSystem handles 20 sequential dispatches correctly.
# ─────────────────────────────────────────────────────────────────────────────

const SERVER_TICK_RATE : int   = 20
const SERVER_TICK_MS   : float = 1000.0 / SERVER_TICK_RATE  # 50ms

var _tick_count : int = 0

func _count_ticks(_t: int, _d: float) -> void:
	_tick_count += 1

func test_twenty_tps_accumulator_fires_correct_tick_count() -> void:
	_tick_count = 0
	_sut.register("tick_counter", _count_ticks)

	# Simulate 1 second of frames at a steady 60 FPS (≈ 16.67ms per frame).
	# The accumulator should fire exactly 20 ticks in that second.
	var accumulator   : float = 0.0
	var frame_delta_ms: float = 1000.0 / 60.0  # ≈ 16.67ms
	var tick_num      : int   = 0

	for _frame in range(60):  # 60 frames = 1 second
		accumulator += frame_delta_ms
		while accumulator >= SERVER_TICK_MS:
			accumulator -= SERVER_TICK_MS
			tick_num    += 1
			_sut.dispatch(tick_num, SERVER_TICK_MS / 1000.0)

	assert_eq(_tick_count, 20,
		"At 20 TPS, exactly 20 ticks should fire per second of 60 FPS frames")

# ─────────────────────────────────────────────────────────────────────────────
#  HELPERS
# ─────────────────────────────────────────────────────────────────────────────

func _noop_handler(_t: int, _d: float) -> void:
	pass
