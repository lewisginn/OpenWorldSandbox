## WorldManager.gd
## Manages the voxel world: chunk loading/unloading, world edits, and streaming.
## Runs on BOTH server and client — server is authoritative for edits,
## client renders locally but defers to server for conflict resolution.
##
## Attach to: an autoloaded Node or the World scene root.
## Requires: Zylann VoxelTools plugin (addons/voxel)
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  NOTE ON VOXEL ENGINE INTEGRATION
#  We reference VoxelTerrain and VoxelGenerator through string class names
#  so this file does not fail to parse before the VoxelTools plugin is loaded.
#  Once you have the plugin installed, you can switch to typed references.
# ─────────────────────────────────────────────────────────────────────────────

# ─────────────────────────────────────────────────────────────────────────────
#  CONFIG  (override per-server via ServerConfig resource)
# ─────────────────────────────────────────────────────────────────────────────
@export var world_seed      : int  = Constants.WORLD_SEED
@export var render_distance : int  = Constants.RENDER_DISTANCE

# ─────────────────────────────────────────────────────────────────────────────
#  STATE
# ─────────────────────────────────────────────────────────────────────────────
var _terrain_node  : Node       = null   # VoxelTerrain instance
var _generator     : Resource   = null   # VoxelGeneratorNoise or custom

# Pending world edits queued while chunks load: { Vector3i → block_id }
var _pending_edits : Dictionary = {}

# Loaded chunk positions (server tracks all; client tracks visible)
var _loaded_chunks : Dictionary = {}     # Vector3i → true

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	if Engine.is_editor_hint():
		return
	EventBus.voxel_changed.connect(_on_voxel_changed)

## Call this from the World scene after VoxelTerrain is set up in the scene tree.
func initialise(terrain_node: Node) -> void:
	_terrain_node = terrain_node
	Logger.info("WorldManager", "Initialised. Seed: %d | Render dist: %d" % [
		world_seed, render_distance
	])
	# Listen for chunk events from VoxelTerrain (if using Zylann plugin)
	if terrain_node.has_signal("block_loaded"):
		terrain_node.block_loaded.connect(_on_chunk_loaded)
	if terrain_node.has_signal("block_unloaded"):
		terrain_node.block_unloaded.connect(_on_chunk_unloaded)

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC — WORLD EDIT API
# ─────────────────────────────────────────────────────────────────────────────

## Place or destroy a voxel. SERVER AUTHORITY: Only call directly on server.
## Clients should send a WorldEditPacket RPC instead.
## @param world_pos  Vector3i  Voxel coordinate in world space.
## @param block_id   int       Block type to place. 0 = destroy.
## @param actor_id   int       Peer ID making the change (for event tracking).
func set_voxel(world_pos: Vector3i, block_id: int, actor_id: int = 1) -> void:
	if not GameManager.is_server():
		Logger.warn("WorldManager", "set_voxel() called on client — route through server RPC!")
		return

	if not _terrain_node:
		# Queue edit until terrain is ready
		_pending_edits[world_pos] = block_id
		return

	_apply_voxel(world_pos, block_id)
	EventBus.voxel_changed.emit(world_pos, block_id, actor_id)

## Get the block ID at a world position.
func get_voxel(world_pos: Vector3i) -> int:
	if not _terrain_node:
		return 0
	# Using Zylann VoxelTools API — adjust if using different plugin
	var tool := _terrain_node.get_voxel_tool() if _terrain_node.has_method("get_voxel_tool") else null
	if tool:
		return tool.get_voxel(world_pos)
	return 0

## Convert a 3D world position to the chunk coordinate it lives in.
func world_to_chunk(world_pos: Vector3) -> Vector3i:
	return Vector3i(
		floori(world_pos.x / Constants.CHUNK_SIZE_X),
		floori(world_pos.y / Constants.CHUNK_SIZE_Y),
		floori(world_pos.z / Constants.CHUNK_SIZE_Z)
	)

# ─────────────────────────────────────────────────────────────────────────────
#  INTERNAL
# ─────────────────────────────────────────────────────────────────────────────

func _apply_voxel(world_pos: Vector3i, block_id: int) -> void:
	if not _terrain_node:
		return
	var tool = _terrain_node.get_voxel_tool() if _terrain_node.has_method("get_voxel_tool") else null
	if tool:
		tool.set_voxel(world_pos, block_id)
	else:
		Logger.warn("WorldManager", "No voxel tool available on terrain node")

func _flush_pending_edits() -> void:
	for pos in _pending_edits:
		_apply_voxel(pos, _pending_edits[pos])
	_pending_edits.clear()

func _on_chunk_loaded(chunk_pos: Vector3i) -> void:
	_loaded_chunks[chunk_pos] = true
	EventBus.chunk_loaded.emit(chunk_pos)
	_flush_pending_edits()

func _on_chunk_unloaded(chunk_pos: Vector3i) -> void:
	_loaded_chunks.erase(chunk_pos)
	EventBus.chunk_unloaded.emit(chunk_pos)

func _on_voxel_changed(world_pos: Vector3i, block_id: int, _actor: int) -> void:
	# On CLIENT: when server broadcasts a voxel change, apply it locally.
	if not GameManager.is_server():
		_apply_voxel(world_pos, block_id)
