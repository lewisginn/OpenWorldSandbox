## WorldEditPacket.gd
## Represents a request to place or destroy a voxel block in the world.
## Sent from CLIENT → SERVER via RPC (reliable channel — edits must not drop).
## Server validates, applies authoritatively, then broadcasts to all clients.
##
## Design notes:
##   - Like PlayerInputPacket, this is a typed wrapper around a plain Dictionary
##     for bandwidth efficiency. Only the dict travels over the wire.
##   - The server is the single source of truth. Clients NEVER directly modify
##     terrain; they only send edit requests and wait for confirmation.
##   - A sequence_id allows clients to track pending edits and roll back
##     optimistic local changes if the server rejects them.
class_name WorldEditPacket
extends RefCounted

# ─────────────────────────────────────────────────────────────────────────────
#  EDIT TYPES
# ─────────────────────────────────────────────────────────────────────────────
enum EditType {
	PLACE   = 0,    # Place a block at world_pos (block_id != 0)
	DESTROY = 1,    # Destroy the block at world_pos (sets to air, block_id = 0)
	REPLACE = 2,    # Swap block type in-place (destroy + place atomically)
}

# ─────────────────────────────────────────────────────────────────────────────
#  FIELDS
# ─────────────────────────────────────────────────────────────────────────────

## Peer ID of the player making the edit. Validated on server against sender.
var peer_id     : int      = 0

## Integer coordinates of the target voxel in world space.
var world_pos   : Vector3i = Vector3i.ZERO

## The block type to place. 0 = air (destroy). Must exist in Registry.
var block_id    : int      = 0

## Edit operation type (see EditType enum).
var edit_type   : int      = EditType.PLACE

## Client-side monotonic sequence counter. Server echoes this back so the
## client knows which optimistic preview to confirm or revert.
var sequence_id : int      = 0

## Client timestamp (ms) when the edit was initiated. Used for lag compensation
## on the server (rewind world state before validating reachability).
var timestamp   : int      = 0

## Reserved for future metadata (e.g. block facing direction, NBT-style data).
var extra       : Dictionary = {}

# ─────────────────────────────────────────────────────────────────────────────
#  FACTORY
# ─────────────────────────────────────────────────────────────────────────────

## Create a PLACE edit packet.
static func place(pid: int, pos: Vector3i, bid: int, seq: int = 0) -> WorldEditPacket:
	var p        := WorldEditPacket.new()
	p.peer_id     = pid
	p.world_pos   = pos
	p.block_id    = bid
	p.edit_type   = EditType.PLACE
	p.sequence_id = seq
	p.timestamp   = Time.get_ticks_msec()
	return p

## Create a DESTROY edit packet.
static func destroy(pid: int, pos: Vector3i, seq: int = 0) -> WorldEditPacket:
	var p        := WorldEditPacket.new()
	p.peer_id     = pid
	p.world_pos   = pos
	p.block_id    = 0
	p.edit_type   = EditType.DESTROY
	p.sequence_id = seq
	p.timestamp   = Time.get_ticks_msec()
	return p

## Create a REPLACE edit packet.
static func replace(pid: int, pos: Vector3i, bid: int, seq: int = 0) -> WorldEditPacket:
	var p        := WorldEditPacket.new()
	p.peer_id     = pid
	p.world_pos   = pos
	p.block_id    = bid
	p.edit_type   = EditType.REPLACE
	p.sequence_id = seq
	p.timestamp   = Time.get_ticks_msec()
	return p

# ─────────────────────────────────────────────────────────────────────────────
#  SERIALISATION — Wire format (minimised for bandwidth)
# ─────────────────────────────────────────────────────────────────────────────

## Serialise to a compact Dictionary for network transmission.
## Keys are shortened to save bandwidth on high-frequency edits.
func to_dict() -> Dictionary:
	var d : Dictionary = {
		"pid":  peer_id,
		"x":    world_pos.x,
		"y":    world_pos.y,
		"z":    world_pos.z,
		"bid":  block_id,
		"et":   edit_type,
		"seq":  sequence_id,
		"ts":   timestamp,
	}
	if not extra.is_empty():
		d["ex"] = extra
	return d

## Reconstruct a WorldEditPacket from a received Dictionary.
static func from_dict(d: Dictionary) -> WorldEditPacket:
	var p        := WorldEditPacket.new()
	p.peer_id     = d.get("pid", 0)
	p.world_pos   = Vector3i(d.get("x", 0), d.get("y", 0), d.get("z", 0))
	p.block_id    = d.get("bid", 0)
	p.edit_type   = d.get("et",  EditType.PLACE)
	p.sequence_id = d.get("seq", 0)
	p.timestamp   = d.get("ts",  0)
	p.extra       = d.get("ex",  {})
	return p

# ─────────────────────────────────────────────────────────────────────────────
#  VALIDATION — Called SERVER-SIDE before applying the edit
# ─────────────────────────────────────────────────────────────────────────────

## Validates the packet's internal consistency. Does NOT check world state.
## Returns an empty String on success, or an error message on failure.
func validate_format() -> String:
	if peer_id <= 0:
		return "Invalid peer_id: %d" % peer_id

	if edit_type not in [EditType.PLACE, EditType.DESTROY, EditType.REPLACE]:
		return "Unknown edit_type: %d" % edit_type

	if edit_type == EditType.PLACE or edit_type == EditType.REPLACE:
		if block_id <= 0:
			return "PLACE/REPLACE requires block_id > 0, got %d" % block_id

	if edit_type == EditType.DESTROY:
		if block_id != 0:
			return "DESTROY must have block_id=0, got %d" % block_id

	return ""  # valid

## Quick check: is the requesting peer the sender we expect?
## @param actual_sender_id  int  From multiplayer.get_remote_sender_id()
func is_sender_valid(actual_sender_id: int) -> bool:
	return actual_sender_id == peer_id

# ─────────────────────────────────────────────────────────────────────────────
#  SERVER RESPONSE — Acknowledgement packet
# ─────────────────────────────────────────────────────────────────────────────

## Build an acknowledgement dict to send back to the originating client.
## @param accepted  bool  Whether the server applied the edit.
## @param reason    String  Human-readable rejection reason (empty if accepted).
func build_ack(accepted: bool, reason: String = "") -> Dictionary:
	return {
		"seq":      sequence_id,
		"ok":       accepted,
		"x":        world_pos.x,
		"y":        world_pos.y,
		"z":        world_pos.z,
		"bid":      block_id,
		"reason":   reason,
	}

# ─────────────────────────────────────────────────────────────────────────────
#  DEBUG
# ─────────────────────────────────────────────────────────────────────────────
func _to_string() -> String:
	var type_name : String = EditType.keys()[edit_type] if edit_type < EditType.size() else "UNKNOWN"
	return "WorldEditPacket[seq=%d peer=%d %s @%s bid=%d]" % [
		sequence_id, peer_id, type_name, str(world_pos), block_id
	]
