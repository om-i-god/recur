// Geode: a cracked-open crystal geode, the cut face seen straight on. A rind of rough, grainy
// stone rims it, polished flat on the face; inside run agate bands in vivid dyed colours that
// follow the bumps of the cavity, swelling and pinching as they go round, translucent and clouded,
// with fine wavy growth lines all through and a thread of sparkling druzy quartz at the inner
// edge; then a white rind of tiny quartz, then the cavity itself: clusters of sharp amethyst
// points of every size, leaning in toward the middle, deep violet at their feet and paling to
// lavender at their tips, glowing where light passes through them, with dark gaps between the
// clusters. A light orbits slowly over the face: the polished stone and agate catch a sheen as it
// passes, the crystal faces and ridges flash, fractures inside the points light up, and here and
// there a point twinkles into a small four-pointed star. The geode turns slowly on velvet.
// The feedback buffer holds a glow: the brightest flashes and stars bloom softly into it and
// linger a moment after they fade.
// Core controls: Zoom / Rotate push and twist the glow, Decay sets how long it lingers, Hue Shift
// turns the agate's dyes, Input Mix shows the input in the cavity, behind the crystals.
// Macros: 1 light orbit speed, 2 sparkle, 3 crystal size, 4 palette, 5 band fineness, 6 turn
// speed, 7 star glow, 8 cavity size.

// @group Geode
uniform float orbit = 0.5; // @range 0 1 @macro 1 @label "Light Orbit Speed"
uniform float sparkle = 0.5; // @range 0 1 @macro 2 @label "Sparkle"
uniform float crystalSize = 0.5; // @range 0 1 @macro 3 @label "Crystal Size"
uniform float geoPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float bandFine = 0.5; // @range 0 1 @macro 5 @label "Band Fineness"
uniform float turn = 0.5; // @range 0 1 @macro 6 @label "Turn Speed"
uniform float starGlow = 0.5; // @range 0 1 @macro 7 @label "Star Glow"
uniform float cavity = 0.5; // @range 0 1 @macro 8 @label "Cavity Size"
// @group Stone
uniform float geodeSize = 0.52; // @range 0.3 0.6 @step 0.01 @label "Geode Size"
uniform float crystalHue = 0.78; // @range 0 1 @step 0.01 @label "Crystal Colour"
uniform float sheenAmt = 0.6; // @range 0 1 @step 0.05 @label "Polish Sheen"
uniform float clothHue = 0.6; // @range 0 1 @step 0.01 @label "Cloth Colour"

float ge_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// value noise on the arithmetic hash: cheaper than the prelude's, used for the fine grain
float ge_noise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = ge_hash(i);
	float b = ge_hash(i + vec2(1.0, 0.0));
	float c = ge_hash(i + vec2(0.0, 1.0));
	float d = ge_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

vec2 ge_hash2(vec2 p)
{
	return vec2(ge_hash(p), ge_hash(p + 17.31));
}

// a smooth closed wobble round the rim (period 2 pi in a)
float ge_wob(float a, float seed, float k)
{
	vec2 q = vec2(cos(a), sin(a)) * k + seed;
	return noise(q) * 0.65 + noise(q * 2.3 + 5.0) * 0.35;
}

// the light, orbiting over the face
vec3 ge_light()
{
	float a = iTime * (0.08 + 0.5 * orbit);
	return normalize(vec3(cos(a) * 0.75, sin(a) * 0.75, 0.65));
}

// p in geode space: x = outer radius at this angle, y = cavity radius, z = |p|
vec3 ge_radii(vec2 p)
{
	float a = atan(p.y, p.x);
	float ro = geodeSize * (0.84 + 0.22 * ge_wob(a, 1.7, 1.6));
	float ri = ro * (0.42 + 0.22 * cavity) * (0.82 + 0.36 * ge_wob(a, 9.3, 2.2));
	return vec3(ro, ri, length(p));
}

vec3 ge_bandCol(float id)
{
	float ph = geoPalette - 0.5;
	float k = ge_hash(vec2(id, 3.7));
	float k2 = ge_hash(vec2(id, 9.1));
	// dyed agate: the dye walks round a family of hues band to band
	float h = fract(0.84 + ph * 0.6 + 0.16 * sin(id * 0.7 + 1.0) + 0.05 * k + iHuePhase);
	float v = k2 < 0.2 ? 0.3 : 0.65 + 0.35 * k;
	return hsv2rgb(vec3(h, 0.85 + 0.15 * k2, v));
}

// one crystal point (the one grown from cell c) against the pixel at g: it may become the highest
// point here (best) or the second highest (sec), and it may add its twinkling star
// the crystal grown from cell c: xy = where it stands (in cells), z = its size, w = its seed
vec4 ge_cellCalc(vec2 c)
{
	vec2 hh = ge_hash2(c);
	float k = ge_hash(c + 5.0);
	vec2 o = c + 0.15 + 0.7 * hh;
	// clusters: big points where the cluster field is high, stubs in the gaps
	float cl = smoothstep(0.3, 0.6, noise(o * 0.3 + 4.0));
	float sz = (0.75 + 0.75 * k * k * k) * (0.5 + 0.5 * cl);
	return vec4(o, sz, k);
}

// every cell's crystal, worked out once per tick: texel (x, y) is cell (x - 24, y - 24)
// @state geCells 48x48 full
// @step ge_cellStep -> geCells
vec4 ge_cellStep(vec2 uv)
{
	return ge_cellCalc(floor(uv * geCellsSize) - 24.0);
}

void ge_cell(vec2 c, vec2 g, float cs, float rMean, inout float bestH, inout float secH, inout vec2 bv,
	inout float bs, inout float bk, inout vec2 inward, inout vec2 side, inout float stars)
{
	vec4 cd = max(abs(c.x), abs(c.y)) < 23.5 ? geCellsAt(c + 24.0) : ge_cellCalc(c);
	vec2 o = cd.xy;
	float sz = cd.z;
	float k = cd.w;
	vec2 v = g - o;
	float dc = clamp(1.0 - length(o) * cs / rMean, 0.0, 1.0);
	float lean = 1.0 - dc;
	float sz0 = sz;
	// a few tips twinkle, each in its own rhythm: a four-pointed star at the tip
	float tph = iTime * (0.4 + 0.8 * k) + k * 37.0;
	float tw = ge_hash(vec2(floor(tph), k * 91.0));
	bool twinkle = tw > 0.92 - 0.12 * sparkle;
	// the highest this point could stand here (its hexagon is at least 0.866 of its radius wide,
	// squeezed to 0.65 at most): if that cannot beat the second highest so far, nor come within the
	// crease width (0.1) of the highest, it changes nothing that is drawn
	float bound = sz0 - 0.563 * max(length(v) - 0.4 * lean * sz0, 0.0);
	float skip = max(secH, bestH - 0.1);
	if (bound <= skip && !twinkle)
		return;
	vec2 inw = -normalize(o + vec2(1e-3, 0.0));
	if (twinkle && sz > 0.5) {
		float en = sin(fract(tph) * 3.14159);
		vec2 tv = g - (o + inw * 0.4 * lean * sz);
		vec2 av = abs(rot(tv, 0.3));
		float st = exp(-dot(tv, tv) * 80.0) * 2.0
			+ exp(-av.y * 40.0 - av.x * 3.5) + exp(-av.x * 40.0 - av.y * 3.5);
		stars += st * en * en;
	}
	if (bound <= skip)
		return;
	// crystal frame: along its lean toward the middle (stretched, so it points) and across;
	// the tip sits toward the middle: short steep faces in front, long ones back to the wall
	vec2 sd = vec2(-inw.y, inw.x);
	vec2 w = vec2(dot(v, inw), dot(v, sd));
	w.x -= 0.4 * lean * sz;
	w.x *= w.x > 0.0 ? 1.0 + 0.9 * lean : 1.0 - 0.35 * lean;
	// turned a little (|angle| <= 0.25: the series is exact to 1e-4)
	float ra = (k - 0.5) * 0.5;
	float ra2 = ra * ra;
	float rs = ra * (1.0 - ra2 / 6.0);
	float rc = 1.0 - ra2 * 0.5 + ra2 * ra2 / 24.0;
	w = vec2(rc * w.x - rs * w.y, rs * w.x + rc * w.y);
	float hx = max(abs(w.y), max(abs(0.5 * w.y + 0.866 * w.x), abs(-0.5 * w.y + 0.866 * w.x)));
	float H = sz - hx;
	if (H > bestH) {
		secH = bestH;
		bestH = H;
		bv = w;
		bs = sz;
		bk = k;
		inward = inw;
		side = sd;
	} else if (H > secH) {
		secH = H;
	}
}

// the crystal points in the cavity: overlapping hexagonal points of mixed sizes, gathered in
// clusters, each leaning in toward the middle (the highest point at each spot wins);
// rgb = colour, a = glint
vec4 ge_crystals(vec2 p, vec3 R, vec3 L)
{
	float cs = 0.03 + 0.035 * crystalSize;
	vec2 g = p / cs;
	vec2 cell = floor(g);
	float rn = R.z / max(R.y, 1e-3);
	float deep = clamp(1.0 - rn, 0.0, 1.0);
	// the cavity's mean radius (a crystal's lean must not follow the pixel's own angle)
	float rMean = geodeSize * 0.95 * (0.42 + 0.22 * cavity);
	float bestH = -9.0;
	float secH = -9.0;
	vec2 inward = vec2(1.0, 0.0);
	vec2 side = vec2(0.0, 1.0);
	vec2 bv = vec2(0.0, 0.0);
	float bs = 1.0;
	float bk = 0.0;
	float stars = 0.0;
	// a 5x5 block of cells (the big leaning points reach past their neighbours): the nearest
	// 3x3 first, so the outer ring can mostly be skipped
	ge_cell(cell, g, cs, rMean, bestH, secH, bv, bs, bk, inward, side, stars);
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			if (i != 0 || j != 0)
				ge_cell(cell + vec2(float(i), float(j)), g, cs, rMean, bestH, secH, bv, bs, bk, inward, side, stars);
		}
	}
	for (int j = -2; j <= 2; j++) {
		for (int i = -2; i <= 2; i++) {
			if (abs(i) == 2 || abs(j) == 2)
				ge_cell(cell + vec2(float(i), float(j)), g, cs, rMean, bestH, secH, bv, bs, bk, inward, side, stars);
		}
	}
	float ch = fract(crystalHue + 0.04 * (bk - 0.5) + (geoPalette - 0.5) * 0.1);
	vec3 deepCol = hsv2rgb(vec3(fract(ch + 0.02), 1.0, 0.16));
	if (bestH <= 0.0) {
		// the gaps between clusters: deep shadow with a dusting of tiny crystals
		float dz = ge_noise(p * 900.0);
		return vec4(deepCol * (0.5 + 0.8 * dz), 0.0);
	}
	// which of the six faces: its outward direction in the crystal frame, back to the picture
	float ang = atan(bv.y, bv.x);
	float fa = (floor(ang / 1.0472) + 0.5) * 1.0472;
	vec2 fdw = rot(vec2(cos(fa), sin(fa)), -(bk - 0.5) * 0.5);
	vec2 fd = inward * fdw.x + side * fdw.y;
	float slope = 0.7 + 0.9 * fract(bk * 7.3) + 0.5 * (1.0 - deep);
	vec3 n = normalize(vec3(fd * slope, 1.0));
	vec3 Hv = normalize(L + vec3(0.0, 0.0, 1.0));
	float diff = max(dot(n, L), 0.0);
	float nh = max(dot(n, Hv), 0.0);
	// amethyst: deep violet at the base, rich purple, pale lavender at the tip
	float tipness = clamp(bestH / bs, 0.0, 1.0);
	vec3 mid = hsv2rgb(vec3(ch, 0.85, 0.85));
	vec3 pale = hsv2rgb(vec3(fract(ch + 0.04), 0.25, 1.0));
	vec3 body = mix(deepCol, mid, smoothstep(0.0, 0.55, tipness));
	body = mix(body, pale, smoothstep(0.62, 1.0, tipness) * 0.9);
	// light passing through: faces turned from the light still glow from inside
	float through = max(dot(-fd, L.xy), 0.0);
	vec3 col = body * (0.25 + 1.1 * diff) + mid * through * 0.35 * tipness;
	// the sharp ridges between faces catch a thin line of light
	float ridge = abs(fract(ang / 1.0472) - 0.5) * 1.0472 * length(bv);
	col += pale * smoothstep(0.03, 0.0, abs(ridge - 0.5236 * length(bv))) * 0.35 * diff * tipness;
	col += pale * pow(nh, 40.0) * 0.9;
	// internal glints: a fracture inside each point lights up as the light comes round
	vec2 fo = (ge_hash2(vec2(bk * 53.0, 1.0)) - 0.5) * bs * 0.8;
	float fl = pow(max(cos(atan(L.y, L.x) - bk * 6.283), 0.0), 12.0);
	col += pale * exp(-dot(bv - fo, bv - fo) * 400.0) * fl * 1.5;
	// where two points meet: a dark crease
	col *= 0.35 + 0.65 * smoothstep(0.0, 0.1, bestH - max(secH, 0.0));
	// the feet sink into shadow
	col = mix(deepCol, col, smoothstep(0.0, 0.1, bestH));
	// down in the hollow it is darker and deeper in colour
	col *= 1.0 - 0.45 * smoothstep(0.4, 1.0, deep);
	float flash = pow(nh, 300.0) * (0.4 + 0.6 * bk);
	col += pale * flash * 0.3;
	float glint = (flash * 0.3 + stars * 1.5) * (0.3 + 1.4 * sparkle);
	return vec4(col, glint);
}

// the whole cut face at p (geode space), the glint in w
vec4 ge_face(vec2 p, vec3 L, vec2 uv)
{
	float ph = geoPalette - 0.5;
	float r = length(p);
	// out on the cloth, clear of the geode and its shadow: skip the outline
	float a = atan(p.y, p.x);
	float ro = r > geodeSize * 1.06 + 0.1 ? 0.0 : geodeSize * (0.84 + 0.22 * ge_wob(a, 1.7, 1.6));
	// the cavity's outline is only needed inside the stone
	float ri = r > ro * 0.9 ? 0.0 : ro * (0.42 + 0.22 * cavity) * (0.82 + 0.36 * ge_wob(a, 9.3, 2.2));
	vec3 R = vec3(ro, ri, r);
	vec3 V = vec3(0.0, 0.0, 1.0);
	vec3 H = normalize(L + V);
	// the polished face: a broad sheen where it mirrors the light
	float sheen = pow(max(dot(vec3(0.0, 0.0, 1.0), H), 0.0), 8.0);
	float lp = length(p - L.xy * 0.45);
	float sweep = exp(-lp * lp * 9.0);
	if (R.z > R.x) {
		// the velvet cloth, with the geode's soft shadow
		vec3 cloth = hsv2rgb(vec3(fract(clothHue + ph * 0.2), 0.8, 0.26));
		vec2 lq = p - L.xy * 0.75;
		cloth *= 0.6 + 0.5 * exp(-dot(p, p) * 2.0) + 1.4 * exp(-dot(lq, lq) * 3.0);
		float sh = ro > 0.0 ? smoothstep(0.0, 0.08, R.z - R.x * 1.0 - 0.02) : 1.0;
		cloth *= 0.45 + 0.55 * sh;
		cloth *= 0.85 + 0.15 * ge_noise(p * 300.0);
		return vec4(cloth, 0.0);
	}
	float crustIn = R.x * 0.9;
	if (R.z > crustIn) {
		// the cut stone rind: grainy grey-brown rock, pitted, polished flat on the face
		float n1 = noise(p * 40.0);
		float n2 = ge_noise(p * 110.0);
		float n3 = ge_noise(p * 300.0);
		float grain = n1 * 0.5 + n2 * 0.3 + n3 * 0.2;
		vec3 c = mix(vec3(0.08, 0.065, 0.055), vec3(0.34, 0.28, 0.23), grain);
		c = mix(c, vec3(0.45, 0.42, 0.44), smoothstep(0.55, 0.75, noise(p * 18.0 + 7.0)) * 0.6);
		// dark and light grains, and pits
		c *= 1.0 - 0.35 * step(0.9, ge_hash(floor(p * 420.0)));
		c += 0.1 * step(0.96, ge_hash(floor(p * 380.0) + 3.0));
		// rough relief: the grains catch the orbiting light
		float rx = ge_noise(p * 110.0 + vec2(0.4, 0.0)) - n2;
		float ry = ge_noise(p * 110.0 + vec2(0.0, 0.4)) - n2;
		c *= 0.75 + 0.6 * max(dot(normalize(vec3(-rx, -ry, 0.35)), L), 0.0);
		c *= 1.0 - 0.6 * smoothstep(0.7, 0.85, noise(p * 70.0 + 2.0));
		// the broken outer edge falls away into shadow; a thin lip catches the light inside it
		float e = (R.x - R.z) / (R.x - crustIn);
		c *= 0.35 + 0.65 * smoothstep(0.0, 0.35, e + 0.15 * (n2 - 0.5));
		c += vec3(0.9, 0.85, 0.8) * smoothstep(0.08, 0.0, abs(e - 0.12)) * 0.2 * max(dot(normalize(vec3(p, 0.3)), L), 0.0);
		// the cut face is polished: the sweeping light glazes it
		c = mix(c, vec3(1.0, 0.97, 0.94), sheen * sweep * sheenAmt * 0.6);
		return vec4(c, 0.0);
	}
	float rind = R.y * (1.06 + 0.03 * cavity);
	if (R.z > rind) {
		// agate: bands following the cavity's outline, swelling and pinching as they go round
		float t = (R.z - rind) / max(crustIn - rind, 1e-3);
		vec2 ca = p / max(r, 1e-5);
		float w = 0.05 * noise(ca * 5.0 + R.z * 14.0) + 0.02 * noise(ca * 17.0 + R.z * 40.0);
		float nb = 5.0 + 10.0 * bandFine;
		float tt = t + w;
		float b = tt * nb + 2.2 * noise(vec2(tt * 3.5, 1.0) + ca * 1.6) + 1.0 * noise(vec2(tt * 10.0, 7.0) + ca * 3.0);
		float id = floor(b);
		float f = fract(b);
		vec3 c = ge_bandCol(id);
		// translucent stone: each band clouds into the next, a little milky
		c = mix(c, ge_bandCol(id + 1.0), smoothstep(0.55, 1.0, f) * 0.45);
		float cloud = noise(p * 26.0 + ca * 3.0);
		c = mix(c, vec3(0.92, 0.9, 1.0) * luma(c) * 1.6, smoothstep(0.55, 0.9, cloud) * 0.25);
		c *= 0.75 + 0.35 * f;
		// fine wavy growth banding all through
		float fb = tt * nb * 7.0 + 2.0 * noise(ca * 9.0 + tt * 25.0) + 0.6 * ge_noise(p * 90.0);
		float fine = 0.5 + 0.5 * sin(fb * 6.283);
		c *= 0.72 + 0.4 * fine;
		// the edge between two bands: a soft milky line
		c = mix(c, vec3(0.97, 0.94, 1.0), smoothstep(0.05, 0.0, min(f, 1.0 - f)) * 0.3);
		// light comes through the thin inner bands more than the thick outer ones
		c *= 1.2 - 0.4 * t;
		// the outermost bands turn to grey-blue chalcedony against the rind
		c = mix(c, vec3(0.5, 0.56, 0.72) * (0.85 + 0.3 * fine), smoothstep(0.86, 1.0, t) * 0.7);
		// the druzy line: a thread of sparkling quartz where the bands meet the crystals
		float dz = smoothstep(0.06, 0.0, t);
		float tw = ge_hash(floor(p * 520.0) + floor(iTime * 7.0));
		c = mix(c, vec3(0.95, 0.93, 1.0), dz * 0.6);
		float gl = step(0.93 - 0.05 * sparkle, tw) * dz * (0.5 + 1.2 * sparkle);
		c = mix(c, vec3(1.0, 0.97, 0.94), sheen * sweep * sheenAmt * 1.1);
		return vec4(c, gl);
	}
	if (R.z > R.y) {
		// the white rind of tiny quartz crystals: druzy glitter
		float tw = ge_hash(floor(p * 500.0) + floor(iTime * 8.0));
		vec3 c = vec3(0.9, 0.88, 0.97) * (0.55 + 0.45 * ge_noise(p * 400.0));
		c *= 0.7 + 0.5 * max(dot(normalize(vec3(p * 3.0, 1.0)), L), 0.0);
		float g = step(0.95 - 0.04 * sparkle, tw) * (0.4 + 1.0 * sparkle) * (0.4 + sweep);
		return vec4(c, g);
	}
	vec4 cr = ge_crystals(p, R, L);
	vec4 inp = input(uv);
	cr.rgb = mix(cr.rgb, inp.rgb, inputMix * inp.a * 0.6 * smoothstep(0.3, 1.0, 1.0 - R.z / R.y));
	return cr;
}

vec2 ge_space(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	p.x *= 0.82;
	return rot(p, iTime * (0.01 + 0.08 * turn));
}

vec4 generate(vec2 uv)
{
	vec3 L = ge_light();
	vec3 Lr = L;
	Lr.xy = rot(L.xy, iTime * (0.01 + 0.08 * turn));
	vec4 c = ge_face(ge_space(uv), Lr, uv);
	// glints ride in gen as brightness far above the picture's own (stored compressed)
	vec3 pale = hsv2rgb(vec3(fract(crystalHue + 0.03), 0.3, 1.0));
	vec3 o = c.rgb + pale * c.w * 4.0;
	return vec4(o / (1.0 + o), 1.0);
}

// the glow: the brightest flashes and stars bloom softly and linger
vec4 feedback(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	float f60 = iDelta * 60.0;
	vec3 c = prev(p + px * vec2(2.0, 2.0)).rgb + prev(p - px * vec2(2.0, 2.0)).rgb
		+ prev(p + px * vec2(2.0, -2.0)).rgb + prev(p - px * vec2(2.0, -2.0)).rgb;
	c *= 0.25 * pow(decay * 0.86, f60);
	vec3 g = gen(uv).rgb;
	g = g / max(1.0 - g, vec3(0.004));
	c += max(g - vec3(1.4), vec3(0.0)) * 0.1 * (0.3 + 1.4 * starGlow) * f60;
	return vec4(min(c, vec3(6.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 g = gen(uv).rgb;
	vec3 c = g / max(1.0 - g, vec3(0.004));
	// the glow
	c += prev(uv).rgb;
	c = c * (2.51 * c + 0.03) / (c * (2.43 * c + 0.59) + 0.14);
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.4 * dot(q, q);
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(clamp(c, 0.0, 1.0), 1.0);
}
