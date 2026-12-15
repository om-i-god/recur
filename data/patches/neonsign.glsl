// Neon Sign: a commissioned glass neon emblem mounted on an old brick wall at night, as a photograph
// sees it. Three emblems (no words, no letters): Sunrise, a striped sun rising over rolling waves
// inside a double ring with its rays fanned round it; Palm & Moon, a palm on a little island under
// a crescent moon inside a double arch; and Eye, an almond eye in a double outline with lashes, a
// ringed iris and a filled pupil, flanked by four-pointed stars. Each is bent in three or four
// tube colours; every tube has a white-hot core fading to its colour at the glass edge and a soft
// coloured glow, the light spills over the bricks around it, catching each brick's worn face and
// leaving the mortar in shadow, and the colours mix where the tubes' light overlaps. The glass
// stands off the wall on little clear holders and cables hang down from the sign. The gas buzzes:
// the glow trembles, now and then a tube flickers, and every so often the accent run (the rays,
// the moon, the stars) drops out and stutters back on.
// The feedback buffer holds a faint afterglow of the tubes, so a flicker leaves a soft trace.
// Core controls: Zoom / Rotate pull and turn the afterglow, Decay sets how long it lingers, Hue
// Shift turns the tubes' colours, Input Mix pastes the input onto the wall as a poster lit by the sign.
// Macros: 1 glow, 2 flicker, 3 tube palette, 4 light spill, 5 tube thickness, 6 stutter rate (how
// often the accent drops out), 7 wall light (street light on the bricks), 8 brick colour.

// @group Sign
uniform float nsGlow = 0.5; // @range 0 1 @macro 1 @label "Glow"
uniform float nsFlicker = 0.5; // @range 0 1 @macro 2 @label "Flicker"
uniform float nsPalette = 0.5; // @range 0 1 @macro 3 @label "Tube Palette"
uniform float nsSpill = 0.5; // @range 0 1 @macro 4 @label "Light Spill"
uniform float nsThick = 0.5; // @range 0 1 @macro 5 @label "Tube Thickness"
uniform float nsStutter = 0.5; // @range 0 1 @macro 6 @label "Stutter Rate"
uniform float nsWall = 0.5; // @range 0 1 @macro 7 @label "Wall Light"
uniform float nsBrick = 0.5; // @range 0 1 @macro 8 @label "Brick Colour"
// @group Look
uniform float nsSize = 1.0; // @range 0.6 1.3 @step 0.01 @label "Sign Size"
uniform float nsAfter = 0.5; // @range 0 1 @step 0.05 @label "Afterglow"
uniform float nsCables = 1.0; // @range 0 1 @step 1 @toggle @label "Cables"
uniform float nsEmblem = 0.0; // @range 0 2 @step 1 @int @label "Emblem (Sunrise / Palm & Moon / Eye)"

float ns_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float ns_seg(vec2 p, vec2 a, vec2 b)
{
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * h);
}

// an arc of the circle (c, r) centred on angle ang (radians, y down) spanning +-hspan
float ns_arc(vec2 p, vec2 c, float r, float ang, float hspan)
{
	vec2 d = p - c;
	float l = length(d);
	if (dot(d, vec2(cos(ang), sin(ang))) >= l * cos(hspan))
		return abs(l - r);
	vec2 e1 = c + r * vec2(cos(ang + hspan), sin(ang + hspan));
	vec2 e2 = c + r * vec2(cos(ang - hspan), sin(ang - hspan));
	return min(length(p - e1), length(p - e2));
}

// a quadratic curve a -> b (pulled toward ctrl), as 6 chords
float ns_bez(vec2 p, vec2 a, vec2 ctrl, vec2 b)
{
	float d = 1e5;
	vec2 pa = a;
	for (int i = 1; i <= 6; i++) {
		float t = float(i) / 6.0;
		vec2 pb = mix(mix(a, ctrl, t), mix(ctrl, b, t), t);
		d = min(d, ns_seg(p, pa, pb));
		pa = pb;
	}
	return d;
}

// a wavy run y = y0 + amp sin(x freq + ph) between x0 and x1
float ns_wave(vec2 p, float y0, float amp, float freq, float ph, float x0, float x1)
{
	float xc = clamp(p.x, x0, x1);
	float fy = y0 + amp * sin(xc * freq + ph);
	if (p.x < x0 || p.x > x1)
		return length(p - vec2(xc, fy));
	float sl = amp * freq * cos(xc * freq + ph);
	return abs(p.y - fy) / sqrt(1.0 + sl * sl);
}

// a four-pointed star outline at c, outer radius r
float ns_star(vec2 p, vec2 c, float r)
{
	float d = 1e5;
	vec2 pa = c + vec2(0.0, -r);
	for (int i = 1; i <= 8; i++) {
		float a = float(i) * 0.7854 - 1.5708;
		float rr = rc_mod(float(i), 2.0) > 0.5 ? r * 0.28 : r;
		vec2 pb = c + rr * vec2(cos(a), sin(a));
		d = min(d, ns_seg(p, pa, pb));
		pa = pb;
	}
	return d;
}

// The emblems. Each gives the distance to its four tube runs: .x colour A, .y colour B,
// .z colour C (the outline), .w the accent run that drops out and stutters back on.
// Emblem 0, Sunrise: a striped sun rising over rolling waves inside a double ring, its rays
// flickering around it
vec4 ns_sunrise(vec2 p)
{
	vec2 sc = vec2(0.0, 0.07);
	float A = ns_arc(p, sc, 0.19, -1.5708, 1.5708);
	for (int k = 1; k <= 4; k++) {
		float dy = 0.036 * float(k);
		float hw = sqrt(0.19 * 0.19 - dy * dy) - 0.025;
		A = min(A, ns_seg(p, sc + vec2(-hw, -dy), sc + vec2(hw, -dy)));
	}
	float D = 1e5;
	for (int k = 0; k < 9; k++) {
		float a = -3.1416 + 0.3 + float(k) * (3.1416 - 0.6) / 8.0;
		vec2 dir = vec2(cos(a), sin(a));
		float len = rc_mod(float(k), 2.0) > 0.5 ? 0.05 : 0.085;
		D = min(D, ns_seg(p, sc + dir * 0.225, sc + dir * (0.225 + len)));
	}
	float B = ns_seg(p, vec2(-0.33, 0.07), vec2(0.33, 0.07));
	for (int k = 0; k < 3; k++) {
		float y = 0.13 + 0.065 * float(k);
		float hw = sqrt(0.37 * 0.37 - y * y) - 0.03;
		B = min(B, ns_wave(p, y, 0.012, 17.0, float(k) * 1.7, -hw, hw));
	}
	float l = length(p);
	float C = min(abs(l - 0.40), abs(l - 0.435));
	return vec4(A, B, C, D);
}

// Emblem 1, Palm & Moon: a palm on a little island under a crescent moon, framed by a double arch
vec4 ns_palm(vec2 p)
{
	// the arch: a box under a hspan circle
	float w = 0.34;
	float yc = -0.06;
	float yb = 0.38;
	vec2 bq = abs(p - vec2(0.0, (yc + yb) * 0.5)) - vec2(w, (yb - yc) * 0.5);
	float sdBox = length(max(bq, vec2(0.0))) + min(max(bq.x, bq.y), 0.0);
	float sdArch = min(sdBox, length(p - vec2(0.0, yc)) - w);
	float C = min(abs(sdArch), abs(sdArch - 0.035));
	// water lines either side of the island, in the arch's colour
	C = min(C, ns_wave(p, 0.33, 0.008, 22.0, 0.0, -0.3, -0.16));
	C = min(C, ns_wave(p, 0.33, 0.008, 22.0, 2.0, 0.12, 0.3));
	// trunk (two lines), the island
	vec2 base = vec2(-0.02, 0.29);
	vec2 crown = vec2(-0.06, -0.14);
	float A = ns_bez(p, base, vec2(-0.17, 0.06), crown);
	A = min(A, ns_bez(p, base + vec2(0.035, 0.0), vec2(-0.135, 0.06), crown + vec2(0.02, 0.0)));
	A = min(A, ns_arc(p, vec2(-0.01, 0.52), 0.22, -1.5708, 0.72));
	// fronds
	vec2 cr = crown + vec2(0.01, -0.01);
	float B = ns_bez(p, cr, vec2(-0.2, -0.27), vec2(-0.31, -0.1));
	B = min(B, ns_bez(p, cr, vec2(-0.18, -0.15), vec2(-0.25, -0.0)));
	B = min(B, ns_bez(p, cr, vec2(-0.08, -0.3), vec2(-0.2, -0.32)));
	B = min(B, ns_bez(p, cr, vec2(0.06, -0.24), vec2(0.15, -0.08)));
	B = min(B, ns_bez(p, cr, vec2(0.03, -0.12), vec2(0.07, 0.03)));
	// the moon
	float d1 = length(p - vec2(0.19, -0.24)) - 0.085;
	float d2 = length(p - vec2(0.235, -0.27)) - 0.075;
	float D = abs(max(d1, -d2));
	return vec4(A, B, C, D);
}

// Emblem 2, Eye: an almond eye in a double outline with lashes, a ringed iris and a filled pupil,
// and two four-pointed stars that flash
vec4 ns_eye(vec2 p)
{
	float c = 0.525;
	float R = 0.725;
	float sd = max(length(p - vec2(0.0, c)) - R, length(p + vec2(0.0, c)) - R);
	float C = min(abs(sd), abs(sd - 0.04));
	float B = min(abs(length(p) - 0.15), abs(length(p) - 0.118));
	float lp = length(p);
	float A = min(min(abs(lp - 0.022), abs(lp - 0.048)), abs(lp - 0.074));
	for (int k = 0; k < 7; k++) {
		float x = -0.3 + 0.1 * float(k);
		float ytop = c - sqrt(R * R - x * x) - 0.04;
		vec2 nrm = normalize(vec2(x, ytop - c));
		vec2 s0 = vec2(x, ytop) + nrm * 0.025;
		A = min(A, ns_seg(p, s0, s0 + nrm * (0.05 + 0.02 * (1.0 - abs(x) * 3.0))));
	}
	float D = min(ns_star(p, vec2(0.5, -0.27), 0.1), ns_star(p, vec2(-0.52, 0.27), 0.06));
	return vec4(A, B, C, D);
}

vec4 ns_emblemDist(vec2 p)
{
	if (nsEmblem < 0.5)
		return ns_sunrise(p);
	if (nsEmblem < 1.5)
		return ns_palm(p);
	return ns_eye(p);
}

// each emblem's tube colours (hues of A, B, C, accent)
vec4 ns_emblemHues()
{
	if (nsEmblem < 0.5)
		return vec4(0.07, 0.58, 0.47, 0.13);
	if (nsEmblem < 1.5)
		return vec4(0.05, 0.33, 0.92, 0.14);
	return vec4(0.76, 0.5, 0.9, 0.14);
}

// the clear holders that clip each emblem's glass to the wall
float ns_holders(vec2 p)
{
	float h = 1e5;
	if (nsEmblem < 0.5) {
		h = min(h, length(abs(p) - vec2(0.2952, 0.2952)));
		h = min(h, length(p - vec2(0.0, -0.038)));
		h = min(h, length(abs(p - vec2(0.0, 0.07)) - vec2(0.25, 0.0)));
	} else if (nsEmblem < 1.5) {
		h = min(h, length(abs(p - vec2(0.0, 0.16)) - vec2(0.3575, 0.0)));
		h = min(h, length(p - vec2(0.0, -0.4175)));
		h = min(h, length(p - vec2(-0.09, 0.1)));
		h = min(h, length(p - vec2(0.105, -0.24)));
	} else {
		h = min(h, length(p - vec2(0.0, -0.22)));
		h = min(h, length(p - vec2(0.0, 0.22)));
		h = min(h, length(abs(p) - vec2(0.134, 0.0)));
		h = min(h, length(p - vec2(0.5, -0.27)));
	}
	return h;
}

vec3 ns_tubeCol(float h)
{
	return hsv2rgb(vec3(fract(h + nsPalette - 0.5 + iHuePhase), 0.95, 1.0));
}

// the gas: a steady buzz, a flicker now and then, and for the accent a dropout that stutters back
float ns_power(float k, float t)
{
	float buzz = 1.0 - 0.06 * nsFlicker * (0.5 + 0.5 * sin(t * 120.0 + k * 3.0)) * noise(vec2(t * 9.0, k * 7.0));
	float fl = noise(vec2(t * 1.3 + k * 11.0, k * 3.0));
	float flick = smoothstep(0.74 - 0.14 * nsFlicker, 0.84, fl) * step(0.5, noise(vec2(t * 30.0, k * 5.0)));
	buzz *= 1.0 - flick * 0.55 * nsFlicker;
	return buzz;
}

float ns_accentPower(float t)
{
	// a cycle every few seconds: off, then stutters on
	float per = mix(14.0, 3.5, nsStutter);
	float c = t / per;
	float ph = fract(c) * per;
	float cyc = floor(c);
	if (ns_hash(vec2(cyc, 2.0)) > 0.4 + 0.5 * nsStutter)
		return 1.0;
	float off = step(ph, 0.5);
	float stut = step(0.5, ph) * step(ph, 1.4) * step(0.45, noise(vec2(t * 22.0, cyc)));
	float on = step(1.4, ph);
	return max(stut, on) * (1.0 - off) + 0.04 * off;
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float t = iTime;
	// a hand-held camera: the frame drifts and breathes a little
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	q = rot(q, 0.006 * sin(t * 0.23)) * (1.0 + 0.012 * sin(t * 0.17));
	q += vec2(sin(t * 0.31) + 0.4 * sin(t * 0.83), sin(t * 0.27 + 1.0) + 0.4 * sin(t * 0.71)) * 0.006;
	vec2 p = q / nsSize;
	float px = 1.0 / (iResolution.y * nsSize);
	float R = 0.0065 + 0.007 * nsThick;

	// --- the wall: bricks in running bond
	vec2 bsz = vec2(0.135, 0.052);
	vec2 bp = q / bsz;
	float row = floor(bp.y);
	bp.x += rc_mod(row, 2.0) * 0.5;
	vec2 cell = floor(bp);
	vec2 f = fract(bp);
	float bh = ns_hash(cell + 3.0);
	vec2 eg = min(f, 1.0 - f) * bsz; // distance to the brick's edges
	float mortar = 0.004 + 0.002 * noise(q * 60.0);
	float face = smoothstep(mortar, mortar + 0.004, min(eg.x, eg.y));
	float rough = noise(q * 90.0 + bh * 10.0) * 0.6 + noise(q * 230.0) * 0.4;
	vec3 brickA = hsv2rgb(vec3(fract(0.02 + (nsBrick - 0.5) * 0.12), mix(0.35, 0.75, nsBrick), 1.0));
	vec3 alb = brickA * (0.55 + 0.35 * bh) * (0.75 + 0.4 * rough);
	alb = mix(vec3(0.42, 0.4, 0.38) * (0.6 + 0.3 * rough), alb, face);
	if (inputMix > 0.0) {
		// the poster, pasted over the bricks (the mortar still shows through its paper)
		vec4 inp = input(uv);
		alb = mix(alb, inp.rgb * (0.85 + 0.15 * face), inputMix * inp.a);
	}
	// the bevel: brick edges turn away, so the light rakes them
	vec2 bev = vec2(f.x < 0.5 ? -1.0 : 1.0, f.y < 0.5 ? -1.0 : 1.0) * smoothstep(0.02, 0.0, eg - mortar);

	// --- the tubes
	vec4 dist = ns_emblemDist(p);
	vec4 hues = ns_emblemHues();
	vec3 c0 = ns_tubeCol(hues.x);
	vec3 c1 = ns_tubeCol(hues.y);
	vec3 c2 = ns_tubeCol(hues.z);
	vec3 c3 = ns_tubeCol(hues.w);
	vec3 col0 = c0 * ns_power(0.0, t);
	vec3 col1 = c1 * ns_power(1.0, t);
	vec3 col2 = c2 * ns_power(2.0, t);
	vec3 col3 = c3 * ns_power(3.0, t) * ns_accentPower(t);
	// the gas: faint striations drifting through the glass
	float stri = 1.0 + 0.06 * sin((p.x + p.y) * 70.0 - t * 2.3);
	// the glow and the light on the wall
	float gw = 0.01 + 0.018 * nsGlow;
	float gw2 = gw * 3.5;
	vec3 glow = col0 * (exp(-dist.x / gw) + 0.35 * exp(-dist.x / gw2))
		  + col1 * (exp(-dist.y / gw) + 0.35 * exp(-dist.y / gw2))
		  + col2 * (exp(-dist.z / gw) + 0.35 * exp(-dist.z / gw2))
		  + col3 * (exp(-dist.w / gw) + 0.35 * exp(-dist.w / gw2));
	float sw = 0.07 + 0.12 * nsSpill;
	vec3 spill = col0 * exp(-dist.x / sw) * 0.8 + col1 * exp(-dist.y / sw) * 0.8 + col2 * exp(-dist.z / sw)
		   + col3 * exp(-dist.w / sw) * 0.7;
	spill *= 0.3 + 0.9 * nsSpill;
	// a street light from the upper left
	vec3 street = vec3(1.0, 0.75, 0.5) * (0.03 + 0.12 * nsWall) * (0.6 + 0.6 * smoothstep(0.9, -0.6, q.x + q.y));
	float rake = 1.0 + 0.5 * dot(bev, normalize(-q + 0.001)) * face;
	vec3 wall = alb * (street * (1.0 + 0.4 * dot(bev, vec2(-0.7, -0.7))) + spill * rake) * (0.55 + 0.45 * face);
	vec3 col = wall;

	// the holders: little clear standoffs where the glass is clipped to the wall
	float hold = ns_holders(p);
	float hr = R * 2.2;
	// their shadow on the bricks from the street light
	col *= 1.0 - 0.55 * smoothstep(hr * 1.8, hr * 0.8, hold) * (0.3 + nsWall);
	float hm = smoothstep(hr, hr - px * 1.5, hold);
	vec3 holderCol = (vec3(0.14) + glow * 0.7) * (0.6 + 1.0 * smoothstep(0.45, 0.85, hold / hr));
	col = mix(col, holderCol, hm);

	// a tube: white-hot core, coloured at the glass edge
	float dmin = min(min(dist.x, dist.y), min(dist.z, dist.w));
	vec3 tc = col3;
	if (dist.x <= dmin + 0.00001)
		tc = col0;
	else if (dist.y <= dmin + 0.00001)
		tc = col1;
	else if (dist.z <= dmin + 0.00001)
		tc = col2;
	tc *= stri;
	float across = clamp(dmin / R, 0.0, 1.0);
	float pw = max(max(tc.r, tc.g), tc.b);
	vec3 core = mix(mix(vec3(1.0), tc, 0.25) * pw * 1.5, tc * 1.1, smoothstep(0.05, 0.55, across));
	core *= 1.0 - 0.35 * smoothstep(0.7, 1.0, across);
	// an unlit tube still shows as pale glass
	core = max(core, vec3(0.06) + glow * 0.1 + vec3(0.18) * smoothstep(0.6, 0.0, abs(across - 0.45)) * (0.15 + nsWall));
	float tm = smoothstep(R, R - px * 1.5, dmin);
	col = col + glow * (1.0 - tm) * (0.4 + 0.6 * nsGlow);
	col = mix(col, core, tm);

	// the cables, hanging from the bottom of the border down out of frame
	float cy = nsEmblem < 0.5 ? 0.44 : (nsEmblem < 1.5 ? 0.4 : 0.2);
	if (nsCables > 0.5 && p.y > cy - 0.01) {
		for (int i = 0; i < 2; i++) {
			float fi = float(i);
			float x0 = (fi < 0.5 ? -0.12 : 0.1) * (nsEmblem > 1.5 ? 2.5 : 1.0);
			float x = x0 + 0.035 * sin((p.y - cy) * 5.0 + fi) * (p.y - cy) * 3.0 + 0.01 * fi;
			float cd = abs(p.x - x);
			float cr = 0.0035;
			float cm = smoothstep(cr, cr - px * 1.5, cd);
			vec3 cc = vec3(0.02) + spill * 0.08 + vec3(0.3) * smoothstep(cr, 0.0, abs(p.x - x + cr * 0.4)) * (0.1 + 0.3 * nsWall);
			col *= 1.0 - 0.4 * smoothstep(cr * 4.0, cr, abs(p.x - x - 0.006)) * (1.0 - cm);
			col = mix(col, cc, cm);
		}
	}
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec3 c = gen(uv).rgb;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 ghost = prev(p).rgb;
	if (hueShift != 0.0)
		ghost = hue_rotate(ghost, hueShift);
	float keep = pow(decay, f60) * nsAfter * 0.75 * step(0.001, dot(prev(uv).rgb, vec3(1.0)));
	vec3 trail = max(ghost - c, vec3(0.0)) * keep;
	return vec4(c + trail, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// a photographic shoulder: the cores burn out to white, the glow stays coloured
	c = 1.0 - exp(-c * 1.15);
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.45 * dot(q, q);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
