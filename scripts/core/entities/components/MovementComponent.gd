## MovementComponent.gd
## Handles character movement physics for any BaseEntity.
## On server: processes input packets and updates authoritative position.
## On client (local player): applies local prediction, then corrects to server state.
##
## Add as a child of any CharacterBody3D entity.
class_name MovementComponent
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  CONFIG (tweak per entity type via Inspector or EntityDefinition resource)
# ─────────────────────────────────────────────────────────────────────────────
@export var walk_speed   : float = Constants.PLAYER_WALK_SPEED
@export var sprint_speed : float = Constants.PLAYER_SPRINT_SPEED
@export var jump_force   : float = Constants.PLAYER_JUMP_FORCE
@export var gravity      : float = Constants.PLAYER_GRAVITY

# ─────────────────────────────────────────────────────────────────────────────
#  STATE
# ─────────────────────────────────────────────────────────────────────────────
var _parent : CharacterBody3D = null

## Accumulated velocity — modified by input and gravity each physics frame.
var _velocity : Vector3 = Vector3.ZERO

## Last input direction received (can be from local input OR network packet).
var input_direction : Vector3 = Vector3.ZERO
var is_sprinting    : bool    = false
var wants_jump      : bool    = false

# ─────────────────────────────────────────────────────────────────────────────
const GROUP := "component"
const component_name := "movement"

func _ready() -> void:
	add_to_group(GROUP)
	_parent = get_parent() as CharacterBody3D
	if not _parent:
		Logger.error("MovementComponent", "Parent is not CharacterBody3D!")

# ─────────────────────────────────────────────────────────────────────────────
#  PHYSICS TICK  — called each physics frame via parent entity
# ─────────────────────────────────────────────────────────────────────────────
func physics_tick(delta: float) -> void:
	if not _parent:
		return

	# Gravity
	if not _parent.is_on_floor():
		_velocity.y -= gravity * delta
	else:
		if _velocity.y < 0:
			_velocity.y = 0.0

	# Jump
	if wants_jump and _parent.is_on_floor():
		_velocity.y = jump_force
		wants_jump = false

	# Horizontal movement
	var speed     := sprint_speed if is_sprinting else walk_speed
	var move_dir  := input_direction.normalized()
	_velocity.x   = move_dir.x * speed
	_velocity.z   = move_dir.z * speed

	_parent.velocity = _velocity
	_parent.move_and_slide()

	# Sync velocity back (move_and_slide may modify it — e.g. sliding on slopes)
	_velocity = _parent.velocity

# ─────────────────────────────────────────────────────────────────────────────
#  INPUT APPLICATION
#  Call from LocalPlayer.gd (client) or from a server-side AI system.
# ─────────────────────────────────────────────────────────────────────────────

## Apply a movement intention. Safe to call from input or network packets.
## @param direction  Vector3  Normalised movement direction in world space.
## @param sprinting  bool     Whether sprint is held.
## @param jump       bool     Whether jump was pressed this frame.
func apply_input(direction: Vector3, sprinting: bool, jump: bool) -> void:
	input_direction = direction
	is_sprinting    = sprinting
	if jump:
		wants_jump = true  # Latched until consumed in physics_tick

# ─────────────────────────────────────────────────────────────────────────────
#  SERIALISATION (for network packets and save data)
# ─────────────────────────────────────────────────────────────────────────────

func get_state() -> Dictionary:
	return {
		"velocity":  { "x": _velocity.x, "y": _velocity.y, "z": _velocity.z },
		"on_floor":  _parent.is_on_floor() if _parent else false,
	}

func apply_state(state: Dictionary) -> void:
	var v = state.get("velocity", {})
	_velocity = Vector3(v.get("x", 0.0), v.get("y", 0.0), v.get("z", 0.0))
