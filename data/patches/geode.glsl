// Geode: a cracked-open crystal geode, the cut face seen straight on. A rough stony crust rims
// it; inside run concentric agate bands in vivid dyed colours, each following the bumps of the
// cavity (fine milky lines between broad bands of magenta, violet, teal and blue), then a white
// rind of tiny quartz, then the cavity itself, packed with faceted amethyst points that lean in
// toward the middle and fade deep violet down in the hollow. A light orbits slowly over the face:
// the polished agate catches a broad sheen as it passes, and the crystal facets flash and
// glitter as it sweeps across them, while here and there a point twinkles into a small
// four-pointed star. The geode turns slowly on a dark velvet cloth.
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

// the crystal points in the cavity: overlapping hexagonal points of mixed sizes, each leaning in
// toward the middle (the highest point at each spot wins); rgb = colour, a = glint
vec4 ge_crystals(vec2 p, vec3 R, vec3 L)
{
	float cs = 0.028 + 0.035 * crystalSize;
	vec2 g = p / cs;
	// a 4x4 block of cells round the nearest corner: big leaning points reach past their neighbours
	vec2 cell = floor(g - 0.5);
	// depth into the cavity: 0 at the wall, 1 in the middle
	float rn = R.z / max(R.y, 1e-3);
	float deep = clamp(1.0 - rn, 0.0, 1.0);
	// the cavity's mean radius (the crystals' lean must not follow the pixel's own angle)
	float rMean = geodeSize * 0.95 * (0.42 + 0.22 * cavity);
	float bestH = -9.0;
	vec2 inward = vec2(1.0, 0.0);
	vec2 side = vec2(0.0, 1.0);
	float stars = 0.0;
	float secH = -9.0;
	vec2 bv = vec2(0.0);
	float bs = 1.0;
	float bk = 0.0;
	for (int j = -1; j <= 2; j++) {
		for (int i = -1; i <= 2; i++) {
			vec2 c = cell + vec2(float(i), float(j));
			vec2 hh = ge_hash2(c);
			float k = ge_hash(c + 5.0);
			float sz = 0.55 + 0.4 * k;
			vec2 o = c + 0.15 + 0.7 * hh;
			vec2 v = g - o;
			// crystal frame: along its lean toward the middle (stretched, so it points) and across
			vec2 inw = -normalize(o + vec2(1e-3, 0.0));
			vec2 sd = vec2(-inw.y, inw.x);
			float dc = clamp(1.0 - length(o) * cs / rMean, 0.0, 1.0);
			vec2 w = vec2(dot(v, inw), dot(v, sd));
			w.x = w.x * (0.72 + 0.23 * dc) + 0.25 * (1.0 - dc) * sz;
			w = rot(w, (k - 0.5) * 0.6);
			float hx = max(abs(w.y), max(abs(0.5 * w.y + 0.866 * w.x), abs(-0.5 * w.y + 0.866 * w.x)));
			float H = sz - hx;
			// a few tips twinkle, each in its own rhythm: a four-pointed star at the tip
			float tph = iTime * (0.4 + 0.8 * k) + k * 37.0;
			float tw = ge_hash(vec2(floor(tph), k * 91.0));
			float en = sin(fract(tph) * 3.14159);
			if (tw > 0.9 - 0.12 * sparkle) {
				vec2 tv = g - (o - inw * 0.25 * (1.0 - dc) * sz / (0.72 + 0.23 * dc));
				vec2 av = abs(rot(tv, 0.3));
				float st = exp(-dot(tv, tv) * 80.0) * 2.0
					+ exp(-av.y * 40.0 - av.x * 3.5) + exp(-av.x * 40.0 - av.y * 3.5);
				stars += st * en * en;
			}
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
	}
	// which of the six faces: its outward direction in the crystal frame, back to the picture
	float ang = atan(bv.y, bv.x);
	float fa = (floor(ang / 1.0472) + 0.5) * 1.0472;
	vec2 fdw = rot(vec2(cos(fa), sin(fa)), -(bk - 0.5) * 0.6);
	vec2 fd = inward * fdw.x + side * fdw.y;
	vec3 n = normalize(vec3(fd * (0.45 + 1.0 * fract(bk * 7.3) + 0.4 * (1.0 - deep)), 1.0));
	float diff = max(dot(n, L), 0.0);
	vec3 H = normalize(L + vec3(0.0, 0.0, 1.0));
	float nh = max(dot(n, H), 0.0);
	float spec = pow(nh, 50.0);
	// amethyst: pale at the tip, deep at the base and down in the hollow
	float tipness = clamp(bestH / bs, 0.0, 1.0);
	float ch = fract(crystalHue + 0.05 * (bk - 0.5) + (geoPalette - 0.5) * 0.1);
	vec3 base = hsv2rgb(vec3(ch, 0.95, 0.46));
	vec3 pale = hsv2rgb(vec3(fract(ch + 0.03), 0.35, 1.0));
	vec3 col = mix(base, pale, pow(tipness, 2.5) * 0.6);
	// each face its own flat shade, as cut glass
	col *= 0.3 + 1.4 * diff * diff + 0.4 * tipness;
	// light carried inside the quartz: a violet glow that rises toward the tip
	col += hsv2rgb(vec3(fract(ch - 0.02), 0.8, 1.0)) * 0.35 * tipness * tipness;
	col += pale * spec * 1.4;
	// the ridge between two faces catches a thin line of light
	float ridge = abs(fract(ang / 1.0472) - 0.5);
	col += pale * smoothstep(0.42, 0.5, ridge) * length(bv) * diff * 0.6;
	// crevices where crystals meet, and the dark gaps at their feet
	col *= 0.3 + 0.7 * smoothstep(0.0, 0.12, bestH - secH * 0.98);
	col = mix(base * 0.35, col, smoothstep(-0.1, 0.3, bestH));
	// down in the hollow it is darker and deeper in colour
	col *= 1.0 - 0.5 * smoothstep(0.35, 1.0, deep);
	// glints: a face flashes as it mirrors the light into the eye; a few points twinkle
	float flash = pow(nh, 300.0) * (0.4 + 0.6 * bk);
	col += pale * flash * 0.3;
	float glint = (flash * 0.3 + stars * 1.5) * (0.3 + 1.4 * sparkle);
	return vec4(col, glint);
}

// the whole cut face at p (geode space), the glint in w
vec4 ge_face(vec2 p, vec3 L, vec2 uv)
{
	vec3 R = ge_radii(p);
	float rn = R.z / R.x;
	float ph = geoPalette - 0.5;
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
		float sh = smoothstep(0.0, 0.08, R.z - R.x * 1.0 - 0.02);
		cloth *= 0.45 + 0.55 * sh;
		cloth *= 0.85 + 0.15 * noise(p * 300.0);
		return vec4(cloth, 0.0);
	}
	float crustIn = R.x * 0.93;
	if (R.z > crustIn) {
		// the rough crust: bumpy grey-brown stone, darker toward the edge
		float bump = noise(p * 60.0) * 0.6 + noise(p * 160.0) * 0.4;
		vec3 c = mix(vec3(0.32, 0.25, 0.22), vec3(0.6, 0.52, 0.45), bump);
		c *= 0.55 + 0.45 * smoothstep(R.x, crustIn, R.z);
		c *= 0.75 + 0.5 * max(dot(normalize(vec3(-p * 2.0, 1.0)), L), 0.0);
		return vec4(c, 0.0);
	}
	float rind = R.y * (1.07 + 0.03 * cavity);
	if (R.z > rind) {
		// agate: bands following the cavity's outline
		float t = (R.z - rind) / max(crustIn - rind, 1e-3);
		float a = atan(p.y, p.x);
		float w = 0.04 * noise(vec2(cos(a), sin(a)) * 6.0 + R.z * 20.0);
		float nb = 5.0 + 10.0 * bandFine;
		// uneven band widths: the band count is warped along the way
		float tt = t + w;
		float b = tt * nb + 1.6 * noise(vec2(tt * 4.0, 2.0)) + 0.8 * noise(vec2(tt * 11.0, 7.0));
		float id = floor(b);
		float f = fract(b);
		vec3 c = ge_bandCol(id);
		// within a band the dye shades from one edge to the other
		c *= 0.7 + 0.45 * f;
		// fine growth lines: a few pale, a few dark
		float fl = abs(fract(b * 4.0) - 0.5);
		float k = ge_hash(vec2(id, 2.0));
		c = mix(c, vec3(0.95, 0.9, 1.0), smoothstep(0.38, 0.5, fl) * 0.3 * step(0.5, k));
		c *= 1.0 - smoothstep(0.38, 0.5, fl) * 0.25 * step(k, 0.5);
		// the edge between two bands: a milky line
		c = mix(c, vec3(0.97, 0.94, 1.0), smoothstep(0.1, 0.0, min(f, 1.0 - f)) * 0.55);
		// light comes through the thin inner bands more than the thick outer ones
		c *= 1.15 - 0.35 * t;
		c *= 0.92 + 0.12 * noise(p * 70.0);
		// the outermost bands turn to grey-blue chalcedony against the crust
		c = mix(c, vec3(0.5, 0.56, 0.72), smoothstep(0.88, 1.0, t) * 0.7);
		c = mix(c, vec3(1.0, 0.97, 0.94), sheen * sweep * sheenAmt * 1.1);
		return vec4(c, 0.0);
	}
	if (R.z > R.y) {
		// the white rind of tiny quartz crystals: druzy glitter
		float tw = ge_hash(floor(p * 500.0) + floor(iTime * 8.0));
		vec3 c = vec3(0.9, 0.88, 0.95) * (0.65 + 0.35 * noise(p * 400.0));
		c *= 0.7 + 0.5 * max(dot(normalize(vec3(p * 3.0, 1.0)), L), 0.0);
		float g = step(0.975 - 0.03 * sparkle, tw) * (0.3 + 0.8 * sparkle) * (0.3 + sweep);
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
