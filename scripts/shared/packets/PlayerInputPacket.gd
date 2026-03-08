## PlayerInputPacket.gd
## Lightweight data container for a single frame of player input.
## Serialised to a Dictionary for network transmission (unreliable channel).
##
## NOTE: This is NOT sent as a Resource over the wire — it's built/parsed
## as a plain Dictionary to minimise bandwidth. The class exists for type safety
## and documentation clarity.
class_name PlayerInputPacket
extends RefCounted

# ─────────────────────────────────────────────────────────────────────────────
var peer_id    : int     = 0
var direction  : Vector3 = Vector3.ZERO  # World-space movement intent
var yaw        : float   = 0.0           # Entity Y rotation (degrees)
var pitch      : float   = 0.0           # Camera X rotation (degrees)
var sprinting  : bool    = false
var jumping    : bool    = false
var interacting: bool    = false
var timestamp  : int     = 0             # Client-side tick_msec at time of input

# ─────────────────────────────────────────────────────────────────────────────

static func create(pid: int, dir: Vector3, yaw_deg: float, pitch_deg: float,
				   sprint: bool, jump: bool, interact: bool) -> PlayerInputPacket:
	var p          := PlayerInputPacket.new()
	p.peer_id       = pid
	p.direction     = dir
	p.yaw           = yaw_deg
	p.pitch         = pitch_deg
	p.sprinting     = sprint
	p.jumping       = jump
	p.interacting   = interact
	p.timestamp     = Time.get_ticks_msec()
	return p

func to_dict() -> Dictionary:
	return {
		"pid": peer_id,
		"dx":  direction.x, "dy": direction.y, "dz": direction.z,
		"yaw": yaw,   "pitch": pitch,
		"sp": sprinting, "jp": jumping, "ia": interacting,
		"ts": timestamp,
	}

static func from_dict(d: Dictionary) -> PlayerInputPacket:
	var p          := PlayerInputPacket.new()
	p.peer_id       = d.get("pid", 0)
	p.direction     = Vector3(d.get("dx", 0.0), d.get("dy", 0.0), d.get("dz", 0.0))
	p.yaw           = d.get("yaw", 0.0)
	p.pitch         = d.get("pitch", 0.0)
	p.sprinting     = d.get("sp", false)
	p.jumping       = d.get("jp", false)
	p.interacting   = d.get("ia", false)
	p.timestamp     = d.get("ts", 0)
	return p
