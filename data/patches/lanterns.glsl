// Lanterns: hundreds of paper sky lanterns rising over still water at dusk. Each lantern is a warm
// paper shade lit from inside by its candle: white-gold at the flame, amber up the walls, deep
// orange at the crown, with the folds of its paper and the ring at its mouth showing, and a soft
// halo of light around it. They hang at every depth, from a few large ones drifting close past the
// lens to a crowd of tiny sparks crowding the far shore, all rising at their own pace, swaying
// gently, their candles breathing. Above, a deep blue-violet sky with the first stars fades down
// through violet and rose to a last band of sunset over a low line of distant hills; below, the
// still water mirrors it all, every lantern stretched into a trembling golden streak by the ripples.
// The scene is drawn fresh each frame (the soft streaks on the water at half size, once per tick); the feedback only adds a dreamy afterimage when Decay is
// raised above its rest (0.97): then Zoom / Rotate drift that afterimage. Hue Shift turns the
// lanterns' paper colour over time, Input Mix shows the input in the sky (and its reflection).
// Macros: 1 rise speed, 2 how many lanterns, 3 sway, 4 palette (paper and sky), 5 glow, 6 ripples,
// 7 sunset (how much light is left), 8 camera drift.

// @group Lanterns
uniform float rise = 0.5; // @range 0 1 @macro 1 @label "Rise Speed"
uniform float crowd = 0.5; // @range 0 1 @macro 2 @label "How Many"
uniform float sway = 0.5; // @range 0 1 @macro 3 @label "Sway"
uniform float lanPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float glow = 0.5; // @range 0 1 @macro 5 @label "Glow"
uniform float ripple = 0.5; // @range 0 1 @macro 6 @label "Ripples"
uniform float sunset = 0.5; // @range 0 1 @macro 7 @label "Sunset"
uniform float camDrift = 0.5; // @range 0 1 @macro 8 @label "Camera Drift"
// @group Scene
uniform float horizonY = 0.62; // @range 0.45 0.8 @step 0.01 @label "Horizon"
uniform float hills = 0.6; // @range 0 1 @step 0.05 @label "Hills"
uniform float stars = 0.5; // @range 0 1 @step 0.05 @label "Stars"
uniform float flicker = 0.5; // @range 0 1 @step 0.05 @label "Candle Flicker"

float la_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// the sky at height y above the horizon (screen units)
vec3 la_sky(float y, float x, vec3 top, vec3 mid, vec3 rose, vec3 band)
{
	float s = 0.4 + 1.2 * sunset;
	vec3 c = mix(mid, top, smoothstep(0.15, 0.6, y));
	c = mix(rose, c, smoothstep(0.0, 0.18 * s, y));
	c = mix(band, c, smoothstep(0.0, 0.05 * s, y));
	// the sunset glows brighter toward one side
	c += band * 0.35 * exp(-y * 12.0 / s) * exp(-abs(x - 0.35) * 1.2) * s;
	return c;
}

// the distant hills' top edge above the horizon at screen x
float la_hill(float x)
{
	return hills * (0.008 + 0.05 * pow(noise(vec2(x * 1.6 + 7.0, 1.0)), 2.0) + 0.012 * noise(vec2(x * 7.0, 3.0)));
}

// the scene's clocks: x = the lanterns' climb, y = the camera's drift; they run at the knobs'
// speeds, so turning a knob (or a sound driving it) changes the pace without a jolt
// @state clock 1x1 full
// @step tick -> clock
vec4 tick(vec2 uv)
{
	return clock(vec2(0.5)) + iDelta * vec4(0.01 + 0.05 * rise, 0.02 + 0.1 * camDrift, 0.0, 0.0);
}

// one depth layer's geometry: z (depth), hS (a lantern's height on screen), cs (cell size in the
// world), and the layer's climb so far
vec4 la_depth(float li, vec4 clk)
{
	float z = 1.6 * exp2(li * 0.5361);
	float hS = 0.2 / z;
	// each lantern keeps to its own cell, with room for its halo, so a pixel looks at one cell
	// (two on the water, where the reflections stretch)
	float cs = max(5.0 * hS, 0.045) * z;
	return vec4(z, hS, cs, clk.x * (0.8 + 0.4 * fract(li * 0.618)));
}

// the lantern of cell cid in layer li, if it has one: its centre in the world (xy), its own
// numbers h (z) and whether it is there (w)
vec4 la_cell(float li, vec2 cid, float shift, vec4 dp)
{
	float h = la_hash(cid + li * 31.0);
	// fewer lanterns high up and near the lens
	float wyc = (cid.y + 0.5 - li * 0.71) * dp.z + dp.w;
	float keep = mix(0.25, 1.1, crowd) * mix(1.0, 0.5, smoothstep(0.3, 3.0, wyc / max(dp.x * 0.15, 0.4))) * mix(1.0, 0.6, smoothstep(3.0, 8.0, li));
	float h2 = fract(h * 37.17 + 0.31);
	float h3 = fract(h * 91.73 + 0.57);
	// its place in the cell
	vec2 off = vec2(h2 - 0.5, h3 - 0.5) * max(1.0 - 3.6 * dp.y * dp.x / dp.z, 0.0);
	vec2 cen = (cid + 0.5 + off - vec2(li * 0.37 + shift, li * 0.71)) * dp.z;
	return vec4(cen, h, h > keep ? 0.0 : 1.0);
}

// one depth layer of lanterns in the sky at screen point s (s.y measured up from the horizon):
// adds their glow into glo and paints their paper over col
void la_layer(float li, vec2 s, float t, vec4 clk, vec3 warmA, vec3 warmB, vec3 hot, vec3 deepC,
              inout vec3 col, inout vec3 glo)
{
	vec4 dp = la_depth(li, clk);
	float z = dp.x;
	float hS = dp.y;
	float camH = 0.12;
	vec2 w = vec2(s.x * z + clk.y, s.y * z + camH - dp.w);
	vec2 g = w / dp.z + vec2(li * 0.37, li * 0.71);
	// rows are shifted against each other so the lanterns never line up in columns
	float cy = floor(g.y);
	float shift = fract(cy * 0.6180339 + li * 0.27);
	vec4 ln = la_cell(li, vec2(floor(g.x + shift), cy), shift, dp);
	if (ln.w < 0.5)
		return;
	vec2 d = (w - ln.xy) / (z * hS);
	// past its halo a lantern adds nothing here, even swaying
	if (dot(d, d) > 4.0)
		return;
	float h = ln.z;
	float h2 = fract(h * 37.17 + 0.31);
	float h3 = fract(h * 91.73 + 0.57);
	// its sway and its candle
	float sw = sway * 0.25 * sin(t * (0.5 + 0.4 * h2) + h * 20.0);
	d.x -= sw;
	float hd = dot(d, d);
	// lanterns are lit as they leave the water: they fade in near it
	float lit = smoothstep(0.02, 0.35, ln.y + dp.w);
	float fl = 1.0 + flicker * 0.09 * (sin(t * 9.0 + h * 80.0) * sin(t * 5.3 + h * 40.0));
	float bright = lit * fl * (0.75 + 0.5 * h2);
	vec3 warm = mix(warmA, warmB, h3);
	// the halo of light around it; away from its paper that is all there is
	float halo = (0.25 + 0.75 * glow) * 0.6 * exp(-hd * 2.0);
	float aa = 1.5 / (iResolution.y * hS) + 0.03 * smoothstep(0.05, 0.13, hS);
	float reach = 0.66 + 1.5 * aa;
	if (hd > reach * reach) {
		glo += warm * bright * halo;
		return;
	}
	float tilt = sway * 0.12 * sin(t * (0.6 + 0.3 * h3) + h * 30.0);
	d = rot(d, tilt);
	// the paper shade: wider at the crown, rounded shoulders
	float halfW = mix(0.27, 0.37, clamp(d.y + 0.5, 0.0, 1.0));
	float side = abs(d.x) - halfW;
	float uu = clamp(d.x / halfW, -1.0, 1.0);
	float topE = d.y - 0.5 + 0.07 * uu * uu;
	float bot = -0.5 - d.y;
	float sd = max(side, max(topE, bot));
	float cov = smoothstep(aa, -aa, sd);
	// the halo, kept off its own paper (which shows its own light)
	glo += warm * bright * halo * (1.0 - cov * 0.85);
	if (cov <= 0.0)
		return;
	// it hides the lights behind it
	glo *= 1.0 - cov * lit;
	// lit from the candle at its mouth: white-gold low, amber up the walls, deep at the crown
	vec2 fp = d - vec2(0.0, -0.38);
	float inner = exp(-dot(fp * vec2(1.6, 1.0), fp * vec2(1.6, 1.0)) * 3.0);
	vec3 pc = mix(deepC, warm, smoothstep(0.5, -0.3, d.y));
	pc = mix(pc, hot * 1.15, inner);
	// the side faces turned from us are a little darker, and the paper's folds show
	pc *= 0.82 + 0.18 * (1.0 - uu * uu);
	pc *= 1.0 - 0.18 * smoothstep(0.06, 0.0, abs(abs(uu) - 0.45)) * smoothstep(0.015, 0.04, hS);
	// the ring at its mouth
	pc = mix(pc, deepC * 0.5, smoothstep(0.05, 0.0, abs(d.y + 0.47)) * 0.6);
	col = mix(col, pc * fl * (0.75 + 0.5 * h2), cov * lit);
}

// one depth layer's lanterns mirrored in the water at screen point s (s.y measured down from the
// horizon): each a trembling streak, longer below
vec3 la_mirrorLayer(float li, vec2 s, float t, vec4 clk, vec3 warmA, vec3 warmB)
{
	vec4 dp = la_depth(li, clk);
	float z = dp.x;
	float hS = dp.y;
	vec2 w = vec2(s.x * z + clk.y, s.y * z - 0.12 - dp.w);
	if (w.y + dp.w < 0.0)
		return vec3(0.0);
	vec2 g = w / dp.z + vec2(li * 0.37, li * 0.71);
	vec3 glo = vec3(0.0);
	for (int j = 0; j < 2; j++) {
		float cy = floor(g.y - 0.5) + float(j);
		float shift = fract(cy * 0.6180339 + li * 0.27);
		vec4 ln = la_cell(li, vec2(floor(g.x + shift), cy), shift, dp);
		vec2 d = (w - ln.xy) / (z * hS);
		if (ln.w < 0.5 || dot(vec2(abs(d.x) - 0.3, d.y * 0.46), vec2(abs(d.x) - 0.3, d.y * 0.46)) > 3.0)
			continue;
		float h = ln.z;
		float h2 = fract(h * 37.17 + 0.31);
		float h3 = fract(h * 91.73 + 0.57);
		d.x -= sway * 0.25 * sin(t * (0.5 + 0.4 * h2) + h * 20.0);
		float lit = smoothstep(0.02, 0.35, ln.y + dp.w);
		float fl = 1.0 + flicker * 0.09 * (sin(t * 9.0 + h * 80.0) * sin(t * 5.3 + h * 40.0));
		vec2 dr = vec2(d.x * 1.3, d.y * 0.6);
		glo += mix(warmA, warmB, h3) * lit * fl * (0.75 + 0.5 * h2) * (0.5 + glow) * 0.6 * exp(-dot(dr, dr) * 2.5);
	}
	return glo;
}

// the water's ripples at screen x, depth dd below the horizon: the mirrored point (xy) and the
// ripple (z)
vec3 la_ripple(float x, float dd, float t, vec4 clk)
{
	float zw = 0.12 / max(dd, 0.002);
	float wxw = x * zw + clk.y;
	float rp = noise(vec2(wxw * 1.5, zw * 14.0 - t * 0.6)) + 0.5 * noise(vec2(wxw * 4.0 + 3.0, zw * 33.0 + t * 0.9));
	rp = (rp - 0.75) * (0.2 + 1.6 * ripple);
	return vec3(x + rp * 0.015 * dd, dd + rp * 0.12 * dd, rp);
}

// the lanterns' streaks on the water are soft, so they are worked out at half size each tick
// @state mirror 0.5
// @step mirrorStep -> mirror
vec4 mirrorStep(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float x = (uv.x - 0.5) * asp;
	float sy = (1.0 - uv.y) - (1.0 - horizonY);
	if (sy >= 0.004)
		return vec4(0.0);
	vec4 clk = clock(vec2(0.5));
	float ph = (lanPalette - 0.5) * 0.1 + iHuePhase;
	vec3 warmA = hsv2rgb(vec3(fract(0.06 + ph), 0.85, 1.0));
	vec3 warmB = hsv2rgb(vec3(fract(0.09 + ph), 0.85, 1.0));
	vec3 m = la_ripple(x, max(-sy, 0.0), iTime, clk);
	vec3 glo = vec3(0.0);
	for (int i = 8; i >= 0; i--)
		glo += la_mirrorLayer(float(i), m.xy, iTime, clk, warmA, warmB);
	return vec4(glo, 1.0);
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float x = (uv.x - 0.5) * asp;
	float hz = 1.0 - horizonY;
	float sy = (1.0 - uv.y) - hz;
	float t = iTime;
	vec4 inp = input(uv);
	vec3 col;
	vec3 glo = vec3(0.0);
	vec4 clk = clock(vec2(0.5));
	// the palette, worked out once per pixel
	float sph = (lanPalette - 0.5) * 0.15;
	vec3 top = hsv2rgb(vec3(fract(0.69 + sph), 0.8, 0.32));
	vec3 mid = hsv2rgb(vec3(fract(0.76 + sph), 0.7, 0.45));
	vec3 rose = hsv2rgb(vec3(fract(0.93 + sph), 0.65, 0.75));
	vec3 band = hsv2rgb(vec3(fract(0.07 + sph), 0.75, 1.0));
	float ph = (lanPalette - 0.5) * 0.1 + iHuePhase;
	vec3 warmA = hsv2rgb(vec3(fract(0.06 + ph), 0.85, 1.0));
	vec3 warmB = hsv2rgb(vec3(fract(0.09 + ph), 0.85, 1.0));
	vec3 hot = hsv2rgb(vec3(fract(0.12 + ph), 0.45, 1.0));
	vec3 deepC = hsv2rgb(vec3(fract(0.025 + ph), 0.95, 0.62));
	vec3 horizonC = la_sky(0.0, x, top, mid, rose, band);
	if (sy >= 0.0) {
		col = la_sky(sy, x, top, mid, rose, band);
		// first stars
		vec2 sg = floor(uv * iResolution / 3.0);
		float st = la_hash(sg);
		col += vec3(0.9, 0.9, 1.0) * stars * smoothstep(0.996, 1.0, st) * smoothstep(0.15, 0.45, sy) * (0.6 + 0.4 * sin(t * 2.0 + st * 300.0));
		col = mix(col, inp.rgb, inputMix * inp.a);
		// the distant hills
		float hl = la_hill(x);
		vec3 hillC = horizonC * vec3(0.18, 0.12, 0.25) + vec3(0.04, 0.02, 0.08);
		col = mix(col, hillC, smoothstep(hl + 0.002, hl - 0.002, sy));
		// the air is warm with the light of so many lanterns
		vec3 airGlow = hsv2rgb(vec3(fract(0.07 + ph), 0.8, 1.0));
		col += airGlow * (0.04 + 0.12 * glow) * crowd * 2.0 * exp(-sy * 3.0);
		for (int i = 8; i >= 0; i--)
			la_layer(float(i), vec2(x, sy), t, clk, warmA, warmB, hot, deepC, col, glo);
		col += glo;
	} else {
		// the water: a mirror of the sky, broken by ripples that grow finer toward the horizon
		float dd = -sy;
		vec3 mr = la_ripple(x, dd, t, clk);
		vec2 m = mr.xy;
		float rp = mr.z;
		col = la_sky(m.y, m.x, top, mid, rose, band);
		col = mix(col, input(vec2(uv.x, 2.0 * (1.0 - hz) - uv.y)).rgb, inputMix * inp.a);
		float hl = la_hill(m.x);
		vec3 hillC = la_sky(0.0, m.x, top, mid, rose, band) * vec3(0.18, 0.12, 0.25) + vec3(0.04, 0.02, 0.08);
		col = mix(col, hillC, smoothstep(hl + 0.004, hl - 0.004, m.y));
		col *= 0.62;
		col += mirror(uv).rgb * 0.8;
		// a faint glint along the ripples
		col += horizonC * 0.15 * smoothstep(0.3, 0.9, rp) * exp(-dd * 6.0);
	}
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 g = gen(uv).rgb;
	float keep = smoothstep(0.97, 1.0, decay) * 0.85;
	vec3 o = prev(p).rgb;
	if (hueShift != 0.0)
		o = hue_rotate(o, hueShift);
	return vec4(mix(g, max(g, o), keep), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// bloom: the lanterns' light spreads into the dusk air
	vec2 px = 1.0 / iResolution;
	vec3 bl = vec3(0.0);
	for (int k = 0; k < 8; k++) {
		float a = float(k) * 0.785 + 0.39;
		bl += prev(uv + vec2(cos(a), sin(a)) * px * (k < 4 ? 8.0 : 20.0)).rgb;
	}
	bl /= 8.0;
	c += max(bl - 0.25, 0.0) * (0.3 + 0.9 * glow);
	// a soft filmic shoulder keeps the brightest flames from clipping flat
	c = c / (1.0 + 0.5 * max(c - 0.7, 0.0));
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.35 * dot(q, q) * 1.6;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
