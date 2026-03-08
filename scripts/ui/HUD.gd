## HUD.gd
## Manages all in-game UI: the gameplay overlay and the pause menu.
## Attach to: scenes/ui/HUD.tscn root node (Control).
extends Control

# ─────────────────────────────────────────────────────────────────────────────
#  SIGNALS
# ─────────────────────────────────────────────────────────────────────────────
## Emitted when the player clicks "Quit to Desktop" in the pause menu.
signal quit_requested

# ─────────────────────────────────────────────────────────────────────────────
#  NODE REFERENCES
# ─────────────────────────────────────────────────────────────────────────────
@onready var gameplay_overlay : Control = $GameplayOverlay
@onready var pause_menu       : Control = $PauseMenu
@onready var crosshair        : Control = $GameplayOverlay/Crosshair
@onready var debug_label      : Label   = $GameplayOverlay/DebugLabel
@onready var version_label    : Label   = $GameplayOverlay/VersionLabel

# Pause menu buttons
@onready var btn_resume  : Button = $PauseMenu/Panel/VBox/BtnResume
@onready var btn_quit    : Button = $PauseMenu/Panel/VBox/BtnQuit

# ─────────────────────────────────────────────────────────────────────────────
#  STATE
# ─────────────────────────────────────────────────────────────────────────────
var _is_paused : bool = false
var _fps_timer : float = 0.0

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	# Wire pause menu buttons
	btn_resume.pressed.connect(_on_resume_pressed)
	btn_quit.pressed.connect(_on_quit_pressed)

	# Initial state: gameplay visible, pause hidden
	gameplay_overlay.show()
	pause_menu.hide()

	# Version watermark
	if version_label:
		version_label.text = "v%s" % Constants.GAME_VERSION

	# Ensure this UI layer doesn't block gameplay input when unpaused
	mouse_filter = Control.MOUSE_FILTER_IGNORE

# ─────────────────────────────────────────────────────────────────────────────
#  DEBUG OVERLAY — updates every ~0.25s to avoid spam
# ─────────────────────────────────────────────────────────────────────────────
func _process(delta: float) -> void:
	_fps_timer += delta
	if _fps_timer >= 0.25:
		_fps_timer = 0.0
		_update_debug_label()

func _update_debug_label() -> void:
	if not debug_label:
		return
	debug_label.text = "FPS: %d" % Engine.get_frames_per_second()

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC — called by Main.gd
# ─────────────────────────────────────────────────────────────────────────────
func show_pause_menu() -> void:
	_is_paused = true
	pause_menu.show()
	crosshair.hide()
	mouse_filter = Control.MOUSE_FILTER_STOP  # Let pause menu receive clicks

func hide_pause_menu() -> void:
	_is_paused = false
	pause_menu.hide()
	crosshair.show()
	mouse_filter = Control.MOUSE_FILTER_IGNORE

# ─────────────────────────────────────────────────────────────────────────────
#  BUTTON HANDLERS
# ─────────────────────────────────────────────────────────────────────────────
func _on_resume_pressed() -> void:
	hide_pause_menu()
	# Signal back to Main.gd which re-captures the mouse
	GameManager.set_state(GameManager.GameState.PLAYING)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _on_quit_pressed() -> void:
	quit_requested.emit()
