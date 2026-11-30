extends RefCounted
## Iso Snake's rules, without nodes (WP6.10): rooms, walls, corridors, the snake and the level flow.
## A port of the owner's HTML5 game (ISOSnake/index.html, three.js); iso_snake.gd draws it and
## takes the input. Seeded, so tests/iso_snake_corridors.gd can check thousands of corridors.
##
## Differences from the original, each fixing something found reading it (notes/antares/pastimes.md):
## - Corridors are a centre line widened to the corridor's width (every cell within half the width,
##   by the largest of the two axis distances, is floor; the ring just outside is fence), so corners
##   need no pieces of their own; checked against both rooms and against themselves.
## - One walkable set is the only collision source; the snake's own body is checked separately, so
##   following your tail is allowed (the original called that a crash into a wall).
## - The door into the new room closes once the snake's first four segments are inside it (the
##   original cut after four ticks, and a U-turn back out left it with no snake at all).
## - The lane kept free of walls in a new room runs inward from its door (the original's ran
##   across, on the other axis).

const GRID := 25
const O := 12 # GRID / 2: a room's centre to its fence ring
const GROW_PER_ORB := 2
const BASE_TPS := 7.0
const TPS_PER_LEVEL := 0.6
const MAX_TPS := 15.0
const PALETTE := [0xff3ea5, 0xffd21f, 0x2ee6ff, 0xff8a2a, 0xb967ff, 0x6dff50]
const DIRS4 := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
const SIDES := {"N": Vector2i(0, -1), "S": Vector2i(0, 1), "W": Vector2i(-1, 0), "E": Vector2i(1, 0)}
const DIFFICULTIES := {
	"easy": {"orbs": 4, "width": 5, "walls": 1.0, "visible": 1, "text": "4 orbs · wide corridor · relaxed walls"},
	"medium": {"orbs": 6, "width": 5, "walls": 1.5, "visible": 1, "text": "6 orbs · wide corridor · more walls"},
	"hard": {"orbs": 10, "width": 3, "walls": 2.0, "visible": 2, "text": "10 orbs · narrow corridor · double walls · 2 orbs at once"},
}


class Room:
	var center: Vector2i
	var walls := {} # Vector2i -> true
	var fence := {} # Vector2i -> true
	var orbs := {} # Vector2i -> colour (int)
	var doors := {} # side -> Array of the fence cells taken out
	var id := 0

	func _init(c: Vector2i, room_id: int) -> void:
		center = c
		id = room_id
		for i in GRID:
			for l: Vector2i in [Vector2i(i, 0), Vector2i(i, GRID - 1), Vector2i(0, i), Vector2i(GRID - 1, i)]:
				fence[to_world(l)] = true

	func to_world(l: Vector2i) -> Vector2i:
		return center - Vector2i(O, O) + l

	func to_local(w: Vector2i) -> Vector2i:
		return w - center + Vector2i(O, O)

	func is_interior(w: Vector2i) -> bool:
		var l := to_local(w)
		return l.x >= 1 and l.x <= GRID - 2 and l.y >= 1 and l.y <= GRID - 2

	func in_rect(w: Vector2i) -> bool:
		var l := to_local(w)
		return l.x >= 0 and l.x <= GRID - 1 and l.y >= 0 and l.y <= GRID - 1

	## Cells outside the room's rectangle, by the larger axis (0 inside it).
	func distance(w: Vector2i) -> int:
		var l := to_local(w)
		var dx := maxi(0, maxi(-l.x, l.x - (GRID - 1)))
		var dz := maxi(0, maxi(-l.y, l.y - (GRID - 1)))
		return maxi(dx, dz)

	func open_door(side: String, cells: Array) -> void:
		var taken: Array = []
		for c: Vector2i in cells:
			if fence.erase(c):
				taken.append(c)
		doors[side] = taken

	func close_door(side: String) -> void:
		for c: Vector2i in doors.get(side, []):
			fence[c] = true
		doors.erase(side)


var rng := RandomNumberGenerator.new()
var difficulty := "easy"
var orbs_per_level := 4
var corridor_width := 5
var wall_mult := 1.0
var orbs_visible := 1

var room: Room # the room the snake is in (or left, until it arrives in the next)
var corridor := {} # {floor, fence, centre, side, entry_side, door, to_room}; empty between levels
var snake: Array = [] # Vector2i, head first
var prev_snake: Array = []
var dir := Vector2i(1, 0)
var dir_queue: Array = []
var grow := 0
var score := 0
var level := 1
var orbs_eaten := 0
var orbs_spawned := 0
var tick_interval := 1.0 / BASE_TPS
var total_s := 0.0
var level_start_s := 0.0
var in_transit := false
var arrived := false
var last_entry_side := ""
var walkable := {} # Vector2i -> true: the only collision source besides the snake itself
var dead := false
var _next_room_id := 0
## What happened in the last call, for the view: {type, ...}.
var events: Array = []


func set_difficulty(d: String) -> void:
	difficulty = d if DIFFICULTIES.has(d) else "easy"
	var p: Dictionary = DIFFICULTIES[difficulty]
	orbs_per_level = p.orbs
	corridor_width = p.width
	wall_mult = p.walls
	orbs_visible = p.visible


func reset(seed_value: int = -1) -> void:
	if seed_value >= 0:
		rng.seed = seed_value
	else:
		rng.randomize()
	events.clear()
	score = 0
	level = 1
	orbs_eaten = 0
	orbs_spawned = 0
	total_s = 0.0
	level_start_s = 0.0
	in_transit = false
	arrived = false
	last_entry_side = ""
	dead = false
	corridor = {}
	room = _new_room(Vector2i(O, O))
	snake = [Vector2i(10, 12), Vector2i(9, 12), Vector2i(8, 12), Vector2i(7, 12)].map(func(l: Vector2i) -> Vector2i: return room.to_world(l))
	prev_snake = snake.duplicate()
	dir = Vector2i(1, 0)
	dir_queue.clear()
	grow = 0
	tick_interval = 1.0 / BASE_TPS
	_rebuild_walkable()
	for i in orbs_visible:
		_spawn_orb(room)
	orbs_spawned = room.orbs.size()


func _new_room(c: Vector2i) -> Room:
	_next_room_id += 1
	var r := Room.new(c, _next_room_id)
	events.append({"type": "room", "room": r})
	return r


## A steer: queued (three at most), never straight back nor the way it already goes.
func steer(d: Vector2i) -> void:
	var last: Vector2i = dir_queue.back() if not dir_queue.is_empty() else dir
	if d == -last or d == last or dir_queue.size() >= 3:
		return
	dir_queue.append(d)


func tick() -> void:
	if dead:
		return
	prev_snake = snake.duplicate()
	if not dir_queue.is_empty():
		dir = dir_queue.pop_front()
	var head: Vector2i = snake[0] + dir
	if not walkable.has(head):
		_die("Crashed into the wall")
		return
	var tail_moves := grow == 0
	for i in snake.size():
		if snake[i] == head and not (i == snake.size() - 1 and tail_moves):
			_die("Bit yourself")
			return
	snake.push_front(head)
	if grow > 0:
		grow -= 1
	else:
		snake.pop_back()
	# Transit: the head leaves the room for the corridor.
	if not in_transit and not corridor.is_empty() and not room.is_interior(head) and (corridor.floor as Dictionary).has(head):
		in_transit = true
	# Arrival: the head in the next room.
	if in_transit and not arrived and (corridor.to_room as Room).is_interior(head):
		_arrive()
	# The cut: once the first four segments are inside the new room (the snake can't back out
	# after it, and keeps at least four).
	if arrived and not corridor.is_empty():
		var inside := snake.size() >= 4
		for i in mini(4, snake.size()):
			inside = inside and room.is_interior(snake[i])
		if inside:
			_sever()
	if room.orbs.has(head):
		room.orbs.erase(head)
		events.append({"type": "orb_eaten", "room": room, "cell": head})
		score += 1
		grow += GROW_PER_ORB
		orbs_eaten += 1
		if orbs_eaten < orbs_per_level and room.orbs.is_empty() and orbs_spawned < orbs_per_level:
			var n := mini(orbs_visible, orbs_per_level - orbs_spawned)
			for i in n:
				_spawn_orb(room)
			orbs_spawned += n
	# Checked every tick, not only on eating: the last orb can go before the door behind closes.
	if orbs_eaten >= orbs_per_level and corridor.is_empty():
		_level_complete()


func _die(reason: String) -> void:
	dead = true
	events.append({"type": "death", "reason": reason})


func _level_complete() -> void:
	events.append({"type": "level_complete", "level": level, "level_s": total_s - level_start_s, "total_s": total_s})
	# The orbs left over (two at once on hard) go: they'd count for the next level.
	for c: Vector2i in room.orbs.keys():
		events.append({"type": "orb_eaten", "room": room, "cell": c, "silent": true})
	room.orbs.clear()
	arrived = false
	var side := _pick_side()
	corridor = make_corridor(room, side, corridor_width)
	var to_room: Room = _new_room(corridor.new_center)
	corridor.to_room = to_room
	room.open_door(side, corridor.door_cells_from)
	to_room.open_door(corridor.entry_side, corridor.door_cells_to)
	var count := roundi((16 + (level + 1) * 5) * wall_mult)
	generate_walls(to_room, count, corridor.lane)
	_rebuild_walkable()
	events.append({"type": "corridor", "corridor": corridor, "from": room, "to": to_room})


func _pick_side() -> String:
	var sides: Array = ["N", "S", "W", "E"].filter(func(s: String) -> bool: return s != last_entry_side)
	return sides[rng.randi_range(0, sides.size() - 1)]


func _arrive() -> void:
	arrived = true
	level += 1
	orbs_eaten = 0
	orbs_spawned = 0
	last_entry_side = corridor.entry_side
	var old_room := room
	room = corridor.to_room
	events.append({"type": "arrived", "old_room": old_room})
	for i in orbs_visible:
		_spawn_orb(room)
	orbs_spawned = room.orbs.size()
	tick_interval = 1.0 / minf(MAX_TPS, BASE_TPS + TPS_PER_LEVEL * (level - 1))
	level_start_s = total_s


func _sever() -> void:
	var from_room: Room = corridor.from_room
	room.close_door(corridor.entry_side)
	from_room.close_door(corridor.side)
	var keep: Array = []
	for p: Vector2i in snake:
		if room.is_interior(p):
			keep.append(p)
		else:
			break
	var severed: Array = snake.slice(keep.size())
	snake = keep
	prev_snake = prev_snake.slice(0, keep.size())
	in_transit = false
	arrived = false
	events.append({"type": "severed", "corridor": corridor, "from": from_room, "body": severed})
	corridor = {}
	_rebuild_walkable()


func _rebuild_walkable() -> void:
	walkable.clear()
	var rooms: Array = [room]
	if not corridor.is_empty():
		rooms.append(corridor.to_room)
		for c: Vector2i in corridor.floor:
			walkable[c] = true
	for r: Room in rooms:
		for x in range(1, GRID - 1):
			for z in range(1, GRID - 1):
				var w := r.to_world(Vector2i(x, z))
				if not r.walls.has(w):
					walkable[w] = true
	# Fence cells stay closed even under the corridor's floor, except the open doors.
	for r: Room in rooms:
		for c: Vector2i in r.fence:
			walkable.erase(c)


func _spawn_orb(r: Room) -> void:
	var empty: Array = []
	for x in range(1, GRID - 1):
		for z in range(1, GRID - 1):
			var w := r.to_world(Vector2i(x, z))
			if r.walls.has(w) or r.orbs.has(w) or snake.has(w):
				continue
			# Not in blind corners: more than two walled sides.
			var blocked := 0
			for d: Vector2i in DIRS4:
				if r.walls.has(w + d) or r.fence.has(w + d):
					blocked += 1
			if blocked <= 2:
				empty.append(w)
	if empty.is_empty():
		return
	var cell: Vector2i = empty[rng.randi_range(0, empty.size() - 1)]
	var colour: int = PALETTE[rng.randi_range(0, PALETTE.size() - 1)]
	r.orbs[cell] = colour
	events.append({"type": "orb", "room": r, "cell": cell, "colour": colour, "phase": rng.randf() * TAU})


# ------------------------------------------------------------------ corridors

## A corridor out of `from` through its `side`: a centre line of 2-5 legs (1-4 turns), widened to
## `width`. Every cell within half the width of the line (the larger axis distance) is floor and the
## ring one further out is fence, so a turn's outer corner is square and its inner corner one cell.
## Random legs, kept only if no leg comes near another it doesn't join, and the line stays clear of
## both rooms except where it leaves one and enters the other; a straight corridor if none fits.
func make_corridor(from: Room, side: String, width: int) -> Dictionary:
	var half := width / 2
	var out: Vector2i = SIDES[side]
	var door: Vector2i = from.center + out * O
	var min_leg := 2 * half + 3 # a U-turn's middle leg keeps a wall between its lanes
	for attempt in 300:
		var turns := rng.randi_range(1, 4)
		var legs: Array = [] # [{dir, length}]
		var d := out
		for i in turns + 1:
			legs.append({"dir": d, "length": rng.randi_range(min_leg, min_leg + 12)})
			d = Vector2i(-d.y, d.x) if rng.randf() < 0.5 else Vector2i(d.y, -d.x)
		var built := _corridor_from_legs(from, door, legs, half)
		if not built.is_empty():
			built.side = side
			built.from_room = from
			return built
	# Fallback: straight out; always clear (nothing lies beyond the room but where it came from).
	var straight := _corridor_from_legs(from, door, [{"dir": out, "length": 2 * min_leg}], half)
	straight.side = side
	straight.from_room = from
	return straight


func _corridor_from_legs(from: Room, door: Vector2i, legs: Array, half: int) -> Dictionary:
	var line: Array = [door] # centre-line cells, door to door
	var leg_of: Array = [0] # which leg each cell belongs to (a turn's cell to the leg ending there)
	var p := door
	for i in legs.size():
		var leg: Dictionary = legs[i]
		for k in leg.length:
			p += leg.dir as Vector2i
			line.append(p)
			leg_of.append(i)
	var last_dir: Vector2i = legs.back().dir
	var end_door := p
	var new_center := end_door + last_dir * O
	# The rooms apart, with a gap.
	var gap := new_center - from.center
	if maxi(absi(gap.x), absi(gap.y)) < GRID + 2:
		return {}
	var to := Room.new(new_center, -1)
	var last_leg := legs.size() - 1
	for i in line.size():
		var c: Vector2i = line[i]
		var leg: int = leg_of[i]
		# Clear of the room it leaves (except its first leg, which heads straight out) and of the
		# room it enters (except its last leg): floor and fence outside both rectangles.
		if leg > 0 and from.distance(c) < half + 2:
			return {}
		if leg < last_leg and to.distance(c) < half + 2:
			return {}
		if leg == 0 and to.distance(c) < half + 2 and legs.size() > 1:
			return {}
		if leg == last_leg and i > 0 and from.distance(c) < half + 2 and legs.size() > 1:
			return {}
	# The line clear of itself: cells far apart along it stay a lane and a wall apart.
	var reach := 2 * half + 2
	for i in line.size():
		for j in range(i + 2 * reach + 1, line.size()):
			var a: Vector2i = line[i]
			var b: Vector2i = line[j]
			if maxi(absi(a.x - b.x), absi(a.y - b.y)) < reach:
				return {}
	# Widen: floor within `half`, fence at half + 1; nothing inside either room's rectangle (the
	# rooms keep their own floor and fence ring, opened at the doors).
	var dist := {}
	for c: Vector2i in line:
		for dx in range(-half - 1, half + 2):
			for dz in range(-half - 1, half + 2):
				var w := c + Vector2i(dx, dz)
				var r := maxi(absi(dx), absi(dz))
				if not dist.has(w) or r < dist[w]:
					dist[w] = r
	var floor_cells := {}
	var fence_cells := {}
	var door_from: Array = []
	var door_to: Array = []
	for w: Vector2i in dist:
		var r: int = dist[w]
		var in_from := from.in_rect(w)
		var in_to := to.in_rect(w)
		if r <= half:
			# The doors: the floor's cells on each room's fence ring.
			if in_from:
				if not from.is_interior(w):
					door_from.append(w)
					floor_cells[w] = true
			elif in_to:
				if not to.is_interior(w):
					door_to.append(w)
					floor_cells[w] = true
			else:
				floor_cells[w] = true
		elif not in_from and not in_to:
			fence_cells[w] = true
	# The new room's lane: from its door inward, the corridor's width, to its centre; walls keep off
	# it so the snake isn't sent into one on arrival (in the new room's local cells).
	var lane: Array = []
	for k in range(0, O + 1):
		for i in range(-half, half + 1):
			var side_dir := Vector2i(-last_dir.y, last_dir.x)
			lane.append(end_door + last_dir * k + side_dir * i)
	var entry_side := ""
	for s: String in SIDES:
		if SIDES[s] == -last_dir:
			entry_side = s
	return {
		"floor": floor_cells, "fence": fence_cells, "line": line, "door": door, "end_door": end_door,
		"new_center": new_center, "entry_side": entry_side, "door_cells_from": door_from,
		"door_cells_to": door_to, "lane": lane, "turns": legs.size() - 1,
		"turn_dirs": _turn_dirs(legs),
	}


static func _turn_dirs(legs: Array) -> Array:
	var out: Array = []
	for i in range(1, legs.size()):
		out.append([legs[i - 1].dir, legs[i].dir])
	return out


# ------------------------------------------------------------------ walls

const SHAPES := [
	[Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0)], # straight
	[Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0), Vector2i(3, 1), Vector2i(3, 2), Vector2i(3, 3)], # L
	[Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(2, 1), Vector2i(2, 2), Vector2i(3, 2), Vector2i(4, 2)], # zigzag
	[Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0), Vector2i(4, 0), Vector2i(2, 1), Vector2i(2, 2)], # T
	[Vector2i(2, 0), Vector2i(2, 1), Vector2i(0, 2), Vector2i(1, 2), Vector2i(2, 2), Vector2i(3, 2), Vector2i(4, 2), Vector2i(2, 3), Vector2i(2, 4)], # cross
]


## The original's shape walls (generateWallsShapes), ported as it was: pieces chained off each
## other's ends, each keeping clear of the fence and not boxing a cell in on three sides, kept only
## if every free cell can be reached from the entry. `keep_clear` holds world cells (the lane).
func generate_walls(r: Room, count: int, keep_clear: Array) -> void:
	var excluded := {}
	for w: Vector2i in keep_clear:
		excluded[r.to_local(w)] = true
	var fence_local := {}
	for w: Vector2i in r.fence:
		fence_local[r.to_local(w)] = true
	var entry: Vector2i = r.to_local(keep_clear[0]) if not keep_clear.is_empty() else Vector2i(O, O)
	# The entry for the reachability check: the lane's first interior cell.
	for w: Vector2i in keep_clear:
		if r.is_interior(w):
			entry = r.to_local(w)
			break
	for attempt in 80:
		var w := {}
		var counts := [0, 0, 0, 0, 0]
		while w.size() < count:
			var idx := _pick_shape(counts)
			var base: Array = SHAPES[idx]
			var placed := false
			if not w.is_empty():
				var ends := _endpoints(w)
				_shuffle(ends)
				for ep: Vector2i in ends:
					var incoming := Vector2i.ZERO
					for d: Vector2i in DIRS4:
						if w.has(ep - d):
							incoming = d
					for rot in 4:
						var shape := _rotate(base, rot)
						# The shape's cell nearest the joint goes one step on from the end.
						var best := 0
						var best_dot := 999
						for i in shape.size():
							var dot: int = shape[i].x * incoming.x + shape[i].y * incoming.y
							if dot < best_dot:
								best_dot = dot
								best = i
						var at: Vector2i = ep + incoming - shape[best]
						if _try_shape(w, at, shape, excluded, fence_local):
							placed = true
							break
					if placed:
						break
			if not placed:
				var shape := _rotate(base, rng.randi_range(0, 3))
				for tries in 30:
					var at := Vector2i(2 + rng.randi_range(0, GRID - 5), 2 + rng.randi_range(0, GRID - 5))
					if _try_shape(w, at, shape, excluded, fence_local):
						placed = true
						break
			if not placed:
				break
			counts[idx] += 1
		if w.size() < count * 0.6:
			continue
		if not _all_reachable(w, fence_local, entry):
			continue
		for l: Vector2i in w:
			r.walls[r.to_world(l)] = true
		return


func _pick_shape(counts: Array) -> int:
	var total := 0
	for c: int in counts:
		total += c
	if total == 0:
		return rng.randi_range(0, SHAPES.size() - 1)
	var weights: Array = counts.map(func(c: int) -> float: return 1.0 / (c + 1))
	var sum := 0.0
	for wgt: float in weights:
		sum += wgt
	var x := rng.randf() * sum
	for i in weights.size():
		x -= weights[i]
		if x <= 0.0:
			return i
	return weights.size() - 1


static func _rotate(shape: Array, rot: int) -> Array:
	return shape.map(func(c: Vector2i) -> Vector2i:
		var v := c
		for i in rot % 4:
			v = Vector2i(-v.y, v.x)
		return v)


func _try_shape(w: Dictionary, at: Vector2i, shape: Array, excluded: Dictionary, fence_local: Dictionary) -> bool:
	var cells: Array = shape.map(func(c: Vector2i) -> Vector2i: return at + c)
	var own := {}
	for c: Vector2i in cells:
		if c.x < 3 or c.x > GRID - 4 or c.y < 3 or c.y > GRID - 4: # off the fence by two
			return false
		if w.has(c) or excluded.has(c):
			return false
		own[c] = true
	for c: Vector2i in cells:
		var blocked := 0
		for d: Vector2i in DIRS4:
			var n: Vector2i = c + d
			if own.has(n):
				continue
			if w.has(n) or fence_local.has(n) or excluded.has(n):
				blocked += 1
		if blocked >= 3:
			return false
	# No blobs: one cell at most touches the walls already placed (the joint).
	var touching := 0
	for c: Vector2i in cells:
		for d: Vector2i in DIRS4:
			if w.has(c + d):
				touching += 1
				break
	if touching > 1:
		return false
	for c: Vector2i in cells:
		w[c] = true
	return true


static func _endpoints(w: Dictionary) -> Array:
	var out: Array = []
	for c: Vector2i in w:
		var n := 0
		for d: Vector2i in DIRS4:
			if w.has(c + d):
				n += 1
		if n == 1:
			out.append(c)
	return out


func _shuffle(a: Array) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t: Variant = a[i]
		a[i] = a[j]
		a[j] = t


static func _all_reachable(w: Dictionary, fence_local: Dictionary, entry: Vector2i) -> bool:
	var seen := {entry: true}
	var stack: Array = [entry]
	while not stack.is_empty():
		var c: Vector2i = stack.pop_back()
		for d: Vector2i in DIRS4:
			var n: Vector2i = c + d
			if n.x < 1 or n.x > GRID - 2 or n.y < 1 or n.y > GRID - 2:
				continue
			if w.has(n) or fence_local.has(n) or seen.has(n):
				continue
			seen[n] = true
			stack.append(n)
	var free := 0
	for x in range(1, GRID - 1):
		for z in range(1, GRID - 1):
			if not w.has(Vector2i(x, z)):
				free += 1
	return seen.size() == free


## A simple player (tests and the smoke): the first step of the shortest safe path to an orb, or on
## through the corridor to the next room's centre; any safe step if there is no path.
func autopilot() -> Vector2i:
	var logic := self
	var head: Vector2i = logic.snake[0]
	var body := {}
	for i in range(0, logic.snake.size() - 1):
		body[logic.snake[i]] = true
	var targets := {}
	if not logic.room.orbs.is_empty():
		for o: Vector2i in logic.room.orbs:
			targets[o] = true
	elif not logic.corridor.is_empty():
		var to: Room = logic.corridor.to_room
		targets[to.center] = true
	if logic.arrived and not logic.corridor.is_empty():
		targets = {logic.room.center: true}
	# Breadth-first from the head; the first step of the path to the nearest target.
	var first := {}
	var queue: Array = []
	for d: Vector2i in DIRS4:
		if d == -logic.dir:
			continue
		var n: Vector2i = head + d
		if logic.walkable.has(n) and not body.has(n):
			first[n] = d
			queue.append(n)
	while not queue.is_empty():
		var p: Vector2i = queue.pop_front()
		if targets.has(p):
			return first[p]
		for d: Vector2i in DIRS4:
			var n: Vector2i = p + d
			if logic.walkable.has(n) and not body.has(n) and not first.has(n):
				first[n] = first[p]
				queue.append(n)
	# No path: any safe step.
	for d: Vector2i in DIRS4:
		var n: Vector2i = head + d
		if d != -logic.dir and logic.walkable.has(n) and not body.has(n):
			return d
	return Vector2i.ZERO
