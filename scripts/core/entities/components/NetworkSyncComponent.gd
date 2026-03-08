## NetworkSyncComponent.gd
## Handles client-side interpolation of server-authoritative entity state.
## On the SERVER: captures and broadcasts authoritative snapshots each tick.
## On the CLIENT (remote entities): smoothly interpolates between received
##   snapshots so remote players move fluidly rather than teleporting.
##
## Architecture:
##   - Server ticks at 20 TPS → one snapshot per 50ms.
##   - Client renders at uncapped FPS → must interpolate between snapshots.
##   - We buffer the last N snapshots and render slightly behind real-time
##     (by INTERPOLATION_DELAY_MS) to always have two points to lerp between.
##   - Local player does NOT use interpolation — it uses client-side prediction
##     in MovementComponent and only applies server corrections.
##
## Add as a child node of any BaseEntity that needs network position sync.
## Attach to: Player.tscn, NPC scenes, and any networked physics object.
class_name NetworkSyncComponent
extends Node

# ─────────────────────────────────────────────────────────────────────────────
#  CONFIG
# ─────────────────────────────────────────────────────────────────────────────

## How far behind real time (ms) we render, to always have a future snapshot.
## At 20 TPS (50ms ticks) a 100ms delay gives us a two-snapshot buffer.
@export var interpolation_delay_ms : float = 100.0

## Max snapshots to buffer. At 20 TPS this is ~1 second of history.
@export var max_snapshot_buffer    : int   = 24

## Teleport the entity if server correction exceeds this distance (metres).
## Prevents rubber-banding across impossible gaps.
@export var teleport_threshold     : float = 10.0

## How aggressively to correct client-predicted position toward server state.
## 1.0 = instant snap; 0.1 = slow drift. Tuned to feel responsive but smooth.
@export var correction_speed       : float = 0.3

# ─────────────────────────────────────────────────────────────────────────────
#  CONSTANTS
# ─────────────────────────────────────────────────────────────────────────────
const component_id   := "network_sync"
const GROUP          := "component"

# ─────────────────────────────────────────────────────────────────────────────
#  STATE
# ─────────────────────────────────────────────────────────────────────────────

## Ring buffer of received snapshots: Array[Dictionary].
## Each: { "ts": int, "pos": Vector3, "rot_y": float, "vel": Vector3 }
var _snapshots     : Array[Dictionary] = []

var _entity        : BaseEntity = null
var _is_local      : bool       = false   # Set true for the locally-controlled player

## Tracks how much time has elapsed on the CLIENT since last snapshot receipt.
## Used to derive render timestamp = (server_now - delay).
var _client_time   : float      = 0.0    # ms

## Last authoritative snapshot received from the server (for corrections).
var _last_server_snapshot : Dictionary = {}

## Whether we've received at least two snapshots (needed before interpolating).
var _ready_to_interpolate : bool = false

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	add_to_group(GROUP)
	_entity = get_parent() as BaseEntity
	if not _entity:
		Logger.error("NetworkSyncComponent", "Parent is not BaseEntity!")
		return

	# Determine if this is the local player's entity or a remote entity.
	_is_local = _entity.is_local_authority()
	Logger.debug("NetworkSyncComponent",
		"Attached to entity %d | local=%s" % [_entity.entity_id, str(_is_local)])

# ─────────────────────────────────────────────────────────────────────────────
#  PROCESS — Client-side interpolation each frame
# ─────────────────────────────────────────────────────────────────────────────

func _process(delta: float) -> void:
	# Only the CLIENT runs interpolation, and only for REMOTE entities.
	# Local player uses client-side prediction; server doesn't render.
	if GameManager.is_server() or _is_local:
		return

	if not _ready_to_interpolate:
		return

	_client_time += delta * 1000.0  # Convert seconds → milliseconds

	# The render time is slightly behind real-time to guarantee two snapshots.
	var render_time := _client_time - interpolation_delay_ms
	_interpolate_to(render_time)

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC — SERVER SIDE: Capture state for broadcast
# ─────────────────────────────────────────────────────────────────────────────

## Called by TickSystem (or ServerMain) once per server tick.
## Returns a Dictionary ready to be sent over the network.
func capture_snapshot() -> Dictionary:
	if not _entity:
		return {}
	var snap := {
		"ts":    Time.get_ticks_msec(),
		"pos":   _pack_vector3(_entity.position),
		"rot_y": _entity.rotation.y,
		"vel":   _pack_vector3(_entity.velocity if _entity.has_method("get_velocity") else Vector3.ZERO),
		"eid":   _entity.entity_id,
	}
	return snap

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC — CLIENT SIDE: Receive snapshot from server
# ─────────────────────────────────────────────────────────────────────────────

## Called when a snapshot packet arrives from the server.
## @param snap  Dictionary from capture_snapshot() (network-transmitted)
func receive_snapshot(snap: Dictionary) -> void:
	if GameManager.is_server():
		return  # Server never receives its own snapshots this way

	_last_server_snapshot = snap

	# Insert maintaining chronological order by timestamp.
	var ts : int = snap.get("ts", 0)
	var insert_idx := _snapshots.size()
	for i in range(_snapshots.size() - 1, -1, -1):
		if _snapshots[i].get("ts", 0) <= ts:
			insert_idx = i + 1
			break
		insert_idx = i

	_snapshots.insert(insert_idx, snap)

	# Cap the buffer size — drop oldest entries.
	while _snapshots.size() > max_snapshot_buffer:
		_snapshots.remove_at(0)

	# Sync our client clock to the server's latest timestamp.
	# This keeps render_time aligned with server time.
	if ts > _client_time:
		_client_time = float(ts)

	if _snapshots.size() >= 2:
		_ready_to_interpolate = true

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC — LOCAL PLAYER: Apply server correction
# ─────────────────────────────────────────────────────────────────────────────

## For the LOCAL player: server sends authoritative position corrections.
## We blend toward the server position rather than snapping, unless the
## discrepancy is huge (teleport_threshold), in which case we snap immediately.
func apply_server_correction(server_pos: Vector3, server_rot_y: float) -> void:
	if not _entity or not _is_local:
		return

	var distance := _entity.position.distance_to(server_pos)

	if distance > teleport_threshold:
		# Large discrepancy — entity has desynced badly. Hard snap.
		_entity.position = server_pos
		_entity.rotation.y = server_rot_y
		Logger.warn("NetworkSyncComponent",
			"Entity %d teleported: gap=%.2fm" % [_entity.entity_id, distance])
	else:
		# Soft correction: lerp toward server position.
		# correction_speed of 0.3 means ~30% correction per frame at 60 FPS.
		# This is applied in _physics_process on the NEXT frame via the signal.
		EventBus.emit_signal("entity_correction_needed",
			_entity.entity_id, server_pos, server_rot_y, correction_speed)

# ─────────────────────────────────────────────────────────────────────────────
#  INTERNAL — Interpolation logic
# ─────────────────────────────────────────────────────────────────────────────

func _interpolate_to(render_time: float) -> void:
	if _snapshots.size() < 2:
		return

	# Find the two snapshots that bracket render_time.
	var from_snap : Dictionary = _snapshots[0]
	var to_snap   : Dictionary = _snapshots[1]

	for i in range(1, _snapshots.size()):
		var snap_ts : float = float(_snapshots[i].get("ts", 0))
		if snap_ts > render_time:
			to_snap   = _snapshots[i]
			from_snap = _snapshots[i - 1]
			break
		# render_time is past our newest snapshot — use extrapolation fallback.
		if i == _snapshots.size() - 1:
			from_snap = _snapshots[i - 1]
			to_snap   = _snapshots[i]

	var t_from : float = float(from_snap.get("ts", 0))
	var t_to   : float = float(to_snap.get("ts", 0))

	# Compute blend factor [0..1]. Guard divide-by-zero when timestamps match.
	var range_ms := t_to - t_from
	var alpha    : float = 0.0 if range_ms <= 0.0 else \
		clampf((render_time - t_from) / range_ms, 0.0, 1.0)

	# Unpack positions.
	var pos_from   := _unpack_vector3(from_snap.get("pos", {}))
	var pos_to     := _unpack_vector3(to_snap.get("pos", {}))
	var rot_from   : float = from_snap.get("rot_y", 0.0)
	var rot_to     : float = to_snap.get("rot_y", 0.0)

	# Apply interpolated values to the entity's visual position.
	# We set position directly (not velocity) — this is rendering only.
	_entity.position = pos_from.lerp(pos_to, alpha)
	_entity.rotation.y = lerp_angle(rot_from, rot_to, alpha)

# ─────────────────────────────────────────────────────────────────────────────
#  SERIALISATION HELPERS
# ─────────────────────────────────────────────────────────────────────────────

static func _pack_vector3(v: Vector3) -> Dictionary:
	return { "x": v.x, "y": v.y, "z": v.z }

static func _unpack_vector3(d: Dictionary) -> Vector3:
	return Vector3(d.get("x", 0.0), d.get("y", 0.0), d.get("z", 0.0))

# ─────────────────────────────────────────────────────────────────────────────
#  DIAGNOSTICS
# ─────────────────────────────────────────────────────────────────────────────

## Returns interpolation diagnostics for the debug overlay.
func get_debug_info() -> Dictionary:
	return {
		"entity_id":         _entity.entity_id if _entity else -1,
		"is_local":          _is_local,
		"snapshot_count":    _snapshots.size(),
		"client_time_ms":    _client_time,
		"ready":             _ready_to_interpolate,
	}
