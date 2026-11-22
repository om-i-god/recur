// Warp: domain-warped fbm (fbm fed through fbm, 3 octaves) drawn as bright marbled contour
// bands in shifting hues. The feedback pushes the trails along the same warp field, so the
// colour bleeds out of the bands and flows like ink in moving water.
// Macros: 1 warp amount, 2 scale, 3 speed, 4 trail swirl.

// @group Warp
uniform float warpAmount = 2.0; // @range 0.5 3.5 @macro 1 @label "Warp Amount"
uniform float scale = 3.0; // @range 1.5 4.5 @macro 2 @label "Scale"
uniform float speed = 0.5; // @range 0 1 @macro 3 @label "Speed"
uniform float trailSwirl = 0.5; // @range 0 1 @macro 4 @label "Trail Swirl"
// @group Bands
uniform float bands = 7.0; // @range 2 16 @step 0.5 @label "Band Count"
uniform float bandWidth = 0.22; // @range 0.05 0.9 @step 0.01 @label "Band Width"
// @group Trails
uniform float trailKeep = 0.95; // @range 0.8 1 @step 0.005 @label "Trail Length"
uniform float trailHue = 0.004; // @range 0 0.03 @step 0.001 @label "Trail Hue Drift"

// value noise on a sin-free hash (cheaper than the prelude's noise; 13 lookups a pixel here)
float warp_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float warp_noise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = warp_hash(i);
	float b = warp_hash(i + vec2(1.0, 0.0));
	float c = warp_hash(i + vec2(0.0, 1.0));
	float d = warp_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// fbm, 3 octaves rotated between octaves, normalised to 0..1
float fbm3(vec2 p)
{
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * warp_noise(p);
		p = vec2(p.x * 1.6 - p.y * 1.2, p.x * 1.2 + p.y * 1.6);
		a *= 0.5;
	}
	return v / 0.875;
}

float warp_time()
{
	return iTime * (0.03 + 0.3 * speed);
}

vec2 warp_space(vec2 uv)
{
	return (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0) * scale;
}

// the warp field: one smooth octave, -1..1 per axis; the first warp layer and the trails' flow
vec2 flow_field(vec2 p)
{
	float t = warp_time();
	return vec2(warp_noise(p + vec2(0.0, t)), warp_noise(p + vec2(5.2, 1.3) - vec2(t * 0.7, 0.0))) * 2.0 - 1.0;
}

vec4 generate(vec2 uv)
{
	vec2 p = warp_space(uv);
	float t = warp_time();
	vec2 q = flow_field(p);
	vec2 r = vec2(fbm3(p + warpAmount * q + vec2(1.7, 9.2) + t * 0.8), fbm3(p + warpAmount * q + vec2(8.3, 2.8)));
	float v = fbm3(p + warpAmount * r);
	float band = abs(fract(v * bands) - 0.5) * 2.0;
	float ink = smoothstep(1.0 - bandWidth, 1.0, band);
	vec3 col = hsv2rgb(vec3(fract(v * 2.5 + q.x * 0.5 + iTime * 0.03), 0.9, 1.0));
	return vec4(col * ink * 1.2, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 f = flow_field(warp_space(uv) * 0.5);
	vec2 flow = vec2(-f.y, f.x) * (0.4 + 0.6 * trailSwirl) + f * (1.0 - trailSwirl) * 0.5;
	vec2 d = uv - 0.5;
	vec2 p = rot(d, rotate) / zoom + 0.5 - flow * (0.003 + 0.012 * trailSwirl) * vec2(iResolution.y / iResolution.x, 1.0);
	vec3 c = prev(p).rgb * (decay * trailKeep);
	c = hue_rotate(c, hueShift + trailHue);
	// the brighter of trail and band wins whole, so the colours stay pure where they cross
	vec3 g = gen(uv).rgb;
	c = mix(c, g, step(luma(c), luma(g)));
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}
