## Constants.gd
## Global, read-only constants. Loaded FIRST by the autoload system.
## Never place mutable state here — use GameManager for that.
## Autoload name: Constants
extends Node

# ─────────────────────────────────────────────
#  VERSION
#  Major version mismatch = server rejects client.
# ─────────────────────────────────────────────
const GAME_VERSION        := "0.1.0"
const PROTOCOL_VERSION    := 1          # Increment on breaking network changes
const MIN_CLIENT_PROTOCOL := 1          # Oldest client protocol server accepts

# ─────────────────────────────────────────────
#  NETWORKING
# ─────────────────────────────────────────────
const DEFAULT_PORT        := 7777
const MAX_PLAYERS         := 64
const SERVER_TICK_RATE    := 20         # Ticks per second (authoritative)
const SERVER_TICK_MS      := 1000.0 / SERVER_TICK_RATE

# ─────────────────────────────────────────────
#  WORLD
# ─────────────────────────────────────────────
const CHUNK_SIZE_X        := 16         # Voxels per chunk (X axis)
const CHUNK_SIZE_Y        := 256        # Voxels per chunk (Y axis / height)
const CHUNK_SIZE_Z        := 16         # Voxels per chunk (Z axis)
const VOXEL_SIZE          := 1.0        # Metres per voxel
const RENDER_DISTANCE     := 8          # Chunks in each direction to load
const WORLD_SEED          := 12345      # Default seed; overridden by server config

# ─────────────────────────────────────────────
#  PLAYER
# ─────────────────────────────────────────────
const PLAYER_WALK_SPEED   := 5.0
const PLAYER_SPRINT_SPEED := 9.0
const PLAYER_JUMP_FORCE   := 5.0
const PLAYER_GRAVITY      := 9.8

# ─────────────────────────────────────────────
#  PATHS (runtime directories)
# ─────────────────────────────────────────────
const MODS_DIR            := "user://mods/"
const SAVES_DIR           := "user://saves/"
const LOGS_DIR            := "user://logs/"
const DATA_DIR            := "res://data/"

# ─────────────────────────────────────────────
#  LAYER MASKS  (assign physics layers by name)
# ─────────────────────────────────────────────
const LAYER_TERRAIN       := 1
const LAYER_ENTITY        := 2
const LAYER_ITEM_DROP     := 4
const LAYER_TRIGGER       := 8
