// Coral: a sunlit coral reef, framed like a reef photograph. One continuous reef rises in three
// ranks of mounds and ledges, higher toward the sides of the frame and open in the middle onto blue
// water and pale sand: a big warm brain coral ridged with fine meandering grooves, dense staghorn
// thickets with pale growing tips, fluffy soft corals, a lacy sea fan and anemones, and the reef top
// crowded with smaller colonies. Tops catch the sun and the rippling caustics, faces fall into blue
// shade, and the back ranks recede into soft hazy blue silhouettes. Small schools of fish flit through the open water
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

// the reef's top lines never move, so each rank's is worked out once across the frame (and a
// margin) into a 1024-wide buffer and read back with linear filtering
// @state crTops 1024x3 full
// @step cr_tops_fill -> crTops
vec4 cr_tops_fill(vec2 uv)
{
	vec4 o = crTops(uv);
	if (o.w > 0.5)
		return o;
	float asp = iResolution.x / iResolution.y;
	return vec4(cr_top(floor(uv.y * 3.0), uv.x * (asp + 0.5) - 0.25), 0.0, 0.0, 1.0);
}

float cr_topAt(float fi, float x)
{
	float asp = iResolution.x / iResolution.y;
	return crTops(vec2((x + 0.25) / (asp + 0.5), (fi + 0.5) / 3.0)).r;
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
	// the lumps' slope from the screen-space change of their height (q.y runs up, the screen down)
	float dwdpx = 22.0 / (s * iResolution.y);
	vec3 nrm = normalize(vec3(-dFdx(h0) / dwdpx * 0.8, dFdy(h0) / dwdpx * 0.8, 1.0));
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
	// the hazy back ranks keep only soft relief
	float relief = fi > 1.5 ? 1.0 : 0.35;
	c *= mix(0.8, 0.25 + 0.95 * diff, relief) * mix(0.85, crev, relief);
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
	// the grooves: about twenty parallel ridges across the dome, bent into meanders by a warp of their
	// phase; each valley is narrow and deep in shadow, each ridge top rounded and catching the sun
	vec2 wq = p + vec2(cr_noise(p * 3.0 + seed), cr_noise(p * 3.0 - seed)) * 0.12;
	float bendPh = (cr_noise(wq * 3.2 + seed * 3.0) * 0.7 + cr_noise(wq * 7.0 + seed) * 0.3) * 42.0;
	float ph = (wq.x * 0.55 + wq.y * 0.83) * 80.0 + bendPh;
	float r = 0.5 + 0.5 * sin(ph);
	float fw = abs(dFdx(ph)) + abs(dFdy(ph));
	float clear = smoothstep(2.6, 1.2, fw);
	float valley = smoothstep(0.16, 0.0, r) * clear;
	// each ridge is a rounded bead lit from above: its upper flank bright, its lower flank shaded
	vec2 gph = vec2(dFdx(ph), dFdy(ph));
	float side = cos(ph) * dot(gph / max(length(gph), 0.0001), normalize(vec2(-0.4, -0.9)));
	float crest = clamp(0.6 + 0.5 * side * clear, 0.0, 1.2) * smoothstep(0.0, 0.35, r);
	// warm brain-coral tones: ochre and olive, a touch of the palette
	vec3 c = mix(cr_colAt(hue, 0.5, 0.0), vec3(0.88, 0.66, 0.32), 0.65);
	float diff = clamp(dot(nrm, normalize(vec3(-0.3, 0.85, 0.45))), 0.0, 1.0);
	vec3 col = c * mix(0.75, 0.35 + 0.7 * crest, clear) * (0.3 + 0.9 * diff);
	col = mix(col, c * vec3(0.25, 0.17, 0.12), valley * 0.85);
	col += mix(c, vec3(1.0), 0.5) * 0.3 * pow(diff, 3.0) * crest * clear;
	col *= 0.55 + 0.45 * smoothstep(-0.25, 0.3, p.y);
	return vec4(col, a);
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
		     : (k < 2.5 ? vec4(0.06, 4.0, 0.18, 0.1)
		     : (k < 3.5 ? vec4(0.63, 4.0, 0.15, 0.78)
		     : (k < 4.5 ? vec4(0.22, 0.0, 0.2, 0.42)
		     : vec4(0.43, 5.0, 0.1, 0.02)))));
	}
	if (fi > 0.5) {
		return k < 0.5 ? vec4(0.1, 2.0, 0.2, 0.15)
		     : (k < 1.5 ? vec4(0.86, 3.0, 0.22, 0.9)
		     : (k < 2.5 ? vec4(0.33, 2.0, 0.16, 0.3)
		     : (k < 3.5 ? vec4(0.7, 4.0, 0.13, 0.55)
		     : (k < 4.5 ? vec4(0.47, 4.0, 0.1, 0.05)
		     : vec4(0.57, 0.0, 0.1, 0.38)))));
	}
	return k < 0.5 ? vec4(0.53, 2.0, 0.1, 0.62)
	     : (k < 1.5 ? vec4(0.37, 3.0, 0.11, 0.85)
	     : (k < 2.5 ? vec4(0.16, 2.0, 0.1, 0.3)
	     : (k < 3.5 ? vec4(0.72, 3.0, 0.09, 0.1)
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
	// the hazy back ranks keep only their skyline
	if (fi < 1.5 && frow > 0.5)
		continue;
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
		float by = cr_topAt(fi, cx) - 0.15 * sz - frow * 0.1 * s;
		vec2 p = (q - vec2(cx, by)) / sz;
		if (p.y < -0.4 || p.y > 1.2)
			continue;
		float hue = fract(h * 5.3);
		float paa = aa / sz;
		float shade = 0.0;
		vec4 r = kind < 0.45 ? cr_thicket(p * 1.1, hue, paa, cc, sway)
		       : (kind < 0.65 ? cr_soft(p * 1.2, hue, paa, cc, sway)
		       : (kind < 0.8 ? cr_fan(p * 1.1, hue, paa, cc, sway) : cr_soft(p * 1.3, hue, paa, cc, sway)));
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
		float by = cr_topAt(fi, cx) - (kind < 0.5 ? 0.25 : 0.08) * sz;
		vec2 p = (q - vec2(cx, by)) / sz;
		if (p.y < -0.6 || p.y > 1.25)
			continue;
		float paa = aa / sz;
		float seed = fi * 7.0 + fk * 3.0 + 1.0;
		float shade = 0.0;
		vec4 r;
		if (kind < 0.5)
			r = cr_brain(p, ft.w, paa, seed, shade);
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
		if (length(q - C) > sc * 7.5)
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

// The reef moves only slowly (the surge), so it is worked out into buffers a quarter at a time: each
// tick redoes one tile in four (in diagonal bands), and the caustics and shafts are laid on as it
// is read. Back = the far and middle ranks, hazy, so kept at half size, finished (palette turned,
// water's blue laid over) and premultiplied, w = 1 + cover; front = the near rank at full size,
// stored at the palette's rest, w = 1 + cover in 31 steps; fish swim between. w is 0 until worked out.
// @state crBack 0.5
// @state crFront 1
// @step cr_fill_back -> crBack
// @step cr_fill_front -> crFront
vec4 cr_layers(vec2 uv, float i0, float i1, inout float fogOut)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = vec2(uv.x * asp, 1.0 - uv.y);
	float fade = 0.4 + 0.9 * crDepth;
	vec3 tops = vec3(cr_topAt(0.0, q.x), cr_topAt(1.0, q.x), cr_topAt(2.0, q.x));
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
		col = mix(col, vec3(luma(col)), far * 0.6);
		// the back ranks recede into soft blue silhouettes so the near corals stand out
		float rf = clamp(pow(far, 0.6) * 0.85 * fade, 0.0, 0.94);
		pre = pre * (1.0 - r.a) + col * r.a;
		fog = mix(fog, rf, r.a);
		a = a + r.a * (1.0 - a);
	}
	fogOut = fog;
	return vec4(pre / max(a, 0.0001), a);
}

// 1 when this texel is redone this tick (or has never been worked out)
float cr_due(vec2 uv, vec4 old, vec2 size)
{
	// in 16-texel tiles, so whole GPU groups skip together
	vec2 px = floor(uv * size / 16.0);
	float tick = floor(iTime * 60.0 + 0.5);
	return (old.w < 0.25 || fract((px.x + 2.0 * px.y + tick) / 4.0) < 0.15) ? 1.0 : 0.0;
}

vec4 cr_pack(vec4 r, float fog)
{
	return vec4(r.rgb, 1.0 + floor(r.a * 31.0 + 0.5) + min(fog, 0.95));
}

vec4 cr_fill_back(vec2 uv)
{
	vec4 o = crBack(uv);
	if (cr_due(uv, o, crBackSize) < 0.5)
		return o;
	float fog = 0.0;
	vec4 r = cr_layers(uv, 0.0, 1.0, fog);
	// the hazy back ranks are kept at half size, finished (palette turned, water's blue laid over)
	// and premultiplied, so they filter cleanly when read
	float base = cr_base();
	vec3 col = base != 0.0 ? hue_rotate(r.rgb, base) : r.rgb;
	col = mix(col, cr_water(1.0 - uv.y, 0.75), fog);
	return vec4(col * r.a, 1.0 + r.a);
}

vec4 cr_fill_front(vec2 uv)
{
	vec4 o = crFront(uv);
	if (cr_due(uv, o, crFrontSize) < 0.5)
		return o;
	float fog = 0.0;
	vec4 r = cr_layers(uv, 2.0, 2.0, fog);
	return cr_pack(r, fog);
}

// the shafts depend only on their angle from the sun, so their pattern is worked out once a tick
// along a line of angles and looked up
// @state crShaft 1024x1 full
// @step cr_shaft_fill -> crShaft
vec4 cr_shaft_fill(vec2 uv)
{
	float t = iTime;
	float ra = (uv.x - 0.5) * 6.2832;
	return vec4(cr_noise(vec2(ra * 9.0, t * 0.15)) * cr_noise(vec2(ra * 23.0 - t * 0.1, 3.0)), 0.0, 0.0, 1.0);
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
	float shaft = crShaft(vec2(ra / 6.2832 + 0.5, 0.5)).r;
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
	float ba = clamp(bk.w - 1.0, 0.0, 1.0);
	vec4 fr = crFront(uv);
	float fa = floor(max(fr.w - 1.0, 0.0)) / 31.0;
	float cl = (ba > 0.0 || fa > 0.0) ? cr_caustic(q * 9.0 + vec2(0.0, q.y * 6.0)) * (0.25 + 1.0 * crCaustics) : 0.0;
	if (base != 0.0) {
		fr.rgb = hue_rotate(fr.rgb, base);
	}
	if (ba > 0.0) {
		// (caustics and shafts reach the hazy ranks through the water's blue)
		vec3 col = bk.rgb / max(ba, 0.001);
		col += (col * cl * 0.6 + shaftCol * 0.4) * 0.3;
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
	vec3 tr = (prev(p + vec2(o.x, o.y)).rgb + prev(p - o).rgb) * 0.5;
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
	for (int k = 0; k < 4; k++) {
		float a = float(k) * 1.571 + 0.3;
		b += max(prev(uv + vec2(cos(a), sin(a)) * px).rgb - 0.6, 0.0);
	}
	c += b * 1.5 * (0.05 + 0.12 * crBloom);
	c = c / (1.0 + max(max(c.r, c.g), c.b) * 0.2) * 1.12;
	vec2 v = uv - 0.5;
	c *= 1.0 - 0.35 * dot(v, v) * 1.6;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
