## BlockDefinition.gd
## Data-only resource describing a block type.
## Create .tres instances of this in res://data/blocks/ for each block type.
## The Registry autoload discovers and registers these at startup.
##
## MODDING: Add new block types by dropping new .tres files into
##           the mod's /data/blocks/ folder — no code changes needed.
class_name BlockDefinition
extends Resource

# ─────────────────────────────────────────────────────────────────────────────
#  IDENTITY
# ─────────────────────────────────────────────────────────────────────────────
@export var block_name    : String = ""         # Unique string ID e.g. "grass", "stone"
@export var display_name  : String = "Block"    # Human-readable label for UI

# ─────────────────────────────────────────────────────────────────────────────
#  VISUAL
# ─────────────────────────────────────────────────────────────────────────────
@export var texture_top    : Texture2D = null   # Top face
@export var texture_side   : Texture2D = null   # Side faces
@export var texture_bottom : Texture2D = null   # Bottom face (null = use side)
@export var is_transparent : bool      = false  # Skip back-face culling for glass etc.
@export var emit_light     : bool      = false
@export var light_color    : Color     = Color.WHITE

# ─────────────────────────────────────────────────────────────────────────────
#  PHYSICS & GAMEPLAY
# ─────────────────────────────────────────────────────────────────────────────
@export var is_solid       : bool  = true       # Blocks movement
@export var is_collidable  : bool  = true       # Has collision mesh
@export var hardness       : float = 1.0        # Time in seconds to break with bare hands
@export var blast_resistance: float = 1.0       # Resistance to explosions

# ─────────────────────────────────────────────────────────────────────────────
#  DROPS
# ─────────────────────────────────────────────────────────────────────────────
@export var drop_item_name : String = ""        # Item name from Registry (empty = drop self)
@export var drop_quantity  : int    = 1

# ─────────────────────────────────────────────────────────────────────────────
#  REQUIRED by Registry.register_block() — returns the unique string ID.
func get_block_name() -> String:
	return block_name
