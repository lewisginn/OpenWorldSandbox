## TickSystem.gd
## Fixed-rate server tick dispatcher. Game systems (server-side) register a
## callable here, and each callable is invoked once per server tick.
##
## This is a lightweight plugin-point so individual systems do NOT need to
## reference each other — they simply register with TickSystem and react to
## the shared tick signal.
##
## Usage (from ServerMain or any server-side Node):
##   TickSystem.register("my_system", _my_tick_handler)
##
##   func _my_tick_handler(tick_number: int, delta: float) -> void:
##       # runs every server tick
##       pass
##
## Deregistration:
##   TickSystem.deregister("my_system")
##
## Note: order of invocation is registration order. If ordering matters between
## two systems, register the dependency first.
class_name TickSystem
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  REGISTERED HANDLERS
# ─────────────────────────────────────────────────────────────────────────────
## Ordered list of { id: String, callable: Callable } dicts.
var _handlers : Array = []

## Quick lookup: id (String) → index in _handlers.
var _id_map   : Dictionary = {}

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC API
# ─────────────────────────────────────────────────────────────────────────────

## Register a callable to be called every server tick.
## @param system_id  String     Unique identifier (for deregistration and logging).
## @param callable   Callable   func(tick_number: int, delta: float) -> void
func register(system_id: String, callable: Callable) -> void:
	if system_id in _id_map:
		Logger.warn("TickSystem", "System '%s' is already registered — skipping." % system_id)
		return

	_handlers.append({ "id": system_id, "callable": callable })
	_id_map[system_id] = _handlers.size() - 1
	Logger.debug("TickSystem", "Registered tick system: '%s'" % system_id)

## Remove a previously registered tick handler.
func deregister(system_id: String) -> void:
	if system_id not in _id_map:
		Logger.warn("TickSystem", "Tried to deregister unknown system: '%s'" % system_id)
		return

	# Remove by rebuilding the array (preserves order, avoids index drift).
	_handlers = _handlers.filter(func(h): return h["id"] != system_id)
	# Rebuild the id_map.
	_id_map.clear()
	for i in _handlers.size():
		_id_map[_handlers[i]["id"]] = i

	Logger.debug("TickSystem", "Deregistered tick system: '%s'" % system_id)

## Returns true if a system with this ID is currently registered.
func is_registered(system_id: String) -> bool:
	return system_id in _id_map

## Return a list of all registered system IDs.
func get_registered_ids() -> Array[String]:
	var ids : Array[String] = []
	for h in _handlers:
		ids.append(h["id"])
	return ids

# ─────────────────────────────────────────────────────────────────────────────
#  TICK DISPATCH  — called by ServerMain._server_tick()
# ─────────────────────────────────────────────────────────────────────────────

## Dispatch one server tick to all registered systems.
## @param tick_number  int    Current server tick counter (monotonically increasing).
## @param delta        float  Fixed tick delta in seconds (= 1 / SERVER_TICK_RATE).
func dispatch(tick_number: int, delta: float) -> void:
	for handler in _handlers:
		var callable : Callable = handler["callable"]
		if callable.is_valid():
			callable.call(tick_number, delta)
		else:
			Logger.warn("TickSystem",
				"Handler for '%s' is no longer valid — auto-deregistering." % handler["id"])
			# Defer removal to avoid mutating _handlers during iteration.
			call_deferred("deregister", handler["id"])
