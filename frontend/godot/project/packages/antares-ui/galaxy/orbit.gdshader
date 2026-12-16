// One orbit of the open system on the galaxy map, drawn instead of its BUFFER0 ring picture
// (owner, 2026-12-15: "the orbit ellipses ... should be shaders as well"). The node sits on the
// box's planet centre with its units in map units, and `radii` are the orbit's half-axes there
// (geo.cpp orbit_consts, the same table that places the planets on it). An orbit is a crisp line
// with a soft glow and a faint shimmer travelling round, fading out near its planet; an asteroid belt is a band of dust with
// small rocks drifting round it, lit from the star in the middle.
shader_type canvas_item;
render_mode blend_premul_alpha, unshaded;

uniform vec2 radii = vec2(46.0, 24.0);
uniform vec4 tint : source_color = vec4(0.3, 0.38, 0.8, 1.0);
uniform float line_width = 0.4; // map units
uniform float glow_width = 1.2; // map units
uniform bool belt = false;
uniform float belt_width = 2.0; // the band's half-width, map units
uniform float rock_size = 0.45; // map units
uniform float seed = 0.0;
// The orbit's planet (node units) and radius: the line fades out near it (owner, 2026-12-15:
// orbits pass through the planets' centres, dimming to transparent near the planet). Radius 0:
// none (a belt).
uniform vec2 planet_at = vec2(0.0);
uniform float planet_radius = 0.0;

varying vec2 local;
varying float fade;

void vertex() {
	local = VERTEX;
	fade = COLOR.a;
}

float hash(float n) {
	return fract(sin(n * 127.1 + seed * 311.7) * 43758.5453);
}

void fragment() {
	vec2 q = local / radii;
	float e = length(q);
	// The distance to the ellipse in map units (first-order: |e - 1| over e's gradient).
	vec2 grad = local / (radii * radii) / max(e, 1e-4);
	float d = (e - 1.0) / max(length(grad), 1e-6);
	float px = max(fwidth(d), 1e-4);
	float a = atan(q.y, q.x);
	vec3 rgb = vec3(0.0);
	float alpha = 0.0;

	if (!belt) {
		float line = 1.0 - smoothstep(line_width * 0.5, line_width * 0.5 + px, abs(d));
		float glow = exp(-abs(d) / glow_width) * 0.3;
		// A faint brightening that travels slowly round the orbit.
		float shimmer = 0.8 + 0.2 * sin(a - TIME * 0.25 + seed * 6.0);
		float near = planet_radius > 0.0 ? smoothstep(planet_radius * 1.15, planet_radius * 2.6, length(local - planet_at)) : 1.0;
		rgb = tint.rgb * (line * 0.9 + glow) * shimmer * near;
		alpha = line * 0.85 * near;
	} else {
		// Dust: a faint band fading out softly to both sides (owner, 2026-12-15: half as strong
		// as the first draft, with no hard edge).
		float band = exp(-(d * d) / (belt_width * belt_width * 0.35));
		rgb = tint.rgb * band * 0.09;
		alpha = band * 0.06;
		// Rocks: two per slice of the orbit, each at its own place across the band, drifting round.
		float n = 110.0; // owner, 2026-12-15: 180 slices of two was too dense
		float drift = TIME * 0.015;
		float slice = floor(((a - drift) / TAU + 1.0) * n);
		for (int j = -1; j <= 1; j++) {
			for (int k = 0; k < 2; k++) {
				float id = mod(slice + float(j), n) * 2.0 + float(k);
				if (hash(id + 0.91) < 0.35) {
					continue; // gaps, so the rocks clump instead of lining up evenly
				}
				float at = (id * 0.5 + hash(id)) / n * TAU + drift;
				float across = (hash(id + 0.37) - 0.5) * 2.0 * belt_width * 0.8;
				vec2 dir = vec2(cos(at), sin(at));
				// The point on the ellipse, pushed across the band along its outward normal.
				vec2 on = radii * dir;
				vec2 normal = normalize(dir / radii);
				vec2 rock = on + normal * across;
				float size = rock_size * (0.5 + hash(id + 0.71));
				float dist = length(local - rock);
				float body = 1.0 - smoothstep(size - px, size + px, dist);
				// Lit from the star at the centre: the side facing it brighter.
				vec2 toward = -normalize(rock);
				float lit = 0.45 + 0.55 * clamp(dot((local - rock) / max(size, 1e-4), toward) * 0.8 + 0.3, 0.0, 1.0);
				vec3 c = mix(tint.rgb, vec3(0.75, 0.7, 0.62), 0.5) * lit * (0.7 + 0.5 * hash(id + 0.13));
				rgb = mix(rgb, c, body);
				alpha = max(alpha, body);
			}
		}
	}
	COLOR = vec4(rgb * fade, alpha * fade);
}
