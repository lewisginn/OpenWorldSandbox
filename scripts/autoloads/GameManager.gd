## GameManager.gd
## Top-level game state machine. Owns the current GameState and coordinates
## the transition between Menu → Loading → Playing → Paused → etc.
## Also determines at boot whether this instance is a SERVER or CLIENT.
##
## Autoload name: GameManager
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  STATE MACHINE
# ─────────────────────────────────────────────────────────────────────────────
enum GameState {
	INITIALISING,   # Autoloads are still loading
	MAIN_MENU,      # Client is at the title screen
	CONNECTING,     # Client is attempting to reach a server
	LOADING,        # World is streaming in
	PLAYING,        # Normal gameplay
	PAUSED,         # Client pause menu (server keeps ticking)
	GAME_OVER,      # Round/session ended
	SHUTTING_DOWN   # Graceful exit in progress
}

# ─────────────────────────────────────────────────────────────────────────────
#  RUNTIME ROLE
#  Determined once at startup from command-line args. Never changes.
# ─────────────────────────────────────────────────────────────────────────────
enum RuntimeRole { CLIENT, SERVER, LISTEN_SERVER }

var role         : RuntimeRole = RuntimeRole.CLIENT
var current_state: GameState   = GameState.INITIALISING

# ─────────────────────────────────────────────────────────────────────────────
#  CURRENT SESSION INFO
# ─────────────────────────────────────────────────────────────────────────────
var server_address : String = "127.0.0.1"
var server_port    : int    = Constants.DEFAULT_PORT
var local_peer_id  : int    = 1     # 1 = server, >1 = clients

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	_parse_command_line()
	Logger.info("GameManager", "Role: %s | Version: %s" % [
		RuntimeRole.keys()[role], Constants.GAME_VERSION
	])
	_transition_state(GameState.MAIN_MENU if is_client() else GameState.LOADING)

# ─────────────────────────────────────────────────────────────────────────────
#  COMMAND LINE PARSING
#  Supports:
#    --server              → headless dedicated server
#    --listen              → listen server (host + play)
#    --port <PORT>         → override default port
#    --address <IP>        → server IP to connect to (client)
# ─────────────────────────────────────────────────────────────────────────────
func _parse_command_line() -> void:
	var args := OS.get_cmdline_user_args()
	if "--server" in args:
		role = RuntimeRole.SERVER
	elif "--listen" in args:
		role = RuntimeRole.LISTEN_SERVER

	var port_idx := args.find("--port")
	if port_idx != -1 and port_idx + 1 < args.size():
		server_port = int(args[port_idx + 1])

	var addr_idx := args.find("--address")
	if addr_idx != -1 and addr_idx + 1 < args.size():
		server_address = args[addr_idx + 1]

	Logger.debug("GameManager", "CLI args parsed. Role=%s Port=%d Addr=%s" % [
		RuntimeRole.keys()[role], server_port, server_address
	])

# ─────────────────────────────────────────────────────────────────────────────
#  STATE TRANSITIONS
# ─────────────────────────────────────────────────────────────────────────────
func _transition_state(new_state: GameState) -> void:
	var old := current_state
	current_state = new_state
	Logger.info("GameManager", "State: %s → %s" % [
		GameState.keys()[old], GameState.keys()[new_state]
	])
	EventBus.game_state_changed.emit(old, new_state)

func set_state(new_state: GameState) -> void:
	_transition_state(new_state)

# ─────────────────────────────────────────────────────────────────────────────
#  CONVENIENCE HELPERS
# ─────────────────────────────────────────────────────────────────────────────

func is_server() -> bool:
	return role == RuntimeRole.SERVER or role == RuntimeRole.LISTEN_SERVER

func is_client() -> bool:
	return role == RuntimeRole.CLIENT or role == RuntimeRole.LISTEN_SERVER

func is_dedicated_server() -> bool:
	return role == RuntimeRole.SERVER

func is_playing() -> bool:
	return current_state == GameState.PLAYING

## Called to gracefully exit — saves world, disconnects peers, closes app.
func quit_game(delay_sec: float = 0.5) -> void:
	Logger.info("GameManager", "Quit requested. Shutting down in %.1fs..." % delay_sec)
	_transition_state(GameState.SHUTTING_DOWN)
	await get_tree().create_timer(delay_sec).timeout
	get_tree().quit()
