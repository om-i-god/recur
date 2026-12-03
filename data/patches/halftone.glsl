// Halftone: the picture printed on a risograph. It is split into three spot-colour inks (by
// default fluorescent pink, medium blue and yellow) and each ink is laid down as its own screen
// of round dots at its own angle, the dots swelling where that ink is dense and shrinking to
// specks where it is light; where the screens overprint the inks mix into purples, greens and
// oranges on warm paper. As on a real riso the drums never quite line up: each ink sits a few
// pixels off its neighbours and the registration jumps with every new sheet, the ink coverage
// is uneven in streaks along the paper feed, and the dot edges are grainy.
// The feedback buffer keeps the last sheets, so each registration jump leaves a fading double
// print behind it.
// With an input selected the input is what gets printed: Input Feed (1 by default) puts it in
// fully, by its own alpha. Input Mix lays the clean, unprinted input back over the result on a
// square-law curve, so halfway still reads as a print. An input is screened a little coarser and
// its dots stop short of merging, so the paper shows between them even in full colour. With no
// input, glossy coloured balls bouncing over a bright gradient are printed instead.
// Core controls: Zoom / Rotate pull and turn the ghost sheets, Decay (with Ghost Sheets) sets
// how long a ghost lasts, Hue Shift turns the ghosts' colour.
// Macros: 1 dot size, 2 misregistration, 3 ink set (palette), 4 screen angle, 5 ink density,
// 6 ghost sheets, 7 sheets per second, 8 grain.

// @group Print
uniform float dotSize = 14.0; // @range 6 22 @macro 1 @label "Dot Size (px)"
uniform float misreg = 0.5; // @range 0 1 @macro 2 @label "Misregistration"
uniform float inkSet = 0.5; // @range 0 1 @macro 3 @label "Ink Set"
uniform float screenAngle = 0.0; // @range -0.8 0.8 @macro 4 @label "Screen Angle"
uniform float inkDensity = 0.5; // @range 0 1 @macro 5 @label "Ink Density"
uniform float ghostSheets = 0.5; // @range 0 1 @macro 6 @label "Ghost Sheets"
uniform float sheetRate = 4.0; // @range 0.5 7.5 @macro 7 @label "Sheets / s"
uniform float grain = 0.5; // @range 0 1 @macro 8 @label "Grain"
// @group Paper
uniform float paperWarmth = 0.5; // @range 0 1 @step 0.05 @label "Paper Warmth"
uniform float streaks = 0.5; // @range 0 1 @step 0.05 @label "Uneven Ink Streaks"
uniform float contrast = 1.2; // @range 0.5 2 @step 0.05 @label "Contrast"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float shapeSpeed = 0.5; // @range 0 1 @step 0.05 @label "Shape Speed (no input)"

// no input: glossy coloured balls bouncing over a bright diagonal gradient and a bold stripe
// The drums' misregistration only changes with each sheet, so the generate pass works it out once
// per frame into the bottom-left two pixels (ink 0's x and y and ink 1's x, then ink 1's y and ink
// 2's x and y); the print reads it back there and never samples the scene from the bottom row.
vec2 ht_drum(float fi, float sheet)
{
	return vec2(noise(vec2(sheet * 1.7, fi * 9.1)), noise(vec2(fi * 4.3, sheet * 2.3)));
}

vec4 generate(vec2 uv)
{
	if (uv.y * iResolution.y > iResolution.y - 1.0 && uv.x * iResolution.x < 2.0) {
		float sheet = floor(iTime * sheetRate);
		vec2 d1 = ht_drum(1.0, sheet);
		if (uv.x * iResolution.x < 1.0)
			return vec4(ht_drum(0.0, sheet), d1.x, 1.0);
		return vec4(d1.y, ht_drum(2.0, sheet), 1.0);
	}
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 p = (uv - 0.5) * asp;
	float t = iTime * (0.2 + 1.6 * shapeSpeed);
	vec3 c = mix(vec3(1.0, 0.85, 0.35), vec3(0.25, 0.75, 1.0), smoothstep(-0.6, 0.6, p.x * 0.7 - p.y));
	float stripe = smoothstep(0.012, 0.0, abs(abs(p.y + 0.15 * sin(p.x * 2.0 + t * 0.4)) - 0.36) - 0.04);
	c = mix(c, vec3(0.1, 0.2, 0.6), stripe);
	for (int i = 0; i < 4; i++) {
		float fi = float(i);
		vec2 ctr = vec2(sin(t * (0.41 + 0.13 * fi) + fi * 2.3) * 0.6, sin(t * (0.57 + 0.11 * fi) + fi * 1.7) * 0.25);
		float r = 0.13 + 0.035 * fi;
		vec2 d = (p - ctr) / r;
		float dd = dot(d, d);
		if (dd < 1.0) {
			vec3 n = vec3(d, sqrt(1.0 - dd));
			float lam = max(dot(n, normalize(vec3(-0.5, -0.6, 0.7))), 0.0);
			float spec = pow(max(dot(n, normalize(vec3(-0.3, -0.4, 1.0))), 0.0), 40.0);
			vec3 bc = hsv2rgb(vec3(fract(0.95 + fi * 0.27), 0.9, 1.0));
			vec3 shade = bc * (0.15 + 0.85 * lam) + vec3(spec);
			c = mix(c, shade, smoothstep(1.0, 0.94, dd));
		}
	}
	return vec4(c, 1.0);
}

vec3 ht_source(vec2 uv)
{
	vec4 inp = input(uv);
	// (the bottom row of the scene carries the drum offsets: dots there take the row above)
	vec3 s = mix(gen(vec2(uv.x, min(uv.y, 1.0 - 1.5 / iResolution.y))).rgb, inp.rgb, inp.a * inputFeed);
	return clamp((s - 0.5) * contrast + 0.5, vec3(0.0), vec3(1.0));
}

vec3 ht_paper_white()
{
	return vec3(1.0, 1.0 - 0.03 * paperWarmth, 1.0 - 0.12 * paperWarmth);
}

// the three riso inks (what each lets through), turned together by Ink Set
vec3 ht_ink(float k)
{
	float h = k < 0.5 ? 0.93 : (k < 1.5 ? 0.585 : 0.14);
	float s = k < 0.5 ? 0.78 : (k < 1.5 ? 0.95 : 0.95);
	float v = k < 0.5 ? 1.0 : (k < 1.5 ? 0.78 : 1.0);
	return max(hsv2rgb(vec3(fract(h + inkSet - 0.5), s, v)), vec3(0.04));
}

// how much of each ink a colour needs: the colour's optical density solved as a mix of the three
// inks' densities. r0..r2 are the rows of the inverse (cross products over the determinant),
// worked out once per pixel; this is one row times the colour's density, clamped to 0..1.
float ht_cover(vec3 col, vec3 row, vec3 paperW)
{
	vec3 d = -log(max(col, vec3(0.03)) / paperW);
	return clamp(dot(row, d), 0.0, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 res = iResolution;
	vec2 fp = uv * res;
	float sheet = floor(iTime * sheetRate);
	vec3 paper = ht_paper_white() * (0.96 + 0.04 * noise(fp * vec2(0.9, 0.12)));
	vec3 col = paper;
	float feedA = input(uv).a * inputFeed;
	// an input is screened a little coarser, so the print reads even on a small monitor (decided
	// once for the whole frame from a few spots of the input, so the screen never breaks up where
	// the input's own alpha varies)
	float inOn = step(0.5, inputFeed * max(max(input(vec2(0.5, 0.5)).a, input(vec2(0.25, 0.3)).a), max(input(vec2(0.75, 0.3)).a, max(input(vec2(0.25, 0.7)).a, input(vec2(0.75, 0.7)).a))));
	float s = floor(dotSize * mix(1.0, 1.35, inOn) * res.y / 720.0 + 0.5);
	vec3 pw = ht_paper_white();
	vec3 inkA = ht_ink(0.0);
	vec3 inkB = ht_ink(1.0);
	vec3 inkC = ht_ink(2.0);
	vec3 a = -log(inkA);
	vec3 b = -log(inkB);
	vec3 cc = -log(inkC);
	float det = dot(a, cross(b, cc));
	float by = 1.0 - 0.5 / res.y;
	vec3 dr0 = gen(vec2(0.5 / res.x, by)).rgb;
	vec3 dr1 = gen(vec2(1.5 / res.x, by)).rgb;
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec3 row = (fi < 0.5 ? cross(b, cc) : (fi < 1.5 ? cross(cc, a) : cross(a, b))) / det;
		vec3 ink = fi < 0.5 ? inkA : (fi < 1.5 ? inkB : inkC);
		// this ink's drum: off by a few pixels, jumping with every sheet
		vec2 drum = fi < 0.5 ? dr0.rg : (fi < 1.5 ? vec2(dr0.b, dr1.r) : dr1.gb);
		vec2 off = (drum - 0.5) * misreg * 18.0 * res.y / 720.0;
		off += vec2(fi - 1.0, 0.5 - abs(fi - 1.0)) * misreg * 3.0;
		float ang = screenAngle + (fi < 0.5 ? 1.31 : (fi < 1.5 ? 0.26 : 0.0));
		vec2 g = rot(fp - off, ang) / s;
		vec2 cell = floor(g) + 0.5;
		vec2 cuv = (rot(cell * s, -ang) + off) / res;
		float cov = ht_cover(ht_source(cuv), row, pw);
		// ink density: uneven in streaks along the paper feed
		float dens = mix(0.6, 1.25, inkDensity) * (1.0 - streaks * 0.3 * noise(vec2(fp.x * 0.015 + fi * 7.0, fp.y * 0.0015 + sheet * 0.3)));
		// (an input's dots stop short of merging, so paper shows between them even in full colour)
		float r = sqrt(cov) * mix(0.74, 0.56, feedA) * s;
		float dist = length(g - cell) * s + (rc_hash(floor(fp) + fi * 31.7 + sheet) - 0.5) * grain * 2.2;
		float dotm = smoothstep(r + 0.8, r - 0.8, dist) * step(0.02, cov);
		col *= mix(vec3(1.0), ink, clamp(dotm * dens, 0.0, 1.0));
	}
	// last sheets linger as fading ghost prints (an empty buffer starts on the fresh print)
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 ghost = prev(p).rgb;
	if (hueShift != 0.0)
		ghost = hue_rotate(ghost, hueShift);
	float keep = pow(decay, f60) * mix(0.0, 0.85, ghostSheets) * step(0.001, dot(prev(uv).rgb, vec3(1.0)));
	vec3 c = mix(col, min(col, ghost), keep);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// Input Mix: the clean input comes back on a square-law curve (halfway is a quarter), so the
	// print holds until the control is well up
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inputMix * inp.a);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
