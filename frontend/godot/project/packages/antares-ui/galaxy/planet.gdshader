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

// The hash and value noise below follow the widely used pattern from Inigo Quilez's value-noise
// articles and Shadertoy examples (MIT), written out here for this shader.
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

// How many noise octaves stay larger than about two screen pixels: `freq` is the noise's base
// frequency per globe radius, `fp` the globe radii one pixel covers. Finer octaves only flicker
// as the globe turns (owner, 2026-12-15: barren and radiated planets shimmered), as an
// unmipmapped texture would.
int lod(int octaves, float freq, float fp) {
	float n = floor(log2(0.6 / max(freq * fp, 1e-5))) + 1.0;
	return int(clamp(n, 1.0, float(octaves)));
}

// How much of a detail of `size` globe radii to keep: none below about two pixels.
float keep(float size, float fp) {
	return smoothstep(1.0, 2.2, size / max(fp, 1e-5));
}

// Crater relief: each cell of a jittered grid may hold one pit of its own size; a pit is a bowl
// sunk below the ground with a raised rim. Pits stay inside their cell's 3x3x3 neighbourhood.
float crater_field(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	float h = 0.0;
	for (int z = -1; z <= 1; z++) {
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				vec3 g = vec3(float(x), float(y), float(z));
				vec3 c = i + g;
				if (hash(c + 5.3) < 0.3) {
					continue;
				}
				vec3 o = vec3(hash(c), hash(c + 19.1), hash(c + 47.3)) * 0.6 + 0.2;
				float rad = 0.18 + 0.3 * hash(c + 71.7);
				float d = length(g + o - f) / rad;
				h += (d < 1.0 ? (d * d - 1.0) * 0.9 : 0.0) * rad;
				h += exp(-(d - 1.0) * (d - 1.0) / 0.03) * 0.3 * rad;
			}
		}
	}
	return h;
}

// The ground's height, for the climates that get relief (barren and radiated: craters on craters,
// as on the moon). 0 elsewhere.
float relief(vec3 s, float fp) {
	if (climate != 2 && climate != 1) {
		return 0.0;
	}
	vec3 q = s * 1.8 + seed * 13.0;
	// Each size of crater fades out once its typical pit would be under about a pixel and a half
	// (a pit's diameter is 0.36 to 0.96 of its cell, 0.6 on average; a cell is 1 / (1.8 * scale)
	// globe radii).
	float h = crater_field(q * 1.6) * keep(0.6 / (1.8 * 1.6), fp);
	float mid = keep(0.6 / (1.8 * 3.7), fp);
	float fine = keep(0.6 / (1.8 * 8.3), fp);
	if (mid > 0.0) {
		h += crater_field(q * 3.7 + 11.0) * 0.55 * mid;
	}
	if (fine > 0.0) {
		h += crater_field(q * 8.3 + 5.0) * 0.3 * fine;
	}
	return h + (fbm(q * 7.0, lod(3, 1.8 * 7.0, fp)) - 0.5) * 0.08;
}

// Land and sea from continents: warped noise with real contrast, so coasts are long and ragged
// and land comes in a few large masses, not speckles.
float continents(vec3 q) {
	vec3 w = q * 0.75;
	w += (vec3(fbm(w * 1.3, 4), fbm(w * 1.3 + 7.3, 4), fbm(w * 1.3 + 3.1, 4)) - 0.5) * 1.6;
	return clamp((fbm(w, 6) - 0.5) * 2.6 + 0.5, 0.0, 1.0);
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

// The surface's colour, its water (0..1, for the sun's glint), and its own glow. `height` is
// relief(s), already worked out for the lighting.
vec3 surface(vec3 s, float height, float fp, out float water, out vec3 glow) {
	water = 0.0;
	glow = vec3(0.0);
	vec3 q = s * 1.8 + seed * 13.0;
	float h = fbm(q, lod(6, 1.8, fp));
	float detail = fbm(q * 4.0, lod(4, 1.8 * 4.0, fp));
	float lat = abs(s.y);
	vec3 deep = vec3(0.015, 0.05, 0.16);
	vec3 shallow = vec3(0.04, 0.17, 0.32);

	if (climate == 10) { // gas giant: bands bent by storms
		float warp = fbm(q * 1.5, 4) * 0.35;
		float bands = fbm(vec3(s.y * 7.0 + warp * 3.0, seed * 5.0, 0.0), 5);
		vec3 c = ramp(bands * 1.2 - 0.1);
		float storm = smoothstep(0.08, 0.0, length(vec2(atan(s.x, s.z) * 0.5 - seed, (s.y - 0.25) * 3.0)));
		return mix(c, ramp3.rgb, storm * 0.6);
	}
	if (climate == 5 || climate == 6 || climate == 8 || climate == 9) { // seas
		// Terran: a third land; ocean: islands; gaia: small seas and lakes in green land; swamp:
		// wide shallow meres.
		float sea = climate == 5 ? 0.72 : climate == 6 ? 0.5 : climate == 9 ? 0.4 : 0.56;
		float land_h = continents(q) + (detail - 0.5) * 0.08;
		if (climate == 9) {
			land_h = mix(land_h, clamp((fbm(q * 1.8 + 3.0, 5) - 0.5) * 2.6 + 0.5, 0.0, 1.0), 0.55); // many small seas
		}
		vec3 sea_deep = climate == 5 ? mix(ramp0.rgb, deep, 0.5) : climate == 6 ? mix(ramp0.rgb, vec3(0.06, 0.09, 0.05), 0.6) : deep;
		vec3 sea_shallow = climate == 6 ? mix(ramp1.rgb, vec3(0.12, 0.16, 0.08), 0.5) : climate == 5 ? mix(ramp1.rgb, shallow, 0.5) : shallow;
		if (land_h < sea) {
			water = climate == 6 ? 0.3 : 1.0;
			return mix(sea_shallow, sea_deep, smoothstep(0.0, 0.12, sea - land_h));
		}
		float up = (land_h - sea) / (1.0 - sea);
		vec3 c;
		if (climate == 8) {
			// Earth-like: green lowlands, dry belts and brown highlands, the game's tint over them.
			vec3 green = vec3(0.13, 0.3, 0.09);
			vec3 dry = vec3(0.5, 0.42, 0.25);
			vec3 high = vec3(0.36, 0.3, 0.22);
			float belt = smoothstep(0.12, 0.3, lat) * (1.0 - smoothstep(0.38, 0.5, lat)); // the subtropics
			float arid = smoothstep(0.45, 0.65, fbm(q * 1.6 + 9.0, 4) + belt * 0.35);
			c = mix(green, dry, arid);
			c = mix(c, high, smoothstep(0.35, 0.8, up + (detail - 0.5) * 0.4));
			c = mix(c, ramp2.rgb, 0.2) * (0.85 + detail * 0.3);
		} else if (climate == 9) {
			c = mix(ramp1.rgb, ramp2.rgb, smoothstep(0.0, 0.6, up + (detail - 0.5) * 0.5)) * (0.85 + detail * 0.3);
		} else if (climate == 5) {
			c = ramp(0.45 + up * 0.8);
		} else {
			c = mix(ramp1.rgb, ramp2.rgb, detail);
		}
		// Ice at the poles (not on swamps or gaia).
		float cap = (climate == 6 || climate == 9) ? 2.0 : 0.85 - detail * 0.1;
		return mix(c, vec3(0.92, 0.95, 1.0), smoothstep(cap, cap + 0.04, lat));
	}
	if (climate == 4) { // tundra: frozen, with wide caps
		vec3 c = ramp(h * 0.9 + detail * 0.3);
		return mix(c, mix(ramp3.rgb, vec3(0.95), 0.6), smoothstep(0.55, 0.62, lat + (detail - 0.5) * 0.2));
	}
	if (climate == 3) { // desert: bright sand seas, fine dune ripples, a few dark rock outcrops
		vec3 dq = q * 3.0 + (vec3(fbm(q * 2.0, 3), 0.0, fbm(q * 2.0 + 4.0, 3)) - 0.5) * 2.0;
		float ripples = 0.5 + 0.5 * sin(dq.x * 14.0 + dq.z * 8.0); // soft, fine, roughly parallel
		float rock = smoothstep(0.6, 0.72, fbm(q * 2.6 + 2.0, 5)); // low, scattered outcrops
		float tone = fbm(q * 0.9 + 6.0, 4); // dune seas of different sands
		vec3 sand = mix(ramp1.rgb, ramp3.rgb, 0.2 + 0.9 * tone + 0.25 * (ripples - 0.5));
		sand = mix(sand, vec3(0.92, 0.8, 0.6), 0.12); // sun-bleached
		return mix(sand, ramp0.rgb, rock * 0.5) * (0.92 + 0.16 * detail);
	}
	if (climate == 7) { // arid: dry, eroded badlands with olive scrub and pale dry lakes
		// Ridged noise: sharp crests and wide valleys, like eroded high ground.
		float ridges = 1.0 - abs(fbm(q * 1.6 + 4.0, 5) * 2.0 - 1.0);
		ridges = ridges * ridges;
		float flats = smoothstep(0.7, 0.74, fbm(q * 2.6 + 8.0, 4)); // small pale dry lake beds
		float scrub = smoothstep(0.48, 0.6, fbm(q * 2.5 + 1.0, 4)) * (1.0 - flats);
		vec3 c = mix(ramp0.rgb * 0.7, ramp3.rgb, 0.15 + ridges * 0.85) * vec3(1.12, 0.96, 0.8) * (0.9 + 0.2 * detail); // rust-brown
		c = mix(c, vec3(0.32, 0.33, 0.16), scrub * 0.55); // dusty olive
		return mix(c, mix(ramp3.rgb, vec3(0.8, 0.74, 0.62), 0.4), flats * 0.5);
	}
	if (climate == 2 || climate == 1) { // barren and radiated: cratered rock
		// Moon-like: dark lowland plains (maria), bright highlands, pit floors darker, rims lighter.
		float maria = smoothstep(0.5, 0.58, fbm(q * 0.9 + 6.0, lod(4, 1.8 * 0.9, fp)));
		vec3 c = ramp(0.55 + height * 1.5 + (detail - 0.5) * 0.35 - maria * 0.3);
		if (climate == 1) { // radiated: glowing scars
			float hot = smoothstep(0.62, 0.75, fbm(q * 2.5 + 3.0, lod(4, 1.8 * 2.5, fp)));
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
	if (climate == 8) {
		return 0.42;
	}
	if (climate == 9) {
		return 0.3; // fewer clouds, so the seas show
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
	float fp_flat = fwidth(p.x); // globe radii per screen pixel, face on (worked out outside any branch)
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
		// Relief bends the normal (craters catch the light on one rim, shade the other).
		// Globe radii per screen pixel here: more towards the rim, where the surface turns away.
		float fp = fp_flat / max(n.z, 0.25);
		float height = relief(s, fp);
		if (climate == 2 || climate == 1) {
			vec3 t1 = normalize(cross(s, abs(s.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
			vec3 t2 = cross(s, t1);
			float e = max(0.006, fp * 0.75); // the slope over about a pixel, not finer
			vec3 grad = (relief(normalize(s + t1 * e), fp) - height) / e * t1 + (relief(normalize(s + t2 * e), fp) - height) / e * t2;
			vec3 bent = normalize(s - grad * 0.12);
			vec3 v = transpose(turn) * bent;
			n = normalize(vec3(v.x, -v.y, v.z));
		}
		float water;
		vec3 glow;
		vec3 c = surface(s, height, fp, water, glow);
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
		// The sun's glint on water: small and soft, broken up by waves.
		float glint = water * pow(max(dot(n, h), 0.0), 90.0) * 0.28 * (0.6 + 0.8 * noise(s * 60.0));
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
	// COLOR is the node's modulate (no texture): its colour tints and brightens the globe (a battle
	// planet's shield-hit flash, its effects), its alpha fades it.
	COLOR = vec4(rgb * COLOR.rgb, alpha * COLOR.a);
}
