// Plankton: a night sea seen from above, full of bioluminescent plankton that light up wherever the
// water is disturbed. Waves roll up the frame and break in ragged stretches, their lips spraying
// light and leaving lacy, fraying foam that glows and slowly drifts apart; manta rays glide through,
// dark shapes seen only against the light their wingtips stir, trailing curling eddies of glow;
// now and then something breaks the surface and a faint glow spreads out from it. Every
// disturbance glows hot cyan-white, cools to green and deep blue and fades, and the glow is
// speckled with sparkling points as single cells flash. Under the glow the water is a deep teal
// and indigo, its surface rippling with moving wavelets that catch a faint sky sheen.
// The glow lives in a reduced-resolution simulation buffer (.r how much light, .g how fresh): each tick
// it is carried along by the current (a slow curling flow plus the eddies off each ray's wingtips
// and the surge behind each wave), cools and fades, and fresh light is added where the water is
// stirred.
// The surface, the colours and the sparkles are drawn in the output.
// Core controls: Zoom spreads the glow out from the centre above its resting 1.01 and gathers it
// below, Rotate swirls it round the centre, Decay (with Glow Life) sets how long it lingers, Hue
// Shift turns the glow's colour, Input Mix lets the input's bright parts stir the water.
// Macros: 1 stir (the rays' speed and wake), 2 surf (breaking waves), 3 ripples, 4 palette,
// 5 glow life, 6 sparkle, 7 current (how much the flow curls the glow), 8 water (surface detail).

// @group Sea
uniform float plStir = 0.5; // @range 0 1 @macro 1 @label "Stir (Rays)"
uniform float plSurf = 0.5; // @range 0 1 @macro 2 @label "Surf"
uniform float plRipples = 0.5; // @range 0 1 @macro 3 @label "Ripples"
uniform float plPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float plLife = 0.5; // @range 0 1 @macro 5 @label "Glow Life"
uniform float plSparkle = 0.5; // @range 0 1 @macro 6 @label "Sparkle"
uniform float plCurrent = 0.5; // @range 0 1 @macro 7 @label "Current"
uniform float plWater = 0.5; // @range 0 1 @macro 8 @label "Water"
// @group Look
uniform float plSwimmers = 2.0; // @range 0 3 @step 1 @int @label "Rays"
uniform float plGlow = 1.0; // @range 0.3 2 @step 0.05 @label "Glow Brightness"
uniform float plDepth = 0.5; // @range 0 1 @step 0.05 @label "Water Colour"

float pl_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// value noise on the cheap arithmetic hash (no sin), used everywhere in this patch
float pl_noise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = pl_hash(i);
	float b = pl_hash(i + vec2(1.0, 0.0));
	float c = pl_hash(i + vec2(0.0, 1.0));
	float d = pl_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float pl_clock()
{
	return iTime * (0.35 + 0.9 * plStir) + 40.0;
}

// ray i's position at time t (aspect space, centred): a long, slow looping glide
vec2 pl_swimPos(float fi, float t)
{
	float a = 0.11 + 0.03 * fi;
	float b = 0.08 + 0.025 * fi;
	float s = fi * 2.1 + 0.7;
	return vec2(0.62 * sin(t * a + s) + 0.1 * sin(t * a * 2.7 + s * 3.0),
		    0.3 * sin(t * b + s * 1.9) + 0.06 * sin(t * b * 3.1 + s));
}

// ray i's heading (unit) from its position p0 now
vec2 pl_heading(float fi, float t, vec2 p0)
{
	vec2 d = pl_swimPos(fi, t + 0.05) - p0;
	return d / (length(d) + 0.000001);
}

// a ray's half span, its wings beating slowly
float pl_span(float fi)
{
	return (0.1 + 0.02 * fi) * (0.9 + 0.1 * sin(iTime * 1.6 + fi * 2.0));
}

// how much of a ray covers d (d = point - ray centre, h = heading): seen from above, wide
// swept-back wings with a rounded leading edge, pointed tips and a whip of a tail
float pl_rayMask(vec2 d, vec2 h, float span)
{
	float u = dot(d, h) / span;
	float v = abs(dot(d, vec2(-h.y, h.x))) / span;
	float vc = min(v, 1.0);
	float front = 0.42 - 0.42 * vc - 0.45 * vc * vc;
	float back = -0.36 + 0.3 * vc - 0.4 * vc * vc;
	// the body: a raised head between the wings, a thicker trunk behind
	front += 0.08 * (1.0 - smoothstep(0.08, 0.24, vc));
	back -= 0.14 * (1.0 - smoothstep(0.12, 0.32, vc));
	float e = 0.025;
	float body = smoothstep(front + e, front - e, u) * smoothstep(back - e, back + e, u) * smoothstep(1.0, 0.96, v);
	float tail = smoothstep(0.025, 0.0, v) * smoothstep(-1.4, -0.35, u) * step(u, -0.3);
	return max(body, tail * 0.8);
}

// the surf: wave front k's distance across the frame (along its travel), and how far through
// its run it is (0..1)
vec2 pl_front(float k, float t)
{
	float per = 11.0;
	float ph = fract(t / per + k * 0.25);
	return vec2(-0.85 + ph * 1.7, ph);
}

vec2 pl_surfDir()
{
	return normalize(vec2(0.3, -1.0));
}

// fresh light this frame (.r amount, .g freshness), worked out in the feedback step itself so the
// frame costs one pass less
vec4 pl_emit(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	float t = iTime;
	float e = 0.0;
	// rays: the water churns off their wingtips and the trailing edges of their wings
	float ts = pl_clock();
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		if (fi > plSwimmers - 0.5)
			break;
		vec2 sp0 = pl_swimPos(fi, ts);
		vec2 d = q - sp0;
		if (dot(d, d) > 0.06)
			continue;
		float span = pl_span(fi);
		vec2 h = pl_heading(fi, ts, sp0);
		vec2 sd = vec2(-h.y, h.x);
		float churn = pl_noise(q * 60.0 + fi * 9.0) * pl_noise(q * 27.0 - fi * 4.0) * 2.5;
		vec2 t1 = d - (sd * span * 0.97 - h * span * 0.45);
		vec2 t2 = d - (-sd * span * 0.97 - h * span * 0.45);
		float tips = exp(-dot(t1, t1) / 0.0004) + exp(-dot(t2, t2) / 0.0004);
		float u = dot(d, h) / span;
		float v = abs(dot(d, sd)) / span;
		// just behind the swept trailing edge of each wing
		float vm = min(v, 1.0);
		float ub = u - (-0.42 + 0.3 * vm - 0.4 * vm * vm);
		float wash = exp(-ub * ub / 0.01) * smoothstep(1.05, 0.2, v);
		e += (tips * 0.45 + wash * 0.3) * churn * (0.15 + 0.3 * plStir);
	}
	// the surf: breaking sections flare along each front, foam behind it
	vec2 D = pl_surfDir();
	vec2 Dp = vec2(-D.y, D.x);
	float s = dot(q, D);
	float lat = dot(q, Dp);
	for (int k = 0; k < 4; k++) {
		float fk = float(k);
		vec2 fr = pl_front(fk, t);
		float rel0 = fr.x - s;
		// the wobble only pushes the front back (0 to 0.19): skip what it cannot reach, octave by octave
		if (rel0 < -0.23 || rel0 > 0.14)
			continue;
		float wob = 0.09 * pl_noise(vec2(lat * 1.2 + fk * 7.0, t * 0.05));
		if (rel0 + wob < -0.14 || rel0 + wob > 0.14)
			continue;
		wob += 0.05 * pl_noise(vec2(lat * 5.0 + fk * 3.0, t * 0.2)) + 0.035 * pl_noise(vec2(lat * 11.0 - fk, t * 0.35))
		     + 0.015 * pl_noise(vec2(lat * 26.0, t * 0.5 + fk));
		float fp = fr.x + wob;
		float rel = fp - s; // > 0 behind the front
		if (rel < -0.04 || rel > 0.14)
			continue;
		float life = smoothstep(0.0, 0.12, fr.y) * smoothstep(1.0, 0.85, fr.y);
		// only some stretches of each wave are breaking at any moment
		float brk = smoothstep(0.35, 0.75, pl_noise(vec2(lat * 2.2 + fk * 13.0, t * 0.3 + fk * 5.0)));
		// lacy foam, fixed in the water, lit up as the broken water churns through it
		vec2 fq = q * 16.0 + fk * 20.0;
		float l1 = 1.0 - abs(pl_noise(fq) * 2.0 - 1.0);
		float l2 = 1.0 - abs(pl_noise(rot(fq, 0.7) * 2.1 + 5.0) * 2.0 - 1.0);
		float lace = pow(l1, 6.0) + 0.6 * pow(l2, 8.0);
		float patchy = smoothstep(0.25, 0.65, pl_noise(q * 7.0 + vec2(fk * 9.0, t * 0.1)));
		// the breaking lip: ragged, spraying a little ahead, never a clean line
		float fray = pl_noise(vec2(lat * 18.0, fk * 5.0 + t * 0.2));
		float ragged = 0.2 + 1.6 * lace + 0.6 * fract(fray * 7.0);
		float lip = exp(-rel * rel / 0.00025) * ragged;
		float foam = smoothstep(-0.01, 0.01 + 0.04 * fray, rel) * exp(-rel / 0.045) * lace * (0.4 + 0.9 * patchy);
		e += (lip * 0.35 + foam * 0.9) * brk * life * (0.15 + 0.9 * plSurf);
	}
	// ripples: something breaks the surface, and a ring of light runs out
	for (int j = 0; j < 4; j++) {
		float fj = float(j);
		float per = mix(7.0, 2.2, plRipples) * (1.0 + 0.3 * fj);
		float cyc = floor(t / per + fj * 0.37);
		float age = (fract(t / per + fj * 0.37)) * per;
		if (pl_hash(vec2(cyc, fj + 3.0)) > 0.3 + 0.6 * plRipples)
			continue;
		vec2 c = (vec2(pl_hash(vec2(cyc, fj)), pl_hash(vec2(fj, cyc + 9.0))) - 0.5) * vec2(asp * 0.85, 0.8);
		vec2 dc = q - c;
		float r = length(dc);
		if (abs(r - 0.6 * (0.012 + 0.09 * sqrt(age))) > 0.6 * (0.012 + 0.09 * sqrt(age)) + 0.05)
			continue;
		// a faint, soft ring of light runs out and spreads into a glow
		vec2 dir = dc / (r + 0.0001);
		float rad = 0.012 + 0.09 * sqrt(age);
		float rw = 0.012 + 0.012 * age;
		float r1 = (r - rad) / rw;
		float ring = exp(-r1 * r1) * (0.5 + 0.5 * pl_noise(dir * 2.0 + cyc * 3.3 + fj));
		e += ring * exp(-age * 1.2) * 0.035 * (0.3 + plRipples);
	}
	if (inputMix > 0.0) {
		vec4 inp = input(uv);
		e += smoothstep(0.55, 0.95, luma(inp.rgb)) * inputMix * inp.a * 0.15;
	}
	return vec4(e, e, 0.0, 1.0);
}

// the current (aspect units per tick): a slow curling flow, the eddies off each ray and the
// surge behind each wave
vec2 pl_flow(vec2 q, float t)
{
	float e = 0.03;
	vec2 cq = q * 2.2 + vec2(t * 0.02, -t * 0.015);
	float n0 = pl_noise(cq);
	float nx = pl_noise(cq + vec2(e, 0.0));
	float ny = pl_noise(cq + vec2(0.0, e));
	vec2 v = vec2(ny - n0, -(nx - n0)) / e * 0.0007 * (0.3 + 1.4 * plCurrent);
	v += vec2(0.00012, -0.00018);
	float ts = pl_clock();
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		if (fi > plSwimmers - 0.5)
			break;
		vec2 sp0 = pl_swimPos(fi, ts);
		vec2 d = q - sp0;
		float d2 = dot(d, d);
		if (d2 > 0.05)
			continue;
		// dragged along under the body, and spun off each wingtip in opposite eddies
		float span = pl_span(fi);
		vec2 h = pl_heading(fi, ts, sp0);
		vec2 sd = vec2(-h.y, h.x);
		v += h * exp(-d2 / (span * span)) * 0.0008 * (0.4 + 0.9 * plStir);
		for (int k = 0; k < 2; k++) {
			float sgn = k == 0 ? 1.0 : -1.0;
			vec2 tp = d - (sd * sgn * span - h * span * 0.6);
			float t2 = dot(tp, tp);
			v += vec2(-tp.y, tp.x) / (sqrt(t2) + 0.01) * sgn * exp(-t2 / 0.004) * 0.0012 * (0.3 + 1.2 * plCurrent);
		}
	}
	vec2 D = pl_surfDir();
	float s = dot(q, D);
	for (int k = 0; k < 4; k++) {
		vec2 fr = pl_front(float(k), iTime);
		float rel = fr.x - s;
		v += D * smoothstep(-0.01, 0.02, rel) * exp(-max(rel, 0.0) / 0.05) * 0.00025 * (0.3 + plSurf);
	}
	return v;
}

// the glow lives in its own buffer at 0.4 of the render size (it is soft, so a sixth of the pixels carry
// it as well as all of them would), stepped at a steady 60 ticks a second
// @state glow 0.4
// @step carry -> glow
vec4 carry(vec2 uv)
{
	float f60 = iDelta * 60.0;
	float asp = iResolution.x / iResolution.y;
	// the sticks: Zoom rests at its default 1.01, spreads above it, gathers below; Rotate swirls
	float z = zoom - 1.01;
	vec2 rel = uv - 0.5;
	vec2 p = rot(rel, rotate * 0.4) / (1.0 + z * 0.25) + 0.5;
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	vec2 v = pl_flow(q, iTime);
	p -= v * f60 / vec2(asp, 1.0);
	vec4 o = glow(p);
	// nothing flows in from beyond the edges
	vec2 inside = smoothstep(vec2(-0.002), vec2(0.01), p) * smoothstep(vec2(1.002), vec2(0.99), p);
	o *= inside.x * inside.y;
	float life = mix(0.978, 0.997, plLife) * pow(decay / 0.97, 0.35);
	float keep = pow(min(life, 0.999), f60);
	float r = o.r * keep;
	float g = o.g * pow(keep * 0.975, f60);
	vec4 fresh = pl_emit(uv);
	r = min(r + fresh.r * 0.35 * f60, 3.0);
	g = min(g + fresh.g * 0.35 * f60, 3.0);
	return vec4(r, g, 0.0, 1.0);
}

vec4 generate(vec2 uv)
{
	return vec4(0.0, 0.0, 0.0, 1.0);
}

vec4 feedback(vec2 uv)
{
	return vec4(0.0, 0.0, 0.0, 1.0);
}

vec4 output(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	float t = iTime;
	// the surface: wavelets moving across in a few directions
	vec2 g = vec2(0.0);
	float w1 = dot(q, vec2(0.8, 0.6)) * 38.0 - t * 1.3;
	float w2 = dot(q, vec2(-0.5, 0.86)) * 55.0 - t * 1.7;
	float w3 = dot(q, vec2(0.95, -0.3)) * 24.0 - t * 0.9;
	g += vec2(0.8, 0.6) * cos(w1) * 0.5 + vec2(-0.5, 0.86) * cos(w2) * 0.3 + vec2(0.95, -0.3) * cos(w3) * 0.6;
	// (cheap crossing swells rather than value noise: the output runs at full size)
	float nn = 0.5 + 0.22 * sin(dot(q, vec2(13.0, 9.0)) + t * 0.9 + 1.7 * sin(dot(q, vec2(-5.0, 11.0)) - t * 0.4))
		   + 0.18 * sin(dot(q, vec2(-9.0, 16.0)) - t * 0.7);
	float nm = 0.5 + 0.25 * sin(dot(q, vec2(27.0, -19.0)) - t * 1.1 + nn * 4.0);
	g += vec2(nn - 0.5, nm - 0.5) * 1.6;
	g *= 0.3 + 0.9 * plWater;
	vec3 n = normalize(vec3(-g * 0.08, 1.0));
	// the water: deep indigo to teal, a soft sky sheen catching the wavelet faces
	float h0 = plPalette + iHuePhase;
	float big = 0.5 + 0.3 * sin(q.x * 2.1 + t * 0.03 + sin(q.y * 1.7)) * cos(q.y * 1.9 - q.x * 0.8 - t * 0.02);
	vec3 deep = hsv2rgb(vec3(fract(h0 + 0.17), 0.85, 0.13 + 0.1 * plDepth));
	vec3 cMid = hsv2rgb(vec3(fract(h0 + 0.0), 0.85, 1.0));
	vec3 teal = mix(cMid, cMid * cMid, 0.4) * (0.19 + 0.14 * plDepth);
	vec3 col = mix(deep, teal, smoothstep(0.25, 0.8, big));
	// a faint sky over the upper left, mirrored by the wavelet faces turned toward it
	float skyl = smoothstep(1.3, -0.6, q.x * 0.6 + q.y);
	float sheen = pow(clamp(dot(n, normalize(vec3(-0.35, -0.5, 0.8))), 0.0, 1.0), 24.0);
	vec3 skyc = mix(cMid, vec3(1.0), 0.4);
	col += skyc * sheen * (0.05 + 0.25 * plWater) * (0.4 + 0.8 * skyl);
	col *= 0.75 + 0.5 * clamp(0.5 + dot(n.xy, vec2(-0.6, -0.8)) * 6.0, 0.0, 1.0) * (0.4 + 0.6 * plWater);
	col += teal * 0.25 * skyl;
	// the glow, seen through the moving surface
	vec4 gl = glow(uv + n.xy * 0.006);
	float amt = 1.0 - exp(-gl.r * 1.1 * plGlow);
	float fresh = clamp(gl.g / max(gl.r, 0.001), 0.0, 1.0);
	vec3 cOld = hsv2rgb(vec3(fract(h0 + 0.12), 0.95, 1.0));
	vec3 cHot = hsv2rgb(vec3(fract(h0 - 0.06), 0.35, 1.0));
	vec3 gc = mix(cOld, cMid, smoothstep(0.1, 0.5, fresh));
	gc = mix(gc, cHot, smoothstep(0.55, 1.0, fresh) * smoothstep(0.4, 1.2, gl.r));
	col += gc * amt * 1.25;
	// sparkles: single cells flashing inside the glow (only where there is glow to flash in)
	if (gl.r > 0.03) {
		vec2 sp = uv * iResolution / 3.0;
		vec2 cell = floor(sp);
		float slot = floor(t * 7.0 + pl_hash(cell) * 7.0);
		float hs = pl_hash(cell + slot * 0.37);
		float ho = pl_hash(cell + 11.0);
		vec2 off = vec2(ho, fract(ho * 13.7));
		float dot2 = length(fract(sp) - off);
		float spark = step(1.0 - 0.045 * (0.2 + plSparkle), hs) * smoothstep(0.55, 0.0, dot2) * (0.4 + 1.2 * fract(hs * 31.0));
		col += mix(cMid, vec3(1.0), 0.6) * spark * smoothstep(0.03, 0.4, gl.r) * (0.4 + 1.6 * plSparkle);
	}
	// the rays: dark shapes gliding under the lit water, seen only against the glow they stir
	float ts = pl_clock();
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		if (fi > plSwimmers - 0.5)
			break;
		vec2 sp0 = pl_swimPos(fi, ts);
		vec2 d = q - sp0;
		if (dot(d, d) > 0.06)
			continue;
		float m = pl_rayMask(d, pl_heading(fi, ts, sp0), pl_span(fi));
		col = mix(col, deep * 0.35, m * 0.88);
	}
	vec2 vq = uv - 0.5;
	col *= 1.0 - 0.4 * dot(vq, vq);
	float l = luma(col);
	col = mix(vec3(l), col, saturation) * brightness;
	return vec4(col, 1.0);
}
