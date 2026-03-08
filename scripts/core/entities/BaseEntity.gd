## BaseEntity.gd
## Base class for ALL entities in the game world (players, NPCs, items, etc.).
## Provides component management, network synchronisation hooks, and the
## data-driven property system that mods can extend.
##
## Usage: Extend this class for each entity type. Attach components as children.
## @class_name BaseEntity
class_name BaseEntity
extends CharacterBody3D

# ─────────────────────────────────────────────────────────────────────────────
#  IDENTITY
# ─────────────────────────────────────────────────────────────────────────────
## Unique world entity ID (set by server on spawn, replicated to clients).
@export var entity_id   : int    = 0

## String type name matching an EntityDefinition in the Registry.
@export var entity_type : String = "base_entity"

## The peer ID that "owns" this entity (authoritative over its inputs).
## 1 = server-owned (NPCs). >1 = player-owned.
var owner_peer_id : int = 1

# ─────────────────────────────────────────────────────────────────────────────
#  COMPONENT CACHE
#  Components are discovered at _ready() by node group. Direct field access
#  avoids repeated get_node() calls in hot loops.
# ─────────────────────────────────────────────────────────────────────────────
var health_component    : Node = null
var movement_component  : Node = null
var inventory_component : Node = null
var network_component   : Node = null

# ─────────────────────────────────────────────────────────────────────────────
#  CUSTOM PROPERTIES (mod-extendable key-value store)
#  Access: entity.get_property("my_mod_stat")
# ─────────────────────────────────────────────────────────────────────────────
var _properties : Dictionary = {}

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	_cache_components()
	_on_entity_ready()

## Override in subclasses for entity-specific setup (called after component cache).
func _on_entity_ready() -> void:
	pass

# ─────────────────────────────────────────────────────────────────────────────
#  COMPONENT MANAGEMENT
# ─────────────────────────────────────────────────────────────────────────────

func _cache_components() -> void:
	# Use `is` checks — works because each component declares class_name.
	# get_class() returns the built-in type ("Node"), so we CANNOT use match on it.
	for child in get_children():
		if child is HealthComponent:
			health_component = child
		elif child is MovementComponent:
			movement_component = child
		elif child is NetworkSyncComponent:
			network_component = child

	# Group-based fallback for mod-added components.
	# Mods must: add_to_group("component") and set @export var component_id: String
	for child in get_children():
		if child.is_in_group("component"):
			var comp_id = child.get("component_id")
			if comp_id is String and not (comp_id as String).is_empty():
				_properties["_comp_" + comp_id] = child

## Get a component attached to this entity by class name (string).
## Returns null if not present.
func get_component(class_name_str: String) -> Node:
	for child in get_children():
		if child.get_script() and child.get_script().get_global_name() == class_name_str:
			return child
	return null

# ─────────────────────────────────────────────────────────────────────────────
#  CUSTOM PROPERTY STORE  (mod extension point)
# ─────────────────────────────────────────────────────────────────────────────

func set_property(key: String, value: Variant) -> void:
	_properties[key] = value

func get_property(key: String, default: Variant = null) -> Variant:
	return _properties.get(key, default)

func has_property(key: String) -> bool:
	return key in _properties

# ─────────────────────────────────────────────────────────────────────────────
#  NETWORK — Spawn / Despawn
#  These are called by the server's PlayerSessionManager when an entity
#  needs to be created or removed on remote clients.
# ─────────────────────────────────────────────────────────────────────────────

## Called on server to serialise this entity's state for a new client.
## Override in subclasses to add entity-specific data.
func get_spawn_data() -> Dictionary:
	return {
		"entity_id":     entity_id,
		"entity_type":   entity_type,
		"owner_peer_id": owner_peer_id,
		"position":      { "x": position.x, "y": position.y, "z": position.z },
	}

## Called on client when it receives spawn data from the server.
func apply_spawn_data(data: Dictionary) -> void:
	entity_id     = data.get("entity_id", 0)
	entity_type   = data.get("entity_type", "base_entity")
	owner_peer_id = data.get("owner_peer_id", 1)
	var pos       = data.get("position", {})
	position      = Vector3(pos.get("x", 0.0), pos.get("y", 0.0), pos.get("z", 0.0))

# ─────────────────────────────────────────────────────────────────────────────
#  CONVENIENCE
# ─────────────────────────────────────────────────────────────────────────────

## Returns true if the local machine is authoritative over this entity.
func is_local_authority() -> bool:
	return multiplayer.get_unique_id() == owner_peer_id or multiplayer.is_server()

func _to_string() -> String:
	return "Entity[%d:%s]@%s" % [entity_id, entity_type, str(position)]
