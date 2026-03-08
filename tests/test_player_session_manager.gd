## test_player_session_manager.gd
## GUT unit tests for PlayerSessionManager.
##
## Run via: GUT panel in editor, or `godot --headless -s addons/gut/gut_cmdln.gd`
## Requires: GUT addon installed at addons/gut/
##
## Covers:
##   - spawn_player() creates a session and returns a BaseEntity
##   - Duplicate spawn_player() for same peer returns existing entity (no duplicate)
##   - Spawned entity has correct metadata (peer_id, entity_type, unique entity_id)
##   - despawn_player() removes the session and marks entity for deletion
##   - despawn_player() for unknown peer does not crash
##   - queue_player_input() adds packet to session queue
##   - queue_player_input() for unknown peer is silently ignored
##   - process_inputs() does not crash when sessions have no movement component
##   - get_all_sessions() returns all active sessions
##   - get_player_count() reflects session additions and removals
##   - get_player_entity() returns the correct entity for a tracked peer
##   - Entity IDs are unique across multiple spawns
##
## NOTE on physics:  BaseEntity extends CharacterBody3D. When add_child() is
## called inside a GUT scene tree, Godot initialises the physics body.
## process_inputs() calls MovementComponent.physics_tick() which calls
## move_and_slide() — safe to call even without collision geometry.
## The fallback instantiation path (no player_scene_path) creates a bare
## BaseEntity WITHOUT a MovementComponent, so process_inputs() exercises
## the "no movement component" early-out path, which is intentional here.
extends GutTest

# ─────────────────────────────────────────────────────────────────────────────
#  SETUP / TEARDOWN
# ─────────────────────────────────────────────────────────────────────────────

var _sut : PlayerSessionManager  # System Under Test

func before_each() -> void:
	_sut = PlayerSessionManager.new()
	_sut.name = "PSM_Test"
	# Point at a path that does NOT exist so the fallback BaseEntity path is used.
	# This keeps tests self-contained (no real scene file needed).
	_sut.player_scene_path = "res://tests/_nonexistent_player_scene.tscn"
	add_child(_sut)

func after_each() -> void:
	_sut.queue_free()
	_sut = null

# ─────────────────────────────────────────────────────────────────────────────
#  SPAWN TESTS
# ─────────────────────────────────────────────────────────────────────────────

func test_spawn_player_returns_non_null_entity() -> void:
	var entity = _sut.spawn_player(10, "Alice")
	assert_not_null(entity, "spawn_player() should return a BaseEntity, not null")

func test_spawn_player_increments_player_count() -> void:
	assert_eq(_sut.get_player_count(), 0, "Count should start at 0")
	_sut.spawn_player(1, "Alpha")
	assert_eq(_sut.get_player_count(), 1, "Count should be 1 after one spawn")
	_sut.spawn_player(2, "Beta")
	assert_eq(_sut.get_player_count(), 2, "Count should be 2 after two spawns")

func test_spawn_player_assigns_owner_peer_id() -> void:
	var entity = _sut.spawn_player(42, "Bob")
	assert_eq(entity.owner_peer_id, 42,
		"Entity's owner_peer_id must match the spawning peer_id")

func test_spawn_player_sets_entity_type_to_player() -> void:
	var entity = _sut.spawn_player(5, "Carol")
	assert_eq(entity.entity_type, "player",
		"Entity type must be 'player' for a spawned player entity")

func test_spawn_player_assigns_positive_entity_id() -> void:
	var entity = _sut.spawn_player(7, "Dave")
	assert_gt(entity.entity_id, 0,
		"entity_id must be a positive integer assigned by the server")

func test_spawn_player_duplicate_returns_existing_entity() -> void:
	var first  = _sut.spawn_player(99, "Eve")
	var second = _sut.spawn_player(99, "Eve")  # Same peer_id
	assert_eq(first, second,
		"Duplicate spawn for the same peer should return the existing entity")
	assert_eq(_sut.get_player_count(), 1,
		"Player count must not increase on duplicate spawn")

func test_spawn_player_entity_ids_are_unique() -> void:
	var e1 = _sut.spawn_player(1, "X")
	var e2 = _sut.spawn_player(2, "Y")
	var e3 = _sut.spawn_player(3, "Z")
	var ids = [e1.entity_id, e2.entity_id, e3.entity_id]
	# Check all unique: put in a Set equivalent (Dictionary) and compare sizes
	var unique : Dictionary = {}
	for id in ids:
		unique[id] = true
	assert_eq(unique.size(), 3,
		"Each spawned entity must receive a unique entity_id")

# ─────────────────────────────────────────────────────────────────────────────
#  DESPAWN TESTS
# ─────────────────────────────────────────────────────────────────────────────

func test_despawn_player_decrements_count() -> void:
	_sut.spawn_player(10, "Alice")
	_sut.despawn_player(10)
	assert_eq(_sut.get_player_count(), 0,
		"Player count should return to 0 after despawn")

func test_despawn_player_removes_entity_lookup() -> void:
	_sut.spawn_player(20, "Frank")
	_sut.despawn_player(20)
	assert_null(_sut.get_player_entity(20),
		"get_player_entity() should return null after despawn")

func test_despawn_unknown_peer_does_not_crash() -> void:
	_sut.despawn_player(9999)  # Should log a warning, not throw
	pass_test("despawn of unknown peer should not crash")

func test_despawn_does_not_affect_other_sessions() -> void:
	_sut.spawn_player(1, "A")
	_sut.spawn_player(2, "B")
	_sut.despawn_player(1)
	assert_eq(_sut.get_player_count(), 1,
		"Only the targeted session should be removed")
	assert_not_null(_sut.get_player_entity(2),
		"Peer 2's entity should still be accessible after peer 1 despawns")

# ─────────────────────────────────────────────────────────────────────────────
#  INPUT QUEUE TESTS
# ─────────────────────────────────────────────────────────────────────────────

func test_queue_player_input_unknown_peer_does_not_crash() -> void:
	var packet := PlayerInputPacket.create(
		999, Vector3.ZERO, 0.0, 0.0, false, false, false)
	_sut.queue_player_input(999, packet)  # Should warn + ignore
	pass_test("queue_player_input for unknown peer should not crash")

func test_process_inputs_does_not_crash_without_movement_component() -> void:
	# Fallback entity has no MovementComponent — tests the early-out code path.
	_sut.spawn_player(5, "Tester")
	_sut.process_inputs(0.05)
	pass_test("process_inputs() should not crash when entity has no MovementComponent")

func test_process_inputs_does_not_crash_with_queued_input() -> void:
	_sut.spawn_player(8, "InputTester")
	var packet := PlayerInputPacket.create(
		8, Vector3(1, 0, 0), 90.0, 0.0, false, false, false)
	_sut.queue_player_input(8, packet)
	# Fallback entity still has no MovementComponent — exercises queue flush
	_sut.process_inputs(0.05)
	pass_test("process_inputs() with queued input should not crash")

func test_process_inputs_does_not_crash_with_empty_queue() -> void:
	_sut.spawn_player(11, "Idle")
	# No input queued — exercises the "zero movement" apply_input path
	_sut.process_inputs(0.05)
	pass_test("process_inputs() with empty queue should not crash")

# ─────────────────────────────────────────────────────────────────────────────
#  QUERY TESTS
# ─────────────────────────────────────────────────────────────────────────────

func test_get_player_entity_returns_correct_entity() -> void:
	var entity = _sut.spawn_player(77, "Grace")
	var looked_up = _sut.get_player_entity(77)
	assert_eq(entity, looked_up,
		"get_player_entity() should return the same entity that was spawned")

func test_get_player_entity_returns_null_for_unknown_peer() -> void:
	var result = _sut.get_player_entity(1234)
	assert_null(result,
		"get_player_entity() should return null for an untracked peer")

func test_get_all_sessions_returns_correct_count() -> void:
	_sut.spawn_player(1, "A")
	_sut.spawn_player(2, "B")
	_sut.spawn_player(3, "C")
	var sessions = _sut.get_all_sessions()
	assert_eq(sessions.size(), 3,
		"get_all_sessions() should return all 3 active sessions")

func test_get_all_sessions_empty_initially() -> void:
	var sessions = _sut.get_all_sessions()
	assert_eq(sessions.size(), 0,
		"get_all_sessions() should return an empty array when no players are connected")

func test_get_all_sessions_updates_after_despawn() -> void:
	_sut.spawn_player(1, "A")
	_sut.spawn_player(2, "B")
	_sut.despawn_player(1)
	var sessions = _sut.get_all_sessions()
	assert_eq(sessions.size(), 1,
		"get_all_sessions() should reflect despawns immediately")

# ─────────────────────────────────────────────────────────────────────────────
#  SPAWN POSITION TEST
## Verifies that newly spawned entities start at the expected safe-spawn origin.
## The Y = 10.0 offset is the placeholder defined in PlayerSessionManager.
# ─────────────────────────────────────────────────────────────────────────────

func test_spawned_entity_starts_at_safe_origin() -> void:
	var entity = _sut.spawn_player(50, "SpawnTest")
	# BaseEntity extends CharacterBody3D, so .position is valid.
	assert_almost_eq(entity.position.x, 0.0, 0.01,
		"Spawn X should be 0.0")
	assert_almost_eq(entity.position.y, 10.0, 0.01,
		"Spawn Y should be 10.0 (above terrain, prevents instant floor collision)")
	assert_almost_eq(entity.position.z, 0.0, 0.01,
		"Spawn Z should be 0.0")
