// Jellyfish: translucent glowing jellyfish drifting in deep blue-black water. Seven jellies hang at
// three depths, from a large one close by to small soft ones far off; each bell pulses (squeezes
// narrow and tall, then relaxes wide), its scalloped rim glowing, iridescent comb rows shimmering
// down its meridians in moving rainbow light, and glowing gonads looping inside. Long fine
// tentacles and frilled oral arms trail beneath and ripple as the bell beats, and each jelly
// lights the water around it in a soft halo. The far ones are blurred and blue with depth; motes
// drift past at every depth and the view sways slowly, so the layers slide over each other.
// Each jelly's place and beat are worked out once a tick into a tiny buffer and their halos at quarter
// size; the scene is drawn in Generate; the feedback keeps a fading echo of the light, so the tentacles
// and rims leave faint glowing wakes, and the output blooms it.
// Core controls: Zoom / Rotate pull and turn the glowing wakes, Decay sets how long they last,
// Hue Shift turns the jellies' colours, Input Mix shows the input as the water far behind.
// Macros: 1 pulse (beat speed), 2 tentacles (length), 3 jellies (how many), 4 palette,
// 5 shimmer (comb-row iridescence), 6 depth of field, 7 drift (how they wander), 8 glow.

// @group Jellies
uniform float jfPulse = 0.5; // @range 0 1 @macro 1 @label "Pulse"
uniform float jfTentacles = 0.5; // @range 0 1 @macro 2 @label "Tentacles"
uniform float jfCount = 0.5; // @range 0 1 @macro 3 @label "Jellies"
uniform float jfPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float jfShimmer = 0.5; // @range 0 1 @macro 5 @label "Shimmer"
uniform float jfFocus = 0.5; // @range 0 1 @macro 6 @label "Depth of Field"
uniform float jfDrift = 0.5; // @range 0 1 @macro 7 @label "Drift"
uniform float jfGlow = 0.5; // @range 0 1 @macro 8 @label "Glow"
// @group Look
uniform float jfWake = 0.35; // @range 0 1 @step 0.05 @label "Glowing Wakes"
uniform float jfBloom = 0.5; // @range 0 1 @step 0.05 @label "Bloom"
uniform float jfMotes = 0.5; // @range 0 1 @step 0.05 @label "Motes"

float jf_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float jf_noise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = jf_hash(i);
	float b = jf_hash(i + vec2(1.0, 0.0));
	float c = jf_hash(i + vec2(0.0, 1.0));
	float d = jf_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// a jelly's colour: cyan, magenta, violet, aqua, rose (Palette and Hue Shift turn them)
vec3 jf_col(float h)
{
	float base = (jfPalette - 0.5) * 0.6 + iHuePhase;
	float k = floor(fract(h) * 5.0);
	float hue = k < 1.0 ? 0.52 : (k < 2.0 ? 0.88 : (k < 3.0 ? 0.75 : (k < 4.0 ? 0.45 : 0.95)));
	return hsv2rgb(vec3(fract(hue + base), 0.7, 1.0));
}

vec3 jf_water(float y)
{
	float base = (jfPalette - 0.5) * 0.15 + iHuePhase * 0.2;
	vec3 deep = hsv2rgb(vec3(fract(0.66 + base), 0.9, 0.05));
	vec3 hi = hsv2rgb(vec3(fract(0.6 + base), 0.85, 0.3));
	return mix(deep, hi, smoothstep(0.0, 1.0, y) * smoothstep(0.0, 1.0, y));
}

// jelly i: xy = bell rim centre, z = scale, w = depth (0 near .. 1 far)
vec4 jf_place(float fi, float asp)
{
	float t = iTime;
	float h1 = jf_hash(vec2(fi, 3.0));
	float h2 = jf_hash(vec2(fi, 7.0));
	// depth: one close, three in the middle, three far
	float depth = fi < 0.5 ? 0.0 : (fi < 3.5 ? 0.45 + 0.1 * h1 : 0.85 + 0.15 * h1);
	float sc = (fi < 0.5 ? 0.46 : mix(0.34, 0.1, depth) * (0.85 + 0.3 * h2));
	// the slots spread across the frame; each jelly wanders slowly round its own
	float slot = fi < 0.5 ? 0.3 : (fi < 1.5 ? 0.62 : (fi < 2.5 ? 0.9 : (fi < 3.5 ? 0.06 : (fi < 4.5 ? 0.47 : (fi < 5.5 ? 0.8 : 0.76)))));
	float sp = 0.03 + 0.05 * jfDrift;
	float x = slot * asp + asp * (0.08 + 0.1 * jfDrift) * sin(t * sp * (0.7 + h1) + h2 * 6.0);
	float y = fi < 0.5 ? 0.62 : (fi < 1.5 ? 0.66 : (fi < 2.5 ? 0.42 : (fi < 3.5 ? 0.5 : (fi < 4.5 ? 0.3 : (fi < 5.5 ? 0.2 : 0.78)))));
	y += 0.08 * sin(t * sp * 1.3 + h1 * 9.0);
	// the view sways, the near layers slide further
	x += (1.0 - depth) * 0.12 * sin(t * 0.04) * (0.4 + jfDrift);
	return vec4(x, y, sc, depth);
}

// What each jelly is doing this tick is worked out once per jelly (not per pixel) into a tiny
// buffer: column = jelly; row 0 = place (x, y, scale, depth), row 1 = beat (squeeze, tilt, rate),
// row 2 = colour.
// @state jfJelly 8x3 full
// @step jf_jelly_fill -> jfJelly
vec4 jf_jelly_fill(vec2 uv)
{
	vec2 px = floor(uv * jfJellySize);
	float fi = px.x;
	float t = iTime;
	if (px.y < 0.5)
		return jf_place(fi, iResolution.x / iResolution.y);
	if (px.y < 1.5) {
		// the beat: a quick squeeze, a slow relax; the jelly rises a little on each squeeze
		float rate = (0.35 + 0.9 * jfPulse) * (0.8 + 0.4 * jf_hash(vec2(fi, 5.0)));
		float ph = fract(t * rate + jf_hash(vec2(fi, 9.0)));
		float squeeze = smoothstep(0.0, 0.18, ph) * smoothstep(1.0, 0.25, ph);
		return vec4(squeeze, 0.18 * sin(t * 0.21 + fi * 2.0), rate, 0.0);
	}
	return vec4(jf_col(fi * 0.4 + 0.1), 1.0);
}

// the soft halo each jelly casts in the water, worked out at quarter size
// @state jfHalo 0.25
// @step jf_halo_fill -> jfHalo
vec4 jf_halo_fill(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = vec2(uv.x * asp, 1.0 - uv.y);
	vec3 halo = vec3(0.0);
	for (int k = 0; k < 7; k++) {
		float fi = float(k);
		if (fi > 2.0 + 10.0 * jfCount)
			continue;
		vec4 pl = jfJellyAt(vec2(fi, 0.0));
		vec4 bt = jfJellyAt(vec2(fi, 1.0));
		vec3 col = jfJellyAt(vec2(fi, 2.0)).rgb;
		vec2 p = rot(q - pl.xy, -bt.y) / pl.z;
		p.y -= 0.05 * bt.x;
		float bh = 0.42 * (1.0 + 0.16 * bt.x);
		float hd = length(vec2(p.x, (p.y - bh * 0.4) * 0.8));
		halo += col * (0.35 + 0.6 * jfGlow) * (1.0 - pl.w * 0.5) * exp(-hd * 1.6) * 0.22 * (0.8 + 0.3 * bt.x);
	}
	return vec4(halo, 1.0);
}

// one jelly: rgb = premultiplied light, a = how much it hides what is behind
vec4 jf_jelly(vec2 q, float fi)
{
	float t = iTime;
	vec4 pl = jfJellyAt(vec2(fi, 0.0));
	vec4 bt = jfJellyAt(vec2(fi, 1.0));
	float sc = pl.z;
	float depth = pl.w;
	float tl = (1.4 + 2.4 * jfTentacles);
	// quick reject before anything else is worked out
	vec2 d0 = q - pl.xy;
	if (abs(d0.x) > sc * (1.1 + 0.2 * tl) || d0.y > sc * 0.9 || d0.y < -sc * (tl + 0.4))
		return vec4(0.0);
	vec3 col = jfJellyAt(vec2(fi, 2.0)).rgb;
	float squeeze = bt.x;
	float tilt = bt.y;
	float rate = bt.z;
	vec2 p = rot(q - pl.xy, -tilt) / sc;
	p.y -= 0.05 * squeeze;
	float bw = 0.5 * (1.0 - 0.17 * squeeze);
	float bh = 0.42 * (1.0 + 0.16 * squeeze);
	if (p.y > bh + 0.15 || p.y < -tl - 0.1 || abs(p.x) > bw + 0.5)
		return vec4(0.0);
	float blur = (depth > 0.7 ? 0.04 : (depth < 0.2 ? 0.007 : 0.0)) * (0.3 + 1.4 * jfFocus);
	float aa = 1.5 / (iResolution.y * sc) + blur;
	vec3 light = vec3(0.0);
	float cover = 0.0;
	// the bell: a dome with a scalloped rim
	float scal = 0.018 * (1.0 - abs(sin(p.x / bw * 12.0)));
	vec2 bp = vec2(p.x / bw, (p.y + scal) / bh);
	vec2 ab = abs(bp);
	float e = sqrt(ab.x * ab.x * (0.7 + 0.3 * ab.x) + ab.y * ab.y);
	// the margin is a ring seen a little from the side: its front edge hangs lower than its back
	float ring = 0.09 * sqrt(max(1.0 - bp.x * bp.x, 0.0));
	float inBell = smoothstep(1.0 + aa * 2.0, 1.0 - aa * 2.0, e) * smoothstep(-aa * 3.0, aa * 3.0, p.y + scal + ring * bh);
	if (inBell > 0.0) {
		// translucent: thin in the middle, glowing where we see through more jelly at the edges
		float fres = pow(clamp(e, 0.0, 1.0), 3.0);
		vec3 bell = col * (0.18 + 0.9 * fres);
		// comb rows: bright meridian lines flickering through the rainbow
		float mer = bp.x / sqrt(max(1.0 - bp.y * bp.y, 0.05));
		float rows = 1.0 - abs(fract(mer * 3.0 + 0.5) - 0.5) * 2.0;
		float rl = smoothstep(0.8, 0.97, rows) * smoothstep(0.05, 0.3, bp.y);
		float flick = 0.5 + 0.5 * sin(bp.y * 40.0 - t * 9.0 + mer * 3.0);
		if (rl > 0.0) {
			// iridescence: a cheap rainbow (cosine palette) sliding down the rows
			vec3 rainbow = 0.55 + 0.45 * cos(6.283 * (fract(bp.y * 1.5 - t * 0.4 + mer * 0.3) + vec3(0.0, 0.33, 0.67)));
			bell += rainbow * rl * flick * (0.2 + 1.6 * jfShimmer);
		}
		// the inner body: a soft glowing core hung from the top, frilled gonads around it
		float core = length(vec2(bp.x * 1.6, (bp.y - 0.35) * 1.2));
		float frills = 0.5 + 0.5 * sin(bp.x / max(abs(bp.y - 0.3) + 0.15, 0.15) * 4.0 + t * 0.5);
		bell += mix(col, vec3(1.0, 0.9, 0.95), 0.4) * smoothstep(0.55, 0.15, core) * (0.35 + 0.35 * frills);
		// radial canals running from the crown to the rim
		bell += col * smoothstep(0.9, 1.0, 1.0 - abs(fract(mer * 4.0) - 0.5) * 2.0) * 0.25 * (1.0 - rl);
		// the rim, bright in a ring of tiny lights
		float rim = smoothstep(0.07, 0.0, abs(bp.y + ring)) + 0.5 * smoothstep(0.05, 0.0, abs(bp.y - ring)) + smoothstep(0.9, 1.0, e) * 0.6;
		float beads = 0.6 + 0.4 * smoothstep(0.3, 0.9, sin(p.x / bw * 40.0));
		bell += mix(col, vec3(1.0), 0.4) * rim * beads * 1.1;
		// a soft sheen on the top of the dome
		bell += vec3(0.9, 0.95, 1.0) * 0.35 * smoothstep(0.5, 0.0, length(bp - vec2(-0.3, 0.75)));
		light += bell * inBell;
		cover = max(cover, inBell * (0.45 + 0.4 * fres));
	}
	// below the bell: oral arms and tentacles
	if (p.y < 0.02) {
		float yy = -p.y;
		float flow = yy / tl;
		// oral arms: two frilled ribbons twisting down from the middle
		float armLen = tl * 0.55;
		float aw = sin(yy * 3.0 - t * 1.6 + fi) * 0.08 * (0.3 + yy);
		float ax = abs(p.x - aw) - 0.06 - 0.02 * yy;
		float frill = 0.03 * sin(yy * 30.0 - t * 3.0) * (0.5 + yy);
		float armW = 0.05 * (1.0 - 0.5 * yy / armLen);
		float arm = smoothstep(armW + aa * 2.0 + abs(frill), armW * 0.3, abs(ax)) * smoothstep(armLen, armLen * 0.6, yy);
		light += mix(col, vec3(1.0, 0.85, 0.95), 0.35) * arm * (0.6 + 0.4 * sin(yy * 20.0 - t * 4.0)) * 0.9;
		cover = max(cover, arm * 0.5);
		// tentacles: fine lines from the rim, rippling as each beat travels down them
		float N = 9.0;
		float spread = bw * (0.95 - 0.25 * squeeze) + 0.1 * flow;
		float wave = sin(yy * 4.0 - t * rate * 6.283 * 0.5 - fi) * (0.05 + 0.18 * flow) + 0.1 * flow * sin(t * 0.3 + fi);
		float u = (p.x - wave) / spread * N * 0.5;
		float id = floor(u + 0.5);
		if (abs(id) <= N * 0.5) {
			float wave2 = wave + 0.04 * flow * sin(yy * 7.0 - t * 2.0 + id * 1.3);
			float f = ((p.x - wave2) / spread * N * 0.5 - id) * spread / (N * 0.5);
			float len = tl * (0.55 + 0.45 * jf_hash(vec2(id, fi + 1.0)));
			float tw = 0.006 + 0.004 * (1.0 - flow) + aa * 0.5;
			float ten = smoothstep(tw, 0.0, abs(f)) * smoothstep(len, len * 0.5, yy);
			float sparkle = 0.6 + 0.4 * sin(yy * 25.0 - t * 5.0 + id);
			light += mix(col, vec3(1.0), 0.3) * ten * sparkle * (1.0 - flow * 0.5);
			light += col * smoothstep(tw * 6.0, 0.0, abs(f)) * smoothstep(len, 0.0, yy) * 0.15;
		}
	}
	// far jellies fade into the blue
	light *= (0.5 + 0.7 * jfGlow) * mix(1.0, 0.45, depth);
	return vec4(light, cover * (1.0 - depth * 0.5));
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = vec2(uv.x * asp, 1.0 - uv.y);
	float t = iTime;
	// deep water, faint light from far above, the input far behind
	vec3 c = jf_water(q.y);
	float shaft = jf_noise(vec2((q.x - q.y * 0.3) * 5.0, t * 0.06));
	c += jf_water(1.0) * 0.35 * smoothstep(0.5, 0.9, shaft) * q.y * q.y;
	vec4 inp = input(uv);
	c = mix(c, inp.rgb * 0.6, inputMix * inp.a);
	// jellies, far to near (the count macro keeps the near one and fills in the rest)
	for (int k = 0; k < 7; k++) {
		float fi = 6.0 - float(k);
		if (fi > 2.0 + 10.0 * jfCount)
			continue;
		vec4 j = jf_jelly(q, fi);
		c = c * (1.0 - j.a * 0.6) + j.rgb;
		// motes between the depth layers
		if (k == 2 || k == 5) {
			float fl = float(k);
			float cs = k == 2 ? 0.03 : 0.07;
			vec2 mp = q / cs + vec2(t * 0.02 / cs, t * 0.012 / cs) + fl * 7.0;
			vec2 cell = floor(mp);
			float h = jf_hash(cell);
			vec2 o = vec2(0.5) + (vec2(jf_hash(cell + 3.0), jf_hash(cell + 5.0)) - 0.5) * 0.5;
			float r = length(fract(mp) - o);
			c += mix(vec3(0.5, 0.7, 1.0), jf_col(h), 0.3) * smoothstep(k == 2 ? 0.08 : 0.12, 0.0, r) * step(1.0 - 0.3 * jfMotes, h) * (k == 2 ? 0.4 : 0.7);
		}
	}
	c += jfHalo(uv).rgb;
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 g = gen(uv).rgb;
	// the echo is softened as it is carried, so wakes melt into glow rather than ghost
	vec2 o = 1.5 / iResolution;
	vec3 tr = (prev(p + vec2(o.x, o.y)).rgb + prev(p - o).rgb) * 0.5;
	tr *= decay * (0.6 + 0.37 * jfWake);
	if (hueShift != 0.0)
		tr = hue_rotate(tr, hueShift);
	vec3 c = max(g, tr * smoothstep(0.35, 0.9, luma(tr)));
	return vec4(min(c, vec3(3.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	vec2 px = vec2(iResolution.y / iResolution.x, 1.0) * 0.005;
	vec3 b = vec3(0.0);
	for (int k = 0; k < 4; k++) {
		float a = float(k) * 1.571 + 0.6;
		float r = fract(float(k) * 0.5) < 0.25 ? 1.3 : 2.0;
		b += max(prev(uv + vec2(cos(a), sin(a)) * px * r).rgb - 0.25, 0.0);
	}
	c += b * 2.0 * (0.08 + 0.14 * jfBloom) * (0.6 + 0.8 * jfGlow);
	c = c / (1.0 + max(max(c.r, c.g), c.b) * 0.25) * 1.15;
	vec2 v = uv - 0.5;
	c *= 1.0 - 0.4 * dot(v, v) * 1.6;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
