## BlockInteractionComponent.gd
## Handles block break / place interaction for the locally-controlled player.
##
## CLIENT responsibilities:
##   • Reads break_block (left-click) and place_block (right-click) input actions.
##   • Casts a ray from the camera to find the target voxel (reach ≤ 5m).
##   • Applies an OPTIMISTIC local preview immediately (responsiveness).
##   • Sends a WorldEditPacket to the server via reliable RPC.
##   • On receiving the server ACK: confirms (no-op) or REVERTS the preview.
##
## SERVER responsibilities (via _rpc_request_world_edit):
##   • Validates the packet format and sender identity.
##   • Checks the player is within reach of the target voxel.
##   • Calls WorldManager.set_voxel() — which emits EventBus.voxel_changed.
##     WorldSync then broadcasts that event to all connected clients.
##   • Replies with a typed ACK dictionary so the client can settle its
##     optimistic preview.
##
## Add as a child of Player.tscn (alongside MovementComponent etc.).
## Only activates full processing on the locally-controlled peer.
class_name BlockInteractionComponent
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  CONFIG
# ─────────────────────────────────────────────────────────────────────────────

## Maximum raycast distance in metres.
@export var reach_distance   : float = 5.0

## Block type placed when right-clicking (will be driven by inventory later).
@export var held_block_id    : int   = 1

## Extra server-side tolerance added to reach_distance for lag compensation.
@export var server_tolerance : float = 2.0

# ─────────────────────────────────────────────────────────────────────────────
#  NODE REFERENCES
# ─────────────────────────────────────────────────────────────────────────────

## Parent BaseEntity. Resolved in _ready().
var _entity : BaseEntity = null

## First-person camera used as the raycast origin.
## Path must match Player.tscn structure: CameraPivot/Camera3D
var _camera : Camera3D = null

# ─────────────────────────────────────────────────────────────────────────────
#  STATE — client-side pending edit tracking
# ─────────────────────────────────────────────────────────────────────────────

## Monotonically increasing sequence counter for correlating ACKs to edits.
var _sequence_counter : int = 0

## Maps sequence_id → { pos: Vector3i, old_id: int, new_id: int }
## Populated on optimistic preview; cleared on ACK (accept) or revert (reject).
var _pending_edits : Dictionary = {}

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	_entity = get_parent() as BaseEntity
	if not _entity:
		Logger.error("BlockInteractionComponent", "Parent is not a BaseEntity!")
		set_process_input(false)
		return

	# Only the locally-controlled player processes block interaction input.
	if not _entity.is_local_authority():
		set_process_input(false)
		return

	# Locate the camera. Path assumes Player.tscn node structure.
	_camera = _entity.get_node_or_null("CameraPivot/Camera3D") as Camera3D
	if not _camera:
		Logger.warn("BlockInteractionComponent",
			"Camera3D not found at CameraPivot/Camera3D — block interaction disabled.")
		set_process_input(false)
		return

	Logger.info("BlockInteractionComponent",
		"Block interaction ready for peer %d" % multiplayer.get_unique_id())

# ─────────────────────────────────────────────────────────────────────────────
#  INPUT — CLIENT ONLY
# ─────────────────────────────────────────────────────────────────────────────

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("break_block"):
		_try_break_block()
	elif event.is_action_pressed("place_block"):
		_try_place_block()

# ─────────────────────────────────────────────────────────────────────────────
#  BREAK / PLACE LOGIC — CLIENT
# ─────────────────────────────────────────────────────────────────────────────

func _try_break_block() -> void:
	var hit := _cast_ray()
	if hit.is_empty():
		return

	## The hit point lies on the block face boundary.
	## Nudging half a unit INTO the face lands inside the target block.
	var voxel_pos := _world_to_voxel(hit["position"] - hit["normal"] * 0.5)
	var seq       := _next_seq()
	var old_id    := _sample_voxel(voxel_pos)   # Capture before preview

	_pending_edits[seq] = { "pos": voxel_pos, "old_id": old_id, "new_id": 0 }
	_apply_local_preview(voxel_pos, 0)

	var packet := WorldEditPacket.destroy(multiplayer.get_unique_id(), voxel_pos, seq)
	if NetworkManager.is_active:
		_rpc_request_world_edit.rpc_id(1, packet.to_dict())
	else:
		# Offline / single-player: skip server RPC, apply directly.
		_apply_edit_authoritative(packet)

func _try_place_block() -> void:
	var hit := _cast_ray()
	if hit.is_empty():
		return

	## Nudging OUTWARD from the face lands in the adjacent empty block.
	var voxel_pos := _world_to_voxel(hit["position"] + hit["normal"] * 0.5)
	var seq       := _next_seq()

	_pending_edits[seq] = { "pos": voxel_pos, "old_id": 0, "new_id": held_block_id }
	_apply_local_preview(voxel_pos, held_block_id)

	var packet := WorldEditPacket.place(
		multiplayer.get_unique_id(), voxel_pos, held_block_id, seq)
	if NetworkManager.is_active:
		_rpc_request_world_edit.rpc_id(1, packet.to_dict())
	else:
		_apply_edit_authoritative(packet)

# ─────────────────────────────────────────────────────────────────────────────
#  RAYCAST — CLIENT
# ─────────────────────────────────────────────────────────────────────────────

## Cast a ray from the camera forward, filtered to LAYER_TERRAIN.
## @returns  Dictionary from intersect_ray(); empty if nothing hit within reach.
func _cast_ray() -> Dictionary:
	if not _camera or not is_instance_valid(_camera):
		return {}

	var space_state := get_viewport().get_world_3d().direct_space_state
	var from        := _camera.global_position
	var forward     := -_camera.global_transform.basis.z   # Camera looks down -Z
	var to          := from + forward * reach_distance

	var query       := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = Constants.LAYER_TERRAIN
	query.exclude        = [_entity.get_rid()]   # Don't hit ourselves

	return space_state.intersect_ray(query)

# ─────────────────────────────────────────────────────────────────────────────
#  RPC — CLIENT → SERVER (edit request)
# ─────────────────────────────────────────────────────────────────────────────

## Receives a serialised WorldEditPacket from a client and processes it
## authoritatively on the server.
@rpc("any_peer", "reliable")
func _rpc_request_world_edit(packet_dict: Dictionary) -> void:
	if not multiplayer.is_server():
		return

	var sender_id := multiplayer.get_remote_sender_id()
	var packet    := WorldEditPacket.from_dict(packet_dict)

	# ── 1. Identity check ────────────────────────────────────────────────────
	if not packet.is_sender_valid(sender_id):
		Logger.warn("BlockInteractionComponent",
			"Edit peer_id mismatch: claimed=%d actual=%d" % [packet.peer_id, sender_id])
		_send_ack.rpc_id(sender_id, packet.build_ack(false, "peer_id mismatch"))
		return

	# ── 2. Format validation ─────────────────────────────────────────────────
	var err := packet.validate_format()
	if not err.is_empty():
		Logger.warn("BlockInteractionComponent",
			"Invalid packet from peer %d: %s" % [sender_id, err])
		_send_ack.rpc_id(sender_id, packet.build_ack(false, err))
		return

	# ── 3. Reach distance check (server-authoritative position) ──────────────
	var player_entity := _get_player_entity_for_peer(sender_id)
	if player_entity and is_instance_valid(player_entity):
		var voxel_centre := Vector3(packet.world_pos) + Vector3(0.5, 0.5, 0.5)
		var dist         := player_entity.position.distance_to(voxel_centre)
		var max_reach    := reach_distance + server_tolerance
		if dist > max_reach:
			Logger.warn("BlockInteractionComponent",
				"Edit out of reach: %.2fm > %.2fm, peer %d" % [dist, max_reach, sender_id])
			_send_ack.rpc_id(sender_id, packet.build_ack(false, "out of reach"))
			return

	# ── 4. Apply the edit ────────────────────────────────────────────────────
	_apply_edit_authoritative(packet)

	# ── 5. Acknowledge to originating client ─────────────────────────────────
	if NetworkManager.is_active:
		_send_ack.rpc_id(sender_id, packet.build_ack(true))

	Logger.info("BlockInteractionComponent",
		"Applied %s" % str(packet))

# ─────────────────────────────────────────────────────────────────────────────
#  RPC — SERVER → CLIENT (ACK)
# ─────────────────────────────────────────────────────────────────────────────

## Receives an acknowledgement from the server for a previously-sent edit.
@rpc("authority", "reliable")
func _send_ack(ack_dict: Dictionary) -> void:
	var seq      : int  = ack_dict.get("seq", -1)
	var accepted : bool = ack_dict.get("ok",  false)

	if seq < 0 or seq not in _pending_edits:
		return  # Stale or duplicate ACK — ignore

	var edit : Dictionary = _pending_edits[seq]
	_pending_edits.erase(seq)

	if not accepted:
		var reason : String = ack_dict.get("reason", "unknown")
		Logger.info("BlockInteractionComponent",
			"Edit seq %d rejected (%s) — reverting preview" % [seq, reason])
		_apply_local_preview(edit["pos"], edit["old_id"])

# ─────────────────────────────────────────────────────────────────────────────
#  HELPERS
# ─────────────────────────────────────────────────────────────────────────────

## Apply a voxel change authoritatively. On server, uses WorldManager.set_voxel().
## In offline (no network) mode, called directly from the client.
func _apply_edit_authoritative(packet: WorldEditPacket) -> void:
	var world_mgr := _find_world_manager()
	if world_mgr:
		world_mgr.set_voxel(packet.world_pos, packet.block_id, packet.peer_id)
	else:
		Logger.warn("BlockInteractionComponent",
			"WorldManager not found — edit dropped for %s" % str(packet))

## Emit a local voxel_changed event to trigger WorldManager's client-side
## preview. This works because WorldManager._on_voxel_changed() calls
## _apply_voxel() when not running as server, updating local terrain mesh.
func _apply_local_preview(pos: Vector3i, block_id: int) -> void:
	if not GameManager.is_server():
		EventBus.voxel_changed.emit(pos, block_id, multiplayer.get_unique_id())

## Query current block at a position for revert purposes.
## Returns 0 if WorldManager or terrain are not available.
func _sample_voxel(pos: Vector3i) -> int:
	var world_mgr := _find_world_manager()
	if world_mgr and world_mgr.has_method("get_voxel"):
		return world_mgr.get_voxel(pos)
	return 0

## Convert a world-space float position to a voxel grid coordinate.
static func _world_to_voxel(world_pos: Vector3) -> Vector3i:
	return Vector3i(floori(world_pos.x), floori(world_pos.y), floori(world_pos.z))

## Locate the WorldManager node anywhere in the scene tree.
func _find_world_manager() -> Node:
	return get_tree().get_root().find_child("WorldManager", true, false)

## Find the server-side BaseEntity for a given peer, via ServerMain.
func _get_player_entity_for_peer(peer_id: int) -> BaseEntity:
	var server_main := get_tree().get_root().find_child("ServerMain", true, false)
	if not server_main:
		return null
	var psm : PlayerSessionManager = server_main.get("session_manager")
	if not psm:
		return null
	return psm.get_player_entity(peer_id)

## Allocate the next sequence number.
func _next_seq() -> int:
	_sequence_counter += 1
	return _sequence_counter

# ─────────────────────────────────────────────────────────────────────────────
#  DIAGNOSTICS
# ─────────────────────────────────────────────────────────────────────────────

## Returns debug info for DebugOverlay.
func get_debug_info() -> Dictionary:
	return {
		"pending_edits":    _pending_edits.size(),
		"seq_counter":      _sequence_counter,
		"reach_distance":   reach_distance,
		"held_block_id":    held_block_id,
	}
