// Coral: a sunlit coral reef, framed like a reef photograph. One continuous reef rises in three
// ranks of mounds and ledges, higher toward the sides of the frame and open in the middle onto blue
// water and pale sand: a big domed brain coral ploughed with meandering grooves, table corals
// standing out as shelves with sunlit tops and blue shadow beneath, dense staghorn thickets with
// pale growing tips, fluffy soft corals, a lacy sea fan and anemones, and the reef top crowded with
// smaller colonies. Tops catch the sun and the rippling caustics, faces fall into blue shade, and
// with distance the colour drains into the blue. Small schools of fish flit through the open water
// in formation, turning together; shafts of sunlight fan down from the bright surface. Everything
// sways in the surge.
// The reef sways slowly, so it is worked out into two buffers (the far ranks, the near rank) a third
// at a time; Generate draws the water, shafts and fish and lays the moving caustics over the reef as
// it reads it. The feedback keeps a faint, soft echo of the light, so glints and shafts shimmer, and
// the output grades it with a soft bloom.
// Core controls: Zoom / Rotate pull and turn the light's echo, Decay sets how long it lingers,
// Hue Shift turns the coral palette, Input Mix shows the input on the water's surface above.
// Macros: 1 surge (how the reef sways), 2 fish, 3 coral (how crowded the reef top is), 4 palette, 5 sun shafts,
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
	return fi < 0.5 ? 0.45 : (fi < 1.5 ? 0.85 : 1.5);
}

float cr_seg(vec2 p, vec2 a, vec2 b)
{
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * h);
}

// the top of rank fi's reef: one continuous mass rising in rounded mounds and flat ledges, higher
// toward the frame's sides so the middle opens onto blue water
float cr_top(float fi, float x)
{
	float asp = iResolution.x / iResolution.y;
	float s = cr_scale(fi);
	float side = abs(x / asp - 0.5) * 2.0;
	float base = fi < 0.5 ? 0.36 : (fi < 1.5 ? 0.25 : 0.02);
	float m = cr_noise(vec2(x * 1.4 / s + fi * 7.0, fi * 3.0)) * 0.7 + cr_noise(vec2(x * 3.1 / s - fi * 2.0, fi * 5.0)) * 0.3;
	// ledges: the mound height steps in terraces with rounded lips
	float tt = m * 3.0;
	float terr = floor(tt) + smoothstep(0.3, 1.0, fract(tt));
	float h = mix(tt, terr, 0.25) / 3.0;
	float rise = fi > 1.5 ? (0.25 + 0.75 * side * side) : (0.55 + 0.45 * side);
	return base + s * (0.16 * h * rise + 0.12 * side * side * side) + 0.004 * s * cr_noise(vec2(x * 40.0 / s, fi));
}

// the reef mass: merged colonies with dark crevices, lit from above, falling into blue shadow below
// its top; rgb, and how far below the lit top it is (for the caller's shadows)
vec3 cr_mass(float fi, vec2 q, float top)
{
	float s = cr_scale(fi);
	float below = top - q.y;
	vec2 p = q / s;
	vec2 w = p * 22.0 + vec2(cr_noise(p * 8.0 + fi), cr_noise(p * 8.0 + 5.0 + fi)) * 1.4;
	float h0 = cr_noise(w) * 0.65 + cr_noise(w * 2.3 + 3.0) * 0.35;
	float hx = cr_noise(w + vec2(0.08, 0.0)) * 0.65 + cr_noise((w + vec2(0.08, 0.0)) * 2.3 + 3.0) * 0.35;
	float hy = cr_noise(w + vec2(0.0, 0.08)) * 0.65 + cr_noise((w + vec2(0.0, 0.08)) * 2.3 + 3.0) * 0.35;
	vec3 nrm = normalize(vec3((h0 - hx) * 10.0, (h0 - hy) * 10.0, 1.0));
	float diff = clamp(dot(nrm, normalize(vec3(-0.25, 0.85, 0.45))), 0.0, 1.0);
	// crevices between the colonies
	float crev = 0.25 + 0.75 * smoothstep(0.15, 0.65, h0);
	// colour: encrusting coral in broad soft patches over a coralline rose-ochre
	float pv = cr_noise(p * 4.0 + fi * 3.0);
	vec3 crust = cr_colAt(fract(cr_noise(p * 2.5 + 7.0 + fi) * 1.3 + fi * 0.2), 0.55, 0.0);
	vec3 rock = mix(vec3(0.55, 0.38, 0.42), vec3(0.6, 0.5, 0.34), cr_noise(p * 3.0));
	vec3 c = mix(rock, crust, smoothstep(0.3, 0.7, pv) * 0.55);
	// polyp grain
	c *= 0.85 + 0.25 * cr_noise(p * 120.0);
	c *= (0.25 + 0.95 * diff) * crev;
	// the sunlit top, then blue shadow deeper down the face
	float lit = exp(-below / (0.18 * s));
	c *= 0.55 + 0.9 * lit;
	c = mix(c, c * vec3(0.35, 0.55, 0.9), smoothstep(0.03, 0.25, below / s) * 0.7);
	// a soft rim of light along the lip
	c += vec3(0.5, 0.75, 0.8) * 0.18 * smoothstep(0.012 * s, 0.0, below);
	return c;
}

// brain coral: a big dome ploughed with long meandering grooves
vec4 cr_brain(vec2 p, float hue, float aa, float seed, inout float shade)
{
	float e = length(vec2(p.x, p.y / 0.78));
	// a contact shadow on whatever it sits on
	shade = max(shade, 0.55 * smoothstep(1.25, 0.8, length(vec2(p.x, (p.y + 0.05) / 0.35))) * step(p.y, 0.1));
	float a = smoothstep(1.0 + aa, 1.0 - aa, e) * smoothstep(-0.3, -0.2, p.y);
	if (a <= 0.0)
		return vec4(0.0);
	float nz = sqrt(max(1.0 - e * e, 0.0));
	vec3 nrm = normalize(vec3(p.x, p.y / 0.78, nz + 0.1));
	// the grooves: parallel ridges bent into meanders, kept fine however big it is drawn
	float f = clamp(0.9 / aa, 14.0, 150.0);
	// maze-like: the contours of a warped noise field, packed tight
	vec2 wq = p + vec2(cr_noise(p * 4.0 + seed), cr_noise(p * 4.0 - seed)) * 0.25;
	// the grooves: contours of a warped noise field, each drawn as a narrow valley of even width
	// (distance to the contour, not the field), between rounded ridges of varying breadth
	float g0 = cr_noise(wq * 3.0 + seed * 3.0) * 0.7 + cr_noise(wq * 6.5 + seed) * 0.3;
	float gx = cr_noise((wq + vec2(0.01, 0.0)) * 3.0 + seed * 3.0) * 0.7 + cr_noise((wq + vec2(0.01, 0.0)) * 6.5 + seed) * 0.3;
	float gy = cr_noise((wq + vec2(0.0, 0.01)) * 3.0 + seed * 3.0) * 0.7 + cr_noise((wq + vec2(0.0, 0.01)) * 6.5 + seed) * 0.3;
	float gl = max(length(vec2(gx - g0, gy - g0)) / 0.01, 0.2);
	float N = f * 0.3;
	float fr = fract(g0 * N);
	float spacing = 1.0 / (N * gl);
	float dist = min(fr, 1.0 - fr) * spacing;
	float across = min(fr, 1.0 - fr) * 2.0;
	float vw = 0.016;
	float groove = smoothstep(vw, vw * 0.3, dist) * smoothstep(1.2, 3.0, spacing / aa);
	float v = sqrt(across);
	float ridge = 1.0 - groove;
	vec3 c = cr_colAt(hue, 0.45, 0.0);
	float diff = clamp(dot(nrm, normalize(vec3(-0.3, 0.85, 0.45))), 0.0, 1.0);
	vec3 col = mix(c * 0.3, c * (0.65 + 0.35 * v), ridge) * (0.25 + 0.95 * diff);
	col += mix(c, vec3(1.0), 0.6) * 0.25 * pow(diff, 5.0) * ridge;
	col *= 0.55 + 0.45 * smoothstep(-0.25, 0.3, p.y);
	return vec4(col, a);
}

// table coral: flat plates on a stout stalk, seen a little from above: the top face catches the
// sun, the lip glows pale, and a blue shadow falls beneath
vec4 cr_table(vec2 p, float hue, float aa, float seed, float sway, inout float shade)
{
	vec3 c = mix(cr_colAt(hue, 0.55, 0.0), vec3(0.75, 0.68, 0.55), 0.2);
	vec4 res = vec4(0.0);
	// the stalk
	float sd = max(abs(p.x + 0.04 * p.y) - 0.13 - 0.08 * max(0.3 - p.y, 0.0), max(-0.3 - p.y, p.y - 0.34));
	float sa = smoothstep(aa, -aa, sd);
	res = vec4(c * vec3(0.25, 0.35, 0.55), sa);
	// up to two tiers of plate
	for (int k = 0; k < 2; k++) {
		float fk = float(k);
		if (fk > 0.5 && cr_hash(vec2(seed, 3.0)) < 0.45)
			continue;
		float py = (fk < 0.5 ? 0.32 : 0.52) + 0.015 * sway * sin(iTime * 0.5 + seed * 4.0 + fk);
		float wdt = (fk < 0.5 ? 1.0 : 0.62) * (0.85 + 0.25 * crGrowth);
		float px = p.x - (fk < 0.5 ? 0.0 : 0.15);
		float u = px / wdt;
		float th = 0.17 * wdt;
		// a ragged growing edge
		wdt *= 0.92 + 0.1 * cr_noise(vec2(p.x * 9.0 + seed, fk * 3.0));
		u = px / wdt;
		// the top face is a flat ellipse; the front lip a thin band under its near edge
		float ey = (p.y - py) / th;
		float face = length(vec2(u, ey));
		float lipY = py - th * sqrt(max(1.0 - u * u, 0.0));
		float lip = max(abs(u) - 1.0, max(lipY - 0.07 * (1.0 - 0.5 * u * u) - p.y, p.y - lipY));
		float fa = smoothstep(1.0 + aa * 4.0, 1.0 - aa * 4.0, face);
		float la = smoothstep(aa, -aa, lip);
		// the shadow under the plate, deepest just beneath it
		float under = py - p.y;
		shade = max(shade, 0.75 * smoothstep(1.05, 0.7, abs(u)) * smoothstep(0.0, 0.05, under) * smoothstep(0.9, 0.1, under));
		res.rgb *= 1.0 - 0.7 * smoothstep(1.05, 0.7, abs(u)) * smoothstep(0.0, 0.05, under) * smoothstep(0.6, 0.0, under);
		vec3 lipCol = mix(c * vec3(0.35, 0.45, 0.7), mix(c, vec3(1.0), 0.6), 0.4);
		res.rgb = mix(res.rgb, lipCol, la);
		res.a = max(res.a, la);
		// the top: fine radial growth lines, brighter toward the growing edge
		float rad = cr_noise(vec2(u * 14.0, ey * 3.0) + seed) * 0.6 + cr_noise(vec2(u * 40.0, ey * 9.0) + seed) * 0.4;
		vec3 top = c * (0.8 + 0.25 * rad) * (0.8 + 0.4 * smoothstep(0.5, 1.0, face));
		top = mix(top, mix(c, vec3(1.0), 0.65), smoothstep(0.85, 1.0, face) * 0.7);
		res.rgb = mix(res.rgb, top * 1.15, fa);
		res.a = max(res.a, fa);
	}
	return res;
}

// a staghorn thicket: dozens of upright branching arms crowded into a dome, pale growing tips,
// the back rows darker and bluer
vec4 cr_thicket(vec2 p, float hue, float aa, float seed, float sway)
{
	vec4 res = vec4(0.0);
	if (abs(p.x) > 1.1 || p.y > 1.1 || p.y < -0.15)
		return res;
	float t = iTime;
	vec3 c = cr_colAt(hue, 0.5, 0.0);
	for (int l = 0; l < 3; l++) {
		float fl = float(l);
		float sp = 0.13;
		vec2 lp = p + vec2(fl * 0.045, 0.0);
		float cell0 = floor(lp.x / sp);
		float d = 10.0;
		float tip = 0.0;
		float wid = 0.02;
		for (int ci = -1; ci <= 1; ci++) {
			float cc = cell0 + float(ci);
			float h1 = cr_hash(vec2(cc + fl * 17.0, seed));
			float bx = (cc + 0.5 + (h1 - 0.5) * 0.6) * sp;
			float env = sqrt(max(1.0 - bx * bx, 0.0));
			if (env <= 0.05)
				continue;
			float len = env * (0.6 + 0.4 * fract(h1 * 7.3)) * (0.8 - 0.12 * fl) * (0.8 + 0.3 * crGrowth);
			float ang = (fract(h1 * 3.1) - 0.5) * 0.5 + bx * 0.45 + 0.06 * sway * sin(t * 0.9 + cc + seed);
			vec2 b0 = vec2(bx, -0.1);
			vec2 e0 = b0 + vec2(sin(ang), cos(ang)) * len;
			float h = clamp(dot(lp - b0, e0 - b0) / dot(e0 - b0, e0 - b0), 0.0, 1.0);
			float w = mix(0.03, 0.017, h);
			float d0 = length(lp - b0 - (e0 - b0) * h) - w;
			if (d0 < d) {
				d = d0;
				tip = h;
				wid = w;
			}
			// one fork off each arm
			vec2 f0 = mix(b0, e0, 0.5 + 0.2 * fract(h1 * 5.7));
			float a2 = ang + (fract(h1 * 9.1) < 0.5 ? -0.6 : 0.6);
			vec2 f1 = f0 + vec2(sin(a2), cos(a2)) * len * 0.4;
			float h2 = clamp(dot(lp - f0, f1 - f0) / dot(f1 - f0, f1 - f0), 0.0, 1.0);
			float w2 = mix(0.02, 0.014, h2);
			float d1 = length(lp - f0 - (f1 - f0) * h2) - w2;
			if (d1 < d) {
				d = d1;
				tip = 0.5 + 0.5 * h2;
				wid = w2;
			}
		}
		float a = smoothstep(aa, -aa, d);
		if (a > 0.0) {
			float across = sqrt(clamp(-d / wid, 0.0, 1.0));
			float depthTone = 0.45 + 0.28 * fl;
			vec3 col = c * (0.3 + 0.8 * across) * depthTone * (0.5 + 0.5 * smoothstep(-0.1, 0.6, lp.y));
			col = mix(col, mix(c, vec3(1.0), 0.7) * (0.7 + 0.5 * across), smoothstep(0.85, 1.0, tip));
			col = mix(col, col * vec3(0.45, 0.6, 1.0), (2.0 - fl) * 0.25);
			res.rgb = mix(res.rgb, col, a);
			res.a = max(res.a, a);
		}
	}
	return res;
}

// soft coral: a translucent stem branching into clusters of fluffy polyps, swaying in the surge
vec4 cr_soft(vec2 p, float hue, float aa, float seed, float sway)
{
	if (abs(p.x) > 1.0 || p.y > 1.15 || p.y < -0.15)
		return vec4(0.0);
	float t = iTime;
	vec3 c = cr_colAt(hue, 0.7, 0.0);
	float bend = 0.07 * sway * sin(t * 0.8 + seed * 4.0);
	float d = cr_seg(p, vec2(0.0, -0.1), vec2(bend * 0.5, 0.18)) - 0.08;
	float stem = smoothstep(aa, -aa, d);
	vec4 res = vec4(mix(c, vec3(1.0, 0.95, 0.9), 0.5) * 0.55, stem);
	float blob = 10.0;
	float br = 0.0;
	for (int i = 0; i < 7; i++) {
		float fi = float(i);
		float h = cr_hash(vec2(seed, fi * 3.0));
		float ang = (fi - 3.0) * 0.38 + (h - 0.5) * 0.25;
		float len = (0.3 + 0.35 * fract(h * 7.0)) * (0.8 + 0.3 * crGrowth);
		vec2 b = vec2(bend * 0.5, 0.18);
		vec2 e = b + vec2(sin(ang), cos(ang)) * len + vec2(bend * len, 0.0);
		float ds = cr_seg(p, b, e) - 0.035;
		res.rgb = mix(res.rgb, mix(c, vec3(1.0, 0.95, 0.9), 0.5) * 0.6, smoothstep(aa, -aa, ds));
		res.a = max(res.a, smoothstep(aa, -aa, ds));
		// a fluffy cluster of polyps at the end
		float r = 0.22 + 0.08 * fract(h * 13.0);
		float bd = length(p - e) - r * (0.85 + 0.25 * cr_noise((p - e) * 25.0 + seed));
		if (bd < blob) {
			blob = bd;
			br = length(p - e) / r;
		}
	}
	float ba = smoothstep(aa * 2.0, -aa * 2.0, blob);
	float fluff = 0.7 + 0.3 * cr_noise(p * 45.0 + seed);
	vec3 bc = c * (0.55 + 0.55 * (1.0 - br * 0.6)) * fluff;
	bc += mix(c, vec3(1.0), 0.7) * 0.35 * smoothstep(0.6, 0.9, cr_noise(p * 70.0));
	res.rgb = mix(res.rgb, bc, ba);
	res.a = max(res.a, ba);
	return res;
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
	vec3 col = c * (0.5 + 0.4 * smoothstep(edge, 0.2, r)) * (1.0 - 0.3 * veins);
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

// rank fi's k-th feature, composed like a photograph: x = place across the frame (0..1),
// y = kind (0 brain, 1 table, 2 thicket, 3 fan, 4 soft coral, 5 anemone), z = size, w = hue.
// Listed back to front.
vec4 cr_feature(float fi, float k)
{
	if (fi > 1.5) {
		return k < 0.5 ? vec4(0.8, 2.0, 0.3, 0.62)
		     : (k < 1.5 ? vec4(0.97, 3.0, 0.4, 0.7)
		     : (k < 2.5 ? vec4(0.06, 1.0, 0.22, 0.25)
		     : (k < 3.5 ? vec4(0.63, 4.0, 0.15, 0.78)
		     : (k < 4.5 ? vec4(0.22, 0.0, 0.2, 0.42)
		     : vec4(0.43, 5.0, 0.1, 0.02)))));
	}
	if (fi > 0.5) {
		return k < 0.5 ? vec4(0.1, 2.0, 0.2, 0.15)
		     : (k < 1.5 ? vec4(0.86, 3.0, 0.22, 0.9)
		     : (k < 2.5 ? vec4(0.33, 1.0, 0.17, 0.3)
		     : (k < 3.5 ? vec4(0.7, 1.0, 0.13, 0.55)
		     : (k < 4.5 ? vec4(0.47, 4.0, 0.1, 0.05)
		     : vec4(0.57, 0.0, 0.1, 0.38)))));
	}
	return k < 0.5 ? vec4(0.53, 2.0, 0.1, 0.62)
	     : (k < 1.5 ? vec4(0.37, 3.0, 0.11, 0.85)
	     : (k < 2.5 ? vec4(0.16, 1.0, 0.08, 0.3)
	     : (k < 3.5 ? vec4(0.72, 1.0, 0.08, 0.1)
	     : (k < 4.5 ? vec4(0.26, 4.0, 0.06, 0.95)
	     : vec4(0.9, 0.0, 0.06, 0.4)))));
}

// one rank of reef over its mass: rgb, a
vec4 cr_rank(float fi, vec2 q, float top)
{
	float asp = iResolution.x / iResolution.y;
	float s = cr_scale(fi);
	float aa = 1.5 / iResolution.y + (fi < 0.5 ? 0.0015 : 0.0);
	float sway = 0.3 + 1.4 * crSurge;
	vec4 res = vec4(0.0);
	if (q.y < top + 0.004) {
		res = vec4(cr_mass(fi, q, top), smoothstep(-0.0025, 0.0025, top - q.y));
		if (fi > 1.5) {
			// pale sand in the open middle of the near rank
			float below = top - q.y;
			float sandM = smoothstep(0.32, 0.18, abs(q.x / asp - 0.5) * 2.0 + 0.2 * cr_noise(q * 5.0));
			vec3 sand = vec3(0.92, 0.84, 0.66) * (0.6 + 0.2 * cr_noise(q * 90.0)) * (0.7 + 0.4 * smoothstep(0.15, 0.0, below));
			res.rgb = mix(res.rgb, hue_rotate(sand, -cr_base()), sandM);
		}
	}
	// small colonies crowding the skyline of the mass: tufts of staghorn, soft coral, little fans
	// and brain heads, so the reef top is a thicket, not a hill
	for (int row = 0; row < 2; row++) {
	float frow = float(row);
	float cw = 0.075 * s;
	float cc0 = floor((q.x + frow * cw * 0.5) / cw);
	for (int ci = -1; ci <= 1; ci++) {
		float cc = cc0 + float(ci);
		float h = cr_hash(vec2(cc + frow * 57.0, fi * 13.0 + 2.0));
		if (h > 0.45 + 0.55 * crDensity)
			continue;
		float cx = (cc + 0.5 + (fract(h * 7.7) - 0.5) * 0.5) * cw - frow * cw * 0.5;
		float sz = cw * (0.9 + 0.8 * fract(h * 3.3));
		if (abs(q.x - cx) > sz * 1.2)
			continue;
		float kind = fract(h * 11.1);
		// the second row grows out of the face, lower down and in front
		float by = cr_top(fi, cx) - 0.15 * sz - frow * 0.1 * s;
		vec2 p = (q - vec2(cx, by)) / sz;
		if (p.y < -0.4 || p.y > 1.2)
			continue;
		float hue = fract(h * 5.3);
		float paa = aa / sz;
		float shade = 0.0;
		vec4 r = kind < 0.45 ? cr_thicket(p * 1.1, hue, paa, cc, sway)
		       : (kind < 0.65 ? cr_soft(p * 1.2, hue, paa, cc, sway)
		       : (kind < 0.8 ? cr_fan(p * 1.1, hue, paa, cc, sway) : cr_brain(p * vec2(1.3, 1.6), hue, paa * 1.4, cc, shade)));
		res.rgb *= 1.0 - shade * 0.5;
		// the lower row is in the face's blue shade
		r.rgb *= mix(vec3(1.0), vec3(0.55, 0.7, 1.0), frow * 0.5);
		res.rgb = mix(res.rgb, r.rgb, r.a);
		res.a = max(res.a, r.a);
	}
	}
	// density thins the list from the middle out
	float keep = 2.0 + 4.0 * crDensity;
	for (int k = 0; k < 6; k++) {
		float fk = float(k);
		vec4 ft = cr_feature(fi, fk);
		if (fk > keep && abs(ft.x - 0.5) < 0.3)
			continue;
		float sz = ft.z * s / 1.5 * (0.85 + 0.3 * crGrowth);
		float cx = ft.x * asp;
		if (abs(q.x - cx) > sz * 1.3)
			continue;
		float kind = ft.y;
		float by = cr_top(fi, cx) - (kind < 0.5 ? 0.25 : (kind < 1.5 ? 0.22 : 0.08)) * sz;
		vec2 p = (q - vec2(cx, by)) / sz;
		if (p.y < -0.6 || p.y > 1.25)
			continue;
		float paa = aa / sz;
		float seed = fi * 7.0 + fk * 3.0 + 1.0;
		float shade = 0.0;
		vec4 r;
		if (kind < 0.5)
			r = cr_brain(p, ft.w, paa, seed, shade);
		else if (kind < 1.5)
			r = cr_table(p, ft.w, paa, seed, sway, shade);
		else if (kind < 2.5)
			r = cr_thicket(p, ft.w, paa, seed, sway);
		else if (kind < 3.5)
			r = cr_fan(p * 0.95, ft.w, paa, seed, sway);
		else if (kind < 4.5)
			r = cr_soft(p, ft.w, paa, seed, sway);
		else
			r = cr_anemone(p, ft.w, paa, seed, sway);
		res.rgb *= 1.0 - shade * 0.7;
		res.rgb = mix(res.rgb, r.rgb, r.a);
		res.a = max(res.a, r.a);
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
	// the nearest rank whose mass fully covers this pixel: nothing behind it can show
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
		if (q.y > top + s * 0.45)
			continue;
		vec4 r = cr_rank(fi, q, top);
		if (r.a <= 0.0)
			continue;
		float far = 1.0 - fi / 2.0;
		// underwater aerial perspective: the water drinks the reds and the colour with distance
		vec3 col = r.rgb * mix(vec3(1.0), vec3(0.55, 0.85, 1.15), far * 0.65 + 0.12);
		col = mix(col, vec3(luma(col)), far * 0.45);
		float rf = clamp(far * 0.72 * fade, 0.0, 0.92);
		pre = pre * (1.0 - r.a) + col * r.a;
		fog = mix(fog, rf, r.a);
		a = a + r.a * (1.0 - a);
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
