extends RefCounted
## The shmup's rules (WP6.10, work package 1: the core). No nodes and no engine calls: a seeded
## generator, a fixed step, and a playfield of 370x480 in original pixels, the space between the
## Hall of Fame figures (SCORE.LBX 0) that frame it. The view (shmup.gd) draws it, feeds it the
## pointer and the fire button, and reads `events`. Design: notes/antares/pastimes.md, "The shmup".
##
## Core only: the player's ship and beam, one enemy kind (frigates) in three movement patterns with
## a generic aimed bullet, shields and armour, 3 lives. Waves, power-ups, the airstrike and levels
## are work package 2.

const W := 370.0
const H := 480.0
const STEP := 1.0 / 60.0
const MAX_STEPS := 6 # a long frame catches up at most this much (then the game slows, not skips)

const PLAYER_SPEED := 300.0 # field pixels a second: the ship moves toward the pointer, never warps
const PLAYER_RADIUS := 5.0 # the hit box: the hull's core, far smaller than the picture
const PLAYER_MARGIN := Vector2(16.0, 18.0) # the ship stays this far inside the field
const FIRE_INTERVAL := 0.11
const BOLT_SPEED := 760.0
const BOLT_DAMAGE := 1.0
const BOLT_LENGTH := 16.0

const SHIELD_MAX := 40.0
const ARMOR_MAX := 60.0
const SHIELD_DELAY := 2.5 # seconds after a hit before the shield starts to come back
const SHIELD_REGEN := 5.0 # a second, once it does
const RESPAWN_S := 1.4
const INVULN_S := 2.5
const LIVES := 3

const SHOT_DAMAGE := 10.0
const RAM_DAMAGE := 20.0
const SHOT_RADIUS := 3.0
const SCROLL_SPEED := 26.0 # the background, field pixels a second

# Frigates: CMBTSHP pictures 0-7 (picture = hull * 8 + variant; aidesign.cpp).
const FRIGATE := {"hp": 2.0, "radius": 11.0, "score": 100, "shot_speed": 150.0}

var rng := RandomNumberGenerator.new()
var time := 0.0
var scroll := 0.0
var score := 0
var lives := LIVES
var over := false

var player := {}
## Where the pointer is, in field pixels; the ship heads there.
var target := Vector2(W * 0.5, H - 70.0)
var firing := false
var fire_cd := 0.0
var beam_count := 1 # parallel bolts a volley (power-ups raise it in work package 2)

var bolts: Array = [] # {pos}
var shots: Array = [] # enemy bullets {pos, vel}
var enemies: Array = [] # {id, kind, pos, origin, hp, pattern, t, fire_cd, radius, color, picture, side}
## What happened this frame, for the view (sounds, explosions, flashes); it clears them.
var events: Array = []

var player_color := 4
## One enemy colour for the run (a level's empire in work package 2): any but the player's.
var enemy_color := 0
var waves_spawned := 0
var _next_wave := 1.5
var _next_id := 1
var _acc := 0.0


func setup(seed_value: int, color: int) -> void:
	rng.seed = seed_value
	player_color = color
	enemy_color = (color + 1 + rng.randi() % 7) % 8
	time = 0.0
	scroll = 0.0
	score = 0
	lives = LIVES
	over = false
	bolts.clear()
	shots.clear()
	enemies.clear()
	events.clear()
	waves_spawned = 0
	_next_wave = 1.5
	_acc = 0.0
	fire_cd = 0.0
	firing = false
	_spawn_player()
	player.invuln = 0.0


func _spawn_player() -> void:
	player = {"pos": Vector2(W * 0.5, H - 60.0), "shield": SHIELD_MAX, "shield_max": SHIELD_MAX,
		"armor": ARMOR_MAX, "armor_max": ARMOR_MAX, "invuln": INVULN_S, "since_hit": 99.0,
		"alive": true, "respawn": 0.0}
	target = player.pos


## Runs whole steps for `delta` seconds of play.
func update(delta: float) -> void:
	if over:
		return
	_acc += delta
	var n := 0
	while _acc >= STEP and n < MAX_STEPS:
		_acc -= STEP
		n += 1
		tick()
	if n == MAX_STEPS:
		_acc = 0.0


func tick() -> void:
	time += STEP
	scroll += SCROLL_SPEED * STEP
	_move_player()
	_fire()
	_spawn_waves()
	_move_enemies()
	_move_bolts()
	_move_shots()
	_collide()


# ------------------------------------------------------------------ the player

func _move_player() -> void:
	if not player.alive:
		player.respawn -= STEP
		if player.respawn <= 0.0 and not over:
			_spawn_player()
			events.append({"type": "respawn"})
		return
	var goal := target.clamp(PLAYER_MARGIN, Vector2(W, H) - PLAYER_MARGIN)
	player.pos = (player.pos as Vector2).move_toward(goal, PLAYER_SPEED * STEP)
	player.invuln = maxf(0.0, player.invuln - STEP)
	player.since_hit += STEP
	if player.since_hit > SHIELD_DELAY:
		player.shield = minf(player.shield_max, player.shield + SHIELD_REGEN * STEP)


func _fire() -> void:
	fire_cd = maxf(0.0, fire_cd - STEP)
	if not firing or not player.alive or fire_cd > 0.0:
		return
	fire_cd = FIRE_INTERVAL
	var gap := 7.0
	for i in beam_count:
		var dx := (float(i) - float(beam_count - 1) * 0.5) * gap
		bolts.append({"pos": (player.pos as Vector2) + Vector2(dx, -18.0)})
	events.append({"type": "fire"})


## Shield first, then armour; out of armour, a life is lost.
func damage_player(amount: float) -> void:
	if not player.alive or player.invuln > 0.0:
		return
	player.since_hit = 0.0
	var absorbed := minf(player.shield, amount)
	player.shield -= absorbed
	player.armor = maxf(0.0, player.armor - (amount - absorbed))
	events.append({"type": "player_hit", "shield": absorbed > 0.0, "pos": player.pos})
	if player.armor <= 0.0:
		player.alive = false
		player.respawn = RESPAWN_S
		lives -= 1
		firing = false
		shots.clear() # a mercy, as most of the genre does
		events.append({"type": "player_die", "pos": player.pos})
		if lives <= 0:
			over = true
			events.append({"type": "game_over"})


# ------------------------------------------------------------------ enemies

## One wave at a time on a short rota (work package 2 replaces this with the level's waves).
func _spawn_waves() -> void:
	_next_wave -= STEP
	if _next_wave > 0.0:
		return
	var color := enemy_color
	var picture := rng.randi() % 8
	var harder := minf(1.0, float(waves_spawned) / 20.0) # a gentle ramp over the first few minutes
	match waves_spawned % 3:
		0: # a V diving straight down
			var cx := rng.randf_range(90.0, W - 90.0)
			for i in 5:
				var off := float(i - 2)
				_add_enemy("dive", Vector2(cx + off * 30.0, -30.0 - absf(off) * 26.0), color, picture, 0)
		1: # a weaving column
			var x := rng.randf_range(80.0, W - 80.0)
			for i in 6:
				_add_enemy("sine", Vector2(x, -30.0 - float(i) * 36.0), color, picture, 0)
		2: # a pair swooping in from the sides, holding, and leaving
			for side in [-1, 1]:
				_add_enemy("swoop", Vector2(W * 0.5 + float(side) * (W * 0.5 + 30.0), 40.0), color, picture, side)
	waves_spawned += 1
	_next_wave = lerpf(3.4, 2.2, harder)


func _add_enemy(pattern: String, origin: Vector2, color: int, picture: int, side: int) -> void:
	enemies.append({"id": _next_id, "kind": "frigate", "pos": origin, "origin": origin,
		"hp": FRIGATE.hp, "pattern": pattern, "t": 0.0, "radius": FRIGATE.radius,
		"fire_cd": rng.randf_range(1.0, 3.0), "color": color, "picture": picture, "side": side,
		"angle": PI * 0.5})
	_next_id += 1


func _move_enemies() -> void:
	var keep: Array = []
	for e: Dictionary in enemies:
		e.t += STEP
		var t: float = e.t
		var o: Vector2 = e.origin
		var before: Vector2 = e.pos
		match e.pattern:
			"dive":
				e.pos = o + Vector2(sin(t * 1.3) * 10.0, 95.0 * t)
			"sine":
				e.pos = Vector2(o.x + sin(t * 2.2) * 60.0, o.y + 70.0 * t)
			"swoop":
				# In along a curve to a holding point, hold while firing, then out the far side.
				var hold := Vector2(W * 0.5 + float(e.side) * 70.0, 120.0)
				if t < 1.4:
					var k := smoothstep(0.0, 1.0, t / 1.4)
					e.pos = o.lerp(hold, k) + Vector2(0.0, sin(k * PI) * 60.0)
				elif t < 4.0:
					e.pos = hold + Vector2(sin((t - 1.4) * 1.5) * 12.0, 0.0)
				else:
					var u := t - 4.0
					e.pos = hold + Vector2(-float(e.side) * 140.0 * u * u * 0.5, 60.0 * u + 40.0 * u * u)
		var moved: Vector2 = e.pos - before
		if moved.length_squared() > 0.0001:
			e.angle = lerp_angle(float(e.angle), moved.angle(), 0.2)
		_enemy_fire(e)
		var p: Vector2 = e.pos
		if p.y < H + 50.0 and p.x > -90.0 and p.x < W + 90.0 and t < 30.0:
			keep.append(e)
	enemies = keep


func _enemy_fire(e: Dictionary) -> void:
	e.fire_cd -= STEP
	if e.fire_cd > 0.0:
		return
	e.fire_cd = rng.randf_range(2.2, 3.6)
	var p: Vector2 = e.pos
	if not player.alive or p.y < 10.0 or p.y > H * 0.62 or p.x < 0.0 or p.x > W:
		return
	var aim := ((player.pos as Vector2) - p).normalized().rotated(rng.randf_range(-0.12, 0.12))
	shots.append({"pos": p + aim * 10.0, "vel": aim * float(FRIGATE.shot_speed)})
	events.append({"type": "enemy_fire", "pos": p})


# ------------------------------------------------------------------ projectiles

func _move_bolts() -> void:
	var keep: Array = []
	for b: Dictionary in bolts:
		b.pos = (b.pos as Vector2) + Vector2(0.0, -BOLT_SPEED * STEP)
		if b.pos.y > -BOLT_LENGTH:
			keep.append(b)
	bolts = keep


func _move_shots() -> void:
	var keep: Array = []
	for s: Dictionary in shots:
		s.pos = (s.pos as Vector2) + (s.vel as Vector2) * STEP
		var p: Vector2 = s.pos
		if p.x > -10.0 and p.x < W + 10.0 and p.y > -10.0 and p.y < H + 10.0:
			keep.append(s)
	shots = keep


func _collide() -> void:
	# Bolts against enemies: a bolt is a short vertical segment.
	var spent := {}
	for e: Dictionary in enemies:
		for i in bolts.size():
			if spent.has(i):
				continue
			var b: Vector2 = bolts[i].pos
			var ep: Vector2 = e.pos
			var dy := clampf(ep.y, b.y, b.y + BOLT_LENGTH)
			if Vector2(b.x, dy).distance_to(ep) <= float(e.radius):
				spent[i] = true
				e.hp -= BOLT_DAMAGE
				events.append({"type": "hit", "pos": Vector2(b.x, dy)})
				if e.hp <= 0.0:
					break
	if not spent.is_empty():
		var left: Array = []
		for i in bolts.size():
			if not spent.has(i):
				left.append(bolts[i])
		bolts = left
	var alive: Array = []
	for e: Dictionary in enemies:
		if e.hp <= 0.0:
			score += int(FRIGATE.score)
			events.append({"type": "explode", "pos": e.pos, "size": 0})
		else:
			alive.append(e)
	enemies = alive
	if not player.alive:
		return
	var pp: Vector2 = player.pos
	# Enemy bullets against the player's core.
	var kept: Array = []
	for s: Dictionary in shots:
		if (s.pos as Vector2).distance_to(pp) <= PLAYER_RADIUS + SHOT_RADIUS and player.invuln <= 0.0:
			damage_player(SHOT_DAMAGE)
			if not player.alive:
				return
		else:
			kept.append(s)
	shots = kept
	# Rams: the enemy is destroyed and the player takes the hit.
	var rest: Array = []
	for e: Dictionary in enemies:
		if (e.pos as Vector2).distance_to(pp) <= PLAYER_RADIUS + float(e.radius) * 0.7 and player.invuln <= 0.0 and player.alive:
			events.append({"type": "explode", "pos": e.pos, "size": 0})
			damage_player(RAM_DAMAGE)
		else:
			rest.append(e)
	enemies = rest
