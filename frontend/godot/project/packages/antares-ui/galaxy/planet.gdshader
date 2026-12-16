// One planet of the open system on the galaxy map, drawn as a lit, turning globe instead of its
// rotating BUFFER0 picture (owner, 2026-12-15: "a real 3d planet render"). The quad holds a sphere:
// each pixel finds its point on the sphere, turns it with the planet's spin and tilt, and reads the
// surface there from 3D noise, so there is no seam and no pinching at the poles, at any zoom. The
// light comes from the system's star (orbits.gd gives its direction). The colours are the planet's
// own picture's (`ramp`, dark to light, from orbits.gd), so the climates keep the game's palette.
shader_type canvas_item;
render_mode unshaded;

// 0 toxic, 1 radiated, 2 barren, 3 desert, 4 tundra, 5 ocean, 6 swamp, 7 arid, 8 terran, 9 gaia;
// 10 a gas giant.
uniform int climate = 8;
uniform vec4 ramp0 : source_color = vec4(0.05, 0.1, 0.3, 1.0);
uniform vec4 ramp1 : source_color = vec4(0.1, 0.3, 0.2, 1.0);
uniform vec4 ramp2 : source_color = vec4(0.4, 0.5, 0.3, 1.0);
uniform vec4 ramp3 : source_color = vec4(0.9, 0.9, 0.85, 1.0);
// Towards the star, in screen axes (x right, y down, z out of the screen).
uniform vec3 light_dir = vec3(-0.6, -0.3, 0.7);
uniform float seed = 0.0;
uniform float spin_phase = 0.0; // radians
uniform float spin_speed = 0.25; // radians per second
uniform float tilt = 0.3; // radians
// The quad's half-size over the globe's radius (room for the atmosphere's rim).
uniform float extent = 1.12;

float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i + vec3(0, 0, 0)), hash(i + vec3(1, 0, 0)), f.x),
			mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x),
			mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float fbm(vec3 p, int octaves) {
	float sum = 0.0;
	float amp = 0.5;
	float norm = 0.0;
	for (int i = 0; i < 7; i++) {
		if (i >= octaves) {
			break;
		}
		sum += amp * noise(p);
		norm += amp;
		p = p * 2.07 + vec3(31.3, 7.1, 13.7);
		amp *= 0.5;
	}
	return sum / norm;
}

// Craters: distance to the nearest of a jittered grid of pits.
float craters(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	float best = 1.0;
	for (int z = -1; z <= 1; z++) {
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				vec3 g = vec3(float(x), float(y), float(z));
				vec3 o = vec3(hash(i + g), hash(i + g + 19.1), hash(i + g + 47.3));
				float size = 0.35 + 0.65 * hash(i + g + 71.7); // pits differ in size
				float d = length(g + o - f) / size;
				best = min(best, hash(i + g + 5.3) < 0.35 ? 1.0 : d); // and some cells have none
			}
		}
	}
	return best;
}

vec3 ramp(float h) {
	h = clamp(h, 0.0, 1.0) * 3.0;
	if (h < 1.0) {
		return mix(ramp0.rgb, ramp1.rgb, h);
	}
	if (h < 2.0) {
		return mix(ramp1.rgb, ramp2.rgb, h - 1.0);
	}
	return mix(ramp2.rgb, ramp3.rgb, h - 2.0);
}

mat3 rot_y(float a) {
	float c = cos(a);
	float s = sin(a);
	return mat3(vec3(c, 0.0, -s), vec3(0.0, 1.0, 0.0), vec3(s, 0.0, c));
}

mat3 rot_z(float a) {
	float c = cos(a);
	float s = sin(a);
	return mat3(vec3(c, s, 0.0), vec3(-s, c, 0.0), vec3(0.0, 0.0, 1.0));
}

// The surface's colour, its water (0..1, for the sun's glint), and its own glow.
vec3 surface(vec3 s, out float water, out vec3 glow) {
	water = 0.0;
	glow = vec3(0.0);
	vec3 q = s * 1.8 + seed * 13.0;
	float h = fbm(q, 6);
	float detail = fbm(q * 4.0, 4);
	float lat = abs(s.y);

	if (climate == 10) { // gas giant: bands bent by storms
		float warp = fbm(q * 1.5, 4) * 0.35;
		float bands = fbm(vec3(s.y * 7.0 + warp * 3.0, seed * 5.0, 0.0), 5);
		vec3 c = ramp(bands * 1.2 - 0.1);
		float storm = smoothstep(0.08, 0.0, length(vec2(atan(s.x, s.z) * 0.5 - seed, (s.y - 0.25) * 3.0)));
		return mix(c, ramp3.rgb, storm * 0.6);
	}
	if (climate == 5 || climate == 6 || climate == 8 || climate == 9) { // seas
		float sea = climate == 5 ? 0.6 : climate == 6 ? 0.45 : climate == 9 ? 0.42 : 0.5;
		float land_h = h + (detail - 0.5) * 0.12;
		if (land_h < sea) {
			water = 1.0;
			float depth = (sea - land_h) / sea;
			return mix(ramp1.rgb * 0.9 + ramp0.rgb * 0.3, ramp0.rgb * 0.8, smoothstep(0.0, 0.35, depth));
		}
		float up = (land_h - sea) / (1.0 - sea);
		vec3 c = climate == 6 ? ramp(0.25 + up * 0.6) : ramp(0.35 + up * 0.9);
		// Ice at the poles (not on swamps).
		float cap = climate == 6 ? 2.0 : 0.82 - detail * 0.1;
		return mix(c, vec3(0.92, 0.95, 1.0), smoothstep(cap, cap + 0.04, lat));
	}
	if (climate == 4) { // tundra: frozen, with wide caps
		vec3 c = ramp(h * 0.9 + detail * 0.3);
		return mix(c, mix(ramp3.rgb, vec3(0.95), 0.6), smoothstep(0.55, 0.62, lat + (detail - 0.5) * 0.2));
	}
	if (climate == 3 || climate == 7) { // desert and arid: dunes and mesas
		float dunes = 0.5 + 0.5 * sin((s.x + s.z) * 40.0 + detail * 8.0);
		float mesas = smoothstep(0.52, 0.56, fbm(q * 1.7 + 5.0, 5)); // dark rock rising from the sand
		float dry = climate == 7 ? fbm(q * 6.0, 3) * 0.25 : 0.0; // arid: scrub and cracked ground
		return ramp(h * 1.7 - 0.35 + dunes * 0.08 - mesas * 0.35 + dry);
	}
	if (climate == 2 || climate == 1) { // barren and radiated: cratered rock
		float pits = min(craters(q * 2.2), craters(q * 5.1 + 11.0) * 1.3);
		float rim = (smoothstep(0.22, 0.3, pits) - smoothstep(0.3, 0.5, pits)) * (0.5 + detail);
		float floor_ = 1.0 - smoothstep(0.0, 0.3, pits);
		vec3 c = ramp(h * 1.2 - 0.15 + detail * 0.4 + rim * 0.15 - floor_ * 0.12);
		if (climate == 1) { // radiated: glowing scars
			float hot = smoothstep(0.62, 0.75, fbm(q * 2.5 + 3.0, 4));
			glow = ramp3.rgb * hot * 0.9;
		}
		return c;
	}
	// Toxic: a thick, slowly swirling haze over a hot crust.
	float swirl = fbm(q + vec3(fbm(q * 1.3, 3) * 2.0, TIME * 0.02, 0.0), 5);
	glow = ramp3.rgb * smoothstep(0.7, 0.85, detail) * 0.2;
	return ramp(swirl * 1.2 - 0.05);
}

// Cloud cover by climate (0 none).
float cloud_amount() {
	if (climate == 8 || climate == 9) {
		return 0.42;
	}
	if (climate == 5) {
		return 0.48;
	}
	if (climate == 6) {
		return 0.3;
	}
	if (climate == 4) {
		return 0.25;
	}
	return 0.0;
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0 * extent;
	float r2 = dot(p, p);
	float r = sqrt(r2);
	float aa = fwidth(r) * 1.2;
	vec3 l = normalize(light_dir);
	// The air's colour: the planet's light end, a little blue.
	vec3 air = mix(ramp3.rgb, vec3(0.55, 0.75, 1.0), climate == 10 ? 0.2 : 0.5);
	float has_air = (climate == 2 || climate == 1) ? 0.25 : 1.0;

	vec3 rgb = vec3(0.0);
	float alpha = 0.0;
	if (r2 < 1.0) {
		vec3 n = vec3(p.x, p.y, sqrt(1.0 - r2)); // the visible face (y down)
		mat3 turn = rot_y(TIME * spin_speed + spin_phase) * rot_z(tilt);
		vec3 s = turn * vec3(n.x, -n.y, n.z);
		float water;
		vec3 glow;
		vec3 c = surface(s, water, glow);
		float clouds = cloud_amount();
		if (clouds > 0.0) {
			vec3 cs = rot_y(TIME * spin_speed * 0.35) * s; // drifting against the ground
			// Wisps: noise bent by noise, stretched along the latitudes.
			vec3 cp = cs * vec3(3.0, 6.0, 3.0) + seed * 7.0;
			float cv = fbm(cp + vec3(fbm(cp * 0.7, 3) * 2.5, 0.0, TIME * 0.01), 6);
			float cover = smoothstep(0.62 - clouds * 0.25, 0.78 - clouds * 0.2, cv);
			vec3 cloud_tint = climate == 6 ? mix(vec3(0.8), ramp3.rgb, 0.4) : vec3(0.97);
			c = mix(c, cloud_tint, cover * 0.9);
		}
		float diffuse = dot(n, l);
		float lit = smoothstep(-0.12, 0.35, diffuse); // a soft terminator
		vec3 h = normalize(l + vec3(0.0, 0.0, 1.0));
		float glint = water * pow(max(dot(n, h), 0.0), 40.0) * 0.6;
		float ambient = 0.07;
		rgb = c * (ambient + lit * (0.25 + 0.85 * max(diffuse, 0.0))) + glint * lit + glow * (1.0 - lit * 0.6);
		// The air's rim on the lit side.
		float fresnel = pow(1.0 - n.z, 3.0);
		rgb += air * fresnel * 0.6 * has_air * smoothstep(-0.3, 0.4, diffuse);
		alpha = 1.0 - smoothstep(1.0 - aa, 1.0 + aa, r);
	}
	// The halo outside the globe, lit side only.
	if (r >= 1.0 - aa) {
		vec2 toward = normalize(l.xy + vec2(1e-4));
		float side = smoothstep(-0.4, 0.6, dot(p / max(r, 1e-4), toward) * 0.7 + l.z * 0.5);
		float halo = exp(-(r - 1.0) * 28.0) * 0.55 * has_air * side;
		rgb = mix(air, rgb, alpha);
		alpha = max(alpha, halo);
	}
	COLOR = vec4(rgb, alpha * COLOR.a);
}
