// A black hole on the galaxy map (owner, 2026-12-15: "look like the more recent simulations of
// event horizons with the gravitational lensing"). Drawn over what is behind it, back to front:
//  - the map behind, bent round the hole (a point lens: a ray seen at radius r left the source at
//    r - E^2 / r, so the starfield stretches into an Einstein ring);
//  - the accretion disc's far half, lensed up over the top of the shadow and, thinner, under it;
//  - the shadow, with the thin photon ring at its edge;
//  - the disc's near half, a flat band across the front.
// The disc turns faster inside, and its approaching side (left) is brighter and bluer (Doppler
// beaming), as in the simulated pictures. Normal blending: the shadow is black.
shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;
// The shadow's radius as a fraction of the quad's half-size.
uniform float shadow = 0.17;
// The disc's tilt from edge-on (radians): small, so the far half arches over the top.
uniform float inclination = 0.2;
uniform vec3 disc_color : source_color = vec3(1.0, 0.62, 0.28);
uniform float seed = 0.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 x) {
	vec2 i = floor(x);
	vec2 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

// The disc's light at radius `rho` (in shadow radii) and angle `a`: streaks that wind with the
// faster inner orbits, hotter inside, fading at both edges.
vec3 disc(float rho, float a, float side) {
	float inner = 2.3;
	float outer = 5.2;
	if (rho < inner * 0.9 || rho > outer * 1.1) {
		return vec3(0.0);
	}
	float edge = smoothstep(inner * 0.9, inner * 1.15, rho) * (1.0 - smoothstep(outer * 0.6, outer * 1.1, rho));
	float omega = 0.9 / pow(rho / inner, 1.5);
	float turn = a + TIME * omega;
	// Sampled on a circle (cos, sin) so the angle's wrap leaves no seam.
	vec2 c = vec2(cos(turn), sin(turn));
	float streaks = noise(c * 3.0 + vec2(rho * 2.5, seed * 9.0)) * 0.6 + noise(c * 9.0 + vec2(rho * 7.0, seed * 3.0)) * 0.4;
	float heat = 1.0 - smoothstep(inner, outer, rho);
	vec3 col = mix(disc_color, vec3(1.0, 0.95, 0.85), heat * 0.8);
	// Doppler beaming: `side` is -1 on the approaching (left) side, +1 on the receding one.
	float beam = 1.0 - 0.55 * side;
	col = mix(col, col * vec3(0.8, 0.9, 1.25), clamp(-side, 0.0, 1.0) * 0.4);
	return col * edge * (0.35 + 0.9 * streaks) * (0.6 + 0.9 * heat) * beam * 1.6;
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	float aa = fwidth(r) * 1.5;
	float rs = shadow;
	vec2 dir = r > 1e-4 ? p / r : vec2(0.0, 1.0);

	// The map behind, bent. Screen UV per quad unit, from the pixel derivatives (the quad is
	// never rotated).
	vec2 uv_per_p = vec2(dFdx(SCREEN_UV.x) / max(abs(dFdx(p.x)), 1e-6) * sign(dFdx(p.x)),
		dFdy(SCREEN_UV.y) / max(abs(dFdy(p.y)), 1e-6) * sign(dFdy(p.y)));
	float einstein = rs * 1.6;
	float bend = einstein * einstein / max(r, rs) * (1.0 - smoothstep(0.55, 0.98, r));
	vec3 rgb = textureLod(screen_texture, SCREEN_UV - dir * bend * uv_per_p, 0.0).rgb;
	// Light piles up just outside the shadow (the ring of every lensed star).
	rgb *= 1.0 + 0.6 * exp(-(r - rs * 1.2) * (r - rs * 1.2) / (rs * rs * 0.08));

	float rho = r / rs; // in shadow radii
	float cos_i = sin(inclination); // the disc seen nearly edge-on
	float side = clamp(p.x / max(r, 1e-4), -1.0, 1.0);

	// The far half, lensed into a halo over the top (strong) and under the bottom (thin): its
	// apparent radius is about the true one, squeezed towards the shadow.
	// The disc's inner edge (2.3 shadow radii) appears just outside the photon ring, its outer
	// edge (5.2) at about 2.5.
	float halo_rho = 2.3 + (rho - 1.08) * 2.1;
	float over_top = smoothstep(0.2, -0.5, dir.y);
	float under = smoothstep(0.5, 0.95, dir.y) * smoothstep(rs * 1.45, rs * 1.12, r);
	vec3 lensed = disc(halo_rho, atan(dir.y, dir.x) * 0.5, side) * (over_top + under * 0.5);
	rgb += lensed * smoothstep(rs * 1.02, rs * 1.25, r);

	// The shadow and the photon ring.
	float in_shadow = 1.0 - smoothstep(rs - aa, rs + aa, r);
	rgb = mix(rgb, vec3(0.0), in_shadow);
	float ring = exp(-pow((r - rs * 1.04) / (rs * 0.045 + aa), 2.0));
	rgb += mix(disc_color, vec3(1.0), 0.7) * ring * (1.1 - 0.4 * side);

	// The near half of the disc: a flat band across the front, over the shadow.
	if (p.y > -rs * 0.2) {
		float flat_rho = length(vec2(p.x, p.y / cos_i)) / rs;
		float front = smoothstep(-rs * 0.2, rs * 0.1, p.y);
		rgb += disc(flat_rho, atan(p.y / cos_i, p.x), side) * front;
	}
	// The far half seen directly, a thin band behind the shadow.
	if (p.y < 0.0) {
		float flat_rho = length(vec2(p.x, p.y / cos_i)) / rs;
		rgb += disc(flat_rho, atan(p.y / cos_i, p.x), side) * 0.6 * (1.0 - in_shadow);
	}

	// Round, and seamless with the map at the edge (the bend is gone by then).
	float alpha = 1.0 - smoothstep(1.0 - aa, 1.0, r);
	COLOR = vec4(rgb, alpha * COLOR.a);
}
