## World.gd
## Thin controller for the World scene. Manages spawn points and acts as the
## bridge between the scene tree and the WorldManager logic system.
## Attach to: scenes/world/World.tscn root node.
extends Node3D

# ─────────────────────────────────────────────────────────────────────────────
@onready var spawn_points_container : Node3D = $SpawnPoints

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	Logger.info("World", "World scene ready.")
	# Future: WorldManager.initialise($VoxelTerrain) for Milestone 1.3

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC API
# ─────────────────────────────────────────────────────────────────────────────

## Returns the world-space position for the given spawn index.
## Defaults to (0, 2, 0) if no spawn points are configured.
func get_spawn_position(index: int = 0) -> Vector3:
	if not spawn_points_container:
		return Vector3(0, 2, 0)
	var points := spawn_points_container.get_children()
	if points.is_empty():
		return Vector3(0, 2, 0)
	return (points[index % points.size()] as Node3D).global_position

## Returns all available spawn positions as an Array[Vector3].
func get_all_spawn_positions() -> Array:
	var result : Array = []
	if not spawn_points_container:
		return result
	for child in spawn_points_container.get_children():
		result.append((child as Node3D).global_position)
	return result
