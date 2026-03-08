## Registry.gd
## Central data registry for ALL game content definitions.
## Blocks, entities, items, and biomes are registered here at startup.
## Mods register their content here — no hardcoded IDs anywhere in gameplay logic.
##
## Autoload name: Registry
##
## USAGE:
##   var block := Registry.get_block(block_id)
##   Registry.register_block(my_block_def)
##
## MODDING NOTE:
##   Register content during the mod's _on_mod_loaded() callback, before
##   the world starts generating. IDs are assigned dynamically.
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  BLOCK REGISTRY
# ─────────────────────────────────────────────────────────────────────────────
# Blocks are stored both by auto-assigned integer ID (for voxel storage efficiency)
# and by string name (for mod-friendly lookups that survive ID changes).
var _blocks_by_id   : Dictionary = {}   # int → BlockDefinition
var _blocks_by_name : Dictionary = {}   # String → int (name → id)
var _next_block_id  : int = 1           # 0 is always AIR / empty

# ─────────────────────────────────────────────────────────────────────────────
#  ENTITY REGISTRY
# ─────────────────────────────────────────────────────────────────────────────
var _entities_by_name : Dictionary = {}  # String → EntityDefinition

# ─────────────────────────────────────────────────────────────────────────────
#  ITEM REGISTRY
# ─────────────────────────────────────────────────────────────────────────────
var _items_by_name : Dictionary = {}     # String → ItemDefinition

# ─────────────────────────────────────────────────────────────────────────────
#  BIOME REGISTRY
# ─────────────────────────────────────────────────────────────────────────────
var _biomes_by_name : Dictionary = {}    # String → BiomeDefinition

# ─────────────────────────────────────────────────────────────────────────────
#  INITIALISATION  — load all core data files from res://data/
# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	Logger.info("Registry", "Initialising — loading core data...")
	_load_directory(Constants.DATA_DIR + "blocks/",   _register_block_resource)
	_load_directory(Constants.DATA_DIR + "entities/", _register_entity_resource)
	_load_directory(Constants.DATA_DIR + "items/",    _register_item_resource)
	_load_directory(Constants.DATA_DIR + "biomes/",   _register_biome_resource)
	Logger.info("Registry", "Core data loaded. Blocks: %d | Entities: %d | Items: %d" % [
		_blocks_by_id.size(), _entities_by_name.size(), _items_by_name.size()
	])

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC — BLOCK API
# ─────────────────────────────────────────────────────────────────────────────

## Register a BlockDefinition resource. Returns the assigned integer ID.
func register_block(block_def: Resource) -> int:
	if not block_def.has_method("get_block_name"):
		Logger.error("Registry", "register_block: resource is not a valid BlockDefinition")
		return -1

	var name : String = block_def.get_block_name()
	if name in _blocks_by_name:
		Logger.warn("Registry", "Block already registered: %s" % name)
		return _blocks_by_name[name]

	var id := _next_block_id
	_next_block_id += 1
	_blocks_by_id[id]   = block_def
	_blocks_by_name[name] = id
	Logger.debug("Registry", "Registered block [%d] = '%s'" % [id, name])
	return id

## Get a BlockDefinition by integer ID (fast path for voxel lookups).
func get_block(block_id: int) -> Resource:
	return _blocks_by_id.get(block_id, null)

## Get a BlockDefinition by string name (mod / script friendly).
func get_block_by_name(name: String) -> Resource:
	var id : int = _blocks_by_name.get(name, -1)
	if id == -1:
		return null
	return _blocks_by_id.get(id, null)

## Get the integer ID for a named block. Returns -1 if not found.
func get_block_id(name: String) -> int:
	return _blocks_by_name.get(name, -1)

## Returns all registered block definitions as a Dictionary {id: BlockDefinition}.
func get_all_blocks() -> Dictionary:
	return _blocks_by_id.duplicate()

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC — ENTITY API
# ─────────────────────────────────────────────────────────────────────────────

func register_entity(entity_def: Resource) -> void:
	var name : String = entity_def.get("entity_name")
	if name.is_empty():
		Logger.error("Registry", "register_entity: EntityDefinition missing entity_name")
		return
	_entities_by_name[name] = entity_def
	Logger.debug("Registry", "Registered entity: '%s'" % name)

func get_entity(name: String) -> Resource:
	return _entities_by_name.get(name, null)

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC — ITEM API
# ─────────────────────────────────────────────────────────────────────────────

func register_item(item_def: Resource) -> void:
	var name : String = item_def.get("item_name")
	if name.is_empty():
		Logger.error("Registry", "register_item: ItemDefinition missing item_name")
		return
	_items_by_name[name] = item_def
	Logger.debug("Registry", "Registered item: '%s'" % name)

func get_item(name: String) -> Resource:
	return _items_by_name.get(name, null)

# ─────────────────────────────────────────────────────────────────────────────
#  INTERNAL — Resource file loaders
# ─────────────────────────────────────────────────────────────────────────────

func _load_directory(path: String, callback: Callable) -> void:
	var dir := DirAccess.open(path)
	if not dir:
		Logger.warn("Registry", "Data directory not found: %s" % path)
		return
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while file_name != "":
		if not dir.current_is_dir() and file_name.ends_with(".tres"):
			var full_path := path + file_name
			var res := load(full_path)
			if res:
				callback.call(res)
			else:
				Logger.error("Registry", "Failed to load resource: %s" % full_path)
		file_name = dir.get_next()

func _register_block_resource(res: Resource) -> void:
	register_block(res)

func _register_entity_resource(res: Resource) -> void:
	register_entity(res)

func _register_item_resource(res: Resource) -> void:
	register_item(res)

func _register_biome_resource(res: Resource) -> void:
	var name : String = res.get("biome_name")
	if not name.is_empty():
		_biomes_by_name[name] = res
