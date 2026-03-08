## EventBus.gd
## Global decoupled event system. All game systems communicate through here
## instead of direct node references — crucial for multiplayer, modding, and testing.
##
## Autoload name: EventBus
##
## USAGE:
##   Emitting:    EventBus.player_died.emit(player_id, cause)
##   Connecting:  EventBus.player_died.connect(_on_player_died)
##
## MODDING NOTE:
##   Mods can connect to any signal on EventBus to react to game events,
##   or define their own custom signals via EventBus.register_signal().
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  PLAYER EVENTS
# ─────────────────────────────────────────────────────────────────────────────
## Emitted when a player's health reaches zero.
## @param player_id  int    Multiplayer peer ID of the player.
## @param cause      String What killed them (e.g. "fall", "entity:zombie").
signal player_died(player_id: int, cause: String)

## Emitted when a player spawns (first join or respawn).
signal player_spawned(player_id: int, position: Vector3)

## Emitted when a player's inventory changes.
signal inventory_changed(player_id: int)

## Emitted when a player connects to the server.
signal player_connected(player_id: int, username: String)

## Emitted when a player disconnects from the server.
signal player_disconnected(player_id: int)

# ─────────────────────────────────────────────────────────────────────────────
#  WORLD EVENTS
# ─────────────────────────────────────────────────────────────────────────────
## Emitted when a chunk finishes generating/loading.
signal chunk_loaded(chunk_pos: Vector3i)

## Emitted when a chunk is unloaded from memory.
signal chunk_unloaded(chunk_pos: Vector3i)

## Emitted when a voxel is placed or destroyed.
## @param position   Vector3i  World-space voxel coordinate.
## @param block_id   int       New block type (0 = air / destroyed).
## @param actor_id   int       Peer ID of who made the change.
signal voxel_changed(position: Vector3i, block_id: int, actor_id: int)

# ─────────────────────────────────────────────────────────────────────────────
#  ENTITY EVENTS
# ─────────────────────────────────────────────────────────────────────────────
## Emitted by NetworkSyncComponent when a soft server position correction is needed.
## Receivers (typically the entity's _physics_process) should lerp toward server_pos.
## @param entity_id      int     The entity to correct.
## @param server_pos     Vector3 Authoritative world position from server.
## @param server_rot_y   float   Authoritative Y rotation (radians).
## @param blend          float   Correction blend factor [0..1].
signal entity_correction_needed(entity_id: int, server_pos: Vector3, server_rot_y: float, blend: float)

# ─────────────────────────────────────────────────────────────────────────────
#  GAME STATE EVENTS
# ─────────────────────────────────────────────────────────────────────────────
## Emitted when GameManager transitions to a new state.
signal game_state_changed(old_state: int, new_state: int)

## Emitted when the server is fully started and ready for connections.
signal server_ready(port: int)

## Emitted on client when successfully connected to a server.
signal client_connected_to_server()

## Emitted on client when disconnected from server (with reason).
signal client_disconnected(reason: String)

# ─────────────────────────────────────────────────────────────────────────────
#  MOD EVENTS
# ─────────────────────────────────────────────────────────────────────────────
## Emitted when a mod finishes loading.
signal mod_loaded(mod_id: String, version: String)

## Emitted when a mod fails to load.
signal mod_load_failed(mod_id: String, error: String)

# ─────────────────────────────────────────────────────────────────────────────
#  DYNAMIC MOD SIGNAL REGISTRATION
#  Mods can register custom signals at runtime so they still route through
#  the EventBus and benefit from the decoupled architecture.
# ─────────────────────────────────────────────────────────────────────────────
var _custom_signals : Dictionary = {}  # signal_name → Array[Callable]

## Register a named signal from a mod. Call before connecting.
func register_signal(signal_name: String) -> void:
	if signal_name in _custom_signals:
		Logger.warn("EventBus", "Signal already registered: %s" % signal_name)
		return
	_custom_signals[signal_name] = []
	Logger.debug("EventBus", "Registered custom signal: %s" % signal_name)

## Connect a callable to a mod-registered signal.
func connect_custom(signal_name: String, callable: Callable) -> void:
	if signal_name not in _custom_signals:
		Logger.error("EventBus", "Cannot connect to unregistered signal: %s" % signal_name)
		return
	_custom_signals[signal_name].append(callable)

## Emit a mod-registered signal with optional argument array.
func emit_custom(signal_name: String, args: Array = []) -> void:
	if signal_name not in _custom_signals:
		Logger.error("EventBus", "Cannot emit unregistered signal: %s" % signal_name)
		return
	for callable in _custom_signals[signal_name]:
		callable.callv(args)
