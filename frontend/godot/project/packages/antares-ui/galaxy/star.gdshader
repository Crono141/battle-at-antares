// One star on the galaxy map, drawn instead of its BUFFER0 picture (owner, 2026-12-15: "replace
// the star sprites with actual shaders"). The quad is the star's glow; the disc in its middle has
// limb darkening and slowly boiling granulation, and the corona flickers in rays and spikes. The
// colour is the star's own picture's (stars.gd averages it), so packages that recolour the
// pictures recolour the shader too. Premultiplied: the disc is opaque, the glow adds to what is
// behind it (owner, 2026-12-15: the first draft's additive disc looked see-through).
shader_type canvas_item;
render_mode blend_premul_alpha, unshaded;

uniform vec3 star_color : source_color = vec3(1.0, 0.9, 0.6);
// The disc's radius as a fraction of the quad's half-size.
uniform float core = 0.24;
uniform float seed = 0.0;
// 0..1: how much of the glow is drawn (always 1 for now: nothing sets it).
uniform float glow = 1.0;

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

float fbm(vec3 p) {
	float sum = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 4; i++) {
		sum += amp * noise(p);
		p = p * 2.03 + vec3(17.1, 3.7, 9.2);
		amp *= 0.5;
	}
	return sum;
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	float t = TIME * 0.12 + seed * 7.0;
	float aa = fwidth(r) * 1.5;

	// The disc: limb-darkened, granulated, white-hot in the middle.
	float x = clamp(r / core, 0.0, 1.0);
	float mu = sqrt(max(1.0 - x * x, 0.0));
	float gran = fbm(vec3(p / core * 3.0, t));
	// Mostly the star's own colour, white only at the very middle.
	vec3 hot = mix(star_color, vec3(1.0), 0.35);
	// A slight flicker of the whole disc.
	float flicker = 0.9 + 0.1 * sin(TIME * (2.1 + seed) + seed * 5.0) * sin(TIME * (1.3 + seed * 0.7));
	vec3 disc = mix(star_color, hot, mu * mu) * (0.7 + 0.3 * mu) * (0.85 + 0.3 * gran) * 1.15 * flicker;
	float inside = 1.0 - smoothstep(core - aa, core + aa, r);

	// The corona: a soft falloff, broken into slow rays by noise round the rim (sampled on a
	// circle, so there is no seam where the angle wraps).
	vec2 dir = r > 0.0 ? p / r : vec2(1.0, 0.0);
	// The rays shift visibly (owner, 2026-12-15: the first draft's motion was too slow to see at map size).
	float rays = fbm(vec3(dir * 3.0, TIME * 0.45 + seed * 7.0 + r * 1.5));
	float d = max(r - core, 0.0);
	float corona = exp(-d * 8.0) * (0.3 + 1.5 * rays * rays);
	corona += 0.04 / (r * r + 0.002) * 0.08; // the wide, faint halo (its size kept when the disc halved)
	// Faint cross spikes, as the game's pictures have.
	float spikes = exp(-abs(p.x) * 70.0 / glow) * exp(-abs(p.y) * 3.2) + exp(-abs(p.y) * 70.0 / glow) * exp(-abs(p.x) * 3.2);
	// The spikes slowly brighten and dim, each star at its own pace.
	spikes *= 0.6 * (0.6 + 0.4 * sin(TIME * (0.8 + seed * 0.6) + seed * 11.0));

	float outside = (corona + spikes) * glow;
	// Fade to nothing at the quad's edge.
	outside *= 1.0 - smoothstep(0.7, 1.0, r);
	vec3 rgb = disc * inside + star_color * outside * (1.0 - inside);
	// COLOR is the node's modulate here (no texture): its alpha dims the star in an open system.
	// Premultiplied: alpha covers only the disc, so the glow adds light.
	COLOR = vec4(rgb * COLOR.a, inside * COLOR.a);
}
