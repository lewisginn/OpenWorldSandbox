## ServerMain.gd
## Entry point for the dedicated server. Bootstraps all server-side systems
## and manages the authoritative game loop.
##
## On a dedicated server build, this node is added to the main scene.
## It is SKIPPED on client builds (GameManager.is_dedicated_server() gate).
##
## Launch command:
##   godot --headless -- --server --port 7777
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  CHILD SYSTEMS  (instantiated and owned by this node)
# ─────────────────────────────────────────────────────────────────────────────
var session_manager : PlayerSessionManager = null
var tick_system     : TickSystem           = null

## Scene container node where player entities will be parented.
var _player_container : Node3D = null

# ─────────────────────────────────────────────────────────────────────────────
#  TICK LOOP STATE
# ─────────────────────────────────────────────────────────────────────────────
var _tick_accumulator : float = 0.0
var _tick_number      : int   = 0

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	if not GameManager.is_dedicated_server():
		# Not a server instance — this node does nothing
		set_process(false)
		set_physics_process(false)
		return

	Logger.info("ServerMain", "═══════════════════════════════════════")
	Logger.info("ServerMain", " Open World Sandbox — DEDICATED SERVER")
	Logger.info("ServerMain", " Version: %s" % Constants.GAME_VERSION)
	Logger.info("ServerMain", "═══════════════════════════════════════")

	_bootstrap_systems()

	# Connect to lifecycle events
	EventBus.server_ready.connect(_on_server_ready)
	EventBus.player_connected.connect(_on_player_connected)
	EventBus.player_disconnected.connect(_on_player_disconnected)

	# NetworkManager auto-starts the server because GameManager role is SERVER.
	# (See NetworkManager._ready() for the auto-start logic.)

# ─────────────────────────────────────────────────────────────────────────────
#  SYSTEM BOOTSTRAP
# ─────────────────────────────────────────────────────────────────────────────

func _bootstrap_systems() -> void:
	# ── Player container ─────────────────────────────────────────────────────
	_player_container = Node3D.new()
	_player_container.name = "Players"
	add_child(_player_container)

	# ── TickSystem ───────────────────────────────────────────────────────────
	tick_system = TickSystem.new()
	tick_system.name = "TickSystem"
	add_child(tick_system)
	Logger.info("ServerMain", "TickSystem online.")

	# ── PlayerSessionManager ─────────────────────────────────────────────────
	session_manager = PlayerSessionManager.new()
	session_manager.name = "PlayerSessionManager"
	session_manager.player_container = _player_container
	add_child(session_manager)
	Logger.info("ServerMain", "PlayerSessionManager online.")

	# ── Register core tick systems ────────────────────────────────────────────
	# PlayerSessionManager processes queued inputs first each tick.
	tick_system.register("player_inputs", _tick_player_inputs)

	# TODO (Milestone 1.5): register WorldAuthority tick here
	# tick_system.register("world_authority", WorldAuthority.tick)

	Logger.info("ServerMain", "All server systems bootstrapped.")

## Called once NetworkManager reports the server socket is open.
func _on_server_ready(port: int) -> void:
	Logger.info("ServerMain", "Server is READY on port %d. Awaiting connections..." % port)
	GameManager.set_state(GameManager.GameState.PLAYING)

# ─────────────────────────────────────────────────────────────────────────────
#  AUTHORITATIVE TICK LOOP
#  Runs at Constants.SERVER_TICK_RATE (20 TPS) regardless of render FPS.
#  ALL game state updates happen inside a tick — never in _process().
# ─────────────────────────────────────────────────────────────────────────────

func _process(delta: float) -> void:
	if not GameManager.is_dedicated_server():
		return
	if GameManager.current_state != GameManager.GameState.PLAYING:
		return

	_tick_accumulator += delta * 1000.0  # Convert to ms

	while _tick_accumulator >= Constants.SERVER_TICK_MS:
		_tick_accumulator -= Constants.SERVER_TICK_MS
		_server_tick(Constants.SERVER_TICK_MS / 1000.0)

## The heart of the server. All authoritative simulation happens here.
## @param tick_delta  float  Fixed delta in seconds (= 1/SERVER_TICK_RATE)
func _server_tick(tick_delta: float) -> void:
	_tick_number += 1

	# ── 1. Dispatch all registered tick systems (inputs, AI, physics) ─────────
	#       TickSystem calls: player_inputs → _tick_player_inputs (below)
	tick_system.dispatch(_tick_number, tick_delta)

	# ── 2. Broadcast authoritative state to all clients ───────────────────────
	# Collect a NetworkSyncComponent snapshot from every live entity and send
	# the batch to all connected peers in one RPC call per peer.
	WorldSync.broadcast_snapshots(session_manager)

	# ── 3. World events (day/night cycle, spawns, etc.) ──────────────────────
	# TODO (Milestone 1.3+): WorldAuthority.tick() via TickSystem above.

	# Debug: log every 5 seconds (100 ticks at 20 TPS)
	if _tick_number % 100 == 0:
		Logger.debug("ServerMain", "Tick %d | Players: %d | Peers: %d" % [
			_tick_number,
			session_manager.get_player_count() if session_manager else 0,
			NetworkManager.get_peer_count()
		])

## Tick handler registered with TickSystem for player input processing.
## Processes movement for all connected players each server tick.
func _tick_player_inputs(tick_number: int, delta: float) -> void:
	if session_manager:
		session_manager.process_inputs(delta)

# ─────────────────────────────────────────────────────────────────────────────
#  SESSION MANAGEMENT
# ─────────────────────────────────────────────────────────────────────────────

func _on_player_connected(peer_id: int, username: String) -> void:
	Logger.info("ServerMain", "Player joined — Peer: %d | Name: %s" % [peer_id, username])
	# PlayerSessionManager.spawn_player() is called automatically via EventBus
	# in PlayerSessionManager._on_player_connected(). Logged here for visibility.

	# Give PlayerSessionManager one frame to finish spawning the entity before
	# we read session data. call_deferred ensures the entity is in the tree.
	call_deferred("_deferred_announce_player_join", peer_id)

## Deferred one-frame-later handler so PlayerSessionManager has finished
## adding the new player entity to the scene tree before we broadcast it.
func _deferred_announce_player_join(peer_id: int) -> void:
	if not session_manager:
		return

	# 1. Send all existing entities to the new peer (including their own entity).
	WorldSync.send_initial_state_to(peer_id, session_manager)

	# 2. Announce the new player's entity to all EXISTING peers.
	var new_entity := session_manager.get_player_entity(peer_id)
	if new_entity and is_instance_valid(new_entity):
		WorldSync.broadcast_spawn(new_entity)

func _on_player_disconnected(peer_id: int) -> void:
	Logger.info("ServerMain", "Player left — Peer: %d" % peer_id)
	# PlayerSessionManager.despawn_player() is called automatically via EventBus,
	# which also calls WorldSync.broadcast_despawn() before freeing the entity.
	# TODO (Milestone 2.3): persist player state to disk before entity is freed.

# ─────────────────────────────────────────────────────────────────────────────
#  GRACEFUL SHUTDOWN
# ─────────────────────────────────────────────────────────────────────────────

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_shutdown()

func _shutdown() -> void:
	Logger.info("ServerMain", "Shutting down server...")
	NetworkManager.stop_server("Server shutting down")
	# TODO (Milestone 1.5): save world state before quit.
	await get_tree().create_timer(1.0).timeout
	get_tree().quit()
