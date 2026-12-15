// Paper Layers: a cut-paper diorama landscape, photographed in its box. Eight sheets of hand-cut
// coloured paper stand one behind another: a graded sky card with a layered paper sun (or moon) and
// puffy cut clouds, two ranges of scissor-cut mountains, rolling hills, a ridge of pines, a meadow of
// round trees and a fringe of grass blades in front. Every sheet has its own colour in a bold
// gradient from the pale glowing sky to the deep foreground, a visible fibre texture, a lit cut edge
// and a soft drop shadow falling on the sheets behind it, so the scene reads as real paper with real
// depth. The sheets slide past each other in parallax, the near ones faster, as if the camera were
// tracking along the box.
// The picture is drawn fresh each frame (a per-column table of each sheet's cut, a paper-texture tile and the
// sheet colours are refreshed per tick so pixels skip sheets they cannot be on); the feedback only adds a dreamy afterimage when Decay is
// raised above its rest (0.97): then Zoom / Rotate drift that afterimage. Hue Shift turns every
// sheet's colour over time, Input Mix prints the input on the sky card.
// Macros: 1 drift speed, 2 relief (how far apart the sheets stand: shadow depth), 3 mountain height,
// 4 palette, 5 forest density, 6 time of day (noon to sunset to night), 7 paper texture, 8 sway.

// sheet bounds per screen column, refreshed every tick (lets pixels skip sheets they cannot be on)
// @state tops 1024x2 full
// @step bounds -> tops
// a tile of paper texture (0.25 x 0.25 sheet units, wrapping), made once
// @state pulp 256x256 wrap
// @step makePulp -> pulp
// each sheet's colour (texels 0-7) and the sky's top (8), worked out once a tick
// @state pal 9x1
// @step paint -> pal

// @group Diorama
uniform float driftSpeed = 0.5; // @range 0 1 @macro 1 @label "Drift Speed"
uniform float relief = 0.5; // @range 0 1 @macro 2 @label "Relief (Shadow Depth)"
uniform float peakHeight = 0.5; // @range 0 1 @macro 3 @label "Mountain Height"
uniform float paperPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float forest = 0.5; // @range 0 1 @macro 5 @label "Forest Density"
uniform float timeOfDay = 0.5; // @range 0 1 @macro 6 @label "Time of Day"
uniform float fibre = 0.5; // @range 0 1 @macro 7 @label "Paper Texture"
uniform float sway = 0.5; // @range 0 1 @macro 8 @label "Sway"
// @group Look
uniform float sunX = 0.68; // @range 0 1 @step 0.01 @label "Sun Position"
uniform float sunY = 0.3; // @range 0.1 0.5 @step 0.01 @label "Sun Height"
uniform float clouds = 1.0; // @range 0 1 @step 0.05 @label "Clouds"
uniform float rim = 0.5; // @range 0 1 @step 0.05 @label "Cut Edge Light"

// arithmetic value noise (cheaper than the prelude's sin hash, which this runs per pixel)
float pl_hash2(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float pl_noise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = pl_hash2(i), b = pl_hash2(i + vec2(1.0, 0.0));
	float c = pl_hash2(i + vec2(0.0, 1.0)), d = pl_hash2(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float pl_h1(float x)
{
	// arithmetic hash (no sin: this runs dozens of times a pixel)
	x = fract(x * 0.1031 + 0.37);
	x *= x + 33.33;
	x *= x + x;
	return fract(x);
}

// scissor cuts: straight segments between random points
float pl_lin(float x)
{
	float i = floor(x);
	return mix(pl_h1(i), pl_h1(i + 1.0), fract(x));
}

// rounded cuts
float pl_smooth(float x)
{
	float i = floor(x);
	float f = fract(x);
	return mix(pl_h1(i), pl_h1(i + 1.0), f * f * (3.0 - 2.0 * f));
}

// how far sheet i has slid (the near sheets faster: parallax)
float pl_scroll(float i)
{
	float t = iTime * (0.004 + 0.05 * driftSpeed);
	return t * (0.25 + 0.3 * i) + i * 7.31;
}

// a range of scissor-cut peaks: straight slopes up to random summits (cell width w)
float pl_peaks(float X, float w, float hMin, float hMax, float slope, float seed)
{
	float c0 = floor(X / w);
	float h = 0.0;
	for (int k = -1; k <= 1; k++) {
		float c = c0 + float(k);
		float cx = (c + 0.25 + 0.5 * pl_h1(c + seed)) * w;
		float H = mix(hMin, hMax, pl_h1(c * 1.7 + seed * 3.0));
		h = max(h, H - abs(X - cx) * slope * (0.8 + 0.4 * pl_h1(c + seed + 0.5)));
	}
	return h;
}

// the far range's height at X: tall peaks with craggy shoulders
float pl_far(float X)
{
	float hk = 0.5 + peakHeight;
	float h = max(pl_peaks(X, 0.32, 0.08, 0.22, 1.25, 1.0), pl_peaks(X + 0.07, 0.15, 0.03, 0.12, 1.4, 5.0));
	return h * hk + 0.014 * pl_lin(X * 14.0) + 0.006 * pl_lin(X * 37.0);
}

// how far inside sheet i a point is (screen units, > 0 inside); sheet coordinate X, screen y (down)
float pl_in(float i, float X, float y)
{
	// above the highest a sheet's cut can reach: clearly outside (cheap)
	float yMin = i < 1.5 ? 0.12 : (i < 2.5 ? 0.3 : (i < 3.5 ? 0.49 : (i < 4.5 ? 0.39 : (i < 5.5 ? 0.6 : 0.75))));
	if (y < yMin - 0.04)
		return -1.0;
	float hk = 0.5 + peakHeight;
	float wob = 0.0018 * (pl_smooth(X * 70.0 + i * 13.7) - 0.5); // the hand's wobble along the cut
	y -= sway * 0.006 * sin(iTime * 0.5 + i * 1.3) + wob; // sheets bob a little
	if (i < 1.5)
		return (y - (0.47 - pl_far(X))) * 0.75;
	if (i < 2.5) {
		float h = max(pl_peaks(X, 0.45, 0.05, 0.14, 0.75, 7.0), pl_peaks(X + 0.13, 0.19, 0.03, 0.09, 0.9, 3.0)) * hk + 0.01 * pl_lin(X * 11.0);
		return (y - (0.53 - h)) * 0.8;
	}
	if (i < 3.5) {
		// rolling hills
		return y - (0.6 - 0.07 * pl_smooth(X * 1.4) - 0.03 * pl_smooth(X * 3.7 + 2.0));
	}
	if (i < 4.5) {
		// a ridge of pines: three serrated tiers and a stub of trunk each
		float ridge = 0.665 - 0.04 * pl_smooth(X * 1.1 + 5.0);
		float d = y - ridge;
		// well under the ridge no tree reaches: the hill alone
		if (d > 0.01)
			return d;
		float w = mix(0.06, 0.024, forest);
		float c0 = floor(X / w);
		for (int k = -1; k <= 1; k++) {
			float c = c0 + float(k);
			if (pl_h1(c * 3.7 + 1.0) > 0.5 + 0.5 * forest)
				continue;
			float cx = (c + 0.3 + 0.4 * pl_h1(c + 9.0)) * w;
			float H = (0.06 + 0.09 * pl_h1(c + 4.0) * pl_h1(c + 8.0) * 1.4) * (0.8 + 0.4 * forest);
			float dx = abs(X - cx);
			float apex = ridge - H;
			for (int s = 0; s < 3; s++) {
				float fs = float(s);
				float a0 = apex + fs * H * 0.27;
				float b0 = a0 + H * (0.36 + 0.04 * fs);
				float wd = H * (0.2 + 0.07 * fs) * (0.8 + 0.4 * pl_h1(c * 7.0 + fs));
				// (the lowest tier runs on into the ridge, so no cut shows under the trees)
				float bb = s == 2 ? ridge + 0.03 : b0;
				float tri = min((y - a0) / (b0 - a0) * wd - dx, bb - y);
				d = max(d, tri);
			}
			d = max(d, min(0.004 - dx, y - apex));
		}
		return d;
	}
	if (i < 5.5) {
		// a forest edge of round crowns, overlapping, standing on a near hill
		float hill = 0.76 - 0.05 * pl_smooth(X * 1.2 + 8.0);
		float d = y - hill;
		if (d > 0.01)
			return d;
		float w = 0.055;
		float c0 = floor(X / w);
		for (int k = -1; k <= 1; k++) {
			float c = c0 + float(k);
			if (pl_h1(c * 5.1) > 0.45 + 0.55 * forest)
				continue;
			float cx = (c + 0.5 + 0.5 * (pl_h1(c + 2.0) - 0.5)) * w;
			float r = 0.026 + 0.03 * pl_h1(c + 7.0);
			float cy = hill - r * (0.5 + 0.6 * pl_h1(c + 1.0));
			float dx = X - cx;
			float dy = y - cy;
			d = max(d, r - length(vec2(dx, dy)));
			d = max(d, r * 0.7 - length(vec2(dx + r * 0.6, dy - r * 0.3)));
			d = max(d, r * 0.62 - length(vec2(dx - r * 0.55, dy + r * 0.15)));
		}
		return d;
	}
	if (i < 6.5)
		return y - (0.83 - 0.05 * pl_smooth(X * 1.6 + 1.0) - 0.015 * pl_smooth(X * 6.0));
	// the grass fringe at the very front: tapering blades
	float base = 0.93 - 0.025 * pl_smooth(X * 2.0);
	float d = y - base;
	if (d > 0.01)
		return d;
	float w = 0.022;
	float c0 = floor(X / w);
	for (int k = -1; k <= 1; k++) {
		float c = c0 + float(k);
		float cx = (c + pl_h1(c + 3.0)) * w;
		float H = 0.03 + 0.11 * pl_h1(c * 1.3) * (0.6 + 0.4 * pl_smooth(X * 3.0));
		float lean = (pl_h1(c + 5.0) - 0.5) * 0.5;
		float up = clamp((base - y) / H, 0.0, 1.0);
		float dx = abs(X - cx - lean * H * up * up);
		d = max(d, min(w * 0.5 * (1.0 - up) - dx, y - (base - H)));
	}
	return d;
}

// the highest point sheet i's cut reaches over column X (screen y, down): exact for the plain cuts,
// a box round each tree for the forests; a cheap bound so pixels skip sheets they cannot be on
float pl_bound(float i, float X)
{
	float hk = 0.5 + peakHeight;
	float top = 0.0;
	if (i < 1.5) {
		top = 0.47 - pl_far(X);
	} else if (i < 2.5) {
		float h = max(pl_peaks(X, 0.45, 0.05, 0.14, 0.75, 7.0), pl_peaks(X + 0.13, 0.19, 0.03, 0.09, 0.9, 3.0)) * hk + 0.01 * pl_lin(X * 11.0);
		top = 0.53 - h;
	} else if (i < 3.5) {
		top = 0.6 - 0.07 * pl_smooth(X * 1.4) - 0.03 * pl_smooth(X * 3.7 + 2.0);
	} else if (i < 4.5) {
		float ridge = 0.665 - 0.04 * pl_smooth(X * 1.1 + 5.0);
		top = ridge;
		float w = mix(0.06, 0.024, forest);
		float c0 = floor(X / w);
		for (int k = -1; k <= 1; k++) {
			float c = c0 + float(k);
			if (pl_h1(c * 3.7 + 1.0) > 0.5 + 0.5 * forest)
				continue;
			float cx = (c + 0.3 + 0.4 * pl_h1(c + 9.0)) * w;
			float H = (0.06 + 0.09 * pl_h1(c + 4.0) * pl_h1(c + 8.0) * 1.4) * (0.8 + 0.4 * forest);
			if (abs(X - cx) < 0.42 * H + 0.004)
				top = min(top, ridge - H);
		}
	} else if (i < 5.5) {
		float hill = 0.76 - 0.05 * pl_smooth(X * 1.2 + 8.0);
		top = hill;
		float w = 0.055;
		float c0 = floor(X / w);
		for (int k = -1; k <= 1; k++) {
			float c = c0 + float(k);
			if (pl_h1(c * 5.1) > 0.45 + 0.55 * forest)
				continue;
			float cx = (c + 0.5 + 0.5 * (pl_h1(c + 2.0) - 0.5)) * w;
			float r = 0.026 + 0.03 * pl_h1(c + 7.0);
			float cy = hill - r * (0.5 + 0.6 * pl_h1(c + 1.0));
			if (abs(X - cx) < 1.32 * r)
				top = min(top, cy - r);
		}
	} else if (i < 6.5) {
		top = 0.83 - 0.05 * pl_smooth(X * 1.6 + 1.0) - 0.015 * pl_smooth(X * 6.0);
	} else {
		float base = 0.93 - 0.025 * pl_smooth(X * 2.0);
		top = base;
		float w = 0.022;
		float c0 = floor(X / w);
		for (int k = -1; k <= 1; k++) {
			float c = c0 + float(k);
			float cx = (c + pl_h1(c + 3.0)) * w;
			float H = 0.03 + 0.11 * pl_h1(c * 1.3) * (0.6 + 0.4 * pl_smooth(X * 3.0));
			if (abs(X - cx) < w * 0.5 + 0.25 * H)
				top = min(top, base - H);
		}
	}
	// the plain cuts (1, 2, 3, 6) are stored exactly, the hand's wobble included, and drawn straight from
	// the table; the forests (4, 5, 7) store a bound and are cut per pixel
	bool plain = i < 3.5 || (i > 5.5 && i < 6.5);
	float wob = plain ? 0.0018 * (pl_smooth(X * 70.0 + i * 13.7) - 0.5) : 0.0;
	return top + wob + sway * 0.006 * sin(iTime * 0.5 + i * 1.3);
}

// every tick: each sheet's highest cut over each screen column (row 0: sheets 1-4, row 1: 5-7)
vec4 bounds(vec2 uv)
{
	float x = uv.x * iResolution.x / iResolution.y;
	if (uv.y < 0.5)
		return vec4(pl_bound(1.0, x + pl_scroll(1.0)), pl_bound(2.0, x + pl_scroll(2.0)), pl_bound(3.0, x + pl_scroll(3.0)), pl_bound(4.0, x + pl_scroll(4.0)));
	return vec4(pl_bound(5.0, x + pl_scroll(5.0)), pl_bound(6.0, x + pl_scroll(6.0)), pl_bound(7.0, x + pl_scroll(7.0)), 0.0);
}

// sheet i's highest cut over screen column ux (from the bounds table), lifted by a safety margin
float pl_topAt(float i, vec4 t0, vec4 t1)
{
	vec4 t = i < 4.5 ? t0 : t1;
	float k = i < 4.5 ? i - 1.0 : i - 5.0;
	float v = k < 0.5 ? t.x : (k < 1.5 ? t.y : (k < 2.5 ? t.z : t.w));
	bool plain = i < 3.5 || (i > 5.5 && i < 6.5);
	return v - (plain ? 0.0 : 0.012);
}

// how far inside sheet i (as pl_in): the plain cuts straight from the bounds table
float pl_inFast(float i, float X, float y, vec4 t0, vec4 t1)
{
	bool plain = i < 3.5 || (i > 5.5 && i < 6.5);
	if (plain)
		return (y - pl_topAt(i, t0, t1)) * (i < 1.5 ? 0.75 : (i < 2.5 ? 0.8 : 1.0));
	return pl_in(i, X, y);
}

// the colour of sheet i (0 = the sky card at the back, 7 = the grass in front)
vec3 pl_sheetCol(float i)
{
	float h0 = paperPalette - 0.5 + iHuePhase;
	float tod = timeOfDay;
	// noon: fresh greens and blues; sunset: a gold-to-violet sweep; night: blues and violets
	float hueNoon = 0.62 - 0.05 * i;
	float hueSun = 0.11 - 0.08 * i;
	float hueNight = 0.6 + 0.035 * i;
	float hue = tod < 0.5 ? mix(hueNoon, hueSun, tod * 2.0) : mix(hueSun, hueNight, tod * 2.0 - 1.0);
	float k = clamp(i / 7.0, 0.0, 1.0);
	float sat = mix(0.55, 0.95, k);
	float val = mix(1.0, 0.45, k) * mix(1.0, 0.8, smoothstep(0.5, 1.0, tod));
	return hsv2rgb(vec3(fract(hue + h0), sat, val));
}

// value noise that wraps with period per
float pl_noiseT(vec2 p, vec2 per)
{
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	vec2 i1 = i + 1.0;
	i = i - per * floor(i / per);
	i1 = i1 - per * floor(i1 / per);
	float a = pl_hash2(i), b = pl_hash2(vec2(i1.x, i.y));
	float c = pl_hash2(vec2(i.x, i1.y)), d = pl_hash2(i1);
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// fibre and pulp: short crossing fibres and fine grain, made once into a wrapping tile
vec4 makePulp(vec2 uv)
{
	vec4 old = pulp(uv);
	if (old.a > 0.5)
		return old;
	// the fibre noises tile with the tile: their lattices wrap at 45 x 450 and 60 x 350 cells
	float fb = pl_noiseT(vec2(uv.x * 23.0, uv.y * 225.0), vec2(23.0, 225.0)) * pl_noiseT(vec2(uv.y * 30.0, uv.x * 175.0), vec2(30.0, 175.0));
	float g = pl_hash2(floor(uv * 256.0));
	return vec4((fb - 0.25) * 0.26 + (g - 0.5) * 0.09, 0.0, 0.0, 1.0);
}

// the paper at sheet coordinate P on sheet i: each sheet's texture turned and shifted
float pl_paper(vec2 P, float i)
{
	// two turned samples of the tile, so its repeat never shows
	vec2 q = rot(P, i * 1.7) * 4.0 + vec2(i * 0.37, i * 0.61);
	vec2 q2 = rot(P, i * 1.7 + 2.2) * 2.9 + vec2(0.13, 0.71);
	return 1.0 + (0.4 + fibre) * (pulp(q).r * 0.75 + pulp(q2).r * 0.45);
}

vec4 paint(vec2 uv)
{
	float k = floor(uv.x * 9.0);
	if (k < 7.5)
		return vec4(pl_sheetCol(k), 1.0);
	float tod = timeOfDay;
	float h0 = paperPalette - 0.5 + iHuePhase;
	float topHue = tod < 0.5 ? mix(0.58, 0.93, tod * 2.0) : mix(0.93, 1.68, tod * 2.0 - 1.0);
	return vec4(hsv2rgb(vec3(fract(topHue + h0), 0.6, mix(0.95, 0.38, smoothstep(0.5, 1.0, tod)))), 1.0);
}

vec3 pl_col(float i)
{
	return palAt(vec2(i, 0.0)).rgb;
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float x = uv.x * asp;
	float y = uv.y;
	float px = 1.0 / iResolution.y;
	// the light comes from the upper left: shadows fall down and right
	vec2 so = vec2(0.6, 1.0) * (0.005 + 0.022 * relief);
	float blur = 0.004 + 0.016 * relief;
	float sheet = 0.0;
	float inside = 0.0;
	vec4 tA = tops(vec2(uv.x, 0.25));
	vec4 tB = tops(vec2(uv.x, 0.75));
	for (int k = 0; k < 7; k++) {
		float i = 7.0 - float(k);
		if (y < pl_topAt(i, tA, tB))
			continue;
		float d = pl_inFast(i, x + pl_scroll(i), y, tA, tB);
		if (d > 0.0) {
			sheet = i;
			inside = d;
			break;
		}
	}
	vec3 c;
	float shade = 1.0;
	float edge = 0.0;
	if (sheet > 0.5) {
		float i = sheet;
		vec2 P = vec2(x + pl_scroll(i), y);
		c = pl_col(i) * pl_paper(P, i);
		// lit from above: brightest just under the cut, deeper toward the foot of the sheet
		c *= 1.08 - 0.32 * smoothstep(0.0, 0.25, inside);
		// the lamp: the sheets catch more light on the sun's side of the box
		c *= 0.86 + 0.28 * exp(-abs(x - sunX * asp) * 1.3);
		edge = 1.0 - smoothstep(0.6 * px, 2.0 * px, inside);
		// snow on the far summits: a white sheet cut in jags
		if (i < 1.5) {
			float h = pl_far(P.x);
			float cap = 0.045 * smoothstep(0.12, 0.26, h) + 0.012 * (pl_lin(P.x * 60.0) - 0.5);
			if (inside < cap * 0.75) {
				c = vec3(1.0, 0.97, 0.95) * mix(vec3(1.0), pl_col(0.0), 0.25) * pl_paper(P * 2.0, 20.0);
			} else {
				shade = 1.0 - 0.35 * (1.0 - smoothstep(cap * 0.75, cap * 0.75 + blur * 0.7, inside - 0.004));
			}
		}
	} else {
		// the sky card: a graded wash, the input printed on it
		float tod = timeOfDay;
		vec3 skyTop = pl_col(8.0);
		vec3 skyLow = pl_col(0.0) * 1.05;
		c = mix(skyTop, skyLow, smoothstep(0.0, 0.5, y));
		if (inputMix > 0.0) {
			vec4 inp = input(uv);
			c = mix(c, inp.rgb * (0.6 + 0.4 * c), inputMix * inp.a);
		}
		c *= pl_paper(vec2(x, y), 0.0);
		// the sun warms the card around it
		float sg0 = length(vec2(x, y) - vec2(sunX * asp, sunY));
		c += skyLow * (0.35 / 1.05) * exp(-sg0 * 5.0) * (1.0 - 0.6 * smoothstep(0.6, 1.0, tod));
		// paper stars at night
		if (tod > 0.6) {
		vec2 sg = vec2(x, y) * 14.0;
		vec2 sc = floor(sg);
		float sh = pl_hash2(sc);
		vec2 sp = sg - sc - 0.5 - (vec2(pl_hash2(sc + 3.1), pl_hash2(sc + 7.7)) - 0.5) * 0.5;
		float st = abs(sp.x) * abs(sp.y) * 60.0 + length(sp) * 3.0;
		float star = (1.0 - smoothstep(0.25, 0.32, st)) * step(0.6, sh) * smoothstep(0.65, 0.9, tod) * step(y, 0.55);
		c = mix(c, vec3(1.0, 0.95, 0.75), star);
		}
		// the sun: three stacked paper discs (at night a crescent moon)
		vec2 sunP = vec2(sunX * asp, sunY + sway * 0.004 * sin(iTime * 0.4));
		vec2 d = vec2(x, y) - sunP;
		float R = 0.11;
		float moon = smoothstep(0.7, 0.95, tod);
		vec3 sunCol = vec3(0.0);
		if (length(d) < R + 0.05)
			sunCol = hsv2rgb(vec3(fract(0.13 + 0.5 * (paperPalette - 0.5) + iHuePhase - 0.06 * smoothstep(0.3, 0.6, tod) + 0.02), mix(0.75, 0.2, smoothstep(0.6, 1.0, tod)), 1.0));
		for (int k = 0; k < 3; k++) {
			if (length(d) > R + 0.05)
				break; // (far from the sun: nothing of it or its shadow here)
			float fk = float(k);
			if (fk > 0.5 && moon > 0.5)
				break; // the moon is one crescent of paper
			float r = R * (1.0 - 0.24 * fk);
			// the disc's own shadow on the card (or the disc below)
			float ds = length(d - so * 0.6) - r;
			ds = mix(ds, max(ds, -(length(d - so * 0.6 - vec2(-0.45, -0.2) * r) - r * 0.9)), moon);
			shade = min(shade, 1.0 - 0.35 * (1.0 - smoothstep(-blur * 0.6, blur * 0.6, ds)) * step(0.5, 1.0 - fk * 0.0));
			float dd = length(d) - r;
			// the moon's crescent: a disc bitten from the side
			float bite = length(d - vec2(-0.45, -0.2) * r) - r * 0.9;
			dd = mix(dd, max(dd, -bite), moon);
			if (dd < 0.0) {
				c = mix(sunCol * (0.8 + 0.12 * fk), vec3(1.0, 0.98, 0.9), 0.2 * fk) * pl_paper(d * 3.0, 9.0 + fk);
				c *= 1.0 - 0.06 * smoothstep(-0.03, 0.0, dd);
				edge = 1.0 - smoothstep(-1.8 * px, -0.6 * px, dd);
				shade = 1.0;
			}
		}
		// paper clouds: puffs of overlapping circles with a flat cut underneath
		if (clouds > 0.0) {
			float cxS = x + pl_scroll(0.6);
			float cw = 1.25;
			float cc = floor(cxS / cw);
			float lx = cxS - (cc + 0.5) * cw;
			float cy = 0.17 + 0.12 * pl_h1(cc * 2.3);
			float sc2 = (0.75 + 0.45 * pl_h1(cc + 4.0)) * clouds;
			vec2 cp = vec2(lx, y - cy) / max(sc2, 0.01);
			float dc = 1e3;
			float dsh = 1e3;
			bool nearCloud = abs(cp.x) < 0.24 && cp.y > -0.12 && cp.y < 0.09;
			for (int k = 0; k < 4; k++) {
				if (!nearCloud)
					break;
				float fk = float(k);
				vec2 o = vec2((fk - 1.5) * 0.06, -0.02 * sin(fk * 2.1 + 1.0) - 0.01 * step(0.5, fk) * step(fk, 2.5));
				float rr = 0.045 + 0.015 * sin(fk * 1.7 + cc);
				dc = min(dc, length(cp - o) - rr);
				dsh = min(dsh, length(cp - so / max(sc2, 0.01) - o) - rr);
			}
			dc = max(dc, cp.y - 0.025);
			dsh = max(dsh, cp.y - so.y / max(sc2, 0.01) - 0.025);
			shade = min(shade, 1.0 - 0.3 * (1.0 - smoothstep(-blur, blur, dsh * sc2)));
			if (dc < 0.0) {
				vec3 cloudCol = mix(vec3(1.0, 0.97, 0.94), pl_sheetCol(0.5), 0.35);
				c = cloudCol * pl_paper(cp, 12.0) * (1.0 - 0.12 * smoothstep(-0.04, 0.03, cp.y));
				edge = 1.0 - smoothstep(-1.8 * px, -0.6 * px, dc * sc2);
				shade = 1.0;
			}
		}
	}
	// the shadow of the sheet just in front (on the sky card, of the far range)
	for (int k = 1; k <= 1; k++) {
		float j = sheet + float(k);
		if (j > 7.5)
			break;
		float fj = float(k);
		// a soft shadow with a long penumbra (the sheet's own occlusion)
		float dj = -1.0;
		float ux = uv.x - so.x * fj * iResolution.y / iResolution.x;
		vec4 sA = tops(vec2(ux, 0.25));
		vec4 sB = tops(vec2(ux, 0.75));
		if (y - so.y * fj > pl_topAt(j, sA, sB) - blur * 2.5 * fj)
			dj = pl_inFast(j, x - so.x * fj + pl_scroll(j), y - so.y * fj, sA, sB);
		float s = smoothstep(-blur * fj, blur * fj, dj) * 0.82 + smoothstep(-blur * 2.5 * fj, 0.0, dj) * 0.18;
		shade = min(shade, 1.0 - s * (0.66 / fj));
	}
	c *= max(shade, 0.2);
	// the cut edge catches the light
	c = mix(c, c * 1.25 + 0.12, edge * rim);
	return vec4(c, 1.0);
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
	// a macro lens: the nearest grass falls softly out of focus
	float r = 4.5 * smoothstep(0.84, 1.0, uv.y);
	if (r > 0.3) {
		vec2 px = r / iResolution;
		vec3 acc = c;
		for (int k = 0; k < 6; k++) {
			float a = float(k) * 1.0472 + 0.3;
			acc += prev(uv + vec2(cos(a), sin(a)) * px).rgb;
		}
		c = acc / 7.0;
	}
	// the box: a gentle vignette, as photographed
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.35 * dot(q, q) * 1.6;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
