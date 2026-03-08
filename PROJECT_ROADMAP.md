# PROJECT_ROADMAP.md
# Open-World Sandbox — Active Development Roadmap
**Last updated:** 2026-03-07 (Session 4)
**Current phase:** Phase 1 — Minimal Viable Sandbox (MVS)

---

## ✅ COMPLETED

### Milestone 1.1 — Project Skeleton
- Folder structure matching ARCHITECTURE.md
- `project.godot` configured with autoloads
- `.gitignore` for Godot + `.gitattributes`
- Core autoloads: `EventBus`, `Registry`, `GameManager`, `NetworkManager`, `ModLoader`

### Milestone 1.2 — Headless Server Bootstrap
- `ServerMain.gd` — CLI arg parsing, ENet server startup
- `NetworkManager.gd` — port management, peer lifecycle
- `TickSystem.gd` — 20 TPS fixed-rate server tick loop
- `PlayerSessionManager.gd` — peer→entity map, input queue, spawn/despawn

### Milestone 1.2b — Server Integration Tests
- `tests/test_tick_system.gd` — GUT tests: registration, dispatch, order, 20 TPS sim
- `tests/test_player_session_manager.gd` — GUT tests: spawn, despawn, input queue

### Milestone 1.2d — Core Networking Packets & Sync ✅ (Session: 2026-03-06)
- `NetworkSyncComponent.gd` — client-side snapshot interpolation with correction
- `WorldEditPacket.gd` — typed voxel edit request/ack with server-side validation

### Milestone 1.4 — Controllable Player (Code) ✅ (Session: 2026-03-07)
- `Player.tscn` — CharacterBody3D, camera, mesh, collision, all components ✅
- `LocalPlayer.gd` — WASD + mouse look, `PlayerInputPacket` sent to server ✅
- `MovementComponent.gd` — server-side physics, client prediction ✅
- `NetworkSyncComponent` added to `Player.tscn` — interpolation + server correction ✅
- `EventBus.entity_correction_needed` signal declared ✅
- Input action map: `move_forward/backward/left/right`, `sprint`, `jump`, `interact`,
  `place_block`, `break_block`, `toggle_debug` — all mapped in `project.godot` ✅
- ⚠️ Runtime test (player walks on terrain) deferred to Milestone 1.3 completion

### Milestone 1.3 — Flat Voxel World (Code) ✅ (Session: 2026-03-07)
- `ChunkLoader.gd` — VoxelViewer management, focus tracking, graceful fallback if plugin absent ✅
- `WorldManager.gd` — chunk event hooks, pending-edit flush, set_voxel API ✅
- ⚠️ **Blocked on binary**: download `godot.windows.editor.x86_64.exe.zip` from
  https://github.com/Zylann/godot_voxel/releases and place `libvoxel.windows.editor.dev.x86_64.dll`
  in `addons/zylann.voxel/bin/`, then enable `res://addons/zylann.voxel/voxel.gdextension`
  in `project.godot` → `[editor_plugins]`
- [ ] Wire `ChunkLoader` into `World.tscn` and call `set_focus(local_player)` from `Main.gd`
- [ ] Configure `VoxelTerrain` + `VoxelGeneratorFlat` in `World.tscn` (requires custom editor)
- [ ] Test: flat grass terrain visible in editor playtest

---

## 🔄 IN PROGRESS / NEXT UP

### Milestone 1.3 (Binary Setup) — Flat Voxel World  ← **IMMEDIATE NEXT** (manual)
> Requires manual steps — cannot be scripted.

### Milestone 2.1 — Inventory System ← **NEXT CODE SESSION**
- [ ] `InventoryComponent.gd` — item slot array, stack management
- [ ] `ItemDefinition.tres` resource schema
- [ ] Hotbar UI in HUD.tscn (slot icons, selected slot highlight)
- [ ] `BlockInteractionComponent.held_block_id` driven by hotbar selection
- [ ] Block pickup: destroy drops ItemDrop entity, walk to collect
- [ ] `tests/test_inventory.gd` — GUT tests: slot management, stack limits

---

## 📋 BACKLOG (Phase 1)

### Milestone 1.3 (Binary Setup) — Flat Voxel World  (details)
> Manual steps required (cannot be scripted):
- [ ] Download custom Godot editor from https://github.com/Zylann/godot_voxel/releases
- [ ] Place `libvoxel.windows.editor.dev.x86_64.dll` in `addons/zylann.voxel/bin/`
- [ ] Enable `res://addons/zylann.voxel/voxel.gdextension` in Project Settings → Plugins
- [ ] Open `World.tscn`; add `VoxelTerrain` node + attach `VoxelGeneratorFlat`
- [ ] Call `WorldManager.initialise(terrain_node)` + `chunk_loader.set_focus(player)` in scene bootstrap
- [ ] Test: flat terrain visible in editor playtest

### Milestone 1.4 — Controllable Player (Client) ✅ Code-complete (2026-03-07)
- [x] `Player.tscn` — CharacterBody3D, camera, mesh, collision, all components
- [x] `LocalPlayer.gd` reads WASD + mouse, sends `PlayerInputPacket`
- [x] `MovementComponent` processes input server-side + client prediction
- [x] `NetworkSyncComponent` in `Player.tscn` — interpolation + correction
- [x] `EventBus.entity_correction_needed` signal declared
- [x] Input action map: `move_forward/backward/left/right`, `sprint`, `jump`, `interact`, `place_block`, `break_block`
- [ ] Test: player walks on terrain (blocked on Milestone 1.3 binary setup)

### Milestone 1.5 — Client ↔ Server Loop ✅ (Session: 2026-03-07 Session 2)
- [x] `WorldSync.gd` autoload — handles all world-state RPC communication
- [x] Server spawns Player entity on client connect (via PlayerSessionManager EventBus hook)
- [x] `WorldSync.broadcast_snapshots()` called each server tick — batches all entity snapshots
- [x] `WorldSync.send_initial_state_to()` — sends existing entities to new client on join
- [x] `WorldSync.broadcast_spawn()` — announces new player to existing clients
- [x] `WorldSync.broadcast_despawn()` — called in PlayerSessionManager before entity freed
- [x] Client `_rpc_receive_snapshots()` — routes to local player (server correction) or remote (interpolation)
- [x] `LocalPlayer` server corrections routed via `EventBus.entity_correction_needed` → `Main._on_entity_correction_needed()`
- [x] `BaseEntity._cache_components()` now caches `NetworkSyncComponent` into `network_component`
- [x] `PlayerSessionManager` uses `peer_id` as `entity_id` for player entities (client/server agreement without extra RPC)
- [x] `WorldSync` registered as autoload in `project.godot` (after NetworkManager)
- [ ] **Test**: two local instances (one server, one client), move one, see update in other (blocked on Milestone 1.3 binary)

### Milestone 1.5b — WorldSync Integration Test (GUT) ✅ (Session: 2026-03-07)
- [x] `tests/test_world_sync.gd` — offline GUT tests, 18 test cases
- [x] Test: server-side broadcast guards (broadcast_snapshots/spawn/despawn) are no-ops off-server
- [x] Test: `_rpc_despawn_entity()` removes entity from `_remote_entities`
- [x] Test: `_rpc_despawn_entity()` for unknown id / double-call does not crash
- [x] Test: `_rpc_despawn_entity()` does not affect other tracked entities
- [x] Test: `_rpc_receive_snapshots()` routes to correct `NetworkSyncComponent`
- [x] Test: multiple snapshots in one batch all delivered
- [x] Test: snapshot routing with two entities — only correct one receives
- [x] Test: `_rpc_receive_initial_state()` skips own entity, handles invalid id, no scene

### Milestone 1.6 — Block Interaction ✅ (Session: 2026-03-07)
- [x] `BlockInteractionComponent.gd` — raycast from camera, terrain layer mask, self-exclude
- [x] Left-click (`break_block`): destroy packet → optimistic preview → server validate/apply
- [x] Right-click (`place_block`): place packet → optimistic preview → server validate/apply
- [x] Server: `validate_format()` + identity check + reach distance check + `WorldManager.set_voxel()`
- [x] `WorldSync._on_server_voxel_changed` → `_rpc_receive_voxel_edit` broadcasts to all clients
- [x] Client: optimistic preview via local `EventBus.voxel_changed`; ACK revert on rejection
- [x] Offline (no network) single-player path: bypasses RPC, applies directly
- [x] `BlockInteractionComponent` added to `Player.tscn`
- [x] `tests/test_block_interaction.gd` — 38 GUT tests
- [ ] Runtime test: dig and place blocks, verify sync between two clients (blocked on 1.3 binary)

---

## 📋 BACKLOG (Phase 2 — Content & Polish)

### Milestone 2.1 — Inventory System
- [ ] `InventoryComponent.gd` — item slot array, stack management
- [ ] `ItemDefinition.tres` resource schema
- [ ] Hotbar UI in HUD.tscn
- [ ] Block pickup (destroy drops item, walk to collect)

### Milestone 2.2 — Basic Procedural World
- [ ] Replace VoxelGeneratorFlat with VoxelGeneratorNoise
- [ ] Biome seeding via Constants.WORLD_SEED
- [ ] Surface block layering: grass / dirt / stone
- [ ] Test: interesting terrain visible from default spawn

### Milestone 2.3 — Persistence (World Save/Load)
- [ ] `WorldAuthority.gd` — server-side edit log, chunk serialisation
- [ ] Save edits to `user://saves/<world_name>/chunks/`
- [ ] Load saved chunks on startup before generating new ones

### Milestone 2.4 — Mod Loader Smoke Test
- [ ] Create a minimal example mod `.pck` that adds one custom block
- [ ] Verify `ModLoader` discovers, loads, and registers it at startup
- [ ] Confirm moddable block appears in Registry and can be placed in-world

---

## 🚫 DEFERRED (Phase 3+)

- Voice chat integration
- Client-side antiCheat hooks
- Dedicated server Docker image
- Steam / platform SDK integration
- Modding API documentation and toolchain
