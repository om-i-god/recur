// Mirror: an N-fold kaleidoscope for the input source. Each frame the trails are folded into
// mirrored wedges, spun, smeared and drawn slowly in toward the centre (Pull In works against
// the core Zoom, so the mandala collapses inward rather than bursting out), and the kaleidoscoped
// input pulses into them in rings of saturated colour. With no input, glowing colour orbs drift
// inside one wedge, so the mandala is built from them alone.
// Input Mix sets how strongly the kaleidoscoped input replaces the trails.
// Macros: 1 segments, 2 spin, 3 smear, 4 input glow.

// @group Mirror
uniform float segments = 6.0; // @range 2 10 @macro 1 @label "Segments"
uniform float spin = 0.1; // @range -0.3 0.5 @macro 2 @label "Spin"
uniform float smear = 0.5; // @range 0 1 @macro 3 @label "Smear"
uniform float inputGlow = 0.6; // @range 0 1.2 @macro 4 @label "Input Glow"
// @group Orbs
uniform float orbSize = 0.05; // @range 0.01 0.12 @step 0.005 @label "Orb Size"
uniform float orbLevel = 1.0; // @range 0 2 @step 0.05 @label "Orb Level"
// @group Trails
uniform float pull = 0.984; // @range 0.95 1.02 @step 0.001 @label "Pull In"
uniform float twist = 0.006; // @range -0.03 0.03 @step 0.001 @label "Twist"
uniform float trailHue = 0.004; // @range 0 0.03 @step 0.001 @label "Trail Hue Drift"

float mirror_wedge()
{
	return 6.28318 / floor(segments + 0.5);
}

// uv -> folded, aspect-corrected point (centre 0): into one mirrored wedge, turned by `turn`
vec2 mirror_fold(vec2 uv, float turn)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float seg = mirror_wedge();
	float a = abs(mod(atan(p.y, p.x) + turn, seg) - 0.5 * seg);
	return vec2(cos(a), sin(a)) * length(p);
}

vec2 mirror_unfold(vec2 p)
{
	return p * vec2(iResolution.y / iResolution.x, 1.0) + 0.5;
}

// orbs live inside the wedge, so every one of them shows, mirrored 2N times
vec4 generate(vec2 uv)
{
	vec2 p = mirror_fold(uv, iTime * spin);
	float half_wedge = 0.5 * mirror_wedge();
	vec3 c = vec3(0.0);
	for (int i = 0; i < 4; i++) {
		float fi = float(i);
		float t = iTime * (0.31 + 0.11 * fi) + fi * 2.1;
		float a = half_wedge * (0.5 + 0.5 * sin(t * 0.8));
		float r = 0.06 + 0.66 * (0.5 + 0.5 * sin(t * 0.53 + fi));
		float d = length(p - vec2(cos(a), sin(a)) * r);
		float glow = smoothstep(orbSize, 0.0, d) + 0.25 * smoothstep(orbSize * 3.0, 0.0, d);
		c += hsv2rgb(vec3(fract(fi * 0.23 + iTime * 0.04), 0.95, 1.0)) * glow;
	}
	return vec4(c * orbLevel, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 k = mirror_fold(uv, iTime * spin);
	// trails: folded, turned, drawn in; smear blends a second, further-turned tap
	vec2 p0 = rot(k, rotate + twist) / (zoom * pull);
	vec2 p1 = rot(k, rotate + twist + 0.05 * smear) / (zoom * pull * (1.0 - 0.02 * smear));
	vec3 c = mix(prev(mirror_unfold(p0)).rgb, prev(mirror_unfold(p1)).rgb, 0.5 * smear) * decay;
	c = hue_rotate(c, hueShift + trailHue);
	c = max(c, gen(uv).rgb);
	// input, kaleidoscoped: glows in as rings running outward and, with Input Mix, replaces the trails
	vec4 inp = input(mirror_unfold(k));
	float l = luma(inp.rgb);
	vec3 vivid = max(mix(vec3(l), inp.rgb, 1.6), vec3(0.0));
	float rings = 0.5 + 0.5 * sin(length(k) * 28.0 - iTime * 3.0);
	c = max(c, vivid * inputGlow * inp.a * (0.25 + 0.75 * rings * rings));
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}
