## The shmup's rules (WP6.10, work package 1), headless.
##
##   Godot --headless --path project -s res://tests/shmup_logic.gd -- [bot minutes]
##
## Two games from one seed with the same inputs end identical (the rules use only their own seeded
## generator). A dodging bot then plays: it must score, waves must keep coming, nothing may fly off
## and stay (lists bounded), and the ship must stay inside the field and never move faster than the
## cap. Then damage: shields before armour, three lives, game over.
extends SceneTree

const Logic := preload("res://packages/battle-to-orion/shmup_logic.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var minutes := float(args[0]) if args.size() > 0 else 10.0
	var ok := _same_seed() and _bot(minutes) and _damage()
	print("shmup: %s" % ("PASSED" if ok else "FAILED"))
	quit(0 if ok else 1)


## The bot: under the nearest enemy, sidestepping bullets that come close, always firing.
static func _steer(l: Logic) -> void:
	var p: Vector2 = l.player.pos
	var goal := Vector2(Logic.W * 0.5, Logic.H - 60.0)
	var best := 1e9
	for e: Dictionary in l.enemies:
		var d: float = absf(float(e.pos.x) - p.x)
		if d < best and float(e.pos.y) > 0.0:
			best = d
			goal.x = float(e.pos.x)
	for s: Dictionary in l.shots:
		var sp: Vector2 = s.pos
		if sp.y < p.y and p.y - sp.y < 70.0 and absf(sp.x - p.x) < 16.0:
			goal.x = p.x + (40.0 if sp.x <= p.x else -40.0)
	l.target = goal
	l.firing = true


static func _run(seed_value: int, seconds: float) -> Logic:
	var l := Logic.new()
	l.setup(seed_value, 4)
	for i in int(seconds / Logic.STEP):
		_steer(l)
		l.tick()
		l.events.clear()
		if l.over:
			break
	return l


func _same_seed() -> bool:
	var a := _run(1234, 90.0)
	var b := _run(1234, 90.0)
	var same: bool = a.score == b.score and a.lives == b.lives and a.enemies.size() == b.enemies.size() \
		and (a.player.pos as Vector2).is_equal_approx(b.player.pos) and a.waves_spawned == b.waves_spawned
	print("shmup: same seed, same game: %s (score %d, waves %d)" % [same, a.score, a.waves_spawned])
	return same


func _bot(minutes: float) -> bool:
	var l := Logic.new()
	l.setup(99, 2)
	var steps := int(minutes * 60.0 / Logic.STEP)
	var most := {"enemies": 0, "shots": 0, "bolts": 0}
	var fastest := 0.0
	var outside := 0
	var deaths := 0
	var lost_at := -1.0
	for i in steps:
		_steer(l)
		var before: Vector2 = l.player.pos
		var was_alive: bool = l.player.alive
		l.tick()
		for ev: Dictionary in l.events:
			if ev.type == "player_die":
				deaths += 1
		l.events.clear()
		if was_alive and l.player.alive:
			fastest = maxf(fastest, before.distance_to(l.player.pos) / Logic.STEP)
		var p: Vector2 = l.player.pos
		if p.x < 0.0 or p.x > Logic.W or p.y < 0.0 or p.y > Logic.H:
			outside += 1
		most.enemies = maxi(most.enemies, l.enemies.size())
		most.shots = maxi(most.shots, l.shots.size())
		most.bolts = maxi(most.bolts, l.bolts.size())
		if l.over:
			lost_at = l.time
			break
	print("shmup: bot %.0f min: score %d, waves %d, deaths %d, over at %s; most enemies %d, shots %d, bolts %d; fastest %.0f px/s (cap %.0f); outside %d" % [
		minutes, l.score, l.waves_spawned, deaths, ("%.0f s" % lost_at) if lost_at >= 0.0 else "never",
		most.enemies, most.shots, most.bolts, fastest, Logic.PLAYER_SPEED, outside])
	return l.score > 0 and l.waves_spawned > 10 and most.enemies < 40 and most.shots < 60 and most.bolts < 40 \
		and fastest <= Logic.PLAYER_SPEED + 0.5 and outside == 0


func _damage() -> bool:
	var l := Logic.new()
	l.setup(7, 0)
	l.player.invuln = 0.0
	l.damage_player(15.0)
	var shield_first: bool = is_equal_approx(float(l.player.shield), Logic.SHIELD_MAX - 15.0) and is_equal_approx(float(l.player.armor), Logic.ARMOR_MAX)
	l.damage_player(40.0) # 25 shield left: the rest, 15, from armour
	var spill: bool = is_equal_approx(float(l.player.shield), 0.0) and is_equal_approx(float(l.player.armor), Logic.ARMOR_MAX - 15.0)
	var lives_seen: Array = []
	for i in 3:
		while not l.player.alive:
			l.tick()
		l.player.invuln = 0.0
		l.damage_player(1000.0)
		lives_seen.append(l.lives)
	var ok: bool = shield_first and spill and lives_seen == [2, 1, 0] and l.over
	print("shmup: damage: shield first %s, spill to armour %s, lives %s, over %s" % [shield_first, spill, lives_seen, l.over])
	return ok
