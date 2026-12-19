shader_type canvas_item;
// WP3.9b: a combat ship with its shield (mockup B4). The ship's own pixels draw as they are; around
// the hull a green glow grows outwards, as thick as the legacy shield outline (2-10 layers by the
// arc's maximum, cmbtdrw1.cpp) and, per arc, only as far as that arc's strength reaches (a weak
// arc keeps its inner layers, as legacy drops its outer colours). A faint haze marks where the full
// shield was. Arcs are ship-relative and clockwise from the nose (+x in the sprite): 0 front,
// 1 right, 2 rear, 3 left, matching shield_arc_current[].

uniform vec4 arcs = vec4(1.0); // each arc's strength, 0..1 (current / max)
uniform float thickness_px = 0.0; // the full glow, in texture pixels (0: no shield)
uniform float shield_on = 0.0; // 1 shows the glow (hover or "Always show health")
// The hull's outline comes from frame 0 (the ship without its engines' flames), so the glow keeps
// still while the flames animate (owner, 2026-11-15: it pulsed with them). hull_offset: where the
// hull frame's top-left sits in the current frame's pixels; hull_size: its size in pixels.
uniform sampler2D hull_tex : filter_linear_mipmap;
uniform vec2 hull_offset = vec2(0.0);
uniform vec2 hull_size = vec2(1.0);
uniform float use_hull = 0.0;
uniform vec4 inner_color : source_color = vec4(0.92, 1.0, 0.95, 1.0);
uniform vec4 mid_color : source_color = vec4(0.35, 0.94, 0.6, 1.0);
uniform vec4 outer_color : source_color = vec4(0.08, 0.45, 0.24, 1.0);
// The cloak (CMBTDRW1::Plasma_Darken, owner 2026-11-22): a noise value per pixel (0-13) pushes each
// pixel down its colour ramp by noise x darkness / 4 (darkness under 5) or noise + darkness - 4, at
// most 15 steps of 16; a pixel pushed past its ramp's end is gone. darkness 0 is off; art_scale:
// texture pixels per 1x pixel (the noise is in 1x pixels).
// The noise is made here, never repeating (owner 2026-12-18: a 16-frame loop slid round in a circle
// and the pattern showed within seconds): gradient noise through time, its field bent by a second,
// slower noise, a new slice each 55 ms tick as the original stepped its frames. plasma_time: the
// tick; plasma_seed: per ship, so no two cloaked ships shimmer alike.
uniform float darkness = 0.0;
uniform float plasma_time = 0.0;
uniform float plasma_seed = 0.0;
uniform float art_scale = 1.0;
// Mask_Brighten_Bitmap under a shield hit: the ship lit up (0 off).
uniform float brighten = 0.0;
// A retreat's portal plane (play-test item 54): in the sprite's own coordinates, the point (xy) and
// the way out (zw); the part of the ship past it is inside the portal and not drawn.
uniform vec4 clip_plane = vec4(0.0);
uniform float clip_on = 0.0;
// A phased-out ship (special status 4) as the original draws it (CMBTDRW1::Draw_Ship_To_Bitmap:
// Outline_Bitmap in colour 5, its inside masked out): only a thin outline just outside the hull.
uniform float outline_only = 0.0;
uniform vec4 outline_color : source_color = vec4(0.55, 0.6, 0.66, 0.9);

// The sprite's region is padded past its texture (combat_view.gd), so UV runs beyond 0..1 there:
// room for the glow that Godot also knows about (a quad grown in vertex() lost its glow once the
// camera had moved away and back; owner build 2026-11-15).

// Explicit gradients everywhere: inside branches and loops a plain texture() has no defined mip
// level, and when ships are shrunk it picked near-empty mips (no glow, and a faint box round the
// sprite; owner, 2026-11-15).
float alpha_at(sampler2D tex, vec2 uv, vec2 gx, vec2 gy) {
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return 0.0;
	}
	return textureGrad(tex, uv, gx, gy).a;
}

// The hull's alpha at a point of the current frame (`uv` in its texture coordinates).
float hull_alpha(sampler2D frame_tex, vec2 uv, vec2 tex_size, vec2 gx, vec2 gy) {
	if (use_hull < 0.5) {
		return alpha_at(frame_tex, uv, gx, gy);
	}
	vec2 k = tex_size / hull_size;
	vec2 h = (uv * tex_size - hull_offset) / hull_size;
	if (h.x < 0.0 || h.y < 0.0 || h.x > 1.0 || h.y > 1.0) {
		return 0.0;
	}
	return textureGrad(hull_tex, h, gx * k, gy * k).a;
}

// The sprite's modulate (fades, retreat, phased-out ships): read in vertex(), since fragment()'s
// COLOR arrives already multiplied by the texture (using it darkened every ship: owner 2026-11-22).
varying vec4 tint;
varying vec2 local_pos;

void vertex() {
	tint = COLOR;
	local_pos = VERTEX;
}

// A lattice gradient from an integer hash (no sin(): its precision on GPUs breaks at large inputs).
vec3 lattice_grad(ivec3 c) {
	uvec3 v = uvec3(c) * uvec3(1597334677u, 3812015801u, 2798796415u);
	uint h = (v.x ^ v.y ^ v.z) * 747796405u;
	h ^= h >> 16u;
	h *= 2246822519u;
	h ^= h >> 13u;
	vec3 g = vec3(float(h & 1023u), float((h >> 10u) & 1023u), float((h >> 20u) & 1023u)) / 511.5 - 1.0;
	return normalize(g + vec3(1e-4));
}

// Gradient noise in three dimensions, about -1..1.
float gnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = x - i;
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	ivec3 c = ivec3(i);
	float n000 = dot(lattice_grad(c), f);
	float n100 = dot(lattice_grad(c + ivec3(1, 0, 0)), f - vec3(1, 0, 0));
	float n010 = dot(lattice_grad(c + ivec3(0, 1, 0)), f - vec3(0, 1, 0));
	float n110 = dot(lattice_grad(c + ivec3(1, 1, 0)), f - vec3(1, 1, 0));
	float n001 = dot(lattice_grad(c + ivec3(0, 0, 1)), f - vec3(0, 0, 1));
	float n101 = dot(lattice_grad(c + ivec3(1, 0, 1)), f - vec3(1, 0, 1));
	float n011 = dot(lattice_grad(c + ivec3(0, 1, 1)), f - vec3(0, 1, 1));
	float n111 = dot(lattice_grad(c + ivec3(1, 1, 1)), f - vec3(1, 1, 1));
	return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y), mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z) * 1.6;
}

// The cloak's noise at a 1x pixel: 0-13, its spread like the original's plasma frames.
float plasma(vec2 p) {
	float t = floor(plasma_time); // one slice a tick
	vec2 q = p * 0.09 + vec2(plasma_seed * 7.31, plasma_seed * 3.17);
	// The bend: a slower field whose own drift changes speed and direction as it goes.
	vec2 w = vec2(gnoise(vec3(q * 0.45, t * 0.031 + plasma_seed)), gnoise(vec3(q * 0.45 + vec2(41.3, 17.9), t * 0.027 + plasma_seed)));
	vec3 at = vec3(q + w * 1.8, t * 0.19 + plasma_seed * 11.0);
	float n = (gnoise(at) + 0.5 * gnoise(at * 2.03 + vec3(19.1, 7.7, 3.3))) * 0.873; // spread (sd 0.3) as the old frames
	return clamp(floor((n * 0.5 + 0.5) * 13.0 + 0.5), 0.0, 13.0);
}

vec4 darken(vec4 c, vec2 uv, vec2 tex_size) {
	if (darkness <= 0.0 || c.a <= 0.0) {
		return c;
	}
	vec2 p = floor(uv * tex_size / max(art_scale, 0.001)) + vec2(0.5);
	float n = plasma(p);
	float val = darkness < 5.0 ? floor(n * darkness / 4.0) : n + darkness - 4.0;
	val = min(val, 15.0);
	float shade = floor(max(c.r, max(c.g, c.b)) * 15.0 + 0.5);
	float left = shade - val;
	if (left < 0.0) {
		return vec4(0.0);
	}
	c.rgb *= shade > 0.0 ? max(left, 0.5) / shade : 0.0;
	return c;
}

void fragment() {
	vec2 uv = UV;
	vec2 gx = dFdx(uv);
	vec2 gy = dFdy(uv);
	vec4 ship = textureGrad(TEXTURE, clamp(uv, vec2(0.0), vec2(1.0)), gx, gy);
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		ship = vec4(0.0);
	}
	float hull_here = ship.a; // the hull as drawn before a cloak's shimmer opens holes in it
	if (outline_only > 0.5) {
		// One original pixel (art_scale texture pixels) round the hull, nothing inside it.
		float ring = 0.0;
		vec2 step_px = TEXTURE_PIXEL_SIZE * max(art_scale, 1.0);
		// The original (Outline_Bitmap_Pixels) marks the empty pixel beside each run across and down,
		// only inside the picture; drawn larger, that left gaps where the hull meets the picture's
		// edge and dotted diagonals, so here all eight neighbours count and the ring may run into the
		// padding (the same ship's own shape, nothing more shown).
		if (ship.a < 0.5) {
			for (int d = 0; d < 8; d++) {
				float a = 0.7853982 * float(d);
				vec2 at = uv + vec2(cos(a), sin(a)) * step_px;
				if (at.x >= 0.0 && at.y >= 0.0 && at.x <= 1.0 && at.y <= 1.0) { // the padding past the picture is empty
					ring = max(ring, textureGrad(TEXTURE, at, gx, gy).a);
				}
			}
		}
		ship = vec4(outline_color.rgb, outline_color.a * step(0.5, ring));
	} else {
		ship = darken(ship, uv, 1.0 / TEXTURE_PIXEL_SIZE);
	}
	ship.rgb = min(ship.rgb + vec3(brighten * 0.4), vec3(1.0));
	COLOR = ship;
	if (outline_only < 0.5 && shield_on > 0.5 && thickness_px > 0.0 && hull_here < 0.5) {
		vec2 px = TEXTURE_PIXEL_SIZE;
		vec2 tex_size = 1.0 / px;
		// The distance to the hull, found by stepping outwards in 16 directions.
		float best = 1e6;
		const int DIRS = 24;
		const int STEPS = 10;
		for (int d = 0; d < DIRS; d++) {
			float a = 6.2831853 * float(d) / float(DIRS);
			vec2 dir = vec2(cos(a), sin(a));
			for (int s = 1; s <= STEPS; s++) {
				float r = thickness_px * float(s) / float(STEPS);
				if (r >= best) {
					break;
				}
				if (hull_alpha(TEXTURE, uv + dir * r * px, tex_size, gx, gy) > 0.5) {
					best = r;
					break;
				}
			}
		}
		if (best < 1e5) {
			// Which arc this pixel is in: the angle from the sprite's centre, ship-relative.
			// The angle from the hull's centre, in pixels (square on a non-square sprite).
			vec2 hull_px = use_hull > 0.5 ? hull_size : tex_size;
			vec2 hull_at = use_hull > 0.5 ? hull_offset : vec2(0.0);
			vec2 c = uv * tex_size - hull_at - hull_px / 2.0;
			float ang = atan(c.y, c.x);
			int arc = int(mod(floor((ang + 0.7853982) / 1.5707963), 4.0));
			float strength = arc == 0 ? arcs.x : arc == 1 ? arcs.y : arc == 2 ? arcs.z : arcs.w;
			// A narrow gap where two arcs meet (legacy's dividers).
			float to_edge = abs(mod(ang + 0.7853982, 1.5707963) - 0.7853982);
			float gap = smoothstep(0.66, 0.74, to_edge);
			float t = best / thickness_px; // 0 at the hull, 1 at the full shield's edge
			float reach = strength;
			vec4 glow = vec4(0.0);
			if (t <= reach && reach > 0.0) {
				float u = t / max(reach, 0.001);
				vec3 col = u < 0.5 ? mix(inner_color.rgb, mid_color.rgb, u * 2.0) : mix(mid_color.rgb, outer_color.rgb, (u - 0.5) * 2.0);
				float alpha = mix(0.85, 0.12, smoothstep(0.0, 1.0, u)) * (1.0 - smoothstep(0.8, 1.0, u));
				glow = vec4(col, alpha);
			} else if (t <= 1.0) {
				glow = vec4(mid_color.rgb, 0.12 * (1.0 - t)); // the haze where the full shield was
			}
			glow.a *= 1.0 - gap;
			COLOR = mix(glow, ship, ship.a);
		}
	}
	COLOR *= tint;
	if (clip_on > 0.5 && dot(local_pos - clip_plane.xy, clip_plane.zw) > 0.0) {
		COLOR.a = 0.0;
	}
}
