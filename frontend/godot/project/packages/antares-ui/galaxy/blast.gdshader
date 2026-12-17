shader_type canvas_item;
render_mode blend_premul_alpha;
// A bomb's blast on a planet (owner, 2026-12-17, picked from three prototypes): a white flash, a
// churning fireball that cools from yellow to red, a smoke ring lit from below, a thin shock ring.
// One quad -1..1; `t` the blast's life 0..1. Premultiplied: light adds (alpha 0), smoke darkens.

uniform float t = 0.0;
uniform float seed = 0.0;

// Hash and value noise (after Inigo Quilez).
float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float fbm(vec3 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * noise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

// Black body-ish ramp: 0 dark red .. 1 white.
vec3 fire(float h) {
	h = clamp(h, 0.0, 1.0);
	return vec3(smoothstep(0.0, 0.35, h), smoothstep(0.25, 0.7, h), smoothstep(0.6, 1.0, h));
}

vec4 fireball(vec2 p) {
	float r = length(p);
	float a = atan(p.y, p.x);
	float grow = 1.0 - pow(1.0 - t, 3.0); // fast out, slow at the end
	float radius = 0.12 + 0.5 * grow;
	float churn = fbm(vec3(p * 4.0, t * 3.0 + seed * 9.0));
	float edge = radius * (0.75 + 0.5 * churn);
	float body = smoothstep(edge, edge * 0.55, r);
	float heat = (1.0 - t * 1.15) * (1.0 - r / max(edge, 0.001) * 0.6) + churn * 0.35;
	vec3 light = fire(heat) * body * 2.2 * (1.0 - smoothstep(0.55, 1.0, t));
	// The first frames: a white flash.
	light += vec3(1.0, 0.95, 0.85) * exp(-r * r / 0.05) * exp(-t * 18.0) * 3.0;
	// Smoke: a dark ring left where the fireball was, thinning out.
	float smoke_r = radius * 1.05;
	float smoke = smoothstep(smoke_r * 1.1, smoke_r * 0.3, r) * (0.4 + fbm(vec3(p * 5.0, seed * 5.0 + t * 0.8))) * smoothstep(0.1, 0.45, t) * (1.0 - smoothstep(0.7, 1.0, t));
	float smoke_a = clamp(smoke * 1.3, 0.0, 0.8) * (1.0 - body * (1.0 - t) * 0.8);
	// A thin shock ring racing out.
	float ring_r = 0.15 + 0.85 * sqrt(t);
	float ring = exp(-pow((r - ring_r) / 0.025, 2.0)) * (1.0 - t) * (0.6 + 0.4 * noise(vec3(a * 4.0, seed, 0.0)));
	light += vec3(1.0, 0.75, 0.45) * ring * 0.8;
	vec3 smoke_col = vec3(0.12, 0.09, 0.07) + fire(0.4) * 0.25 * (1.0 - t); // lit by the fire below
	return vec4(light + smoke_col * smoke_a, smoke_a);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	COLOR = fireball(p) * smoothstep(1.0, 0.85, length(p)); // nothing at the quad's edge
}
