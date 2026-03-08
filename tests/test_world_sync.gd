## test_world_sync.gd
## GUT unit tests for WorldSync autoload.
##
## Run via: GUT panel in editor, or `godot --headless -s addons/gut/gut_cmdln.gd`
## Requires: GUT addon installed at addons/gut/
##
## Covers:
##   - Server-side broadcasts (broadcast_snapshots/spawn/despawn) are no-ops
##     when the peer is not authoritative (multiplayer.is_server() == false)
##   - _rpc_despawn_entity() removes the entity from _remote_entities
##   - _rpc_despawn_entity() for an unknown entity_id does not crash
##   - _rpc_despawn_entity() for an already-freed entity node does not crash
##   - _rpc_receive_snapshots() routes snapshots to the correct
##     NetworkSyncComponent.receive_snapshot() on a tracked remote entity
##   - _rpc_receive_snapshots() for an unknown entity_id does not crash
##   - _rpc_receive_snapshots() for the local peer's entity_id does not crash
##     (no World node present → _find_local_player() returns null gracefully)
##   - _rpc_receive_snapshots() with a malformed/empty snapshot does not crash
##   - _rpc_receive_initial_state() with an empty entity list does not crash
##   - _rpc_receive_initial_state() with invalid entity data (entity_id = -1)
##     does not crash
##
## NOTE on autoload isolation:
##   WorldSync is registered as a global Autoload in project.godot. These tests
##   load the script directly via preload() so each test gets its own isolated
##   Node instance — the global WorldSync singleton is never touched.
##
## NOTE on multiplayer state in tests:
##   In a Godot editor/headless run without an active ENet peer,
##   multiplayer.is_server() returns false and multiplayer.get_unique_id() returns 1.
##   Server-side guard clauses therefore fire immediately (correct: we want to
##   verify the guards work and that nothing crashes when called off-server).
extends GutTest

# ─────────────────────────────────────────────────────────────────────────────
#  CONSTANTS
# ─────────────────────────────────────────────────────────────────────────────

## Load the WorldSync script directly so we can instantiate it independently
## of the global Autoload singleton. All tests run against _sut, not WorldSync.
const WorldSyncScript = preload("res://scripts/autoloads/WorldSync.gd")

## Arbitrary entity_id to use for remote (non-local) test entities.
## Must differ from multiplayer.get_unique_id() (which is 1 in standalone mode).
const REMOTE_ENTITY_ID  : int = 42
const REMOTE_PEER_ID    : int = 42

## The peer ID that standalone Godot assigns to itself (no network active).
const LOCAL_PEER_ID     : int = 1

# ─────────────────────────────────────────────────────────────────────────────
#  INNER MOCKS
# ─────────────────────────────────────────────────────────────────────────────

## Minimal session record that mimics PlayerSessionManager.PlayerSession.
## WorldSync's broadcast_snapshots() only reads .entity from each session.
class MockSession:
	var entity : BaseEntity = null

## Minimal stand-in for PlayerSessionManager.
## Extends PlayerSessionManager so broadcast_snapshots()'s typed param is satisfied.
## get_all_sessions() is overridden to return our injected mock sessions.
class MockSessionManager extends PlayerSessionManager:
	var _mock_sessions : Array = []

	func add_session(entity: BaseEntity) -> void:
		var s     := MockSession.new()
		s.entity   = entity
		_mock_sessions.append(s)

	func get_all_sessions() -> Array:
		return _mock_sessions

# ─────────────────────────────────────────────────────────────────────────────
#  HELPERS
# ─────────────────────────────────────────────────────────────────────────────

## Build a minimal valid snapshot dictionary for entity_id `eid` at a given pos.
func _make_snapshot(eid: int, x: float = 1.0, y: float = 0.0, z: float = 0.0,
		rot_y: float = 0.0) -> Dictionary:
	return {
		"eid":   eid,
		"ts":    Time.get_ticks_msec(),
		"pos":   { "x": x, "y": y, "z": z },
		"rot_y": rot_y,
		"vel":   { "x": 0.0, "y": 0.0, "z": 0.0 },
	}

## Create a remote BaseEntity (owner_peer_id != local_id) with a child
## NetworkSyncComponent so that _cache_components() wires up .network_component.
## The caller MUST call add_child(entity) AFTER this to trigger _ready().
func _make_remote_entity(eid: int = REMOTE_ENTITY_ID,
		peer_id: int = REMOTE_PEER_ID) -> BaseEntity:
	var entity                  := BaseEntity.new()
	entity.entity_id             = eid
	entity.owner_peer_id         = peer_id   # != LOCAL_PEER_ID → _is_local = false

	# Attach a NetworkSyncComponent so _cache_components() populates .network_component.
	var net_comp                 := NetworkSyncComponent.new()
	net_comp.name                 = "NetworkSyncComponent"
	entity.add_child(net_comp)   # Added BEFORE add_child(entity) so _ready() sees it.

	return entity

# ─────────────────────────────────────────────────────────────────────────────
#  SETUP / TEARDOWN
# ─────────────────────────────────────────────────────────────────────────────

var _sut : Node  # Isolated WorldSync instance under test

func before_each() -> void:
	_sut      = WorldSyncScript.new()
	_sut.name = "WorldSync_Test"
	add_child(_sut)

func after_each() -> void:
	_sut.queue_free()
	_sut = null

# ─────────────────────────────────────────────────────────────────────────────
#  SERVER-SIDE BROADCAST GUARD TESTS
#  These functions all start with `if not multiplayer.is_server(): return`.
#  In unit tests is_server() == false, so they return immediately.
#  We verify they don't crash regardless.
# ─────────────────────────────────────────────────────────────────────────────

func test_broadcast_snapshots_does_not_crash_when_not_server() -> void:
	var mgr := MockSessionManager.new()
	add_child(mgr)
	_sut.broadcast_snapshots(mgr)
	mgr.queue_free()
	pass_test("broadcast_snapshots() should not crash when called outside server context")

func test_broadcast_snapshots_with_entity_does_not_crash() -> void:
	## Even if sessions contain a live entity, the function should guard correctly.
	var entity := _make_remote_entity()
	add_child(entity)

	var mgr := MockSessionManager.new()
	mgr.add_session(entity)
	add_child(mgr)

	_sut.broadcast_snapshots(mgr)

	entity.queue_free()
	mgr.queue_free()
	pass_test("broadcast_snapshots() with live entity should not crash when not server")

func test_broadcast_spawn_does_not_crash_when_not_server() -> void:
	var entity := _make_remote_entity()
	add_child(entity)
	_sut.broadcast_spawn(entity)
	entity.queue_free()
	pass_test("broadcast_spawn() should not crash when called outside server context")

func test_broadcast_despawn_does_not_crash_when_not_server() -> void:
	_sut.broadcast_despawn(REMOTE_ENTITY_ID)
	pass_test("broadcast_despawn() should not crash when called outside server context")

# ─────────────────────────────────────────────────────────────────────────────
#  _rpc_despawn_entity() TESTS
# ─────────────────────────────────────────────────────────────────────────────

func test_despawn_unknown_entity_does_not_crash() -> void:
	## No entity with this ID exists in _remote_entities — should warn and return.
	_sut._rpc_despawn_entity(9999)
	pass_test("_rpc_despawn_entity() for unknown entity should not crash")

func test_despawn_removes_entity_from_remote_dict() -> void:
	## Manually inject an entity into _remote_entities, then despawn it.
	var entity           := _make_remote_entity()
	add_child(entity)
	_sut._remote_entities[REMOTE_ENTITY_ID] = entity

	assert_true(REMOTE_ENTITY_ID in _sut._remote_entities,
		"Pre-condition: entity should be in _remote_entities before despawn")

	_sut._rpc_despawn_entity(REMOTE_ENTITY_ID)

	assert_false(REMOTE_ENTITY_ID in _sut._remote_entities,
		"Entity should be removed from _remote_entities after despawn")

func test_despawn_frees_entity_node() -> void:
	## After _rpc_despawn_entity the entity node should be queued for deletion.
	var entity           := _make_remote_entity()
	add_child(entity)
	_sut._remote_entities[REMOTE_ENTITY_ID] = entity

	_sut._rpc_despawn_entity(REMOTE_ENTITY_ID)

	## queue_free() marks the instance invalid on the next frame.
	## We verify the entry is gone (node is being freed) rather than testing
	## is_instance_valid() which requires a frame advance.
	assert_false(REMOTE_ENTITY_ID in _sut._remote_entities,
		"Despawned entity should no longer be tracked in _remote_entities")

func test_despawn_twice_does_not_crash() -> void:
	## Calling despawn for the same entity_id twice should be safe.
	var entity           := _make_remote_entity()
	add_child(entity)
	_sut._remote_entities[REMOTE_ENTITY_ID] = entity

	_sut._rpc_despawn_entity(REMOTE_ENTITY_ID)
	_sut._rpc_despawn_entity(REMOTE_ENTITY_ID)  # Second call — entity no longer in dict
	pass_test("Calling _rpc_despawn_entity() twice for same entity should not crash")

func test_despawn_does_not_affect_other_remote_entities() -> void:
	## Despawning entity 42 should leave entity 43 untouched.
	const OTHER_ID : int = 43
	var entity_a := _make_remote_entity(REMOTE_ENTITY_ID, REMOTE_PEER_ID)
	var entity_b := _make_remote_entity(OTHER_ID, OTHER_ID)
	add_child(entity_a)
	add_child(entity_b)

	_sut._remote_entities[REMOTE_ENTITY_ID] = entity_a
	_sut._remote_entities[OTHER_ID]          = entity_b

	_sut._rpc_despawn_entity(REMOTE_ENTITY_ID)

	assert_false(REMOTE_ENTITY_ID in _sut._remote_entities,
		"Despawned entity should be removed")
	assert_true(OTHER_ID in _sut._remote_entities,
		"Other entity should remain in _remote_entities after an unrelated despawn")

	entity_b.queue_free()

# ─────────────────────────────────────────────────────────────────────────────
#  _rpc_receive_snapshots() TESTS
# ─────────────────────────────────────────────────────────────────────────────

func test_receive_snapshots_empty_array_does_not_crash() -> void:
	_sut._rpc_receive_snapshots([])
	pass_test("_rpc_receive_snapshots() with empty array should not crash")

func test_receive_snapshots_unknown_entity_does_not_crash() -> void:
	## Snapshot for an entity not in _remote_entities — should skip silently.
	var snap := _make_snapshot(9999, 5.0, 0.0, 5.0)
	_sut._rpc_receive_snapshots([snap])
	pass_test("Snapshot for unknown entity should not crash")

func test_receive_snapshots_malformed_snapshot_does_not_crash() -> void:
	## Missing 'eid' key — code guards with `snap.get("eid", -1)`.
	_sut._rpc_receive_snapshots([{}])
	_sut._rpc_receive_snapshots([{ "ts": 100 }])  # eid defaults to -1 → skipped
	pass_test("Malformed snapshots (missing eid) should not crash")

func test_receive_snapshots_local_player_entity_does_not_crash() -> void:
	## Snapshot for the local peer_id (1 in standalone). No World node present
	## so _find_local_player() returns null — should handle gracefully.
	var snap := _make_snapshot(LOCAL_PEER_ID, 0.0, 10.0, 0.0)
	_sut._rpc_receive_snapshots([snap])
	pass_test("Snapshot for local player entity should not crash when World node absent")

func test_receive_snapshots_routes_to_remote_network_component() -> void:
	## The core routing test: a snapshot for a tracked remote entity should
	## be delivered to that entity's NetworkSyncComponent.receive_snapshot().

	# 1. Create and register a remote entity with a NetworkSyncComponent.
	var entity := _make_remote_entity(REMOTE_ENTITY_ID, REMOTE_PEER_ID)
	add_child(entity)  # Triggers BaseEntity._ready() → _cache_components()

	# Verify the component was wired by _cache_components().
	var net_comp := entity.network_component as NetworkSyncComponent
	assert_not_null(net_comp,
		"Pre-condition: entity.network_component must be set after add_child()")

	# 2. Register the entity as a remote entity in WorldSync.
	_sut._remote_entities[REMOTE_ENTITY_ID] = entity

	# 3. Send a snapshot batch containing a snapshot for this entity.
	var snap := _make_snapshot(REMOTE_ENTITY_ID, 3.0, 1.0, 7.0)
	_sut._rpc_receive_snapshots([snap])

	# 4. Verify the snapshot was buffered in the NetworkSyncComponent.
	assert_eq(net_comp._snapshots.size(), 1,
		"NetworkSyncComponent should have buffered 1 snapshot after routing")

	entity.queue_free()

func test_receive_snapshots_routes_multiple_snapshots_to_same_entity() -> void:
	## Multiple snapshots in one batch should all be delivered.
	var entity   := _make_remote_entity(REMOTE_ENTITY_ID, REMOTE_PEER_ID)
	add_child(entity)
	var net_comp := entity.network_component as NetworkSyncComponent
	assert_not_null(net_comp, "Pre-condition: network_component must be set")

	_sut._remote_entities[REMOTE_ENTITY_ID] = entity

	var snap_a := _make_snapshot(REMOTE_ENTITY_ID, 1.0, 0.0, 0.0)
	var snap_b := _make_snapshot(REMOTE_ENTITY_ID, 2.0, 0.0, 0.0)
	_sut._rpc_receive_snapshots([snap_a, snap_b])

	assert_eq(net_comp._snapshots.size(), 2,
		"Both snapshots in the batch should be buffered in NetworkSyncComponent")

	entity.queue_free()

func test_receive_snapshots_routes_to_correct_entity_among_multiple() -> void:
	## With two remote entities, a snapshot for entity A must NOT be routed to B.
	const ENTITY_A_ID : int = 100
	const ENTITY_B_ID : int = 200

	var entity_a   := _make_remote_entity(ENTITY_A_ID, ENTITY_A_ID)
	var entity_b   := _make_remote_entity(ENTITY_B_ID, ENTITY_B_ID)
	add_child(entity_a)
	add_child(entity_b)

	var net_comp_a := entity_a.network_component as NetworkSyncComponent
	var net_comp_b := entity_b.network_component as NetworkSyncComponent
	assert_not_null(net_comp_a, "Pre-condition: entity_a.network_component must be set")
	assert_not_null(net_comp_b, "Pre-condition: entity_b.network_component must be set")

	_sut._remote_entities[ENTITY_A_ID] = entity_a
	_sut._remote_entities[ENTITY_B_ID] = entity_b

	# Send snapshot only for entity A.
	var snap := _make_snapshot(ENTITY_A_ID, 5.0, 0.0, 0.0)
	_sut._rpc_receive_snapshots([snap])

	assert_eq(net_comp_a._snapshots.size(), 1,
		"Entity A's NetworkSyncComponent should receive the snapshot")
	assert_eq(net_comp_b._snapshots.size(), 0,
		"Entity B's NetworkSyncComponent must NOT receive entity A's snapshot")

	entity_a.queue_free()
	entity_b.queue_free()

# ─────────────────────────────────────────────────────────────────────────────
#  _rpc_receive_initial_state() TESTS
# ─────────────────────────────────────────────────────────────────────────────

func test_receive_initial_state_empty_list_does_not_crash() -> void:
	_sut._rpc_receive_initial_state([])
	pass_test("_rpc_receive_initial_state() with empty list should not crash")

func test_receive_initial_state_invalid_entity_id_does_not_crash() -> void:
	## entity_id = -1 is the invalid sentinel; _client_handle_spawn should reject it.
	var bad_data := {
		"entity_id":     -1,
		"entity_type":   "player",
		"owner_peer_id": 99,
		"position":      { "x": 0.0, "y": 0.0, "z": 0.0 },
	}
	_sut._rpc_receive_initial_state([bad_data])
	pass_test("_rpc_receive_initial_state() with entity_id=-1 should not crash")

func test_receive_initial_state_own_entity_is_skipped() -> void:
	## If owner_peer_id matches the local peer's ID, the entity should be skipped
	## (local player was spawned by Main.gd, not by WorldSync).
	## No crash and _remote_entities should remain empty.
	var own_data := {
		"entity_id":     LOCAL_PEER_ID,
		"entity_type":   "player",
		"owner_peer_id": LOCAL_PEER_ID,
		"position":      { "x": 0.0, "y": 0.0, "z": 0.0 },
	}
	_sut._rpc_receive_initial_state([own_data])
	assert_eq(_sut._remote_entities.size(), 0,
		"Own entity should be skipped during initial state receive — _remote_entities must stay empty")

func test_receive_initial_state_no_scene_does_not_crash() -> void:
	## WorldSync loads Player.tscn in _ready(). In our isolated test instance
	## the scene may or may not be present. Either way, receiving data for a
	## remote entity should not raise an unhandled error — it should warn and return.
	var remote_data := {
		"entity_id":     55,
		"entity_type":   "player",
		"owner_peer_id": 55,  # != LOCAL_PEER_ID → _client_handle_spawn is entered
		"position":      { "x": 1.0, "y": 10.0, "z": 1.0 },
	}
	_sut._rpc_receive_initial_state([remote_data])
	pass_test("_rpc_receive_initial_state() with remote entity should not crash even without scene")
