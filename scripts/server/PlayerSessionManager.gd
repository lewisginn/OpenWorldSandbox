## PlayerSessionManager.gd
## Server-side registry of all active player sessions.
## Owns the peer_id → BaseEntity mapping, handles player spawning/despawning,
## and is the authoritative router for incoming PlayerInputPackets.
##
## Lifecycle:
##   ServerMain instantiates this node and adds it to the scene tree.
##   NetworkManager's EventBus signals feed connect/disconnect events here.
##
## Thread safety: all methods run on the main thread inside the server tick.
class_name PlayerSessionManager
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  SESSION RECORD
# ─────────────────────────────────────────────────────────────────────────────
## All data we track per connected player.
class PlayerSession:
	var peer_id    : int        = 0
	var username   : String     = ""
	var entity     : BaseEntity = null  ## The server-side CharacterBody3D node.
	var join_time  : float      = 0.0
	var last_ping  : int        = 0

	## Queued inputs for this peer, flushed each server tick.
	## Each element is a PlayerInputPacket.
	var input_queue: Array[PlayerInputPacket] = []

# ─────────────────────────────────────────────────────────────────────────────
#  STATE
# ─────────────────────────────────────────────────────────────────────────────
## peer_id (int) → PlayerSession
var _sessions : Dictionary = {}

## Scene node under which all player entities are parented.
## ServerMain assigns this after adding PlayerSessionManager to the tree.
@export var player_container : Node = null

## Path to the Player scene to instantiate on connect.
@export var player_scene_path : String = "res://scenes/entities/Player.tscn"
var _player_scene : PackedScene = null

## Running counter for unique entity IDs (server-authoritative).
var _next_entity_id : int = 1

# ─────────────────────────────────────────────────────────────────────────────
#  INITIALISATION
# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	_load_player_scene()

	# Connect to EventBus to respond to network lifecycle events.
	EventBus.player_connected.connect(_on_player_connected)
	EventBus.player_disconnected.connect(_on_player_disconnected)

	Logger.info("PlayerSessionManager", "Initialised. Player scene: %s" % player_scene_path)

func _load_player_scene() -> void:
	if ResourceLoader.exists(player_scene_path):
		_player_scene = load(player_scene_path) as PackedScene
		if _player_scene:
			Logger.info("PlayerSessionManager", "Player scene loaded: %s" % player_scene_path)
		else:
			Logger.error("PlayerSessionManager", "Failed to cast scene: %s" % player_scene_path)
	else:
		Logger.warn("PlayerSessionManager", "Player scene not found at: %s — spawn() will fail." % player_scene_path)

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC API — called by ServerMain and RPC handlers
# ─────────────────────────────────────────────────────────────────────────────

## Spawn a player entity for a newly connected peer.
## Called by _on_player_connected (or ServerMain) after handshake.
func spawn_player(peer_id: int, username: String) -> BaseEntity:
	if peer_id in _sessions:
		Logger.warn("PlayerSessionManager", "spawn_player called for already-tracked peer %d" % peer_id)
		return _sessions[peer_id].entity

	var session        := PlayerSession.new()
	session.peer_id     = peer_id
	session.username    = username
	session.join_time   = Time.get_unix_time_from_system()

	# Spawn the entity node
	var entity := _instantiate_player(peer_id)
	if entity:
		session.entity    = entity
		# Use peer_id as entity_id for player entities so that both the server
		# and the owning client agree on the ID without requiring an extra RPC.
		# (Non-player entities — NPCs, items — still use _next_entity_id.)
		entity.entity_id     = peer_id
		entity.entity_type   = "player"
		entity.owner_peer_id = peer_id

		# Place at a safe spawn origin (TODO: use WorldAuthority for actual spawn point)
		entity.position   = Vector3(0.0, 10.0, 0.0)

		var container := _resolve_container()
		container.add_child(entity)

		Logger.info("PlayerSessionManager",
			"Spawned entity %d for peer %d (%s) at %s" % [
				entity.entity_id, peer_id, username, str(entity.position)
			])

		EventBus.player_spawned.emit(peer_id, entity.position)
	else:
		Logger.error("PlayerSessionManager", "Could not instantiate player entity for peer %d" % peer_id)

	_sessions[peer_id] = session
	return session.entity

## Remove a player's entity and session record on disconnect.
func despawn_player(peer_id: int) -> void:
	if peer_id not in _sessions:
		Logger.warn("PlayerSessionManager", "despawn_player: unknown peer %d" % peer_id)
		return

	var session : PlayerSession = _sessions[peer_id]

	if session.entity and is_instance_valid(session.entity):
		# Broadcast despawn to all clients BEFORE freeing the entity node
		# so WorldSync can read its entity_id while it is still valid.
		WorldSync.broadcast_despawn(session.entity.entity_id)
		session.entity.queue_free()
		Logger.info("PlayerSessionManager",
			"Despawned entity for peer %d (%s)" % [peer_id, session.username])

	_sessions.erase(peer_id)

## Queue an input packet for a peer. Called from RPC handler in LocalPlayer.
## Thread-safe as long as inputs are queued before process_inputs() is called.
func queue_player_input(peer_id: int, packet: PlayerInputPacket) -> void:
	if peer_id not in _sessions:
		Logger.warn("PlayerSessionManager", "Input from unknown peer %d — ignoring." % peer_id)
		return
	_sessions[peer_id].input_queue.append(packet)

## Apply all queued inputs, run entity movement ticks, then flush the queues.
## Called once per server tick by ServerMain._server_tick().
## @param tick_delta  float  Fixed tick delta in seconds.
func process_inputs(tick_delta: float) -> void:
	for peer_id in _sessions:
		var session : PlayerSession = _sessions[peer_id]
		if not session.entity or not is_instance_valid(session.entity):
			continue

		var movement := session.entity.movement_component as MovementComponent
		if not movement:
			# Entity doesn't have a movement component — skip
			session.input_queue.clear()
			continue

		# Collapse the queue: use the *most recent* input only to avoid
		# accumulated lag. For competitive accuracy, a per-tick replay buffer
		# would be used — that's a Milestone 1.5 enhancement.
		if session.input_queue.is_empty():
			# No input this tick — apply zero movement (player is standing still)
			movement.apply_input(Vector3.ZERO, false, false)
		else:
			var latest : PlayerInputPacket = session.input_queue.back()
			movement.apply_input(latest.direction, latest.sprinting, latest.jumping)
			session.input_queue.clear()

		# Run the physics tick authoritatively on the server.
		movement.physics_tick(tick_delta)

## Return the BaseEntity for a peer, or null if not tracked.
func get_player_entity(peer_id: int) -> BaseEntity:
	if peer_id in _sessions:
		return _sessions[peer_id].entity
	return null

## Return all active session records as an Array.
func get_all_sessions() -> Array:
	return _sessions.values()

## Return the current player count.
func get_player_count() -> int:
	return _sessions.size()

# ─────────────────────────────────────────────────────────────────────────────
#  INTERNAL — EventBus handlers
# ─────────────────────────────────────────────────────────────────────────────

func _on_player_connected(peer_id: int, username: String) -> void:
	if not multiplayer.is_server():
		return  # Only the server spawns entities
	spawn_player(peer_id, username)

func _on_player_disconnected(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	despawn_player(peer_id)

# ─────────────────────────────────────────────────────────────────────────────
#  INTERNAL — Helpers
# ─────────────────────────────────────────────────────────────────────────────

func _instantiate_player(peer_id: int) -> BaseEntity:
	if not _player_scene:
		# Graceful degradation: create a minimal entity so the server can
		# still track the session and test movement without a full scene.
		Logger.warn("PlayerSessionManager",
			"No player scene — creating minimal BaseEntity for peer %d." % peer_id)
		var fallback := BaseEntity.new()
		return fallback

	var node := _player_scene.instantiate()
	var entity := node as BaseEntity
	if not entity:
		Logger.error("PlayerSessionManager",
			"Player scene root is not a BaseEntity! Got: %s" % node.get_class())
		node.queue_free()
		return null
	return entity

func _resolve_container() -> Node:
	if player_container and is_instance_valid(player_container):
		return player_container
	# Fallback: parent to self
	return self
