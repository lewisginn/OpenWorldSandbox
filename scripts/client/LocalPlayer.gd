## LocalPlayer.gd
## Handles LOCAL input for the player THIS client controls.
## Reads WASD + mouse, builds a PlayerInputPacket, and sends it to the server.
## Also drives the camera and performs client-side movement prediction.
##
## Attach to: the Player scene for the locally controlled peer.
## NODE STRUCTURE (Player.tscn):
##   Player (CharacterBody3D / BaseEntity)
##   ├── Mesh (MeshInstance3D)
##   ├── CollisionShape3D
##   ├── HealthComponent
##   ├── MovementComponent
##   ├── CameraPivot (Node3D)
##   │   └── Camera3D
##   └── LocalPlayer.gd  ← this script
class_name LocalPlayer
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  CAMERA CONFIG
# ─────────────────────────────────────────────────────────────────────────────
@export var mouse_sensitivity : float = 0.002
@export var camera_min_pitch  : float = -85.0
@export var camera_max_pitch  : float = 85.0

# ─────────────────────────────────────────────────────────────────────────────
#  NODE REFERENCES  (assign in scene tree)
# ─────────────────────────────────────────────────────────────────────────────
@onready var camera_pivot : Node3D  = $"../CameraPivot"
@onready var camera       : Camera3D = $"../CameraPivot/Camera3D"
@onready var entity       : BaseEntity = get_parent() as BaseEntity

# ─────────────────────────────────────────────────────────────────────────────
#  STATE
# ─────────────────────────────────────────────────────────────────────────────
var _camera_pitch : float = 0.0
var _mouse_delta  : Vector2 = Vector2.ZERO

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	# Only activate input processing for the locally controlled player
	if not entity or not entity.is_local_authority():
		set_process(false)
		set_physics_process(false)
		set_process_input(false)
		return

	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	camera.current   = true
	Logger.info("LocalPlayer", "Local input active for peer %d" % multiplayer.get_unique_id())

# ─────────────────────────────────────────────────────────────────────────────
#  INPUT HANDLING
# ─────────────────────────────────────────────────────────────────────────────

func _input(event: InputEvent) -> void:
	# Capture mouse look
	if event is InputEventMouseMotion:
		_mouse_delta += event.relative

	# Toggle mouse capture with Escape
	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if \
			Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else \
			Input.MOUSE_MODE_CAPTURED

func _physics_process(delta: float) -> void:
	# ── Camera rotation ──────────────────────────────────────────────────────
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		# Horizontal look: rotate the entity (or a yaw node) on Y axis
		entity.rotate_y(-_mouse_delta.x * mouse_sensitivity)

		# Vertical look: pitch the camera pivot clamped to avoid flipping
		_camera_pitch = clampf(
			_camera_pitch - _mouse_delta.y * mouse_sensitivity,
			deg_to_rad(camera_min_pitch),
			deg_to_rad(camera_max_pitch)
		)
		camera_pivot.rotation.x = _camera_pitch

	_mouse_delta = Vector2.ZERO

	# ── Build input vector (relative to camera facing) ───────────────────────
	var raw_dir := Vector3.ZERO
	if Input.is_action_pressed("move_forward"):  raw_dir.z -= 1.0
	if Input.is_action_pressed("move_backward"): raw_dir.z += 1.0
	if Input.is_action_pressed("move_left"):     raw_dir.x -= 1.0
	if Input.is_action_pressed("move_right"):    raw_dir.x += 1.0

	# Transform direction to world space based on entity's current yaw
	var world_dir := (entity.global_transform.basis * raw_dir).normalized()
	world_dir.y = 0  # Prevent flying — gravity handles vertical

	var sprinting := Input.is_action_pressed("sprint")
	var jumping   := Input.is_action_just_pressed("jump")

	# ── Client-side prediction: apply locally for responsive feel ────────────
	if entity.movement_component:
		entity.movement_component.apply_input(world_dir, sprinting, jumping)
		entity.movement_component.physics_tick(delta)

	# ── Send authoritative input to server ───────────────────────────────────
	_send_input_to_server(world_dir, sprinting, jumping)

# ─────────────────────────────────────────────────────────────────────────────
#  NETWORK — Send input packet to server
# ─────────────────────────────────────────────────────────────────────────────

## Sends the current frame's input to the server for authoritative processing.
## The server validates, simulates, and broadcasts the resulting position.
func _send_input_to_server(direction: Vector3, sprinting: bool, jumping: bool) -> void:
	if not NetworkManager.is_active:
		return  # No network — single-player headless test mode

	var packet := {
		"type":      "player_input",
		"peer_id":   multiplayer.get_unique_id(),
		"dir_x":     direction.x,
		"dir_y":     direction.y,
		"dir_z":     direction.z,
		"sprinting": sprinting,
		"jumping":   jumping,
		"timestamp": Time.get_ticks_msec(),
	}

	# RPC to the server (peer 1)
	_rpc_send_input.rpc_id(1, packet)

@rpc("any_peer", "unreliable_ordered")
func _rpc_send_input(packet: Dictionary) -> void:
	# ── This runs on the SERVER ──────────────────────────────────────────────
	# Validate the sender is who they claim to be.
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id != packet.get("peer_id", -1):
		Logger.warn("LocalPlayer", "Input packet peer_id mismatch from %d" % sender_id)
		return

	# Deserialise the raw dictionary into a typed PlayerInputPacket.
	var input_packet := PlayerInputPacket.from_dict({
		"pid": sender_id,
		"dx":  packet.get("dir_x", 0.0),
		"dy":  packet.get("dir_y", 0.0),
		"dz":  packet.get("dir_z", 0.0),
		"yaw":   packet.get("yaw",   0.0),
		"pitch": packet.get("pitch", 0.0),
		"sp": packet.get("sprinting", false),
		"jp": packet.get("jumping",   false),
		"ia": false,
		"ts": packet.get("timestamp", 0),
	})

	# Route to PlayerSessionManager so it queues the input for the next server tick.
	# ServerMain owns session_manager as a direct property on the ServerMain node.
	var server_main := get_tree().get_root().find_child("ServerMain", true, false)
	if server_main:
		var psm : PlayerSessionManager = server_main.get("session_manager")
		if psm:
			psm.queue_player_input(sender_id, input_packet)
			return

	Logger.debug("LocalPlayer", "Server received input from peer %d (PSM not yet available)" % sender_id)
