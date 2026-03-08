## ChunkLoader.gd
## Manages which voxel chunks should be loaded/unloaded around a focus point
## (typically the local player's position). Runs on BOTH server and client.
##
## On the SERVER: drives VoxelTerrain's viewer to stream authority data.
## On the CLIENT: keeps a viewer node tracking the local player so the terrain
##   streams visuals at the right place.
##
## Usage:
##   1. Add ChunkLoader as a child of WorldManager (or the World scene root).
##   2. Call set_focus(player_node) once the local player is spawned.
##   3. ChunkLoader tracks the focus node each frame and updates the viewer.
##
## Requires: Zylann VoxelTools plugin (addons/zylann.voxel).
## NOTE: VoxelTerrain / VoxelViewer class names are resolved at runtime via
##   ClassDB to avoid parse errors when the plugin isn't loaded.
class_name ChunkLoader
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  CONFIG
# ─────────────────────────────────────────────────────────────────────────────

## Chunk radius to keep loaded around the focus point.
## Maps to VoxelViewer.view_distance (in voxel units = chunks * CHUNK_SIZE).
@export var view_distance_chunks : int = Constants.RENDER_DISTANCE

## If true, this viewer also requests collision data (server should set true;
## a display-only client can set false for performance).
@export var requires_collisions : bool = true

## If true, this viewer requests visual mesh data (false on headless server).
@export var requires_visuals : bool = true

# ─────────────────────────────────────────────────────────────────────────────
#  STATE
# ─────────────────────────────────────────────────────────────────────────────

## The node whose position drives chunk loading (usually the local player).
var _focus_node  : Node3D = null

## Reference to the VoxelViewer we own (created in _ready if plugin is present).
var _viewer      : Node3D = null

## VoxelTerrain reference (set via set_terrain()).
var _terrain     : Node   = null

## True once the plugin is confirmed present and _viewer was created.
var _plugin_active : bool = false

## Position cache — avoid emitting load requests when the player hasn't moved
## more than half a voxel.
var _last_focus_pos : Vector3 = Vector3(INF, INF, INF)
const _MOVE_THRESHOLD : float = 0.5   # metres

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	# Defer until the scene tree is fully constructed.
	call_deferred("_try_init_viewer")

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC API
# ─────────────────────────────────────────────────────────────────────────────

## Provide the VoxelTerrain node so ChunkLoader can attach the viewer to it.
## Call from WorldManager.initialise() after the terrain node is set.
func set_terrain(terrain_node: Node) -> void:
	_terrain = terrain_node
	_try_init_viewer()

## Set the node whose position drives chunk streaming.
## Call once the local player entity is added to the scene tree.
func set_focus(focus_node: Node3D) -> void:
	_focus_node = focus_node
	Logger.info("ChunkLoader", "Focus set to: %s" % focus_node.name)
	# Immediately request a load around the starting position.
	_update_viewer_position(true)

## Remove the current focus (e.g. player disconnected / scene unloaded).
func clear_focus() -> void:
	_focus_node = null
	Logger.info("ChunkLoader", "Focus cleared.")

## Returns the chunk coordinate the focus is currently in.
func get_focus_chunk() -> Vector3i:
	if not _focus_node:
		return Vector3i.ZERO
	return _world_pos_to_chunk(_focus_node.global_position)

# ─────────────────────────────────────────────────────────────────────────────
#  PROCESS — update viewer each frame (cheap: only moves a node)
# ─────────────────────────────────────────────────────────────────────────────

func _process(_delta: float) -> void:
	if not _focus_node or not _plugin_active:
		return
	_update_viewer_position(false)

# ─────────────────────────────────────────────────────────────────────────────
#  INTERNAL
# ─────────────────────────────────────────────────────────────────────────────

## Attempt to create a VoxelViewer node.
## Safe to call multiple times — exits early if already initialised or if the
## plugin/terrain isn't ready yet.
func _try_init_viewer() -> void:
	if _plugin_active:
		return  # Already set up.

	# VoxelViewer is provided by the godot_voxel GDExtension.
	# ClassDB check is used so this file parses safely without the plugin.
	if not ClassDB.class_exists("VoxelViewer"):
		Logger.warn("ChunkLoader",
			"VoxelViewer class not found — godot_voxel plugin not loaded. " +
			"Download the custom Godot build from https://github.com/Zylann/godot_voxel/releases")
		return

	if not _terrain:
		# Wait for set_terrain() to be called.
		return

	# Create and configure the viewer.
	_viewer = ClassDB.instantiate("VoxelViewer")
	if not _viewer:
		Logger.error("ChunkLoader", "Failed to instantiate VoxelViewer!")
		return

	# View distance is in voxels. Convert chunk count → voxels.
	var view_dist_voxels := view_distance_chunks * Constants.CHUNK_SIZE_X
	_viewer.set("view_distance", view_dist_voxels)
	_viewer.set("requires_collisions", requires_collisions)
	_viewer.set("requires_visuals", requires_visuals)

	# The viewer must be a child of VoxelTerrain (or its parent) so the
	# terrain can discover it.
	_terrain.add_child(_viewer)
	_plugin_active = true

	Logger.info("ChunkLoader",
		"VoxelViewer created | view_dist=%d voxels (%d chunks) | collision=%s | visuals=%s" % [
			view_dist_voxels, view_distance_chunks,
			str(requires_collisions), str(requires_visuals)
		])

	# Apply focus position if one was set before init completed.
	_update_viewer_position(true)

## Move the VoxelViewer (or log a manual streaming request) to track the focus.
func _update_viewer_position(force: bool) -> void:
	if not _focus_node:
		return

	var new_pos := _focus_node.global_position

	# Skip if player hasn't moved enough.
	if not force and new_pos.distance_to(_last_focus_pos) < _MOVE_THRESHOLD:
		return

	_last_focus_pos = new_pos

	if _plugin_active and _viewer:
		# Move the viewer node — VoxelTerrain picks this up automatically.
		_viewer.global_position = new_pos
	else:
		# Plugin not loaded: emit on EventBus so future systems can handle it.
		var chunk_pos := _world_pos_to_chunk(new_pos)
		EventBus.chunk_loaded.emit(chunk_pos)   # Stub signal for fallback

# ─────────────────────────────────────────────────────────────────────────────
#  HELPERS
# ─────────────────────────────────────────────────────────────────────────────

static func _world_pos_to_chunk(world_pos: Vector3) -> Vector3i:
	return Vector3i(
		floori(world_pos.x / Constants.CHUNK_SIZE_X),
		floori(world_pos.y / Constants.CHUNK_SIZE_Y),
		floori(world_pos.z / Constants.CHUNK_SIZE_Z)
	)
