// Coral: a sunlit coral reef, framed like a reef photograph. Corals crowd the floor in three ranks
// that rise toward the sides of the frame and open in the middle onto blue water: brain corals
// with meandering grooves, branching corals with pale growing tips, lacy sea fans and swaying
// anemones, all in vivid colour, lit from above with rippling caustic light. Small schools of
// fish flit through the open water in formation, turning together; shafts of sunlight slant down
// from the bright surface and the water fades through turquoise into deep blue toward the
// distance, where the far reef melts into the blue. Everything sways in the surge.
// The reef sways slowly, so it is worked out into two buffers (the far ranks, the near rank) a third
// at a time; Generate draws the water, shafts and fish and lays the moving caustics over the reef as
// it reads it. The feedback keeps a faint, soft echo of the light, so glints and shafts shimmer, and
// the output grades it with a soft bloom.
// Core controls: Zoom / Rotate pull and turn the light's echo, Decay sets how long it lingers,
// Hue Shift turns the coral palette, Input Mix shows the input on the water's surface above.
// Macros: 1 surge (how the reef sways), 2 fish, 3 coral (density), 4 palette, 5 sun shafts,
// 6 depth (how fast the water fades to blue), 7 caustics, 8 growth (how far the corals reach).

// @group Reef
uniform float crSurge = 0.5; // @range 0 1 @macro 1 @label "Surge"
uniform float crFish = 0.5; // @range 0 1 @macro 2 @label "Fish"
uniform float crDensity = 0.5; // @range 0 1 @macro 3 @label "Coral"
uniform float crPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float crShafts = 0.5; // @range 0 1 @macro 5 @label "Sun Shafts"
uniform float crDepth = 0.5; // @range 0 1 @macro 6 @label "Depth"
uniform float crCaustics = 0.5; // @range 0 1 @macro 7 @label "Caustics"
uniform float crGrowth = 0.5; // @range 0 1 @macro 8 @label "Growth"
// @group Look
uniform float crEcho = 0.4; // @range 0 1 @step 0.05 @label "Light Echo"
uniform float crBloom = 0.5; // @range 0 1 @step 0.05 @label "Bloom"
uniform float crSchools = 3.0; // @range 0 3 @step 1 @int @label "Schools"

float cr_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float cr_noise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = cr_hash(i);
	float b = cr_hash(i + vec2(1.0, 0.0));
	float c = cr_hash(i + vec2(0.0, 1.0));
	float d = cr_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// a vivid reef colour (Palette and Hue Shift turn the whole reef)
vec3 cr_colAt(float h, float sat, float base)
{
	// reef hues: coral pink, orange, sunny yellow, violet, magenta, lime
	float k = floor(fract(h) * 6.0);
	float hue = k < 1.0 ? 0.97 : (k < 2.0 ? 0.06 : (k < 3.0 ? 0.13 : (k < 4.0 ? 0.77 : (k < 5.0 ? 0.88 : 0.25))));
	return hsv2rgb(vec3(fract(hue + base), sat, 1.0));
}

// the palette's turn (Palette and Hue Shift)
float cr_base()
{
	return (crPalette - 0.5) * 0.6 + iHuePhase;
}

vec3 cr_col(float h, float sat)
{
	return cr_colAt(h, sat, cr_base());
}

// the water colour at height y (0 floor .. 1 surface) and distance (0 near .. 1 far)
vec3 cr_water(float y, float far)
{
	float dk = 1.25 - 0.6 * crDepth;
	vec3 deep = vec3(0.01, 0.1, 0.34) * dk;
	vec3 mid = vec3(0.0, 0.36, 0.7) * dk;
	vec3 top = vec3(0.2, 0.8, 0.92) * min(dk, 1.0);
	vec3 c = mix(deep, mid, smoothstep(0.0, 0.55, y));
	c = mix(c, top, smoothstep(0.55, 1.0, y));
	return mix(c, mix(mid, deep, 0.4), far * 0.3);
}

// rippling light from the surface, as a 0..1 web
float cr_caustic(vec2 p)
{
	float t = iTime * 0.7;
	vec2 a = p + vec2(sin(p.y * 1.3 + t), cos(p.x * 1.1 - t * 0.8)) * 0.6;
	float v = sin(a.x * 2.3 + t) + sin(a.y * 2.7 - t * 1.2) + sin((a.x + a.y) * 1.7 + t * 0.6);
	return pow(1.0 - abs(v) / 3.0, 6.0);
}

float cr_scale(float fi)
{
	return mix(0.5, 1.6, fi / 2.0);
}

// the reef floor for rank fi: higher toward the sides of the frame
float cr_floor(float fi, float x)
{
	float asp = iResolution.x / iResolution.y;
	float s = cr_scale(fi);
	float side = abs(x / asp - 0.5) * 2.0;
	float base = mix(0.4, 0.02, fi / 2.0);
	return base + 0.14 * s * side * side + 0.015 * s * (sin(x * 3.0 / s + fi * 5.0) + sin(x * 7.3 / s - fi * 2.0) * 0.5);
}

float cr_seg(vec2 p, vec2 a, vec2 b)
{
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * h);
}

// brain coral: a dome carved with meandering grooves
vec4 cr_brain(vec2 p, float hue, float aa, float seed)
{
	float e = length(vec2(p.x, p.y / 0.72));
	float a = smoothstep(1.0 + aa, 1.0 - aa, e) * smoothstep(-0.12, -0.05, p.y);
	if (a <= 0.0)
		return vec4(0.0);
	float nz = sqrt(max(1.0 - e * e, 0.0));
	vec3 nrm = normalize(vec3(p.x, p.y / 0.72, nz + 0.2));
	float diff = max(dot(nrm, normalize(vec3(-0.35, 0.85, 0.45))), 0.0);
	vec2 w = p * 4.0 + vec2(cr_noise(p * 3.0 + seed), cr_noise(p * 3.0 - seed)) * 1.6;
	float n = cr_noise(w + seed * 17.0) * 0.75 + cr_noise(w * 2.3 + seed * 9.0) * 0.25;
	float g = abs(fract(n * 9.0) - 0.5) * 2.0;
	float ridge = smoothstep(0.1, 0.7, g);
	vec3 c = cr_colAt(hue, 0.6, 0.0);
	vec3 col = mix(c * 0.25, mix(c, vec3(1.0), 0.15), ridge) * (0.3 + 0.9 * diff);
	col += mix(c, vec3(1.0), 0.6) * 0.3 * smoothstep(0.75, 1.0, g) * pow(diff, 3.0);
	return vec4(col, a);
}

// branching coral (staghorn): a short trunk forking into many thin, irregular arms with pale tips
vec4 cr_branch(vec2 p, float hue, float aa, float seed, float sway)
{
	float t = iTime;
	float d = 10.0;
	float tipness = 0.0;
	float wid = 0.04;
	float ga = 0.6 + 0.5 * crGrowth;
	vec2 b0 = vec2(0.0, -0.1);
	vec2 b1 = vec2(0.03 * sin(t * 0.7 + seed * 6.0) * sway, 0.18);
	float d0 = cr_seg(p, b0, b1) - 0.055;
	if (d0 < d) {
		d = d0;
		wid = 0.055;
	}
	for (int i = 0; i < 4; i++) {
		float fi = float(i);
		float hr = cr_hash(vec2(seed, fi));
		float ang = (fi - 1.5) * 0.48 + (hr - 0.5) * 0.35 + 0.07 * sway * sin(t * 0.8 + seed * 5.0 + fi);
		float len = (0.3 + 0.2 * cr_hash(vec2(fi, seed + 2.0))) * ga;
		vec2 mid = b1 + vec2(sin(ang), cos(ang)) * len * 0.5 + vec2(0.04 * (hr - 0.5), 0.0);
		vec2 e1 = b1 + vec2(sin(ang * 1.2), cos(ang * 1.2)) * len;
		float d1 = min(cr_seg(p, b1, mid), cr_seg(p, mid, e1)) - 0.04;
		if (d1 < d) {
			d = d1;
			wid = 0.04;
			tipness = 0.2;
		}
		for (int j = 0; j < 2; j++) {
			float fj = float(j);
			float a2 = ang * 1.2 + (fj - 0.5) * (0.5 + 0.4 * cr_hash(vec2(fi, seed + fj))) + 0.1 * sway * sin(t * 1.1 + seed * 3.0 + fi * 2.0 + fj);
			float l2 = (0.16 + 0.16 * cr_hash(vec2(fi + fj * 3.0, seed + 5.0))) * ga;
			vec2 e2 = e1 + vec2(sin(a2), cos(a2)) * l2;
			vec2 ba = e2 - e1;
			float h = clamp(dot(p - e1, ba) / dot(ba, ba), 0.0, 1.0);
			float w2 = mix(0.034, 0.022, h);
			float d2 = length(p - e1 - ba * h) - w2;
			if (d2 < d) {
				d = d2;
				wid = w2;
				tipness = 0.4 + 0.6 * h;
			}
		}
	}
	float a = smoothstep(aa, -aa, d);
	if (a <= 0.0)
		return vec4(0.0);
	float across = clamp(-d / wid, 0.0, 1.0);
	float sh = sqrt(across);
	vec3 c = cr_colAt(hue, 0.55, 0.0);
	vec3 col = c * (0.3 + 0.75 * sh) * (0.55 + 0.45 * smoothstep(-0.1, 0.5, p.y));
	col = mix(col, mix(c, vec3(1.0), 0.7) * (0.8 + 0.5 * sh), smoothstep(0.8, 1.0, tipness));
	// corallites: little cups all along each arm
	col *= 0.8 + 0.25 * smoothstep(0.4, 0.7, cr_noise(p * 70.0));
	return vec4(col, a);
}

// table coral: a wide flat plate on a short stalk, sunlit on top and shaded beneath
vec4 cr_table(vec2 p, float hue, float aa, float seed, float sway)
{
	vec3 c = cr_colAt(hue, 0.5, 0.0);
	float py = 0.42 + 0.02 * sway * sin(iTime * 0.6 + seed * 4.0);
	float wdt = 0.75 * (0.85 + 0.3 * crGrowth);
	// the plate: a thin lens, its top surface tilted toward us
	float u = p.x / wdt;
	float th = 0.16 * sqrt(max(1.0 - u * u, 0.0)) + 0.03;
	float topY = py + th * 0.6 * (1.0 - u * u);
	float botY = py - th * 0.5;
	float pd = max(abs(p.x) - wdt, max(p.y - topY, botY - p.y));
	float pa = smoothstep(aa, -aa, pd);
	// the stalk
	float sd = max(abs(p.x + 0.03 * p.y) - 0.07 - 0.04 * (0.4 - p.y), max(-0.1 - p.y, p.y - py));
	float sa = smoothstep(aa, -aa, sd);
	vec3 stalk = c * 0.3;
	float onTop = smoothstep(py - 0.01, py + 0.02, p.y);
	vec3 plate = mix(c * 0.22, c * (0.75 + 0.35 * abs(sin(u * 40.0 + cr_noise(p * 8.0) * 4.0))), onTop);
	plate += mix(c, vec3(1.0), 0.6) * 0.3 * smoothstep(0.85, 1.0, abs(u)) * onTop;
	vec3 col = mix(stalk, plate, pa);
	return vec4(col, max(pa, sa));
}

// sea fan: a flat lacy net on a few thick veins, bending in the surge
vec4 cr_fan(vec2 p, float hue, float aa, float seed, float sway)
{
	float t = iTime;
	p.x -= sway * 0.12 * p.y * p.y * sin(t * 0.6 + seed * 7.0);
	float r = length(p);
	float ang = atan(p.x, max(p.y, 0.001));
	float edge = 1.05 * (0.82 + 0.18 * cr_noise(vec2(ang * 3.0, seed * 9.0)));
	float m = smoothstep(edge + aa, edge - aa, r) * smoothstep(1.15 + aa, 1.15 - aa, abs(ang) * 1.25) * step(0.0, p.y + 0.05);
	if (m <= 0.0)
		return vec4(0.0);
	float wob = cr_noise(p * 5.0 + seed * 3.0) * 1.5;
	float px = aa * 0.6 + 0.01;
	// a net of fine radial and crossing threads
	// the net stays fine however big the fan is drawn
	float nf = clamp(0.45 / aa, 18.0, 90.0);
	// a reticulated net: the ridges of two noise fields, finer toward the rim
	vec2 np = vec2(ang * 1.6, r) * nf * 0.18 + seed * 5.0;
	float lw = 0.035 + px * nf * 0.05;
	float l1 = smoothstep(lw, lw * 0.3, abs(cr_noise(np) - 0.5));
	float l2 = smoothstep(lw, lw * 0.3, abs(cr_noise(np * 1.7 + 9.0) - 0.5));
	l1 = max(l1, 0.8 * smoothstep(px * nf * 0.5 + 0.1, 0.0, abs(sin(ang * nf * 0.5 + wob))));
	float veins = smoothstep(0.02 + aa, 0.0, abs(fract(ang * 1.3 + 0.5 + 0.1 * wob) - 0.5) / 1.3 * r - 0.004);
	float lace = max(max(l1, l2) * 0.85, veins);
	// far fans read as a soft solid
	lace = mix(lace, 0.4 + 0.4 * lace, smoothstep(0.01, 0.04, aa));
	vec3 c = cr_colAt(hue, 0.8, 0.0);
	vec3 col = c * (0.55 + 0.5 * smoothstep(edge, 0.2, r)) + c * veins * 0.3;
	col += mix(c, vec3(1.0), 0.5) * 0.3 * smoothstep(edge - 0.1, edge, r);
	return vec4(col, m * max(lace, 0.25 * smoothstep(edge, edge - 0.08, r) * 0.0 + lace));
}

// anemone: a dome of fat tentacles swaying together, tips glowing pale
vec4 cr_anemone(vec2 p, float hue, float aa, float seed, float sway)
{
	float t = iTime;
	vec3 c = cr_colAt(hue, 0.7, 0.0);
	if (p.y < -0.1 || p.y > 1.0 || abs(p.x) > 1.1)
		return vec4(0.0);
	// the crown's dark heart behind the tentacles
	float crown = length(vec2(p.x / 0.45, (p.y - 0.02) / 0.32));
	vec4 res = vec4(c * 0.22, smoothstep(1.0, 0.85, crown) * smoothstep(-0.1, -0.02, p.y));
	for (int l = 0; l < 3; l++) {
		float fl = float(l);
		float h = max(p.y + 0.06, 0.0);
		float wave = sway * 0.12 * sin(t * 1.3 + h * 3.0 + seed * 6.0 + fl * 0.9) * h * 1.5;
		float spread = 0.3 + 0.4 * h + 1.6 * h * h;
		float N = 7.0 + fl * 2.0;
		float u = (p.x - wave) / spread + fl * 0.37 / N;
		float id = floor(u * N + 0.5);
		float f = u * N - id;
		float un = id / N;
		if (abs(un) > 0.55)
			continue;
		// longest in the middle: the crown is a dome
		float len = (0.25 + 0.35 * sqrt(max(1.0 - un * un * 3.3, 0.0)) + 0.08 * cr_hash(vec2(id + fl * 20.0, seed))) * (0.75 + 0.5 * crGrowth) * (1.0 - fl * 0.1);
		float w = 0.38 * (1.0 - 0.3 * h / len);
		float body = smoothstep(w + aa * N, w - aa * N, abs(f)) * step(h, len);
		float bulb = smoothstep(0.5 + aa * N, 0.42 - aa * N, length(vec2(f, (h - len) * N * 0.5)));
		float m = max(body, bulb);
		float tip = smoothstep(len - 0.12, len + 0.02, h);
		float across = sqrt(max(1.0 - f * f / 0.25, 0.0));
		float dark = 0.45 + 0.3 * fl;
		vec3 tc = c * (0.3 + 0.7 * across) * dark * (0.55 + 0.6 * h / len);
		tc = mix(tc, mix(c, vec3(1.0), 0.55) * (0.6 + 0.7 * across), tip);
		res.rgb = mix(res.rgb, tc, m);
		res.a = max(res.a, m);
	}
	return res;
}

// the reef bank: a pile of rounded coral heads, each with its own colour and surface (brain grooves,
// polyp-dotted, or ridged cups), the dark rock showing in the crevices between them
vec4 cr_bank(float fi, vec2 q, float top)
{
	float s = cr_scale(fi);
	float bestY = 1e5;
	vec4 best = vec4(0.0);
	float bestR = 1.0;
	float bestA = 0.0;
	vec2 bestC = vec2(0.0);
	// two sizes of heads: big boulders and smaller ones packed between
	for (int l = 0; l < 2; l++) {
		float fl = float(l);
		// the far ranks are only the smaller heads
		if (fl < 0.5 && fi < 1.5)
			continue;
		float G = (fl < 0.5 ? 0.24 : 0.1) * s;
		vec2 g = q / G;
		vec2 cell0 = floor(g);
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				vec2 cell = cell0 + vec2(float(i), float(j));
				float h1 = cr_hash(cell + fi * 31.0 + fl * 50.0);
				float h2 = fract(h1 * 13.71 + 0.3);
				if (fl < 0.5 && h1 > 0.7)
					continue;
				vec2 ctr = (cell + 0.5 + (vec2(h1, h2) - 0.5) * 0.8) * G;
				float R = G * (0.45 + 0.4 * fract(h1 * 7.37 + 0.6));
				// heads only grow under the bank's top line
				if (ctr.y + R * 0.3 > cr_floor(fi, ctr.x) + 0.035 * s)
					continue;
				vec2 d = (q - ctr) / R;
				d.y /= 0.75;
				// lumpy outlines, flattened where they sit
				float rr = 1.0 + 0.12 * sin(d.x * 4.0 + h1 * 20.0) + 0.08 * sin(d.y * 6.0 + d.x * 5.0 + h2 * 9.0);
				d /= rr;
				float e = dot(d, d);
				if (e > 1.0)
					continue;
				if (ctr.y < bestY) {
					bestY = ctr.y;
					best = vec4(d, h1, h2);
					bestR = R;
					bestC = cell + fl * 100.0;
					bestA = smoothstep(1.0, 1.0 - 3.0 / (R * iResolution.y) - 0.03, sqrt(e));
				}
			}
		}
	}
	float below = top - q.y;
	vec3 rock = vec3(0.12, 0.1, 0.16) * (0.6 + 0.6 * cr_noise(q * 80.0 / s));
	if (bestA <= 0.0)
		return vec4(rock, step(q.y, top));
	vec2 d = best.xy;
	float nz = sqrt(max(1.0 - dot(d, d), 0.0));
	vec3 nrm = normalize(vec3(d, nz + 0.15));
	float diff = clamp(dot(nrm, normalize(vec3(-0.35, 0.8, 0.5))), 0.0, 1.0);
	float typ = best.z;
	// most heads are earthy, some burst with colour
	vec3 vivid = cr_colAt(fract(best.w * 3.7 + fi * 0.2), 0.65, 0.0);
	vec3 earthy = mix(vec3(0.55, 0.42, 0.3), vec3(0.45, 0.48, 0.3), fract(best.w * 7.0));
	vec3 c = mix(earthy, vivid, step(0.3, fract(best.w * 5.3)) * 0.85 + 0.15);
	float tex = 1.0;
	vec2 tp = d * (bestR / (0.025 * s)) + bestC * 3.1;
	if (typ < 0.33) {
		// brain grooves
		float n = cr_noise(tp * 1.3 + vec2(cr_noise(tp), 0.0));
		tex = 0.45 + 0.55 * smoothstep(0.1, 0.6, abs(fract(n * 6.0) - 0.5) * 2.0);
	} else if (typ < 0.66) {
		// polyps in a dotted mesh
		vec2 pc = fract(tp * 4.0 + vec2(cr_noise(tp * 2.0), 0.0)) - 0.5;
		tex = 0.75 + 0.3 * smoothstep(0.35, 0.1, length(pc)) - 0.15 * cr_noise(tp * 3.0);
	} else {
		// ridged cups
		tex = 0.55 + 0.45 * abs(sin(length(tp) * 9.0 + cr_noise(tp * 2.0) * 3.0));
	}
	vec3 col = c * tex * (0.25 + 0.95 * diff);
	col += mix(c, vec3(1.0), 0.6) * 0.25 * pow(diff, 6.0);
	// crevices: heads darken toward their rim
	col *= 0.72 + 0.28 * smoothstep(0.0, 0.45, nz);
	col *= 0.55 + 0.45 * smoothstep(0.35 * s, 0.0, below);
	return vec4(mix(rock, col, bestA), max(bestA, step(q.y, top)));
}

// the top of rank fi's reef bank: lumpy, piled higher toward the frame's sides
float cr_top(float fi, float x)
{
	float s = cr_scale(fi);
	float asp = iResolution.x / iResolution.y;
	float side = abs(x / asp - 0.5) * 2.0;
	float n = cr_noise(vec2(x * 9.0 / s + fi * 3.0, fi * 7.0));
	return cr_floor(fi, x) + s * (0.005 + 0.015 * n * (0.5 + side));
}

// one rank of reef: rgb, a. Back pieces (fans, branches) first, then mid, then the small front ones.
vec4 cr_rank(float fi, vec2 q)
{
	float s = cr_scale(fi);
	float W = 0.3 * s;
	float asp = iResolution.x / iResolution.y;
	float aa = (1.5 / iResolution.y) + (fi < 0.5 ? 0.002 : 0.0);
	float sway = 0.3 + 1.4 * crSurge;
	vec4 res = vec4(0.0);
	float cell0 = floor(q.x / W);
	float prob = mix(0.5, 1.0, crDensity);
	for (int k = 0; k < 3; k++) {
		float fk = float(k);
		for (int ci = -1; ci <= 1; ci++) {
			float c = cell0 + float(ci);
			float h = cr_hash(vec2(c * 1.3 + fk * 7.0, fi * 11.0 + 3.0));
			float side = abs((c + 0.5) * W / asp - 0.5) * 2.0;
			// the reef frames open water: fewer and smaller pieces in the middle
			if (h > prob * (0.75 + 0.5 * side))
				continue;
			float cx = (c + 0.5 + (cr_hash(vec2(c, fi + fk * 5.0)) - 0.5) * 0.6) * W;
			float sz = s * (k == 0 ? 0.26 : (k == 1 ? 0.16 : 0.1)) * (0.65 + 0.5 * cr_hash(vec2(c, fk + fi * 2.0)))
				   * (0.6 + 0.7 * side * side) * (0.8 + 0.4 * crGrowth);
			sz = min(sz, 0.3 * s);
			float by = cr_floor(fi, cx);
			vec2 p = (q - vec2(cx, by)) / sz;
			// a piece reaches at most 1.2 sizes sideways: inside the cells we look at
			if (p.y < -0.2 || p.y > 1.4 || abs(p.x) > 1.2)
				continue;
			float typ = cr_hash(vec2(c * 2.9, fi + fk * 13.0 + 1.0));
			float hue = cr_hash(vec2(c * 0.7 + fk, fi * 3.0 + 9.0));
			float paa = aa / sz;
			float seed = c + fi * 7.0 + fk * 3.0;
			vec4 r;
			if (k == 0)
				r = (typ < 0.45 && fi < 1.5) ? cr_fan(p, hue, paa, seed, sway) : cr_branch(p, hue, paa, seed, sway);
			else if (k == 1)
				r = typ < 0.55 ? cr_branch(p * 1.1, hue, paa, seed, sway) : cr_anemone(p, hue, paa, seed, sway);
			else
				r = typ < 0.6 ? cr_brain(p, hue, paa, seed) : cr_anemone(p * 1.2, hue, paa, seed, sway);
			res.rgb = mix(res.rgb, r.rgb, r.a);
			res.a = max(res.a, r.a);
		}
	}
	return res;
}

vec4 cr_fish(vec2 q, float asp)
{
	float t = iTime;
	vec4 res = vec4(0.0);
	for (int k = 0; k < 3; k++) {
		float fk = float(k);
		if (fk >= crSchools)
			break;
		// the school's path: wide smooth loops through the open water
		float w = 0.11 + 0.04 * fk;
		float ph = fk * 2.1 + 0.7;
		vec2 C = vec2(asp * (0.5 + 0.42 * sin(t * w + ph)), 0.5 + 0.1 * fk + 0.08 * sin(t * w * 2.3 + ph * 1.7));
		vec2 V = vec2(asp * 0.42 * w * cos(t * w + ph), 0.08 * w * 2.3 * cos(t * w * 2.3 + ph * 1.7));
		float sc = mix(0.016, 0.028, fk / 2.0);
		if (length(q - C) > sc * 14.0)
			continue;
		vec2 dir = normalize(V + vec2(0.0001, 0.0));
		float flip = dir.x < 0.0 ? -1.0 : 1.0;
		vec2 dd = vec2(dir.x * flip, dir.y);
		vec3 fc = cr_col(0.33 + fk * 0.5, 0.85);
		vec3 stripe = fk < 0.5 ? vec3(0.05, 0.2, 0.9) : (fk < 1.5 ? vec3(1.0, 0.95, 0.9) : vec3(0.1, 0.1, 0.25));
		for (int i = 0; i < 9; i++) {
			float fi = float(i);
			if (fi > 3.0 + 6.0 * crFish)
				continue;
			float h1 = cr_hash(vec2(fi, fk * 7.0 + 1.0));
			float h2 = cr_hash(vec2(fi * 3.0, fk + 4.0));
			// a loose formation that breathes
			vec2 off = vec2((h1 - 0.5) * 8.0, (h2 - 0.5) * 4.5) * sc;
			off += vec2(sin(t * 1.3 + fi * 2.0), cos(t * 1.7 + fi * 3.0)) * sc * 0.8;
			off.x -= abs(off.y) * 0.6;
			vec2 pos = C + vec2(off.x * dd.x * flip - off.y * dd.y * flip, off.x * dd.y + off.y * dd.x);
			vec2 fp = q - pos;
			fp.x *= flip;
			fp = vec2(fp.x * dd.x + fp.y * dd.y, -fp.x * dd.y + fp.y * dd.x) / sc;
			if (abs(fp.x) > 1.6 || abs(fp.y) > 0.8)
				continue;
			// body, tail that beats, a stripe, an eye
			float wag = 0.18 * sin(t * 12.0 + fi * 1.7);
			float be = length(vec2(fp.x / 1.0, fp.y / 0.42));
			float body = smoothstep(1.06, 0.94, be);
			vec2 tp = fp - vec2(-1.05, wag * 0.6);
			float tail = smoothstep(0.04, -0.04, max(-tp.x - 0.45, abs(tp.y) - (0.1 + 0.6 * clamp(-tp.x, 0.0, 0.45)))) * step(tp.x, 0.05);
			float a = max(body, tail);
			if (a <= 0.0)
				continue;
			vec3 col = fc * (0.55 + 0.6 * smoothstep(-0.4, 0.35, fp.y));
			col = mix(col, stripe, smoothstep(0.1, 0.03, abs(fp.x - 0.15 - 0.2 * fp.y)) * body * 0.9);
			col = mix(col, fc * 0.7, tail * (1.0 - body));
			col = mix(col, vec3(0.02), smoothstep(0.1, 0.06, length(fp - vec2(0.62, 0.08))));
			col += vec3(1.0) * 0.35 * smoothstep(0.2, 0.42, fp.y) * body;
			res.rgb = mix(res.rgb, col, a);
			res.a = max(res.a, a);
		}
	}
	return res;
}

// The reef moves only slowly (the surge), so it is worked out into buffers half at a time: each
// tick redoes one tile in three (in diagonal bands), and the caustics, shafts and palette are laid
// on as it is read. Back = the far and middle ranks (with how much of the water's blue covers them),
// front = the near rank; fish swim between. Colours are stored at the palette's rest; w is 0 until
// worked out, then 1 + cover in 31 steps + how much of the water's blue covers it (fraction).
// @state crBack 1
// @state crFront 1
// @step cr_fill_back -> crBack
// @step cr_fill_front -> crFront
vec4 cr_layers(vec2 uv, float i0, float i1, inout float fogOut)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = vec2(uv.x * asp, 1.0 - uv.y);
	float fade = 0.4 + 0.9 * crDepth;
	vec3 tops = vec3(cr_top(0.0, q.x), cr_top(1.0, q.x), cr_top(2.0, q.x));
	float first = -1.0;
	for (int i = 0; i < 3; i++) {
		if (q.y < (i == 0 ? tops.x : (i == 1 ? tops.y : tops.z)) - 0.01)
			first = float(i);
	}
	vec3 pre = vec3(0.0);
	float a = 0.0;
	float fog = 0.0;
	if (first > i1)
		return vec4(0.0);
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		if (fi < i0 || fi > i1 || fi < first)
			continue;
		float s = cr_scale(fi);
		float top = i == 0 ? tops.x : (i == 1 ? tops.y : tops.z);
		if (q.y > top + s * 0.4)
			continue;
		float far = 1.0 - fi / 2.0;
		float rf = clamp(far * 0.7 * fade, 0.0, 0.92);
		// the water drinks the reds with distance
		vec3 absorb = mix(vec3(1.0), vec3(0.6, 0.9, 1.15), far * 0.6 + 0.15);
		if (q.y < top + 0.09 * s) {
			vec4 bk = cr_bank(fi, q, top);
			if (fi > 1.5) {
				// sand showing through in the open middle of the near rank
				float below = top - q.y;
				float sandM = smoothstep(0.45, 0.25, abs(q.x / asp - 0.5) * 2.0 + 0.3 * cr_noise(q * 6.0)) * step(q.y, top);
				vec3 sand = vec3(0.9, 0.82, 0.62) * (0.55 + 0.25 * cr_noise(q * 90.0)) * (0.6 + 0.5 * smoothstep(0.2, 0.0, below));
				bk.rgb = mix(bk.rgb, hue_rotate(sand, -cr_base()), sandM);
			}
			bk.rgb *= absorb;
			pre = pre * (1.0 - bk.a) + bk.rgb * bk.a;
			fog = mix(fog, rf, bk.a);
			a = a + bk.a * (1.0 - a);
		}
		vec4 r = cr_rank(fi, q);
		if (r.a > 0.0) {
			pre = pre * (1.0 - r.a) + r.rgb * absorb * r.a;
			fog = mix(fog, rf, r.a);
			a = a + r.a * (1.0 - a);
		}
	}
	fogOut = fog;
	return vec4(pre / max(a, 0.0001), a);
}

// 1 when this texel is redone this tick (or has never been worked out)
float cr_due(vec2 uv, vec4 old)
{
	// in 16-pixel tiles, so whole GPU groups skip together
	vec2 px = floor(uv * crBackSize / 16.0);
	float tick = floor(iTime * 60.0 + 0.5);
	return (old.w < 0.25 || fract((px.x + 2.0 * px.y + tick) / 3.0) < 0.2) ? 1.0 : 0.0;
}

vec4 cr_pack(vec4 r, float fog)
{
	return vec4(r.rgb, 1.0 + floor(r.a * 31.0 + 0.5) + min(fog, 0.95));
}

vec4 cr_fill_back(vec2 uv)
{
	vec4 o = crBack(uv);
	if (cr_due(uv, o) < 0.5)
		return o;
	float fog = 0.0;
	vec4 r = cr_layers(uv, 0.0, 1.0, fog);
	return cr_pack(r, fog);
}

vec4 cr_fill_front(vec2 uv)
{
	vec4 o = crFront(uv);
	if (cr_due(uv, o) < 0.5)
		return o;
	float fog = 0.0;
	vec4 r = cr_layers(uv, 2.0, 2.0, fog);
	return cr_pack(r, fog);
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = vec2(uv.x * asp, 1.0 - uv.y);
	float t = iTime;
	float fade = 0.4 + 0.9 * crDepth;
	// the open water, bright toward the surface
	vec3 c = cr_water(q.y, 1.0);
	// the surface itself, rippling, with the sun's glare (and the input seen through it)
	float surf = smoothstep(0.86, 1.0, q.y);
	vec2 sp = q * vec2(6.0, 18.0) + vec2(t * 0.3, 0.0);
	float rip = surf > 0.0 ? cr_caustic(sp) : 0.0;
	vec4 inp = input(uv);
	vec3 sky = mix(vec3(0.7, 0.95, 1.0), inp.rgb, inputMix * inp.a);
	c = mix(c, sky, surf * (0.35 + 0.4 * rip));
	vec2 sunP = vec2(asp * 0.62, 1.05);
	float sd = length(q - sunP);
	c += vec3(1.0, 0.98, 0.85) * exp(-sd * 4.0) * 0.6;
	// shafts of sunlight fanning down from the sun
	vec2 rd = q - sunP;
	float ra = atan(rd.x, -rd.y);
	float shaft = cr_noise(vec2(ra * 9.0, t * 0.15)) * cr_noise(vec2(ra * 23.0 - t * 0.1, 3.0));
	float sh = smoothstep(0.12, 0.6, shaft) * (0.3 + 1.2 * crShafts) * smoothstep(1.6, 0.2, sd) * smoothstep(0.0, 0.6, q.y + 0.2);
	vec3 shaftCol = vec3(0.6, 0.95, 1.0) * sh * 0.45;
	c += shaftCol;
	// marine snow
	vec2 ms = q * 40.0 + vec2(t * 0.3, t * 0.5);
	vec2 mc = floor(ms);
	float mh = cr_hash(mc);
	c += vec3(0.8, 0.95, 1.0) * smoothstep(0.18, 0.0, length(fract(ms) - 0.5 - (mh - 0.5) * 0.5)) * step(0.85, mh) * 0.35;
	// the reef (worked out in its buffers), lit by the moving caustics and shafts as it is read
	float base = cr_base();
	vec4 bk = crBack(uv);
	float ba = floor(max(bk.w - 1.0, 0.0)) / 31.0;
	vec4 fr = crFront(uv);
	float fa = floor(max(fr.w - 1.0, 0.0)) / 31.0;
	float cl = (ba > 0.0 || fa > 0.0) ? cr_caustic(q * 9.0 + vec2(0.0, q.y * 6.0)) * (0.25 + 1.0 * crCaustics) : 0.0;
	if (base != 0.0) {
		bk.rgb = hue_rotate(bk.rgb, base);
		fr.rgb = hue_rotate(fr.rgb, base);
	}
	if (ba > 0.0) {
		vec3 col = bk.rgb * (1.0 + cl * 0.6) + shaftCol * 0.4;
		col = mix(col, cr_water(q.y, 0.75), fract(max(bk.w - 1.0, 0.0)));
		c = mix(c, col, ba);
	}
	if (fa < 1.0) {
		vec4 f = cr_fish(q, asp);
		c = mix(c, mix(f.rgb, cr_water(q.y, 0.3), 0.15), f.a);
	}
	if (fa > 0.0) {
		vec3 col = fr.rgb * (1.0 + cl * 0.7) + shaftCol * 0.4;
		c = mix(c, col, fa);
	}
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 g = gen(uv).rgb;
	// the echo is softened as it is carried, so trails melt into glow rather than ghost
	vec2 o = 1.5 / iResolution;
	vec3 tr = (prev(p + vec2(o.x, o.y)).rgb + prev(p + vec2(-o.x, o.y)).rgb + prev(p + vec2(o.x, -o.y)).rgb + prev(p - o).rgb) * 0.25;
	tr *= decay * (0.55 + 0.4 * crEcho);
	if (hueShift != 0.0)
		tr = hue_rotate(tr, hueShift);
	// only the light echoes: where the old frame was brighter than this one
	vec3 c = max(g, tr * smoothstep(0.55, 1.1, luma(tr)));
	return vec4(min(c, vec3(3.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	vec2 px = vec2(iResolution.y / iResolution.x, 1.0) * 0.005;
	vec3 b = vec3(0.0);
	for (int k = 0; k < 6; k++) {
		float a = float(k) * 1.047 + 0.3;
		b += max(prev(uv + vec2(cos(a), sin(a)) * px).rgb - 0.6, 0.0);
	}
	c += b * (0.05 + 0.12 * crBloom);
	c = c / (1.0 + max(max(c.r, c.g), c.b) * 0.2) * 1.12;
	vec2 v = uv - 0.5;
	c *= 1.0 - 0.35 * dot(v, v) * 1.6;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
