## ModLoader.gd
## Discovers, validates, and loads mod .pck packages at runtime.
## Mods are self-contained Godot export packages placed in user://mods/.
##
## Autoload name: ModLoader
##
## MOD STRUCTURE (inside a .pck):
##   /mod_info.json        ← required metadata
##   /scripts/             ← mod GDScript files
##   /scenes/              ← mod scenes
##   /data/                ← mod block/entity/item .tres files
##   /mod_main.gd          ← entry point, must have _on_mod_loaded() method
##
## mod_info.json format:
##   {
##     "id":           "my_cool_mod",
##     "name":         "My Cool Mod",
##     "version":      "1.0.0",
##     "author":       "ModderName",
##     "game_version": "0.1.0",    ← minimum game version required
##     "dependencies": []          ← list of mod IDs this mod needs loaded first
##   }
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  STATE
# ─────────────────────────────────────────────────────────────────────────────
var loaded_mods   : Dictionary = {}    # mod_id → { info, instance }
var load_order    : Array      = []    # ordered list of mod_ids

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	_ensure_mods_directory()
	_discover_and_load_mods()

# ─────────────────────────────────────────────────────────────────────────────
#  DISCOVERY
# ─────────────────────────────────────────────────────────────────────────────
func _discover_and_load_mods() -> void:
	var dir := DirAccess.open(Constants.MODS_DIR)
	if not dir:
		Logger.info("ModLoader", "No mods directory found — skipping.")
		return

	var candidates : Array[Dictionary] = []

	dir.list_dir_begin()
	var file_name := dir.get_next()
	while file_name != "":
		if file_name.ends_with(".pck"):
			var full_path := Constants.MODS_DIR + file_name
			var info := _read_mod_info(full_path, file_name)
			if info:
				candidates.append({ "path": full_path, "info": info })
		file_name = dir.get_next()

	# Sort by dependency graph (simple topological sort)
	var sorted := _sort_by_dependencies(candidates)

	for mod in sorted:
		_load_mod(mod["path"], mod["info"])

	Logger.info("ModLoader", "Mod loading complete. Loaded: %d" % loaded_mods.size())

# ─────────────────────────────────────────────────────────────────────────────
#  LOADING
# ─────────────────────────────────────────────────────────────────────────────
func _load_mod(pck_path: String, info: Dictionary) -> void:
	var mod_id : String = info.get("id", "unknown")

	# Check game version compatibility
	var required_version : String = info.get("game_version", "0.0.0")
	if not _is_version_compatible(required_version, Constants.GAME_VERSION):
		var msg := "Mod '%s' requires game version %s (current: %s)" % [
			mod_id, required_version, Constants.GAME_VERSION
		]
		Logger.warn("ModLoader", msg)
		EventBus.mod_load_failed.emit(mod_id, msg)
		return

	# Check all dependencies are already loaded
	for dep_id in info.get("dependencies", []):
		if dep_id not in loaded_mods:
			var msg := "Mod '%s' missing dependency: %s" % [mod_id, dep_id]
			Logger.error("ModLoader", msg)
			EventBus.mod_load_failed.emit(mod_id, msg)
			return

	# Load the .pck into the resource system
	if not ProjectSettings.load_resource_pack(pck_path):
		var msg := "Failed to load .pck for mod: %s" % mod_id
		Logger.error("ModLoader", msg)
		EventBus.mod_load_failed.emit(mod_id, msg)
		return

	# Instantiate mod entry point and call its registration hook
	var main_script_path := "res://mods/%s/mod_main.gd" % mod_id
	if ResourceLoader.exists(main_script_path):
		var mod_script : GDScript = load(main_script_path)
		var mod_instance := Node.new()
		mod_instance.set_script(mod_script)
		add_child(mod_instance)

		if mod_instance.has_method("_on_mod_loaded"):
			mod_instance._on_mod_loaded(Registry, EventBus)

		loaded_mods[mod_id] = {
			"info":     info,
			"instance": mod_instance
		}
		load_order.append(mod_id)
		Logger.info("ModLoader", "Loaded mod: '%s' v%s by %s" % [
			info.get("name", mod_id),
			info.get("version", "?"),
			info.get("author", "Unknown")
		])
		EventBus.mod_loaded.emit(mod_id, info.get("version", "?"))
	else:
		Logger.warn("ModLoader", "Mod '%s' has no mod_main.gd — assets loaded but no init hook." % mod_id)

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC API
# ─────────────────────────────────────────────────────────────────────────────

func is_mod_loaded(mod_id: String) -> bool:
	return mod_id in loaded_mods

func get_mod_info(mod_id: String) -> Dictionary:
	return loaded_mods.get(mod_id, {}).get("info", {})

# ─────────────────────────────────────────────────────────────────────────────
#  INTERNAL HELPERS
# ─────────────────────────────────────────────────────────────────────────────

func _read_mod_info(pck_path: String, file_name: String) -> Dictionary:
	# We need to load the .pck temporarily to read mod_info.json — instead, we
	# check for a sidecar .json with the same name for pre-load metadata.
	# Convention: MyCoolMod.pck + MyCoolMod.json in the same mods folder.
	var json_path := pck_path.replace(".pck", ".json")
	if not FileAccess.file_exists(json_path):
		Logger.warn("ModLoader", "No sidecar .json for %s — cannot validate." % file_name)
		return {}

	var file := FileAccess.open(json_path, FileAccess.READ)
	if not file:
		return {}

	var text := file.get_as_text()
	var json := JSON.new()
	if json.parse(text) != OK:
		Logger.error("ModLoader", "Invalid JSON in %s" % json_path)
		return {}

	return json.get_data()

func _ensure_mods_directory() -> void:
	DirAccess.make_dir_recursive_absolute(Constants.MODS_DIR)

func _is_version_compatible(required: String, current: String) -> bool:
	# Simple semver major.minor check — mods require current >= required major
	var req   := required.split(".")
	var cur   := current.split(".")
	if req.size() < 1 or cur.size() < 1:
		return true
	return int(cur[0]) >= int(req[0])

func _sort_by_dependencies(mods: Array) -> Array:
	# Simple topological sort — handles single-level dependencies for now
	var sorted    : Array = []
	var remaining : Array = mods.duplicate()
	var loaded_ids: Array = []
	var max_passes := remaining.size() + 1

	while remaining.size() > 0 and max_passes > 0:
		max_passes -= 1
		var unblocked : Array = []
		var still_blocked : Array = []
		for mod in remaining:
			var deps : Array = mod["info"].get("dependencies", [])
			if deps.all(func(d): return d in loaded_ids):
				unblocked.append(mod)
			else:
				still_blocked.append(mod)
		for mod in unblocked:
			sorted.append(mod)
			loaded_ids.append(mod["info"].get("id", ""))
		remaining = still_blocked

	if remaining.size() > 0:
		Logger.error("ModLoader", "Circular dependency detected in mods!")

	return sorted
