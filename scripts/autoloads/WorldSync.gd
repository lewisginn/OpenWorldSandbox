## WorldSync.gd
## Autoload — manages world-state synchronisation between server and clients.
##
## SERVER responsibilities:
##   • Each tick: collect entity snapshots → batch broadcast to all peers.
##   • On player connect: send initial world state to the new peer;
##     announce the new entity spawn to all existing peers.
##   • On player disconnect: broadcast despawn to all peers before the
##     entity is freed.
##
## CLIENT responsibilities:
##   • Receive snapshot batches → route to each entity's NetworkSyncComponent
##     (correction for local player, interpolation for remote players).
##   • Receive spawn messages → instantiate remote player entities.
##   • Receive despawn messages → free remote player entities.
##
## Autoload name: WorldSync
## Load order in project.godot: after EventBus, Registry, GameManager, NetworkManager.
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  SCENE PATH
# ─────────────────────────────────────────────────────────────────────────────
const PLAYER_SCENE_PATH := "res://scenes/entities/Player.tscn"
var _player_scene : PackedScene = null

# ─────────────────────────────────────────────────────────────────────────────
#  CLIENT STATE
#  Maps entity_id → BaseEntity for REMOTE entities only.
#  The local player is managed by Main.gd and lives in the World scene.
# ─────────────────────────────────────────────────────────────────────────────
var _remote_entities : Dictionary = {}  # int → BaseEntity

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	if not GameManager.is_dedicated_server():
		if ResourceLoader.exists(PLAYER_SCENE_PATH):
			_player_scene = load(PLAYER_SCENE_PATH)
		else:
			Logger.warn("WorldSync", "Player scene not found at: %s" % PLAYER_SCENE_PATH)

# ─────────────────────────────────────────────────────────────────────────────
#  SERVER API  (called by ServerMain)
# ─────────────────────────────────────────────────────────────────────────────

## Send the full world state to a freshly-connected peer.
## @param target_peer     int                  Destination peer ID.
## @param session_manager PlayerSessionManager Used to iterate live sessions.
func send_initial_state_to(target_peer: int, session_manager: PlayerSessionManager) -> void:
	if not multiplayer.is_server():
		return

	var entity_list : Array[Dictionary] = []
	for session in session_manager.get_all_sessions():
		if session.entity and is_instance_valid(session.entity):
			entity_list.append(session.entity.get_spawn_data())

	Logger.info("WorldSync",
		"Sending initial state to peer %d — %d entities" % [target_peer, entity_list.size()])
	rpc_id(target_peer, "_rpc_receive_initial_state", entity_list)


## Broadcast a new entity's spawn to all peers EXCEPT the owning peer.
## (The owning peer spawned their player locally in Main._spawn_local_player().)
## @param entity  BaseEntity  The freshly-spawned server entity.
func broadcast_spawn(entity: BaseEntity) -> void:
	if not multiplayer.is_server():
		return

	var data := entity.get_spawn_data()
	var owner_peer : int = entity.owner_peer_id
	for peer_id in multiplayer.get_peers():
		if peer_id == owner_peer:
			continue
		rpc_id(peer_id, "_rpc_spawn_entity", data)

	Logger.debug("WorldSync",
		"Broadcast spawn entity %d (owner=%d) to %d peers" % [
			entity.entity_id, owner_peer, multiplayer.get_peers().size() - 1
		])


## Broadcast entity removal to all connected peers.
## Call BEFORE freeing the entity node.
## @param entity_id  int  The entity_id of the entity being removed.
func broadcast_despawn(entity_id: int) -> void:
	if not multiplayer.is_server():
		return

	for peer_id in multiplayer.get_peers():
		rpc_id(peer_id, "_rpc_despawn_entity", entity_id)

	Logger.debug("WorldSync", "Broadcast despawn entity %d" % entity_id)


## Collect position snapshots from all live entities and send to all peers.
## Called once per server tick from ServerMain._server_tick().
## @param session_manager  PlayerSessionManager  Source of entity references.
func broadcast_snapshots(session_manager: PlayerSessionManager) -> void:
	if not multiplayer.is_server():
		return

	var peers := multiplayer.get_peers()
	if peers.is_empty():
		return

	# Gather one snapshot per live entity that has a NetworkSyncComponent.
	var snapshots : Array[Dictionary] = []
	for session in session_manager.get_all_sessions():
		var entity : BaseEntity = session.entity
		if not entity or not is_instance_valid(entity):
			continue
		var net_comp := entity.network_component as NetworkSyncComponent
		if net_comp:
			var snap := net_comp.capture_snapshot()
			if not snap.is_empty():
				snapshots.append(snap)

	if snapshots.is_empty():
		return

	# Unreliable-ordered: dropped frames are acceptable for positional data.
	for peer_id in peers:
		rpc_id(peer_id, "_rpc_receive_snapshots", snapshots)

# ─────────────────────────────────────────────────────────────────────────────
#  CLIENT RPC RECEIVERS
# ─────────────────────────────────────────────────────────────────────────────

## Receive the full world state on first join.
@rpc("authority", "call_remote", "reliable")
func _rpc_receive_initial_state(entity_list: Array) -> void:
	Logger.info("WorldSync", "Received initial world state: %d entities" % entity_list.size())
	for data in entity_list:
		_client_handle_spawn(data)


## Receive a single entity spawn announcement.
@rpc("authority", "call_remote", "reliable")
func _rpc_spawn_entity(data: Dictionary) -> void:
	_client_handle_spawn(data)


## Receive a single entity despawn announcement.
@rpc("authority", "call_remote", "reliable")
func _rpc_despawn_entity(entity_id: int) -> void:
	if entity_id not in _remote_entities:
		return

	var entity : BaseEntity = _remote_entities[entity_id]
	if is_instance_valid(entity):
		entity.queue_free()
	_remote_entities.erase(entity_id)
	Logger.info("WorldSync", "Despawned remote entity %d" % entity_id)


## Receive a batch of position snapshots from the server.
## Routes each snapshot to the correct entity's NetworkSyncComponent.
@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_receive_snapshots(snapshots: Array) -> void:
	var local_id := multiplayer.get_unique_id()

	for snap in snapshots:
		var eid : int = snap.get("eid", -1)
		if eid < 0:
			continue

		# Entity IDs for player entities equal the owning peer_id.
		# See PlayerSessionManager.spawn_player() — entity_id is set to peer_id.
		if eid == local_id:
			# Our own entity: apply soft server-correction via NetworkSyncComponent.
			var local_entity := _find_local_player()
			if local_entity:
				var net_comp := local_entity.network_component as NetworkSyncComponent
				if net_comp:
					var pos := _unpack_vector3(snap.get("pos", {}))
					net_comp.apply_server_correction(pos, snap.get("rot_y", 0.0))
		elif eid in _remote_entities:
			# Remote entity: push snapshot for interpolation.
			var remote : BaseEntity = _remote_entities[eid]
			if is_instance_valid(remote):
				var net_comp := remote.network_component as NetworkSyncComponent
				if net_comp:
					net_comp.receive_snapshot(snap)

# ─────────────────────────────────────────────────────────────────────────────
#  CLIENT HELPERS
# ─────────────────────────────────────────────────────────────────────────────

## Handle an incoming spawn packet: instantiate a remote entity if needed.
func _client_handle_spawn(data: Dictionary) -> void:
	var owner_peer : int = data.get("owner_peer_id", 1)
	var eid        : int = data.get("entity_id",     -1)

	# Skip our own entity — it was spawned in Main._spawn_local_player().
	if owner_peer == multiplayer.get_unique_id():
		return

	if eid < 0:
		Logger.warn("WorldSync", "Received spawn data with invalid entity_id.")
		return

	if eid in _remote_entities:
		Logger.warn("WorldSync", "Entity %d already registered — ignoring duplicate spawn." % eid)
		return

	if not _player_scene:
		Logger.error("WorldSync", "Cannot spawn remote entity — Player scene not loaded.")
		return

	var entity := _player_scene.instantiate() as BaseEntity
	if not entity:
		Logger.error("WorldSync", "Player scene root is not a BaseEntity!")
		return

	entity.apply_spawn_data(data)

	# Parent under the World node so remote entities share the same scene tree
	# branch as the local player and world geometry.
	var world := _find_world_node()
	if world:
		world.add_child(entity)
	else:
		get_tree().get_root().add_child(entity)

	_remote_entities[eid] = entity

	Logger.info("WorldSync",
		"Spawned remote entity %d (owner=%d) at %s" % [eid, owner_peer, str(entity.position)])


## Search the World node for the locally-controlled BaseEntity.
func _find_local_player() -> BaseEntity:
	var world := _find_world_node()
	if not world:
		return null
	var local_id := multiplayer.get_unique_id()
	for child in world.get_children():
		var e := child as BaseEntity
		if e and e.owner_peer_id == local_id:
			return e
	return null


## Locate the "World" Node3D in the scene tree.
func _find_world_node() -> Node3D:
	return get_tree().get_root().find_child("World", true, false) as Node3D


static func _unpack_vector3(d: Dictionary) -> Vector3:
	return Vector3(d.get("x", 0.0), d.get("y", 0.0), d.get("z", 0.0))
