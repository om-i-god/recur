// Default: the classic video-feedback "infinity mirror", like a camera pointed at its own
// monitor. A bold coloured frame with a white-hot rim surrounds an open window, and through the
// window the previous frame shows again, shrunk, turned and hue-stepped, so the frame repeats
// inward as a spiralling tunnel of ever smaller frames in a running rainbow. Three bright orbs
// sweep across the picture and fall into the tunnel, leaving spirals of copies behind them.
// Core controls: Zoom eases the tunnel's depth (above 1 = each level larger), Rotate adds to the
// twist per level, Decay dims each level, Hue Shift adds to the hue step, Input Mix shows the
// input in the window (so it repeats down the tunnel too).
// Macros: 1 depth (how much each level shrinks), 2 twist, 3 hue step, 4 frame width,
// 5 window shape (square > round), 6 speed.

// @group Tunnel
uniform float depth = 0.87; // @range 0.8 0.94 @macro 1 @label "Depth"
uniform float twist = 0.06; // @range 0 0.12 @macro 2 @label "Twist"
uniform float hueStep = 0.04; // @range 0 0.08 @macro 3 @label "Hue Step"
uniform float frameWidth = 0.1; // @range 0.05 0.15 @macro 4 @label "Frame Width"
uniform float roundness = 0.25; // @range 0 0.5 @macro 5 @label "Window Shape (Square > Round)"
uniform float speed = 0.5; // @range 0 1 @macro 6 @label "Speed"
// @group Look
uniform float framePalette = 0.0; // @range 0 1 @step 0.01 @label "Frame Hue"
uniform float orbSize = 0.09; // @range 0 0.2 @step 0.01 @label "Orb Size"
uniform float wobble = 0.3; // @range 0 1 @step 0.05 @label "Wobble"

vec2 df_space(vec2 uv)
{
	return (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
}

float df_time()
{
	return iTime * (0.1 + 0.9 * speed);
}

// signed distance to the window: a rounded box inset from the screen edge by the frame width
float df_window(vec2 p)
{
	vec2 hs = vec2(0.5 * iResolution.x / iResolution.y, 0.5) - frameWidth;
	float r = roundness * hs.y;
	vec2 q = abs(p) - hs + r;
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec2 df_orb(int i, float t)
{
	float fi = float(i);
	return vec2(sin(t * (0.61 + 0.19 * fi) + fi * 2.1) * 0.7, sin(t * (0.83 + 0.11 * fi) + fi * 4.0) * 0.38);
}

// how much of p the frame and the orbs cover (0 = the open window, where the tunnel shows)
float df_cover(vec2 p, float t)
{
	float px = 1.5 / iResolution.y;
	float cov = smoothstep(-px, px, df_window(p));
	for (int i = 0; i < 3; i++)
		cov = max(cov, smoothstep(orbSize, orbSize * 0.55, length(p - df_orb(i, t))));
	return cov;
}

// the frame and the orbs, painted everywhere (feedback lays them over the tunnel by df_cover)
vec4 generate(vec2 uv)
{
	vec2 p = df_space(uv);
	float t = df_time();
	float d = df_window(p);
	// the frame: a saturated hue that sweeps around it, darker toward the outside, white-hot rim
	float a = atan(p.y, p.x);
	float h = framePalette + 0.08 * sin(a * 2.0 + t * 0.7) + t * 0.03;
	vec3 c = hsv2rgb(vec3(fract(h), 0.95, 1.0 - 0.45 * smoothstep(0.0, frameWidth, d)));
	c += vec3(1.0, 0.95, 0.85) * smoothstep(0.012, 0.0, abs(d - 0.006)) * 1.2;
	// three orbs sweeping over frame and window alike
	for (int i = 0; i < 3; i++) {
		float od = length(p - df_orb(i, t));
		float orb = smoothstep(orbSize, orbSize * 0.55, od);
		vec3 oc = hsv2rgb(vec3(fract(framePalette + 0.33 + float(i) * 0.22), 0.8, 1.0)) * (1.0 + 0.6 * smoothstep(orbSize * 0.6, 0.0, od));
		c = mix(c, oc, orb);
	}
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 p = df_space(uv);
	float t = df_time();
	// one tunnel level: the last frame shrunk into the window, turned and hue-stepped
	float tw = twist * (1.0 + wobble * sin(t * 0.37)) + rotate;
	vec2 q = rot(p, tw) / (depth * zoom);
	vec2 puv = q / vec2(iResolution.x / iResolution.y, 1.0) + 0.5;
	vec3 c = prev(puv).rgb * decay;
	c = hue_rotate(c, hueStep + hueShift);
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	c = mix(c, gen(uv).rgb, df_cover(p, t));
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	c = c / (1.0 + c * 0.2);
	return vec4(c * 1.2, 1.0);
}
