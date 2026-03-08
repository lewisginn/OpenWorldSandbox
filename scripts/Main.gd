## Main.gd
## Root scene bootstrap. Decides whether to run as server or client,
## spawns the local player, and wires up the pause menu.
extends Node

# ─────────────────────────────────────────────────────────────────────────────
const PLAYER_SCENE := preload("res://scenes/entities/Player.tscn")
const HUD_SCENE    := preload("res://scenes/ui/HUD.tscn")

@onready var world      : Node3D = $World
@onready var ui_layer   : CanvasLayer = $UILayer

var _local_player : Node = null
var _hud          : Node = null

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	Logger.info("Main", "Scene loaded. Role: %s" % GameManager.RuntimeRole.keys()[GameManager.role])

	if GameManager.is_dedicated_server():
		# Pure headless server — no player or UI needed
		Logger.info("Main", "Running as dedicated server. No local player spawned.")
		return

	# ── Client / Listen-Server / Offline ─────────────────────────────────────
	_spawn_local_player()
	_spawn_hud()

	# Connect pause menu signals (HUD exposes these)
	EventBus.game_state_changed.connect(_on_game_state_changed)

	# Milestone 1.5: apply server position corrections to the local player.
	# NetworkSyncComponent emits this signal when the server's authoritative
	# position diverges from the client-predicted position.
	EventBus.entity_correction_needed.connect(_on_entity_correction_needed)

# ─────────────────────────────────────────────────────────────────────────────
#  PLAYER SPAWN
# ─────────────────────────────────────────────────────────────────────────────
func _spawn_local_player() -> void:
	_local_player = PLAYER_SCENE.instantiate()
	_local_player.owner_peer_id = NetworkManager.get_local_id()
	_local_player.entity_id     = NetworkManager.get_local_id()

	world.add_child(_local_player)
	_local_player.global_position = world.get_spawn_position()

	Logger.info("Main", "Local player spawned at %s" % str(_local_player.global_position))
	GameManager.set_state(GameManager.GameState.PLAYING)

# ─────────────────────────────────────────────────────────────────────────────
#  HUD SPAWN
# ─────────────────────────────────────────────────────────────────────────────
func _spawn_hud() -> void:
	_hud = HUD_SCENE.instantiate()
	ui_layer.add_child(_hud)

	# Wire HUD quit signal
	if _hud.has_signal("quit_requested"):
		_hud.quit_requested.connect(_on_quit_requested)

# ─────────────────────────────────────────────────────────────────────────────
#  INPUT — global Escape is handled here so it works even if mouse is captured
# ─────────────────────────────────────────────────────────────────────────────
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_toggle_pause()

func _toggle_pause() -> void:
	if GameManager.current_state == GameManager.GameState.PLAYING:
		GameManager.set_state(GameManager.GameState.PAUSED)
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		get_tree().paused = false  # Keep physics running on server; just show menu
		if _hud:
			_hud.show_pause_menu()
	elif GameManager.current_state == GameManager.GameState.PAUSED:
		GameManager.set_state(GameManager.GameState.PLAYING)
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		if _hud:
			_hud.hide_pause_menu()

# ─────────────────────────────────────────────────────────────────────────────
#  SIGNAL HANDLERS
# ─────────────────────────────────────────────────────────────────────────────
func _on_game_state_changed(_old: int, new_state: int) -> void:
	# Re-sync mouse capture state whenever game state changes externally
	if new_state == GameManager.GameState.PLAYING:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif new_state == GameManager.GameState.PAUSED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _on_quit_requested() -> void:
	Logger.info("Main", "Quit requested from pause menu.")
	GameManager.quit_game(0.2)

## Smoothly blend the local player toward the server-authoritative position.
## Called by NetworkSyncComponent via EventBus when a correction is needed.
## @param entity_id    int     The entity to correct (must match local player).
## @param server_pos   Vector3 Authoritative world position from server.
## @param server_rot_y float   Authoritative Y rotation (radians).
## @param blend        float   Lerp factor [0..1] — 1.0 snaps immediately.
func _on_entity_correction_needed(
		entity_id: int,
		server_pos: Vector3,
		server_rot_y: float,
		blend: float) -> void:
	if not _local_player:
		return
	if (_local_player as BaseEntity).entity_id != entity_id:
		return  # Correction is for a different entity

	# Blend position and rotation toward the server's authoritative values.
	_local_player.position   = _local_player.position.lerp(server_pos, blend)
	_local_player.rotation.y = lerp_angle(_local_player.rotation.y, server_rot_y, blend)
