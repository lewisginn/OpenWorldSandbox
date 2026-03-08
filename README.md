# Open World Sandbox

A 3D, voxel/procedural open-world sandbox built on **Godot 4** with modding, multiplayer, and PC-first design baked in from day one.

## Quick Start

### 1. Clone & set up submodules
```bash
git clone https://github.com/YOUR_USERNAME/OpenWorldSandbox.git
cd OpenWorldSandbox
git submodule update --init --recursive   # pulls Zylann VoxelTools
```

### 2. Install VoxelTools plugin
```bash
# The submodule is already at addons/voxel.
# Open the project in Godot 4 editor → Project → Project Settings → Plugins → Enable "Voxel Tools"
```

### 3. Run the client (editor)
Open `project.godot` in Godot 4 and press F5.

### 4. Run a headless dedicated server
```bash
# Export a server build first, OR run from editor with:
godot --headless -- --server --port 7777
```

### 5. Connect client to local server
Launch a second Godot instance (or exported client) and it will auto-connect if launched with:
```bash
godot -- --address 127.0.0.1 --port 7777 --autoconnect
```

---

## Project Structure

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full system design, patterns, and milestone roadmap.

---

## Mod Development

Drop a `.pck` file and a matching `.json` metadata file into `user://mods/` before launching.

Example `mod_info.json`:
```json
{
  "id": "my_first_mod",
  "name": "My First Mod",
  "version": "1.0.0",
  "author": "You",
  "game_version": "0.1.0",
  "dependencies": []
}
```

---

## Development Milestones

| # | Milestone | Status |
|---|---|---|
| 1.1 | Project skeleton + autoloads | ✅ Done |
| 1.2 | Headless server bootstrap | ✅ Done |
| 1.2b | Server integration tests (GUT) | ✅ Done |
| 1.2c | GUT setup & first test run | 🔲 Next |
| 1.3 | Flat voxel world (Zylann) | 🔲 Upcoming |
| 1.4 | Controllable player | 🔲 Upcoming |
| 1.5 | Client ↔ Server input loop | 🔲 Upcoming |
