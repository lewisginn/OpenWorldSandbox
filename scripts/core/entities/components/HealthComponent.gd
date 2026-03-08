## HealthComponent.gd
## Manages HP, damage, healing, and death for any entity.
## Server-authoritative — all damage/heal calls are validated server-side.
class_name HealthComponent
extends Node

# ─────────────────────────────────────────────────────────────────────────────
@export var max_hp          : float = 100.0
@export var respawn_time    : float = 5.0    # Seconds before respawn (0 = no respawn)
@export var is_invulnerable : bool  = false

const GROUP := "component"
const component_name := "health"

var current_hp : float = max_hp
var is_dead    : bool  = false

## Emitted when HP changes. (hp, max_hp)
signal hp_changed(hp: float, max_hp: float)

## Emitted when entity dies.
signal died(cause: String)

# ─────────────────────────────────────────────────────────────────────────────
func _ready() -> void:
	add_to_group(GROUP)
	current_hp = max_hp

# ─────────────────────────────────────────────────────────────────────────────
#  PUBLIC API
# ─────────────────────────────────────────────────────────────────────────────

## Apply damage. ONLY call on server.
## @param amount   float   Damage points (positive = damage).
## @param cause    String  Cause descriptor for death events / logs.
## @param attacker int     Peer ID of attacker (0 = environment).
func take_damage(amount: float, cause: String = "unknown", attacker: int = 0) -> void:
	if not multiplayer.is_server():
		Logger.warn("HealthComponent", "take_damage() called on client!")
		return
	if is_dead or is_invulnerable or amount <= 0:
		return

	current_hp = clampf(current_hp - amount, 0.0, max_hp)
	hp_changed.emit(current_hp, max_hp)

	Logger.debug("HealthComponent", "%s took %.1f damage from %s (HP: %.0f/%.0f)" % [
		get_parent().name, amount, cause, current_hp, max_hp
	])

	if current_hp <= 0:
		_die(cause)

## Heal the entity. ONLY call on server.
func heal(amount: float) -> void:
	if not multiplayer.is_server():
		return
	if is_dead or amount <= 0:
		return
	current_hp = clampf(current_hp + amount, 0, max_hp)
	hp_changed.emit(current_hp, max_hp)

func get_hp_normalised() -> float:
	return current_hp / max_hp if max_hp > 0 else 0.0

# ─────────────────────────────────────────────────────────────────────────────
#  INTERNAL
# ─────────────────────────────────────────────────────────────────────────────

func _die(cause: String) -> void:
	is_dead = true
	died.emit(cause)
	# Emit to global bus so other systems (scoreboard, respawn timer) can react
	var entity := get_parent() as BaseEntity
	if entity:
		EventBus.player_died.emit(entity.owner_peer_id, cause)

	if respawn_time > 0:
		await get_tree().create_timer(respawn_time).timeout
		_respawn()

func _respawn() -> void:
	current_hp = max_hp
	is_dead    = false
	hp_changed.emit(current_hp, max_hp)
	# TODO: trigger respawn position assignment via PlayerSessionManager
	Logger.info("HealthComponent", "%s respawned." % get_parent().name)
