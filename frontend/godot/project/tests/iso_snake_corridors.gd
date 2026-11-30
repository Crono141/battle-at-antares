## Iso Snake (WP6.10): the corridor generator and the level flow, headless.
##
##   Godot --headless --path project -s res://tests/iso_snake_corridors.gd -- [corridors per case] [bot games]
##
## Corridors, for widths 3 and 5 from every side: walkable from door to door along the centre line
## and by search, closed (no walkable cell beside a cell that is neither walkable nor wall), no floor
## inside a room, rooms apart, and all eight turns seen. Then a path-finding bot plays games through
## several levels, so arrival, the cut and the next corridor run as in play.
extends SceneTree

const Logic := preload("res://pastimes/iso_snake/snake_logic.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var per_case := int(args[0]) if args.size() > 0 else 500
	var games := int(args[1]) if args.size() > 1 else 20
	var ok := _corridors(per_case) and _games(games)
	print("iso_snake: %s" % ("PASSED" if ok else "FAILED"))
	quit(0 if ok else 1)


func _corridors(per_case: int) -> bool:
	var logic := Logic.new()
	var bad := 0
	var total := 0
	var fallbacks := 0
	var turn_kinds := {}
	var turns_seen := {}
	for width in [3, 5]:
		for side: String in ["N", "S", "W", "E"]:
			for i in per_case:
				logic.rng.seed = hash([width, side, i])
				var from: Logic.Room = Logic.Room.new(Vector2i(Logic.O, Logic.O), 1)
				var c: Dictionary = logic.make_corridor(from, side, width)
				var to: Logic.Room = Logic.Room.new(c.new_center, 2)
				from.open_door(side, c.door_cells_from)
				to.open_door(c.entry_side, c.door_cells_to)
				total += 1
				if c.turns == 0:
					fallbacks += 1
				turns_seen[c.turns] = turns_seen.get(c.turns, 0) + 1
				for t: Array in c.turn_dirs:
					turn_kinds["%s>%s" % [t[0], t[1]]] = true
				var why := _check(from, to, c, width)
				if why != "":
					bad += 1
					if bad <= 5:
						print("iso_snake: corridor width %d side %s case %d: %s" % [width, side, i, why])
	print("iso_snake: corridors: %d checked, %d bad, %d straight fallbacks, turns %s, %d of 8 turn kinds" % [total, bad, fallbacks, turns_seen, turn_kinds.size()])
	return bad == 0 and turn_kinds.size() == 8


func _check(from: Logic.Room, to: Logic.Room, c: Dictionary, width: int) -> String:
	var floor_cells: Dictionary = c.floor
	var fence_cells: Dictionary = c.fence
	var gap: Vector2i = to.center - from.center
	if maxi(absi(gap.x), absi(gap.y)) < Logic.GRID:
		return "rooms overlap"
	if (c.door_cells_from as Array).size() != width or (c.door_cells_to as Array).size() != width:
		return "doors %d and %d cells wide" % [(c.door_cells_from as Array).size(), (c.door_cells_to as Array).size()]
	var walk := {}
	for f: Vector2i in floor_cells:
		if from.is_interior(f) or to.is_interior(f):
			return "corridor floor inside a room at %s" % f
		walk[f] = true
	for r: Logic.Room in [from, to]:
		for x in range(1, Logic.GRID - 1):
			for z in range(1, Logic.GRID - 1):
				walk[r.to_world(Vector2i(x, z))] = true
	for r: Logic.Room in [from, to]:
		for f: Vector2i in r.fence:
			walk.erase(f)
	# Closed: a walkable cell's neighbours are walkable or walls (corridor or room fence).
	for w: Vector2i in walk:
		for d: Vector2i in Logic.DIRS4:
			var n: Vector2i = w + d
			if not walk.has(n) and not fence_cells.has(n) and not from.fence.has(n) and not to.fence.has(n):
				return "open beside %s at %s" % [w, n]
	# The centre line walkable door to door.
	for p: Vector2i in c.line:
		if not walk.has(p):
			return "centre line blocked at %s" % p
	# And by search from inside the old room to inside the new one.
	var start: Vector2i = from.center
	var goal: Vector2i = to.center
	var seen := {start: true}
	var queue: Array = [start]
	while not queue.is_empty():
		var p: Vector2i = queue.pop_front()
		if p == goal:
			return ""
		for d: Vector2i in Logic.DIRS4:
			var n: Vector2i = p + d
			if walk.has(n) and not seen.has(n):
				seen[n] = true
				queue.append(n)
	return "no way from room to room"


## A bot: each tick, the shortest safe path to an orb, or on to the next room; levels reached.
func _games(count: int) -> bool:
	var levels: Array = []
	var deaths := {}
	var errors := 0
	for g in count:
		var logic := Logic.new()
		logic.set_difficulty(["easy", "medium", "hard"][g % 3])
		logic.reset(1000 + g)
		var ticks := 0
		var max_level := 1
		var corridors := 0
		var cuts := 0
		while not logic.dead and ticks < 6000 and logic.level < 8:
			var d: Vector2i = logic.autopilot()
			if d != Vector2i.ZERO:
				logic.steer(d)
			logic.events.clear()
			logic.tick()
			for e: Dictionary in logic.events:
				if e.type == "corridor":
					corridors += 1
				elif e.type == "severed":
					cuts += 1
					if logic.snake.size() < 4:
						errors += 1
						print("iso_snake: game %d: the cut left %d segments" % [g, logic.snake.size()])
				elif e.type == "death":
					deaths[e.reason] = deaths.get(e.reason, 0) + 1
			ticks += 1
			max_level = maxi(max_level, logic.level)
		levels.append(max_level)
		if corridors < max_level - 1 or cuts < max_level - 2:
			errors += 1
			print("iso_snake: game %d: level %d with %d corridors and %d cuts" % [g, max_level, corridors, cuts])
	var mean := 0.0
	for l: int in levels:
		mean += l
	mean /= maxf(1.0, levels.size())
	print("iso_snake: bot games: %d played, levels reached %s (mean %.1f), deaths %s, errors %d" % [count, levels, mean, deaths, errors])
	return errors == 0 and mean >= 3.0
