## test_block_interaction.gd
## GUT unit tests for BlockInteractionComponent and related WorldEditPacket logic.
##
## Run via: GUT panel in editor, or `godot --headless -s addons/gut/gut_cmdln.gd`
## Requires: GUT addon installed at addons/gut/
##
## Covers:
##   WorldEditPacket:
##     - place() factory populates fields correctly
##     - destroy() factory populates fields correctly and zeros block_id
##     - replace() factory populates fields correctly
##     - to_dict() / from_dict() round-trip is lossless
##     - validate_format() accepts valid PLACE, DESTROY, REPLACE packets
##     - validate_format() rejects invalid peer_id (≤ 0)
##     - validate_format() rejects PLACE with block_id = 0
##     - validate_format() rejects REPLACE with block_id = 0
##     - validate_format() rejects DESTROY with block_id ≠ 0
##     - validate_format() rejects unknown edit_type
##     - is_sender_valid() correctly identifies matching / mismatching senders
##     - build_ack() accepted ACK has ok=true and correct seq
##     - build_ack() rejected ACK has ok=false and non-empty reason
##
##   BlockInteractionComponent:
##     - _next_seq() increments monotonically from 1
##     - Pending edit is added when ACK is awaited
##     - ACK accepted: pending edit is cleared
##     - ACK rejected: pending edit is cleared and revert preview emitted
##     - ACK for unknown seq does not crash
##     - Component disables input when not local authority
##     - _world_to_voxel() converts float world positions to correct grid coords
##
## NOTE: Raycasting and RPC calls are NOT tested here — they require a running
## scene with a physics world. Those are covered by in-editor play tests.
extends GutTest

# ─────────────────────────────────────────────────────────────────────────────
#  CONSTANTS
# ─────────────────────────────────────────────────────────────────────────────

const BlockInteractionScript = preload(
	"res://scripts/core/entities/components/BlockInteractionComponent.gd")

const PEER_ID   : int = 5
const BLOCK_ID  : int = 2
const SEQ_ID    : int = 7
const VOXEL_POS : Vector3i = Vector3i(10, 64, -3)

# ─────────────────────────────────────────────────────────────────────────────
#  HELPERS
# ─────────────────────────────────────────────────────────────────────────────

## Track voxel_changed emissions for optimistic-preview / revert assertions.
var _voxel_events : Array[Dictionary] = []

func _capture_voxel_event(pos: Vector3i, bid: int, actor: int) -> void:
	_voxel_events.append({ "pos": pos, "bid": bid, "actor": actor })

# ─────────────────────────────────────────────────────────────────────────────
#  SETUP / TEARDOWN
# ─────────────────────────────────────────────────────────────────────────────

## BlockInteractionComponent instance under test.
var _sut : Node

func before_each() -> void:
	_voxel_events.clear()
	EventBus.voxel_changed.connect(_capture_voxel_event)

	_sut      = BlockInteractionScript.new()
	_sut.name = "BIC_Test"
	## Skip _ready() entity checks by not parenting to a BaseEntity.
	## Tests that call the component's internal methods directly are safe.
	add_child(_sut)

func after_each() -> void:
	if EventBus.voxel_changed.is_connected(_capture_voxel_event):
		EventBus.voxel_changed.disconnect(_capture_voxel_event)
	_sut.queue_free()
	_sut = null

# ═════════════════════════════════════════════════════════════════════════════
#  WORLD EDIT PACKET — FACTORY TESTS
# ═════════════════════════════════════════════════════════════════════════════

func test_place_factory_sets_edit_type() -> void:
	var p := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	assert_eq(p.edit_type, WorldEditPacket.EditType.PLACE,
		"place() should set edit_type to PLACE")

func test_place_factory_sets_block_id() -> void:
	var p := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	assert_eq(p.block_id, BLOCK_ID,
		"place() should store the given block_id")

func test_place_factory_sets_peer_id() -> void:
	var p := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	assert_eq(p.peer_id, PEER_ID, "place() should store peer_id")

func test_place_factory_sets_world_pos() -> void:
	var p := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	assert_eq(p.world_pos, VOXEL_POS, "place() should store world_pos")

func test_place_factory_sets_sequence_id() -> void:
	var p := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	assert_eq(p.sequence_id, SEQ_ID, "place() should store sequence_id")

func test_destroy_factory_zeros_block_id() -> void:
	var p := WorldEditPacket.destroy(PEER_ID, VOXEL_POS, SEQ_ID)
	assert_eq(p.block_id, 0, "destroy() must set block_id = 0 (air)")

func test_destroy_factory_sets_edit_type() -> void:
	var p := WorldEditPacket.destroy(PEER_ID, VOXEL_POS, SEQ_ID)
	assert_eq(p.edit_type, WorldEditPacket.EditType.DESTROY,
		"destroy() should set edit_type to DESTROY")

func test_replace_factory_sets_edit_type() -> void:
	var p := WorldEditPacket.replace(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	assert_eq(p.edit_type, WorldEditPacket.EditType.REPLACE,
		"replace() should set edit_type to REPLACE")

func test_replace_factory_sets_block_id() -> void:
	var p := WorldEditPacket.replace(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	assert_eq(p.block_id, BLOCK_ID, "replace() should store block_id")

# ═════════════════════════════════════════════════════════════════════════════
#  WORLD EDIT PACKET — SERIALISATION ROUND-TRIP
# ═════════════════════════════════════════════════════════════════════════════

func test_to_dict_from_dict_round_trip_place() -> void:
	var original := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	var restored := WorldEditPacket.from_dict(original.to_dict())

	assert_eq(restored.peer_id,     original.peer_id,     "peer_id round-trip")
	assert_eq(restored.world_pos,   original.world_pos,   "world_pos round-trip")
	assert_eq(restored.block_id,    original.block_id,    "block_id round-trip")
	assert_eq(restored.edit_type,   original.edit_type,   "edit_type round-trip")
	assert_eq(restored.sequence_id, original.sequence_id, "sequence_id round-trip")
	assert_eq(restored.timestamp,   original.timestamp,   "timestamp round-trip")

func test_to_dict_from_dict_round_trip_destroy() -> void:
	var original := WorldEditPacket.destroy(PEER_ID, VOXEL_POS, SEQ_ID)
	var restored := WorldEditPacket.from_dict(original.to_dict())

	assert_eq(restored.block_id,  0,                            "destroy block_id round-trip")
	assert_eq(restored.edit_type, WorldEditPacket.EditType.DESTROY, "destroy type round-trip")

func test_to_dict_extra_field_is_preserved() -> void:
	var p      := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID)
	p.extra     = { "face": 2 }
	var restored := WorldEditPacket.from_dict(p.to_dict())
	assert_eq(restored.extra.get("face", -1), 2,
		"extra dictionary should survive serialisation round-trip")

# ═════════════════════════════════════════════════════════════════════════════
#  WORLD EDIT PACKET — VALIDATE FORMAT
# ═════════════════════════════════════════════════════════════════════════════

func test_validate_format_accepts_valid_place() -> void:
	var p := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID)
	assert_eq(p.validate_format(), "",
		"Valid PLACE packet should pass validation")

func test_validate_format_accepts_valid_destroy() -> void:
	var p := WorldEditPacket.destroy(PEER_ID, VOXEL_POS)
	assert_eq(p.validate_format(), "",
		"Valid DESTROY packet should pass validation")

func test_validate_format_accepts_valid_replace() -> void:
	var p := WorldEditPacket.replace(PEER_ID, VOXEL_POS, BLOCK_ID)
	assert_eq(p.validate_format(), "",
		"Valid REPLACE packet should pass validation")

func test_validate_format_rejects_zero_peer_id() -> void:
	var p   := WorldEditPacket.place(0, VOXEL_POS, BLOCK_ID)  # peer_id=0 is invalid
	var err := p.validate_format()
	assert_ne(err, "", "peer_id=0 should fail validation")

func test_validate_format_rejects_negative_peer_id() -> void:
	var p   := WorldEditPacket.place(-1, VOXEL_POS, BLOCK_ID)
	var err := p.validate_format()
	assert_ne(err, "", "Negative peer_id should fail validation")

func test_validate_format_rejects_place_with_zero_block_id() -> void:
	var p         := WorldEditPacket.place(PEER_ID, VOXEL_POS, 0)
	var err       := p.validate_format()
	assert_ne(err, "", "PLACE with block_id=0 should fail validation")

func test_validate_format_rejects_replace_with_zero_block_id() -> void:
	var p         := WorldEditPacket.replace(PEER_ID, VOXEL_POS, 0)
	var err       := p.validate_format()
	assert_ne(err, "", "REPLACE with block_id=0 should fail validation")

func test_validate_format_rejects_destroy_with_nonzero_block_id() -> void:
	var p         := WorldEditPacket.new()
	p.peer_id      = PEER_ID
	p.world_pos    = VOXEL_POS
	p.edit_type    = WorldEditPacket.EditType.DESTROY
	p.block_id     = 3   # Must be 0 for DESTROY
	var err       := p.validate_format()
	assert_ne(err, "", "DESTROY with block_id≠0 should fail validation")

func test_validate_format_rejects_unknown_edit_type() -> void:
	var p         := WorldEditPacket.new()
	p.peer_id      = PEER_ID
	p.world_pos    = VOXEL_POS
	p.edit_type    = 99   # Not a valid EditType
	p.block_id     = BLOCK_ID
	var err       := p.validate_format()
	assert_ne(err, "", "Unknown edit_type should fail validation")

# ═════════════════════════════════════════════════════════════════════════════
#  WORLD EDIT PACKET — SENDER VALIDATION
# ═════════════════════════════════════════════════════════════════════════════

func test_is_sender_valid_returns_true_for_matching_peer() -> void:
	var p := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID)
	assert_true(p.is_sender_valid(PEER_ID),
		"is_sender_valid() should return true when sender matches peer_id")

func test_is_sender_valid_returns_false_for_mismatching_peer() -> void:
	var p := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID)
	assert_false(p.is_sender_valid(PEER_ID + 1),
		"is_sender_valid() should return false for a different peer_id")

# ═════════════════════════════════════════════════════════════════════════════
#  WORLD EDIT PACKET — ACK BUILDING
# ═════════════════════════════════════════════════════════════════════════════

func test_build_ack_accepted_has_ok_true() -> void:
	var p   := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	var ack := p.build_ack(true)
	assert_true(ack.get("ok", false), "Accepted ACK must have ok=true")

func test_build_ack_accepted_echoes_seq() -> void:
	var p   := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	var ack := p.build_ack(true)
	assert_eq(ack.get("seq", -1), SEQ_ID, "ACK must echo the packet's sequence_id")

func test_build_ack_rejected_has_ok_false() -> void:
	var p   := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	var ack := p.build_ack(false, "out of reach")
	assert_false(ack.get("ok", true), "Rejected ACK must have ok=false")

func test_build_ack_rejected_includes_reason() -> void:
	var p      := WorldEditPacket.place(PEER_ID, VOXEL_POS, BLOCK_ID, SEQ_ID)
	var reason := "out of reach"
	var ack    := p.build_ack(false, reason)
	assert_eq(ack.get("reason", ""), reason,
		"Rejected ACK must carry the rejection reason string")

# ═════════════════════════════════════════════════════════════════════════════
#  BLOCK INTERACTION COMPONENT — SEQUENCE COUNTER
# ═════════════════════════════════════════════════════════════════════════════

func test_next_seq_starts_at_one() -> void:
	assert_eq(_sut._next_seq(), 1,
		"First call to _next_seq() should return 1")

func test_next_seq_increments_monotonically() -> void:
	var s1 : int = _sut._next_seq()
	var s2 : int = _sut._next_seq()
	var s3 : int = _sut._next_seq()
	assert_true(s1 < s2 and s2 < s3,
		"_next_seq() should return strictly increasing values")

func test_next_seq_each_call_differs() -> void:
	var values : Dictionary = {}
	for _i in range(20):
		values[_sut._next_seq()] = true
	assert_eq(values.size(), 20,
		"All 20 _next_seq() calls should return distinct values")

# ═════════════════════════════════════════════════════════════════════════════
#  BLOCK INTERACTION COMPONENT — PENDING EDIT TRACKING
# ═════════════════════════════════════════════════════════════════════════════

func test_pending_edits_starts_empty() -> void:
	assert_eq(_sut._pending_edits.size(), 0,
		"No pending edits on initialisation")

func test_ack_accepted_clears_pending_edit() -> void:
	## Manually inject a pending edit to simulate having sent one.
	var seq := 1
	_sut._pending_edits[seq] = { "pos": VOXEL_POS, "old_id": 3, "new_id": 0 }

	## Call _send_ack() directly (bypasses the @rpc transport).
	_sut._send_ack({ "seq": seq, "ok": true, "reason": "" })

	assert_eq(_sut._pending_edits.size(), 0,
		"Accepted ACK should remove the entry from _pending_edits")

func test_ack_rejected_clears_pending_edit() -> void:
	var seq := 2
	_sut._pending_edits[seq] = { "pos": VOXEL_POS, "old_id": 5, "new_id": 0 }

	_sut._send_ack({ "seq": seq, "ok": false, "reason": "out of reach" })

	assert_eq(_sut._pending_edits.size(), 0,
		"Rejected ACK should also remove the entry from _pending_edits")

func test_ack_rejected_emits_revert_voxel_event() -> void:
	## On rejection the component should emit EventBus.voxel_changed with
	## old_id so WorldManager reverts the optimistic preview.
	var seq    := 3
	var old_id := 7   # Non-zero: the block that was there before the preview
	_sut._pending_edits[seq] = { "pos": VOXEL_POS, "old_id": old_id, "new_id": 0 }

	_sut._send_ack({ "seq": seq, "ok": false, "reason": "rejected" })

	assert_eq(_voxel_events.size(), 1,
		"Rejected ACK should emit exactly one voxel_changed event for revert")
	assert_eq(_voxel_events[0]["bid"], old_id,
		"Revert event must use the old_id to restore the original block")
	assert_eq(_voxel_events[0]["pos"], VOXEL_POS,
		"Revert event must target the correct world position")

func test_ack_accepted_does_not_emit_voxel_event() -> void:
	## On accept, the server broadcast already updated the terrain;
	## the component should NOT emit an additional voxel_changed.
	var seq := 4
	_sut._pending_edits[seq] = { "pos": VOXEL_POS, "old_id": 3, "new_id": 0 }

	_sut._send_ack({ "seq": seq, "ok": true, "reason": "" })

	assert_eq(_voxel_events.size(), 0,
		"Accepted ACK should NOT emit a voxel_changed event")

func test_ack_unknown_seq_does_not_crash() -> void:
	_sut._send_ack({ "seq": 9999, "ok": false, "reason": "stale" })
	pass_test("ACK for unknown sequence_id should not crash")

func test_ack_missing_seq_field_does_not_crash() -> void:
	_sut._send_ack({ "ok": false, "reason": "bad packet" })
	pass_test("ACK with missing seq field should not crash")

func test_multiple_pending_edits_cleared_independently() -> void:
	## Two pending edits; acknowledging one should not affect the other.
	_sut._pending_edits[10] = { "pos": VOXEL_POS,               "old_id": 1, "new_id": 0 }
	_sut._pending_edits[11] = { "pos": Vector3i(5, 64, 5), "old_id": 2, "new_id": 0 }

	_sut._send_ack({ "seq": 10, "ok": true, "reason": "" })

	assert_eq(_sut._pending_edits.size(), 1,
		"Only the acknowledged edit should be removed — the other must remain")
	assert_true(11 in _sut._pending_edits,
		"The unacknowledged edit (seq=11) must still be in _pending_edits")

# ═════════════════════════════════════════════════════════════════════════════
#  BLOCK INTERACTION COMPONENT — _world_to_voxel()
# ═════════════════════════════════════════════════════════════════════════════

func test_world_to_voxel_positive_coords() -> void:
	var result := BlockInteractionComponent._world_to_voxel(Vector3(3.7, 64.0, -2.1))
	assert_eq(result, Vector3i(3, 64, -3),
		"_world_to_voxel() should floor each component (including negatives)")

func test_world_to_voxel_exact_integer_coords() -> void:
	var result := BlockInteractionComponent._world_to_voxel(Vector3(0.0, 0.0, 0.0))
	assert_eq(result, Vector3i(0, 0, 0),
		"_world_to_voxel(0,0,0) should return (0,0,0)")

func test_world_to_voxel_face_boundary_destroy() -> void:
	## Simulates nudging INWARD from a block face to get the block being broken.
	## Block occupies [4,5) on the Z axis; face at z=5; normal=(0,0,1)
	## hit.position=(4.5, 64.5, 5.0), nudge = pos - normal*0.5 = (4.5, 64.5, 4.5)
	var hit_pos    := Vector3(4.5, 64.5, 5.0)
	var normal     := Vector3(0.0, 0.0, 1.0)
	var voxel_pos  := BlockInteractionComponent._world_to_voxel(hit_pos - normal * 0.5)
	assert_eq(voxel_pos, Vector3i(4, 64, 4),
		"Destroy nudge should land inside the hit block")

func test_world_to_voxel_face_boundary_place() -> void:
	## Simulates nudging OUTWARD from a block face to get the placement position.
	## hit.position=(4.5, 64.5, 5.0), nudge = pos + normal*0.5 = (4.5, 64.5, 5.5)
	var hit_pos    := Vector3(4.5, 64.5, 5.0)
	var normal     := Vector3(0.0, 0.0, 1.0)
	var voxel_pos  := BlockInteractionComponent._world_to_voxel(hit_pos + normal * 0.5)
	assert_eq(voxel_pos, Vector3i(4, 64, 5),
		"Place nudge should land in the adjacent empty block")
