// A nebula on the galaxy map, from its own STARBG.LBX picture (owner, 2026-12-15: nebulae as
// shaders too). The picture keeps its shape and colours; the shader adds what a still picture
// can't: a soft glow from its blurred self (the mipmaps), slowly drifting turbulent wisps,
// brighter and hotter cores where the cloud is thick, and a few embedded stars that twinkle.
// The noise runs in map units, so every nebula is different and the pattern doesn't scale with
// the picture. Premultiplied: the gas adds light to the starfield behind it.
shader_type canvas_item;
render_mode blend_premul_alpha, unshaded;

varying vec2 world;
varying float fade; // the draw's own alpha (COLOR in fragment() already has the picture's in it)

void vertex() {
	world = VERTEX; // the Nebulae layer's units are map units
	fade = COLOR.a;
}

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
	for (int i = 0; i < 5; i++) {
		sum += amp * noise(p);
		p = p * 2.03 + vec3(17.1, 3.7, 9.2);
		amp *= 0.5;
	}
	return sum / 0.97;
}

void fragment() {
	// Sampled outside any branch (sampling in branches left faint boxes before).
	vec4 sharp = texture(TEXTURE, UV);
	vec4 soft = textureLod(TEXTURE, UV, 2.5);
	vec4 wide = textureLod(TEXTURE, UV, 4.5);
	float t = TIME * 0.015;

	// Turbulence: noise bent by noise, drifting slowly.
	vec3 p = vec3(world * 0.012, t);
	vec2 warp = vec2(fbm(p + vec3(0.0, 0.0, 3.1)), fbm(p + vec3(5.2, 1.3, 7.7))) - 0.5;
	float gas = fbm(vec3(world * 0.02 + warp * 2.2, t * 1.7));
	float fine = fbm(vec3(world * 0.07 + warp * 3.0, t * 2.3));

	// The cloud: the picture's own colours (its structure is in them: the pictures are opaque
	// inside), its edge taken from the blurred alpha so the pixel steps melt into glow.
	vec3 pic = mix(soft.rgb, sharp.rgb, 0.5);
	float mask = clamp(soft.a * 0.85 + wide.a * 0.35, 0.0, 1.0);
	mask = mask * mask * (3.0 - 2.0 * mask);
	float lum = dot(pic, vec3(0.3, 0.59, 0.11));
	// Wisps and dust lanes move through it; the picture's bright parts stay bright.
	float flow = (0.55 + 0.9 * gas) * (0.8 + 0.4 * fine);
	vec3 col = pic * flow;
	float density = mask * lum * flow;
	// Dense, bright parts glow a little hotter.
	col = mix(col, col * 1.35 + 0.05, smoothstep(0.35, 0.8, density) * 0.5);

	// Stars inside the cloud, twinkling (on a grid of map units, one in some cells).
	vec2 cell = floor(world / 9.0);
	vec2 in_cell = fract(world / 9.0) - 0.5;
	float lucky = hash(vec3(cell, 3.7));
	vec2 at = (vec2(hash(vec3(cell, 1.1)), hash(vec3(cell, 2.2))) - 0.5) * 0.6;
	float star = lucky > 0.93 ? exp(-dot(in_cell - at, in_cell - at) * 900.0) : 0.0;
	star *= mask * (0.6 + 0.4 * sin(TIME * (1.5 + lucky * 3.0) + lucky * 40.0));

	vec3 rgb = col * mask + vec3(1.0, 0.95, 0.9) * star;
	// Half cover, half light: the starfield shows faintly through thin gas.
	COLOR = vec4(rgb * fade, mask * 0.55 * fade);
}
