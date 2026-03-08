## NetworkManager.gd
## Manages the ENet multiplayer lifecycle: hosting, connecting, and disconnecting.
## This is the ONLY place that directly touches Godot's MultiplayerAPI.
##
## Autoload name: NetworkManager
##
## USAGE (Server):
##   NetworkManager.start_server(7777)
##
## USAGE (Client):
##   NetworkManager.connect_to_server("192.168.1.10", 7777)
##
## ARCHITECTURE NOTE:
##   All game RPCs use Godot's @rpc decorator and multiplayer.get_unique_id().
##   The server always has peer ID 1. Clients have IDs 2..N.
##   Authority checks: use multiplayer.is_server() inside RPC handlers.
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  STATE
# ─────────────────────────────────────────────────────────────────────────────
var _peer     : ENetMultiplayerPeer = null
var is_active : bool = false

# Map of peer_id → { username, join_time, ping }
var connected_peers : Dictionary = {}

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	# Wire up Godot's built-in multiplayer signals to our EventBus
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

	# Auto-start based on GameManager role
	if GameManager.is_dedicated_server():
		start_server(GameManager.server_port)
	elif GameManager.is_client() and OS.get_cmdline_user_args().has("--autoconnect"):
		connect_to_server(GameManager.server_address, GameManager.server_port)

# ─────────────────────────────────────────────────────────────────────────────
#  SERVER
# ─────────────────────────────────────────────────────────────────────────────

## Start an ENet server. Returns OK or error code.
func start_server(port: int = Constants.DEFAULT_PORT,
				  max_clients: int = Constants.MAX_PLAYERS) -> Error:
	_peer = ENetMultiplayerPeer.new()
	var err := _peer.create_server(port, max_clients)
	if err != OK:
		Logger.error("NetworkManager", "Failed to start server on port %d: %s" % [port, error_string(err)])
		return err

	multiplayer.multiplayer_peer = _peer
	is_active = true
	Logger.info("NetworkManager", "Server started on port %d (max %d clients)" % [port, max_clients])
	EventBus.server_ready.emit(port)
	return OK

## Gracefully shut down the server, kicking all clients with a reason.
func stop_server(reason: String = "Server shutting down") -> void:
	if not GameManager.is_server():
		Logger.warn("NetworkManager", "stop_server() called on non-server instance")
		return
	Logger.info("NetworkManager", "Stopping server: %s" % reason)
	# TODO: broadcast shutdown message to all clients before closing
	_peer.close()
	is_active = false

# ─────────────────────────────────────────────────────────────────────────────
#  CLIENT
# ─────────────────────────────────────────────────────────────────────────────

## Connect to a remote server. Returns OK or error code.
func connect_to_server(address: String, port: int = Constants.DEFAULT_PORT) -> Error:
	_peer = ENetMultiplayerPeer.new()
	var err := _peer.create_client(address, port)
	if err != OK:
		Logger.error("NetworkManager", "Failed to create client for %s:%d: %s" % [address, port, error_string(err)])
		return err

	multiplayer.multiplayer_peer = _peer
	is_active = true
	Logger.info("NetworkManager", "Connecting to %s:%d..." % [address, port])
	return OK

## Disconnect from server gracefully.
func disconnect_from_server(reason: String = "Client quit") -> void:
	if not GameManager.is_client():
		return
	Logger.info("NetworkManager", "Disconnecting: %s" % reason)
	_peer.close()
	is_active = false

# ─────────────────────────────────────────────────────────────────────────────
#  PEER MANAGEMENT
# ─────────────────────────────────────────────────────────────────────────────

func get_peer_count() -> int:
	return connected_peers.size()

func get_local_id() -> int:
	return multiplayer.get_unique_id()

## Returns true if this peer is the authoritative server.
func is_server_authority() -> bool:
	return multiplayer.is_server()

# ─────────────────────────────────────────────────────────────────────────────
#  INTERNAL — Multiplayer signal handlers
# ─────────────────────────────────────────────────────────────────────────────

func _on_peer_connected(id: int) -> void:
	Logger.info("NetworkManager", "Peer connected: %d" % id)
	connected_peers[id] = {
		"username":  "Player_%d" % id,   # Replaced after handshake
		"join_time": Time.get_unix_time_from_system(),
		"ping":      0
	}
	GameManager.local_peer_id = multiplayer.get_unique_id()
	EventBus.player_connected.emit(id, connected_peers[id]["username"])

func _on_peer_disconnected(id: int) -> void:
	Logger.info("NetworkManager", "Peer disconnected: %d" % id)
	connected_peers.erase(id)
	EventBus.player_disconnected.emit(id)

func _on_connected_to_server() -> void:
	Logger.info("NetworkManager", "Connected to server. Local peer ID: %d" % multiplayer.get_unique_id())
	GameManager.local_peer_id = multiplayer.get_unique_id()
	EventBus.client_connected_to_server.emit()

func _on_connection_failed() -> void:
	Logger.error("NetworkManager", "Connection to server failed.")
	is_active = false
	EventBus.client_disconnected.emit("Connection failed")

func _on_server_disconnected() -> void:
	Logger.warn("NetworkManager", "Server disconnected.")
	is_active = false
	connected_peers.clear()
	EventBus.client_disconnected.emit("Server closed")
