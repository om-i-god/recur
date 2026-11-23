// Marble: marbled paper / polished stone. Four bold inks are laid down in stripes, combed and
// swirled through a domain-warped fbm field, and split by bright flowing veins. The feedback
// drags the colour along the same swirl, so the inks keep marbling into one another while the
// veins redraw themselves, like ink floating on a marbling bath.
// Core controls: Zoom (scaled by Zoom Pull) / Rotate drift the bath, Decay sets how long dragged ink lasts before the
// fresh pattern shows through, Hue Shift turns the colour of the dragged ink, Input Mix floats the input in.
// Macros: 1 swirl (warp), 2 vein width, 3 flow speed, 4 palette, 5 stripe count.

// @group Marble
uniform float swirlAmt = 1.6; // @range 0.4 2.8 @macro 1 @label "Swirl"
uniform float veinWidth = 0.09; // @range 0.02 0.16 @macro 2 @label "Vein Width"
uniform float flowSpeed = 0.5; // @range 0 1 @macro 3 @label "Flow Speed"
uniform float inkPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float stripes = 3.0; // @range 1 5 @macro 5 @label "Stripe Count"
// @group Inks
uniform float inkSpread = 0.5; // @range 0.1 0.9 @step 0.01 @label "Ink Hue Spread"
uniform float veinGlow = 1.0; // @range 0 1.6 @step 0.05 @label "Vein Glow"
// @group Bath
uniform float drag = 0.85; // @range 0.5 0.98 @step 0.01 @label "Ink Drag"
uniform float bathFlow = 0.5; // @range 0 1 @step 0.05 @label "Bath Flow"
uniform float zoomPull = 0.35; // @range 0 1 @step 0.05 @label "Zoom Pull"

float mb_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float mb_noise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = mb_hash(i);
	float b = mb_hash(i + vec2(1.0, 0.0));
	float c = mb_hash(i + vec2(0.0, 1.0));
	float d = mb_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// fbm, 4 octaves, -0.5..0.5
float mb_fbm(vec2 p)
{
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * mb_noise(p);
		p = vec2(p.x * 1.7 - p.y * 1.1, p.x * 1.1 + p.y * 1.7) + 3.1;
		a *= 0.5;
	}
	return v / 0.9375 - 0.5;
}

float mb_time()
{
	return iTime * (0.02 + 0.25 * flowSpeed);
}

vec2 mb_space(vec2 uv)
{
	return (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0) * 2.2;
}

vec3 mb_ink(float i, float h)
{
	// four inks: base, its complement, a deep ink beyond the complement, a warm accent
	float k = mod(i, 4.0);
	vec3 c = hsv2rgb(vec3(fract(h), 0.92, 0.95));
	if (k > 0.5)
		c = hsv2rgb(vec3(fract(h + inkSpread), 0.88, 1.0));
	if (k > 1.5)
		c = hsv2rgb(vec3(fract(h + inkSpread + 0.12), 1.0, 0.8));
	if (k > 2.5)
		c = hsv2rgb(vec3(fract(h + 0.13), 0.85, 1.0));
	return c;
}

vec4 generate(vec2 uv)
{
	vec2 p = mb_space(uv);
	float t = mb_time();
	// two-level warp: a slow swirl, then turbulence on top of it
	vec2 q = vec2(mb_noise(p * 0.9 + vec2(0.0, t)), mb_noise(p * 0.9 + vec2(5.2, 1.3) - vec2(t, 0.0))) - 0.5;
	vec2 r = p + swirlAmt * q;
	float w = mb_fbm(r * 1.8 + vec2(1.7, 9.2) + t * 0.6);
	// combed stripes: diagonal bands bent by the warp
	float s = (r.x * 0.8 + r.y * 0.45 + w * swirlAmt * 0.8) * stripes;
	float band = floor(s);
	float f = fract(s);
	float h = inkPalette - 0.5 + 0.01 * iTime * flowSpeed;
	vec3 ink = mb_ink(band, h + 0.03 * sin(band * 1.7));
	// each band shades across its width, like ink thinning toward the edge
	ink *= 0.75 + 0.35 * smoothstep(0.0, 0.6, f) * (1.0 - smoothstep(0.6, 1.0, f));
	// veins on the band borders, with fine crackle veins from the turbulence
	float edge = min(f, 1.0 - f);
	float vein = smoothstep(veinWidth, 0.0, edge);
	float crack = smoothstep(0.02, 0.0, abs(w + 0.1 * sin(s * 3.14)) - 0.004) * 0.6;
	vec3 veinCol = mix(vec3(1.0, 0.92, 0.6), hsv2rgb(vec3(fract(h + 0.15), 0.6, 1.0)), 0.5);
	vec3 c = mix(ink, veinCol * 1.25 * veinGlow, clamp(vein + crack * veinGlow, 0.0, 1.0));
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 p = mb_space(uv);
	float t = mb_time();
	// the bath: a curl-like swirl from one noise octave
	float n1 = mb_noise(p * 0.8 + vec2(t * 0.7, 0.0));
	float n2 = mb_noise(p * 0.8 + vec2(3.3, 7.1) - vec2(0.0, t * 0.7));
	vec2 flow = vec2(n2 - 0.5, 0.5 - n1) * (0.002 + 0.01 * bathFlow);
	vec2 d = uv - 0.5;
	vec2 sp = rot(d, rotate) / pow(zoom, zoomPull) + 0.5 + flow;
	vec3 c = prev(sp).rgb;
	c = hue_rotate(c, hueShift);
	float keep = decay * drag;
	c = c * keep + gen(uv).rgb * (1.0 - keep);
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}
