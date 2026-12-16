// Glowforest: a bioluminescent forest floor at night, seen from down among the moss. Clusters of
// glowing mushrooms in cyan, green and violet stand on mossy mounds in four ranks from a blurred
// foreground to a misty distance; each cap is lit from inside, brightest at its rim, its gills
// glowing underneath, and its light pools on the moss around it. Threads of mycelium run through
// the ground with pulses of light travelling along them, spores drift up through the air, and
// behind it all tree trunks stand dark against a luminous teal and violet mist. Focus sits on the
// middle ranks: the nearest mushrooms and the far ones melt into soft light.
// The forest moves slowly, so it is worked out into a buffer a third at a time (one tile in three
// each tick); Generate lays the spores, the moonlight and the input over it. The feedback keeps a
// soft, fading echo of the light, so drifting spores and pulses leave glowing trails, and the
// output blooms the glow.
// Core controls: Zoom / Rotate pull and turn the light trails (Zoom out = the glow spreads like
// breath), Decay sets how long the trails last, Hue Shift turns the palette, Input Mix shows the
// input in the mist behind the trees.
// Macros: 1 glow, 2 mycelium pulse, 3 mushrooms (density), 4 palette, 5 spores, 6 depth of field,
// 7 mist, 8 breathing (how the caps swell and the pulses run).

// @group Forest
uniform float gfGlow = 0.5; // @range 0 1 @macro 1 @label "Glow"
uniform float gfPulse = 0.5; // @range 0 1 @macro 2 @label "Mycelium Pulse"
uniform float gfDensity = 0.5; // @range 0 1 @macro 3 @label "Mushrooms"
uniform float gfPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float gfSpores = 0.5; // @range 0 1 @macro 5 @label "Spores"
uniform float gfFocus = 0.5; // @range 0 1 @macro 6 @label "Depth of Field"
uniform float gfMist = 0.5; // @range 0 1 @macro 7 @label "Mist"
uniform float gfBreath = 0.5; // @range 0 1 @macro 8 @label "Breathing"
// @group Look
uniform float gfTrails = 0.5; // @range 0 1 @step 0.05 @label "Light Trails"
uniform float gfBloom = 0.5; // @range 0 1 @step 0.05 @label "Bloom"
uniform float gfTrees = 1.0; // @range 0 1 @step 0.05 @label "Tree Trunks"

float gf_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// value noise on the cheap hash (no sin)
float gf_noise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = gf_hash(i);
	float b = gf_hash(i + vec2(1.0, 0.0));
	float c = gf_hash(i + vec2(0.0, 1.0));
	float d = gf_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// the palette: cyan, green, violet (Palette walks them round, Hue Shift turns them)
// the palette's turn (Palette and Hue Shift)
float gf_base()
{
	return (gfPalette - 0.5) * 0.5 + iHuePhase;
}

vec3 gf_colAt(float h, float base)
{
	float k = floor(h * 3.0);
	float hue = k < 1.0 ? 0.5 : (k < 2.0 ? 0.35 : 0.8);
	hue += (fract(h * 3.0) - 0.5) * 0.06;
	return hsv2rgb(vec3(fract(hue + base), 0.85, 1.0));
}

vec3 gf_col(float h)
{
	return gf_colAt(h, gf_base());
}

float gf_depth(float fi)
{
	return fi / 3.0;
}

float gf_scale(float fi)
{
	return mix(0.26, 1.25, pow(fi / 3.0, 1.3));
}

float gf_ground(float fi, float x)
{
	float s = gf_scale(fi);
	float base = mix(0.5, 0.02, pow(fi / 3.0, 0.9));
	float n = gf_noise(vec2(x * 2.2 / s + fi * 7.3, fi * 3.1));
	float n2 = gf_noise(vec2(x * 7.0 / s - fi * 2.0, fi * 5.7));
	return base + s * (0.13 * n * n + 0.025 * n2);
}

// the ground lines never move, so each rank's is worked out once across the frame (and a margin)
// into a 1024-wide buffer and read back with linear filtering
// @state gfGround 1024x4 full
// @step gf_ground_fill -> gfGround
vec4 gf_ground_fill(vec2 uv)
{
	vec4 o = gfGround(uv);
	if (o.w > 0.5)
		return o;
	float asp = iResolution.x / iResolution.y;
	float x = uv.x * (asp + 0.5) - 0.25;
	return vec4(gf_ground(floor(uv.y * 4.0), x), 0.0, 0.0, 1.0);
}

float gf_groundAt(float fi, float x)
{
	float asp = iResolution.x / iResolution.y;
	return gfGround(vec2((x + 0.25) / (asp + 0.5), (fi + 0.5) / 4.0)).r;
}

// how blurred rank fi is (focus on the middle ranks)
float gf_blur(float fi)
{
	float f = 0.4 + 1.2 * gfFocus;
	float b = fi < 0.5 ? 0.006 : (fi < 1.5 ? 0.0016 : (fi < 2.5 ? 0.0012 : 0.018));
	return b * f;
}

// one rank's mushrooms: rgb = colour, a = cover; `light` gathers their glow at q
vec4 gf_mushrooms(float fi, vec2 q, inout vec3 light)
{
	float s = gf_scale(fi);
	float W = 0.34 * s;
	float bl = gf_blur(fi);
	float aa = 1.5 / iResolution.y + bl;
	float t = iTime;
	float breathe = 0.2 + 1.6 * gfBreath;
	vec4 res = vec4(0.0);
	float cell0 = floor(q.x / W);
	float prob = mix(0.35, 0.98, gfDensity) * (fi > 2.5 ? 0.7 : 1.0);
	for (int ci = -1; ci <= 1; ci++) {
		float c = cell0 + float(ci);
		float hc = gf_hash(vec2(c, fi * 13.0 + 1.0));
		if (hc > prob)
			continue;
		float cx = (c + 0.5 + (gf_hash(vec2(c, fi + 7.0)) - 0.5) * 0.35) * W;
		float chue = fract(c * 0.3334 + fi * 0.41 + 0.08 * gf_hash(vec2(c * 1.7, fi + 3.0)));
		// the nearest rank only frames the picture, at its sides
		float asp = iResolution.x / iResolution.y;
		if (fi > 2.5 && abs(cx / asp - 0.5) < 0.3)
			continue;
		float cy = gf_groundAt(fi, cx);
		// the cluster's reach: nothing of it (or its light) gets further than this
		if (abs(q.x - cx) > W * 1.1 || q.y > cy + s * 0.42 || q.y < cy - W * 0.8)
			continue;
		for (int k = 0; k < 3; k++) {
			float fk = float(k);
			float hk = gf_hash(vec2(c * 3.1 + fk * 17.0, fi * 5.0 + 2.0));
			if (k > 0 && hk > 0.4 + 0.6 * gfDensity)
				continue;
			float bx = cx + (k == 0 ? 0.0 : (fk == 1.0 ? -1.0 : 1.0) * (0.1 + 0.12 * hk) * W);
			float by = cy + (bx - cx) * 0.05 - 0.01 * s;
			float H = s * (k == 0 ? 0.15 + 0.1 * hk : 0.06 + 0.08 * hk);
			float R = H * (0.42 + 0.3 * gf_hash(vec2(hk, c)));
			// the caps swell and settle, each in its own time
			float sw = 1.0 + 0.035 * breathe * sin(t * 0.9 + hk * 20.0 + c);
			R *= sw;
			float lean = (gf_hash(vec2(c, fk + fi * 3.0)) - 0.5) * 0.5 + 0.06 * sin(t * 0.4 + hk * 9.0) * breathe;
			vec2 top = vec2(bx + lean * H, by + H);
			vec3 col = gf_colAt(fract(chue + fk * 0.13 * step(0.6, hk)), 0.0);
			float pulse = 0.85 + 0.25 * breathe * sin(t * (0.8 + hk) + c * 2.0 + fk);
			// light from the cap
			vec2 dl = q - (top - vec2(0.0, R * 0.1));
			float ld = length(dl);
			light += col * pulse * (R * R) / (dot(dl, dl) + R * R * 0.5) * smoothstep(W * 0.8, W * 0.05, ld);
			// quick reject outside this mushroom's box
			vec2 lo = vec2(min(bx, top.x) - R - aa * 2.0, by - aa * 2.0);
			vec2 hi = vec2(max(bx, top.x) + R + aa * 2.0, top.y + R * 0.75 + aa * 2.0);
			if (q.x < lo.x || q.x > hi.x || q.y < lo.y || q.y > hi.y)
				continue;
			// the stem, curving up to the cap
			float sy = clamp((q.y - by) / H, 0.0, 1.0);
			float scx = bx + lean * H * pow(sy, 1.6);
			float swd = R * (0.13 + 0.07 * (1.0 - sy));
			float sd = abs(q.x - scx) - swd;
			sd = max(sd, max(by - q.y, q.y - top.y));
			float sa = smoothstep(aa, -aa, sd);
			float su = (q.x - scx) / swd;
			vec3 stemCol = mix(vec3(0.75, 0.85, 0.8), col, 0.55) * (0.35 + 0.65 * sy) * (0.65 + 0.35 * sqrt(max(1.0 - su * su, 0.0)));
			stemCol += col * 0.5 * smoothstep(0.6, 1.0, sy);
			// the cap: a dome over a gilled underside that bows down toward the stem
			vec2 d = q - top;
			float u = d.x / R;
			float capTop = R * 0.62 * sqrt(max(1.0 - u * u, 0.0));
			float capBot = -R * 0.16 * (1.0 - u * u) - R * 0.02;
			float e = length(vec2(d.x / R, d.y / (R * 0.62)));
			float cd = d.y >= 0.0 ? (e - 1.0) * R * 0.5 : max(abs(d.x) - R, capBot - d.y);
			float ca = smoothstep(aa, -aa, cd);
			// lit from inside: glowing through at the rim, a hot core over the gills
			float rim = smoothstep(0.45, 1.0, e);
			vec3 capCol = col * (0.55 + 0.9 * rim) + vec3(1.0) * 0.25 * pow(rim, 3.0);
			float core = exp(-length(vec2(d.x / R, (d.y + R * 0.05) / (R * 0.4))) * 2.2);
			capCol += mix(col, vec3(1.0), 0.6) * core * 0.6;
			// pale spots on the dome
			vec2 sp = vec2(u * 3.0, d.y / R * 4.0) + hk * 10.0;
			float spot = smoothstep(0.32, 0.2, length(fract(sp) - 0.5)) * step(0.0, d.y) * step(0.5, gf_hash(floor(sp)));
			capCol = mix(capCol, vec3(0.9, 1.0, 1.0) * 1.1, spot * 0.35);
			// the gills: fine radiating lines glowing underneath
			if (d.y < 0.0) {
				float gl = abs(sin(atan(d.x, -(d.y + R * 0.35)) * 26.0));
				vec3 gillCol = mix(col, vec3(1.0, 1.0, 0.9), 0.35) * (1.3 + 0.4 * pulse);
				capCol = gillCol * (0.55 + 0.6 * smoothstep(0.2, 0.9, gl)) * (0.7 + 0.5 * (1.0 - abs(u)));
			}
			capCol *= pulse * (0.75 + 0.5 * gfGlow);
			vec3 mc = mix(stemCol * (0.6 + 0.6 * gfGlow), capCol, ca);
			float ma = max(sa, ca);
			res.rgb = mix(res.rgb, mc, ma);
			res.a = max(res.a, ma);
		}
	}
	return res;
}

// the mist colour behind and between the ranks, high (y=1) to low (y=0)
vec3 gf_mistAt(float y, float base)
{
	vec3 hi = hsv2rgb(vec3(fract(0.73 + base), 0.8, 0.3));
	vec3 lo = hsv2rgb(vec3(fract(0.6 + base), 0.7, 0.55));
	return mix(lo, hi, smoothstep(0.35, 1.0, y));
}

vec3 gf_mist(float y)
{
	return gf_mistAt(y, gf_base());
}

// threads of mycelium in the moss, pulses of light running along them
float gf_mycelium(vec2 g, float fi)
{
	// g: x across the ground, y down into it (both in rank units)
	float t = iTime;
	float speed = 0.6 + 2.4 * gfBreath;
	float lm = 0.0;
	float pl = 0.0;
	for (int k = 0; k < 2; k++) {
		float fk = float(k);
		vec2 d = fk < 0.5 ? g : vec2(g.x * 0.8 + g.y * 0.9, g.y * 1.1 - g.x * 0.3);
		float v = d.y * 1.3 + 2.2 * gf_noise(vec2(d.x * 0.6 + fk * 7.0, d.y * 0.8 + fi)) + fk * 0.37;
		float rowId = floor(v);
		float th = abs(fract(v) - 0.5) * 2.0;
		// a thread is a fine line that comes and goes along its length
		float seg = smoothstep(0.45, 0.7, gf_noise(vec2(d.x * 0.5 + rowId * 3.7, rowId + fi * 5.0 + fk * 11.0)));
		float w = 0.07 + 0.03 * fk;
		float thr = smoothstep(w, w * 0.25, 1.0 - th);
		thr *= seg;
		// pulses of light travel along each thread
		float run = fract(d.x * 0.18 - t * speed * 0.12 + gf_hash(vec2(rowId, fk + fi)) );
		float p = smoothstep(0.82 - 0.25 * gfPulse, 1.0, run) * smoothstep(1.0, 0.97, run);
		lm += thr * (0.35 + 0.15 * fk);
		pl += thr * p;
	}
	return lm * 0.8 + pl * (0.6 + 3.5 * gfPulse);
}

vec4 gf_scene(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = vec2(uv.x * asp, 1.0 - uv.y);
	float t = iTime;
	// the nearest rank whose moss fully covers this pixel: nothing behind it can show
	vec4 gys = vec4(gf_groundAt(0.0, q.x), gf_groundAt(1.0, q.x), gf_groundAt(2.0, q.x), gf_groundAt(3.0, q.x));
	float first = -1.0;
	for (int i = 0; i < 4; i++) {
		float fi = float(i);
		float gy = i == 0 ? gys.x : (i == 1 ? gys.y : (i == 2 ? gys.z : gys.w));
		if (q.y < gy - gf_blur(fi) - 0.004)
			first = fi;
	}
	// the mist behind it all, with a glow low on the horizon
	vec3 c = gf_mistAt(q.y, 0.0);
	// how much of the open mist (where the input and the moonlight show) is left uncovered
	float bg = first < 0.0 ? 1.0 : 0.0;
	if (first < 0.0) {
	float hz = exp(-abs(q.y - 0.5) * 5.0);
	c += gf_colAt(0.1, 0.0) * 0.25 * hz * (0.6 + 0.4 * gf_noise(vec2(q.x * 2.0 + t * 0.05, 1.0)));
	// tree trunks, two depths, dark against the mist with glowing rims
	for (int j = 0; j < 2; j++) {
		float fj = float(j);
		float tw = mix(0.32, 0.55, fj);
		float tc = floor(q.x / tw);
		float th = gf_hash(vec2(tc, fj + 40.0));
		float tx = (tc + 0.3 + 0.4 * th) * tw;
		float width = mix(0.025, 0.06, fj) * (0.7 + 0.6 * gf_hash(vec2(tc, fj + 41.0)));
		width *= 1.0 + 0.6 * smoothstep(0.55, 0.3, q.y);
		float bend = 0.03 * sin(q.y * 3.0 + th * 6.0);
		float dd = abs(q.x - tx - bend) - width;
		float ta = smoothstep(0.004, -0.004, dd) * step(0.4, th + 0.3) * gfTrees;
		if (ta <= 0.0)
			continue;
		vec3 bark = mix(gf_mistAt(q.y, 0.0) * 0.25, vec3(0.03, 0.03, 0.08), 0.5) * (0.8 + 0.4 * gf_noise(vec2(q.x * 80.0, q.y * 6.0)));
		// fungus shelves glowing on the trunk
		// glowing lichen in patches on the bark
		float lich = gf_noise(vec2((q.x - tx - bend) / width * 3.0 + th * 9.0, q.y * 30.0 + fj * 5.0));
		lich *= gf_noise(vec2((q.x - tx) / width * 6.0, q.y * 40.0));
		bark += gf_colAt(fract(th * 3.0), 0.0) * smoothstep(0.4, 0.62, lich) * 0.22;
		bark += gf_mistAt(q.y, 0.0) * 0.9 * smoothstep(-0.012, 0.0, dd);
		vec3 fogged = mix(bark, gf_mistAt(q.y, 0.0), (0.65 - 0.3 * fj) * (0.5 + 0.8 * gfMist));
		c = mix(c, fogged, ta);
		bg *= 1.0 - ta;
	}
	}
	// the ranks, far to near
	for (int i = 0; i < 4; i++) {
		float fi = float(i);
		float s = gf_scale(fi);
		float gy = i == 0 ? gys.x : (i == 1 ? gys.y : (i == 2 ? gys.z : gys.w));
		if (q.y > gy + s * 0.48 || fi < first)
			continue;
		vec3 light = vec3(0.0);
		vec4 m = gf_mushrooms(fi, q, light);
		light *= 0.5 + 1.0 * gfGlow;
		float bl = gf_blur(fi);
		float fog = pow(1.0 - gf_depth(fi), 1.5) * (0.15 + 0.6 * gfMist);
		vec3 mist = gf_mistAt(q.y, 0.0);
		// the moss: soft mounds, fuzzy, lit by the mushrooms
		if (q.y < gy + bl + 0.003) {
			float below = gy - q.y;
			vec2 g = vec2(q.x, below * 2.5 + fi) / s * 9.0;
			float fz = gf_noise(g * 3.0) * 0.6 + gf_noise(g * 9.0) * 0.4;
			vec3 moss = mix(vec3(0.05, 0.14, 0.18), vec3(0.12, 0.32, 0.24), fz) * (0.7 + 0.5 * smoothstep(0.08 * s, 0.0, below));
			vec3 gc = moss * 1.1 + moss * light * 9.0 + light * 0.28;
			// the moss tips glow faintly too, brighter where the light falls
			float tip = smoothstep(0.65, 0.9, gf_noise(g * 8.0 + fi * 3.0)) * 0.7;
			gc += mix(gf_colAt(0.42, 0.0), vec3(0.6, 1.0, 0.8), 0.3) * tip * (0.12 + 0.5 * luma(light)) * (0.5 + gfGlow);
			gc = mix(gc, mist * 0.8, smoothstep(0.05 * s, 0.0, below) * 0.35);
			// backlit fuzz along the top of each mound
			gc += (mist * 0.7 + light * 0.4) * smoothstep(0.01 * s + bl, 0.0, below) * (0.5 + 0.5 * fz);
			// mycelium
			if (i > 0) {
				float my = gf_mycelium(vec2(q.x / s * 6.0, below / s * 10.0), fi);
				my *= smoothstep(0.0, 0.015 * s, below) * (fi > 2.5 ? 0.5 : 1.0);
				gc += gf_colAt(fract(0.05 + fi * 0.31), 0.0) * my * (0.4 + 0.6 * gfGlow) + light * my * 0.5;
			}
			gc = mix(gc, mist, fog * 0.8);
			float ga = smoothstep(-bl - 0.0015, bl + 0.0015, below);
			c = mix(c, gc, ga);
			bg *= 1.0 - ga;
		}
		// the mushrooms, then their glow in the air
		vec3 mcol = mix(m.rgb, mist, fog * 0.6);
		c = mix(c, mcol, m.a);
		bg *= 1.0 - m.a;
		c += light * (0.05 + 0.08 * gfGlow) * (1.0 - m.a);
	}
	// low mist drifting over the ground, lit from beneath
	float wisp = gf_noise(vec2(q.x * 3.0 - t * 0.04, q.y * 9.0 + t * 0.02)) * gf_noise(vec2(q.x * 1.3 + t * 0.03, q.y * 4.0));
	c += gf_mistAt(0.0, 0.0) * wisp * smoothstep(0.55, 0.15, q.y) * 0.7 * gfMist;
	return vec4(c, bg);
}

// The scene moves slowly (breathing caps, creeping pulses), so it is worked out into a buffer a third
// at a time: each tick redoes one 16-pixel tile in three (in diagonal bands, so whole GPU groups skip
// together). It is stored at the palette's rest and turned as it is read; w is 0 until worked out,
// then 1 + how much open mist shows. Spores, moonlight and the input are laid on as it is read.
// @state gfScene 1
// @step gf_fill -> gfScene
vec4 gf_fill(vec2 uv)
{
	vec4 o = gfScene(uv);
	vec2 px = floor(uv * gfSceneSize / 16.0);
	float tick = floor(iTime * 60.0 + 0.5);
	if (o.w > 0.5 && fract((px.x + 2.0 * px.y + tick) / 3.0) > 0.2)
		return o;
	vec4 r = gf_scene(uv);
	return vec4(r.rgb, 1.0 + r.a);
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = vec2(uv.x * asp, 1.0 - uv.y);
	float t = iTime;
	vec4 sc = gfScene(uv);
	float base = gf_base();
	vec3 c = base != 0.0 ? hue_rotate(sc.rgb, base) : sc.rgb;
	float bg = max(sc.w - 1.0, 0.0);
	if (bg > 0.0) {
		// the input seen in the mist, and shafts of moonlight through the canopy
		vec4 inp = input(uv);
		c += bg * inputMix * inp.a * (inp.rgb - gf_mist(q.y));
		float ray = gf_noise(vec2((q.x - q.y * 0.35) * 6.0, t * 0.05));
		c += bg * vec3(0.35, 0.5, 0.75) * smoothstep(0.55, 0.95, ray) * smoothstep(0.3, 1.0, q.y) * 0.25;
	}

	// spores drifting up, three depths
	for (int l = 0; l < 3; l++) {
		float fl = float(l);
		float cs = mix(0.035, 0.11, fl / 2.0);
		vec2 sp = q / cs + vec2(fl * 11.0, -t * (0.15 + 0.12 * fl) / cs * 0.12);
		vec2 cell = floor(sp);
		float h = gf_hash(cell + fl * 31.0);
		if (h > 0.25 + 0.6 * gfSpores)
			continue;
		vec2 pos = vec2(0.5 + 0.25 * sin(t * (0.5 + h) + h * 30.0), 0.5 + 0.25 * cos(t * 0.4 + h * 17.0));
		float r = length(sp - cell - pos) * cs;
		float rad = mix(0.0016, 0.006, fl / 2.0) + (fl > 1.5 ? 0.005 * gfFocus : 0.0);
		float tw = 0.6 + 0.4 * sin(t * (2.0 + 3.0 * h) + h * 40.0);
		if (r > rad * 2.2)
			continue;
		vec3 scol = mix(gf_col(fract(h * 7.0)), vec3(1.0, 1.0, 0.85), 0.45);
		c += scol * tw * (smoothstep(rad, rad * 0.3, r) * 0.9 + pow(smoothstep(rad * 2.2, 0.0, r), 2.0) * 0.3) * (0.6 + 0.5 * gfGlow);
	}
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 g = gen(uv).rgb;
	// the echo is softened as it is carried, so trails melt into glow rather than ghost
	vec2 o = 1.5 / iResolution;
	vec3 tr = (prev(p + vec2(o.x, o.y)).rgb + prev(p - o).rgb) * 0.5;
	tr *= decay * (0.6 + 0.38 * gfTrails);
	if (hueShift != 0.0)
		tr = hue_rotate(tr, hueShift);
	// only light leaves trails: the echo shows where it is brighter than the scene
	vec3 c = max(g, tr * smoothstep(0.25, 0.8, luma(tr)));
	return vec4(min(c, vec3(3.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// bloom: a soft ring of samples of what glows
	vec2 px = vec2(iResolution.y / iResolution.x, 1.0) * 0.005;
	vec3 b = vec3(0.0);
	for (int k = 0; k < 4; k++) {
		float a = float(k) * 1.571 + 0.39;
		vec3 s1 = prev(uv + vec2(cos(a), sin(a)) * px * (fract(float(k) * 0.5) < 0.25 ? 1.4 : 2.2)).rgb;
		b += max(s1 - 0.35, 0.0) * 3.2;
	}
	c += b * (0.05 + 0.1 * gfBloom) * (0.6 + 0.8 * gfGlow);
	// filmic shoulder so the glow saturates rather than clips
	c = c / (1.0 + max(max(c.r, c.g), c.b) * 0.25) * 1.15;
	vec2 v = uv - 0.5;
	c *= 1.0 - 0.45 * dot(v, v) * 1.6;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
