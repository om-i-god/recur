// Ribbons: silky 3D ribbons twisting and folding through space. Long bands of satin ripple
// across the frame on their own slanted paths, each one twisting about its length as it flows,
// so it narrows to a bright edge-on line, flips over to show its other face (each ribbon has a
// different colour on each side) and opens out again. They weave in front of and behind each
// other by depth, swell as they come toward you, and catch a moving satin sheen and fine
// lengthwise threads. The ground behind them is a soft glowing colour field.
// The feedback buffer keeps soft ghosts of the ribbons that fade into the ground, so every fold
// leaves a silky motion smear behind it.
// Core controls: Zoom / Rotate pull and turn the ghosts (Zoom outward = smears stream toward
// you), Decay (with Smear Length) sets how long a smear lasts, Hue Shift turns the smears'
// colour, Input Mix shows the input as the ground behind the ribbons.
// Macros: 1 flow speed, 2 twist, 3 width, 4 wave (how far the ribbons fold and swing),
// 5 palette, 6 sheen, 7 smear length, 8 depth (flat > deep perspective).

// @group Ribbons
uniform float flow = 0.5; // @range 0 1 @macro 1 @label "Flow Speed"
uniform float twist = 0.5; // @range 0 1 @macro 2 @label "Twist"
uniform float width = 0.5; // @range 0 1 @macro 3 @label "Width"
uniform float wave = 0.5; // @range 0 1 @macro 4 @label "Wave (Fold + Swing)"
uniform float ribbonPalette = 0.5; // @range 0 1 @macro 5 @label "Palette"
uniform float sheen = 0.5; // @range 0 1 @macro 6 @label "Sheen"
uniform float smear = 0.88; // @range 0.76 1 @macro 7 @label "Smear Length"
uniform float depth = 0.5; // @range 0 1 @macro 8 @label "Depth (Flat > Deep)"
// @group Look
uniform float count = 5.0; // @range 1 6 @step 1 @int @label "Ribbons"
uniform float hueSpread = 0.5; // @range 0 1 @step 0.01 @label "Hue Spread"
uniform float threads = 0.5; // @range 0 1 @step 0.05 @label "Threads"
uniform float groundGlow = 0.6; // @range 0 1 @step 0.05 @label "Ground Brightness"
uniform float slant = 0.6; // @range 0 1 @step 0.05 @label "Slant Spread"

float rb_hash(float n)
{
	return fract(sin(n * 127.1 + 3.7) * 43758.5453);
}

// the ground: a soft two-colour glow that drifts slowly
vec3 rb_ground(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float t = iTime * 0.05;
	float m = 0.5 + 0.5 * sin(p.x * 1.6 + p.y * 1.1 + t * 3.0) * cos(p.y * 1.9 - t * 2.0);
	vec3 a = hsv2rgb(vec3(fract(ribbonPalette + 0.22), 0.9, 0.3 + 0.35 * groundGlow));
	vec3 b = hsv2rgb(vec3(fract(ribbonPalette + 0.31), 0.85, 0.4 + 0.45 * groundGlow));
	return mix(a, b, m) * (1.0 - 0.25 * dot(p, p));
}

vec4 rb_scene(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p0 = (uv - 0.5) * vec2(asp, 1.0);
	float t = iTime * (0.15 + 1.1 * flow);
	float px = 1.5 / iResolution.y;
	vec3 C = vec3(0.0); // premultiplied colour, composited by depth
	float A = 0.0;
	float zb = -10.0;
	for (int i = 0; i < 6; i++) {
		float fi = float(i);
		if (fi >= count)
			break;
		float h1 = rb_hash(fi + 1.0);
		float h2 = rb_hash(fi + 11.0);
		float h3 = rb_hash(fi + 21.0);
		// each ribbon runs along its own slowly turning slant
		float a = (h1 - 0.5) * 2.4 * slant + 0.25 * sin(iTime * 0.07 + fi * 1.7);
		vec2 q = rot(p0, a);
		float x = q.x;
		// centre line: two travelling waves, plus a slow drift across the frame
		float amp = mix(0.04, 0.3, wave);
		float cy = (h2 - 0.5) * 0.7 + amp * sin(x * (1.3 + h3) + t * (0.7 + 0.4 * h1) + fi * 2.1) + amp * 0.45 * sin(x * (2.9 + h1) - t * (1.1 + 0.3 * h2) + fi);
		// depth along the ribbon: it comes toward you and recedes
		float z = sin(x * (0.9 + 0.6 * h3) + t * (0.5 + 0.3 * h2) + fi * 1.3);
		float persp = 1.0 + 0.45 * depth * z;
		// the twist about its length: the apparent width is the cosine of the twist angle
		float th = x * mix(0.5, 4.5, twist) * (0.7 + 0.6 * h1) + t * (0.8 + 0.6 * h3) + fi * 1.9;
		float ct = cos(th);
		float w = mix(0.025, 0.12, width) * persp;
		float hw = w * abs(ct) + px * 0.75;
		float dy = q.y - cy;
		float edge = smoothstep(hw, hw - px * 1.5, abs(dy));
		if (edge <= 0.0)
			continue;
		float v = dy / hw; // across the ribbon, -1..1
		// the two faces of the satin: front and back in two colours
		float face = step(0.0, ct);
		float hue = ribbonPalette + hueSpread * fi * 0.19 + face * (0.12 + 0.2 * hueSpread);
		vec3 base = hsv2rgb(vec3(fract(hue), 0.85 - 0.1 * face, 1.0));
		// shading: a flat strip, so its light changes along the length with the twist
		float sn = sin(th);
		float diff = 0.35 + 0.65 * abs(ct);
		float spec = pow(clamp(1.0 - abs(sn * 0.9 + 0.25 * cos(x * 3.0 + t)), 0.0, 1.0), mix(4.0, 24.0, sheen)) * (0.3 + 1.2 * sheen);
		// an edge-on ribbon glints along its whole edge
		float glint = (1.0 - abs(ct)) * 0.6;
		float thr = 1.0 - threads * 0.18 * (0.5 + 0.5 * sin(v * 26.0 + fi * 3.0));
		vec3 col = base * diff * thr + vec3(1.0, 0.95, 0.9) * (spec + glint) * 0.6;
		// curled edges are a little darker, as satin rolls away from the light
		col *= 1.0 - 0.25 * v * v;
		col *= 0.85 + 0.25 * depth * z;
		if (z > zb) {
			C = col * edge + C * (1.0 - edge);
			A = edge + A * (1.0 - edge);
			if (edge > 0.5)
				zb = z;
		} else {
			C = C + col * edge * (1.0 - A);
			A = A + edge * (1.0 - A);
		}
	}
	vec3 c = A > 0.0 ? C / A : vec3(0.0);
	return vec4(min(c, vec3(1.0)), A);
}

// generate: the bare background (the scene itself is drawn in feedback, which needs its coverage)
vec4 generate(vec2 uv)
{
	return vec4(rb_ground(uv), 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec3 ground = gen(uv).rgb;
	vec4 inp = input(uv);
	ground = mix(ground, inp.rgb, inputMix * inp.a);
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 ghost = hue_rotate(prev(p).rgb, hueShift);
	// an empty buffer (first frame, new size) opens on the bare ground
	float keep = pow(decay * smear, f60) * step(0.001, dot(prev(uv).rgb, vec3(1.0)));
	vec3 c = mix(ground, ghost, keep);
	vec4 g = rb_scene(uv);
	c = mix(c, g.rgb, g.a);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
