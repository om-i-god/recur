// Wake: movement leaves smoke. Recur watches the input for motion: it compares each frame with
// the one before (stored in a state buffer) and estimates which way every patch of the picture
// moved (gradient optical flow, solved over a small window), then pushes a real fluid that way
// and breathes glowing smoke where the motion is. Wave a hand and a trail of coloured smoke curls
// off behind it; walk across the frame and the air you leave rolls into eddies. The smoke takes
// its colour from the direction it was pushed (or from the input's own colours, on a macro).
// The simulation is stable fluids: velocity advected through itself, vorticity confinement,
// buoyancy from the smoke's warmth, a Jacobi pressure solve repeated every tick and a projection;
// the smoke is carried with MacCormack advection (clamped) so the trails stay crisp.
// With no input bound, three invisible stirrers sweep slowly through the air and leave their
// wakes instead (with an input they keep a faint stir going, set by Idle Stir).
// Core controls: Zoom spreads the smoke outward from the centre above its resting 1.01 and
// gathers it in below, Rotate swirls the air, so a game controller's left stick stirs the smoke.
// Decay sets how long the smoke lingers, Hue Shift turns its colours, Input Feed (1 by default)
// sets how much the input's motion drives the fluid, Input Mix lays the clean input over the
// result (square law: halfway is a quarter).
// Audio: kicks flare the smoke wherever there is motion (and on the stirrers), snares spin up the
// curls, the music's flow thickens the trails and makes the stirrers push harder.
// Macros: 1 sensitivity (how little motion still pushes), 2 push strength, 3 curl, 4 palette,
// 5 trail length, 6 colour (by direction > by the input), 7 buoyancy, 8 picture underneath.

// @group Wake
uniform float sensitivity = 0.5; // @range 0 1 @macro 1 @label "Sensitivity"
uniform float pushAmt = 0.5; // @range 0 1 @macro 2 @label "Push Strength"
uniform float curlAmt = 0.5; // @range 0 1 @macro 3 @label "Curl"
uniform float wakePalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float trail = 0.5; // @range 0 1 @macro 5 @label "Trail Length"
uniform float colourSource = 0.5; // @range 0 1 @macro 6 @label "Colour (Direction > Input)"
uniform float buoyancy = 0.5; // @range 0 1 @macro 7 @label "Buoyancy"
uniform float underneath = 0.5; // @range 0 1 @macro 8 @label "Picture Underneath"
// @group Air
uniform float stickStir = 1.0; // @range 0 2 @step 0.05 @label "Stick Stir Strength"
uniform float idleStir = 0.4; // @range 0 1 @step 0.05 @label "Idle Stir (with input)"
uniform float smokeAmt = 1.0; // @range 0.2 2 @step 0.05 @label "Smoke Amount"
uniform float glow = 1.0; // @range 0.3 2 @step 0.05 @label "Smoke Glow"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float stirSpeed = 0.5; // @range 0 1 @step 0.05 @label "Stirrer Speed (no input)"

// state: lum.r = this tick's input brightness (blurred), lum.g = the previous one, lum.ba = the
// motion estimated between them (lum texels per tick, scaled by how sure the estimate is);
// vel.xy = velocity in vel texels per tick, vel.z = curl, vel.w = ticks since a fresh start;
// pres.r = pressure, pres.g = divergence; dye.rgb = smoke colour, dye.a = its warmth
// @state lum 0.25
// @state vel 0.25
// @state pres 0.25
// @state dye 0.5
// @step capture -> lum
// @step estimate -> lum
// @step forces -> vel
// @step divergence -> pres
// @step jacobi -> pres x10
// @step project -> vel
// @step advectDye -> dye

float wk_feed()
{
	return input(vec2(0.5, 0.5)).a * inputFeed;
}

vec4 capture(vec2 uv)
{
	// a 2x2 box of bilinear taps: a little blur so camera grain is not read as motion
	vec2 o = lumTexel * 0.25;
	vec3 s = input(uv + vec2(-o.x, -o.y)).rgb + input(uv + vec2(o.x, -o.y)).rgb + input(uv + vec2(-o.x, o.y)).rgb
		+ input(uv + vec2(o.x, o.y)).rgb;
	float now = luma(s * 0.25) * input(uv).a;
	return vec4(now, lum(uv).r, 0.0, 1.0);
}

// motion at uv (lum texels per tick) from gradient optical flow over a 3x3 window, and how sure
// one point of the window: gradient of the average of both frames (central differences over 1.5 lum
// texels each way, so the taps are shared with the neighbouring points), time derivative between them
void wk_lk(vec2 c, vec2 l, vec2 r, vec2 u, vec2 d, inout vec4 a, inout vec2 b)
{
	float ix = (r.x + r.y - l.x - l.y) / 6.0;
	float iy = (d.x + d.y - u.x - u.y) / 6.0;
	float it = c.x - c.y;
	a += vec4(ix * ix, ix * iy, iy * iy, abs(it));
	b -= vec2(ix, iy) * it;
}

vec2 wk_flow(vec2 uv, out float conf)
{
	vec2 o = lumTexel * 1.5;
	vec2 tm1m2 = lum(uv + vec2(-1.0, -2.0) * o).rg;
	vec2 t0m2 = lum(uv + vec2(0.0, -2.0) * o).rg;
	vec2 t1m2 = lum(uv + vec2(1.0, -2.0) * o).rg;
	vec2 tm2m1 = lum(uv + vec2(-2.0, -1.0) * o).rg;
	vec2 tm1m1 = lum(uv + vec2(-1.0, -1.0) * o).rg;
	vec2 t0m1 = lum(uv + vec2(0.0, -1.0) * o).rg;
	vec2 t1m1 = lum(uv + vec2(1.0, -1.0) * o).rg;
	vec2 t2m1 = lum(uv + vec2(2.0, -1.0) * o).rg;
	vec2 tm20 = lum(uv + vec2(-2.0, 0.0) * o).rg;
	vec2 tm10 = lum(uv + vec2(-1.0, 0.0) * o).rg;
	vec2 t00 = lum(uv + vec2(0.0, 0.0) * o).rg;
	vec2 t10 = lum(uv + vec2(1.0, 0.0) * o).rg;
	vec2 t20 = lum(uv + vec2(2.0, 0.0) * o).rg;
	vec2 tm21 = lum(uv + vec2(-2.0, 1.0) * o).rg;
	vec2 tm11 = lum(uv + vec2(-1.0, 1.0) * o).rg;
	vec2 t01 = lum(uv + vec2(0.0, 1.0) * o).rg;
	vec2 t11 = lum(uv + vec2(1.0, 1.0) * o).rg;
	vec2 t21 = lum(uv + vec2(2.0, 1.0) * o).rg;
	vec2 tm12 = lum(uv + vec2(-1.0, 2.0) * o).rg;
	vec2 t02 = lum(uv + vec2(0.0, 2.0) * o).rg;
	vec2 t12 = lum(uv + vec2(1.0, 2.0) * o).rg;
	vec4 a = vec4(0.0, 0.0, 0.0, 0.0);
	vec2 b = vec2(0.0, 0.0);
	wk_lk(tm1m1, tm2m1, t0m1, tm1m2, tm10, a, b);
	wk_lk(t0m1, tm1m1, t1m1, t0m2, t00, a, b);
	wk_lk(t1m1, t0m1, t2m1, t1m2, t10, a, b);
	wk_lk(tm10, tm20, t00, tm1m1, tm11, a, b);
	wk_lk(t00, tm10, t10, t0m1, t01, a, b);
	wk_lk(t10, t00, t20, t1m1, t11, a, b);
	wk_lk(tm11, tm21, t01, tm10, tm12, a, b);
	wk_lk(t01, tm11, t11, t00, t02, a, b);
	wk_lk(t11, t01, t21, t10, t12, a, b);
	float a11 = a.x;
	float a12 = a.y;
	float a22 = a.z;
	float b1 = b.x;
	float b2 = b.y;
	float mot = a.w;
	mot /= 9.0;
	float thr = mix(0.06, 0.008, sensitivity);
	conf = smoothstep(thr, thr * 3.0, mot);
	// regularised 2x2 solve
	float lam = 0.002;
	a11 += lam;
	a22 += lam;
	float det = a11 * a22 - a12 * a12;
	vec2 f = vec2(a22 * b1 - a12 * b2, a11 * b2 - a12 * b1) / det;
	float m = length(f);
	f *= min(1.0, 2.5 / (m + 0.0001));
	return f;
}

vec4 estimate(vec2 uv)
{
	vec4 c = lum(uv);
	// no input feeding the air: nothing reads the motion, so skip the estimate
	if (wk_feed() <= 0.0)
		return vec4(c.r, c.g, 0.0, 0.0);
	float conf = 0.0;
	vec2 f = wk_flow(uv, conf);
	return vec4(c.r, c.g, f * conf);
}

// the stirrers: where stirrer i is at time t (uv)
vec2 wk_stirPos(float fi, float t)
{
	float s = iSeed * 23.0 + fi * 4.7;
	return vec2(0.5 + 0.38 * sin(t * (0.31 + 0.06 * fi) + s) + 0.07 * sin(t * 1.13 + s * 2.0),
		    0.5 + 0.33 * sin(t * (0.43 + 0.05 * fi) + s * 1.9) + 0.06 * cos(t * 0.97 + s));
}

float wk_stirTime()
{
	return iTime * (0.3 + 0.9 * stirSpeed) + iSeed * 70.0;
}

float wk_stirWeight()
{
	return mix(1.0, idleStir, clamp(wk_feed(), 0.0, 1.0));
}

vec3 wk_dirColour(vec2 dir, float shift)
{
	float h = atan2(dir.y, dir.x) / 6.28318 + wakePalette + iHuePhase + shift;
	return hsv2rgb(vec3(fract(h), 0.9, 1.0));
}

// the sticks: Zoom rests at its default 1.01 (no push), spreads outward above it and gathers inward
// below it (-1..1 at the ends of its range); Rotate swirls (-1..1)
vec2 wk_stick()
{
	float z = zoom - 1.01;
	return vec2(z > 0.0 ? z / 0.04 : z / 0.06, rotate / 0.05);
}

// Zoom as a radial push: the fluid is incompressible, so a push straight out from the centre would
// only be cancelled by the pressure solve; instead it carries the smoke along (uv per tick), the way
// Zoom spreads or gathers a feedback picture, while the eddies keep turning
vec2 wk_drift(vec2 p)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 rel = (p - 0.5) * asp;
	float rr = length(rel);
	float prof = smoothstep(0.85, 0.1, rr) * smoothstep(0.0, 0.1, rr);
	return rel / (rr + 0.0001) * wk_stick().x * prof * 0.004 * stickStir / asp;
}

vec4 forces(vec2 uv)
{
	vec2 tx = vec2(velTexel.x, 0.0);
	vec2 ty = vec2(0.0, velTexel.y);
	float g = velSize.y / 180.0;
	vec4 c = vel(uv);
	vec2 v = vel(uv - c.xy * velTexel).xy;
	vec4 l = vel(uv - tx);
	vec4 r = vel(uv + tx);
	vec4 b = vel(uv - ty);
	vec4 t = vel(uv + ty);
	v = mix(v, (l.xy + r.xy + b.xy + t.xy) * 0.25, 0.06);
	vec2 eta = vec2(abs(r.z) - abs(l.z), abs(t.z) - abs(b.z)) * 0.5;
	vec2 nrm = eta / (length(eta) + 0.0001);
	v += (0.02 + 0.22 * curlAmt) * (1.0 + 1.5 * iSnare) * vec2(nrm.y, -nrm.x) * c.z;
	// warm smoke rises
	v.y -= (0.002 + 0.02 * buoyancy) * min(dye(uv).a, 4.0) * g;
	// the input's motion pushes the air the way it moved
	float feed = wk_feed();
	if (feed > 0.0) {
		vec2 f = lum(uv).ba;
		float conf = smoothstep(0.0, 0.3, length(f));
		// flow is in lum texels per tick; lum and vel share a grid
		v = mix(v, f * (1.0 + 2.0 * pushAmt) * g, conf * feed * (0.1 + 0.4 * pushAmt));
	}
	// the stirrers: each drags the air along its path
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	float st = wk_stirTime();
	float sw = wk_stirWeight();
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec2 p0 = wk_stirPos(fi, st);
		vec2 p1 = wk_stirPos(fi, st + 0.05);
		vec2 q = (uv - p0) * asp;
		vec2 dir = (p1 - p0) * asp;
		dir /= length(dir) + 0.00001;
		v += dir * exp(-dot(q, q) / 0.003) * (0.05 + 0.2 * pushAmt) * (1.0 + 0.8 * iFlow) * sw * g;
	}
	// the sticks: Rotate swirls round the centre (Zoom carries the dye: see _drift)
	vec2 rel = (uv - 0.5) * asp;
	float rr = length(rel);
	float prof = smoothstep(0.75, 0.05, rr) * smoothstep(0.0, 0.08, rr);
	vec2 radial = rel / (rr + 0.0001);
	vec2 sk = wk_stick();
	v += vec2(-radial.y, radial.x) * sk.y * 0.5 * prof * stickStir * g;
	float sp = length(v);
	v *= min(1.0, 3.5 * g / (sp + 0.0001)) * 0.997;
	return vec4(v, c.z, min(c.w + 1.0, 1000.0));
}

vec4 divergence(vec2 uv)
{
	vec2 tx = vec2(velTexel.x, 0.0);
	vec2 ty = vec2(0.0, velTexel.y);
	float dv = 0.5 * (vel(uv + tx).x - vel(uv - tx).x + vel(uv + ty).y - vel(uv - ty).y);
	return vec4(pres(uv).r * 0.98, dv, 0.0, 1.0);
}

vec4 jacobi(vec2 uv)
{
	vec2 tx = vec2(presTexel.x, 0.0);
	vec2 ty = vec2(0.0, presTexel.y);
	vec4 c = pres(uv);
	float p = (pres(uv - tx).r + pres(uv + tx).r + pres(uv - ty).r + pres(uv + ty).r - c.g) * 0.25;
	return vec4(p, c.g, 0.0, 1.0);
}

vec4 project(vec2 uv)
{
	vec2 tx = vec2(velTexel.x, 0.0);
	vec2 ty = vec2(0.0, velTexel.y);
	vec4 l = vel(uv - tx);
	vec4 r = vel(uv + tx);
	vec4 b = vel(uv - ty);
	vec4 t = vel(uv + ty);
	vec4 cc = vel(uv);
	vec2 v = cc.xy - 0.5 * vec2(pres(uv + tx).r - pres(uv - tx).r, pres(uv + ty).r - pres(uv - ty).r);
	float cu = 0.5 * ((r.y - l.y) - (t.x - b.x));
	vec2 px = uv * velSize;
	if (px.x < 1.0 || px.x > velSize.x - 1.0)
		v.x = 0.0;
	if (px.y < 1.0 || px.y > velSize.y - 1.0)
		v.y = 0.0;
	return vec4(v, cu, cc.w);
}

vec4 advectDye(vec2 uv)
{
	vec2 off = vel(uv).xy * velTexel + wk_drift(uv);
	vec2 p = uv - off;
	vec4 fwd = dye(p);
	vec2 q = uv + off;
	vec4 back = dye(q - vel(q).xy * velTexel - wk_drift(q));
	vec4 res = fwd + 0.5 * (dye(uv) - back);
	vec2 i0 = floor(p * dyeSize - 0.5);
	vec4 s00 = dyeAt(i0);
	vec4 s10 = dyeAt(i0 + vec2(1.0, 0.0));
	vec4 s01 = dyeAt(i0 + vec2(0.0, 1.0));
	vec4 s11 = dyeAt(i0 + vec2(1.0, 1.0));
	res = clamp(res, min(min(s00, s10), min(s01, s11)), max(max(s00, s10), max(s01, s11)));
	float keep = mix(0.982, 0.998, trail) * mix(0.995, 1.0, clamp((decay - 0.8) * 5.0, 0.0, 1.0));
	res.rgb *= keep;
	res.a *= 0.985;
	if (hueShift != 0.0)
		res.rgb = hue_rotate(res.rgb, hueShift * 0.1);
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	float amt = smokeAmt * (1.0 + 0.8 * iFlow);
	// smoke where the input moves, coloured by the direction it moved (or the input's colour)
	float feed = wk_feed();
	if (feed > 0.0) {
		vec2 f = lum(uv).ba;
		float conf = smoothstep(0.0, 0.3, length(f));
		float m = smoothstep(0.05, 0.6, length(f));
		vec3 inCol = input(uv).rgb;
		float il = max(max(inCol.r, inCol.g), inCol.b);
		inCol = hsv2rgb(vec3(rgb2hsv(inCol).x, 0.85, 1.0)) * (0.3 + 0.7 * il);
		vec3 col = mix(wk_dirColour(f, 0.0), inCol, colourSource);
		float e = conf * feed * (0.012 + 0.09 * m) * amt * (1.0 + 3.0 * iKick);
		res.rgb += col * e;
		res.a += e;
	}
	// the stirrers breathe smoke along their paths
	float st = wk_stirTime();
	float sw = wk_stirWeight();
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec2 p0 = wk_stirPos(fi, st);
		vec2 qq = (uv - p0) * asp;
		float d2 = dot(qq, qq);
		if (d2 > 0.03)
			continue;
		vec2 dir = (wk_stirPos(fi, st + 0.05) - p0) * asp;
		vec3 col = mix(wk_dirColour(dir, fi * 0.11), hsv2rgb(vec3(fract(wakePalette + fi * 0.33 + iHuePhase), 0.9, 1.0)), colourSource);
		float e = exp(-d2 / 0.0025) * 0.09 * amt * sw * (1.0 + 3.0 * iKick);
		res.rgb += col * e;
		res.a += e;
	}
	return min(res, vec4(8.0));
}

vec4 generate(vec2 uv)
{
	return vec4(0.0, 0.0, 0.0, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec4 d = dye(uv);
	float dens = d.r + d.g + d.b;
	// the smoke keeps its hue however thick it gets: colour from the dye's own mix, brightness from
	// how much of it there is
	float mx = max(max(d.r, d.g), d.b);
	vec3 smoke = d.rgb / max(mx, 0.0001) * (1.0 - exp(-mx * 1.8 * glow));
	// the picture underneath, dimmed and deepened toward the palette so the smoke glows over it
	vec4 inp = input(uv);
	vec2 q = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	vec3 ground = mix(hsv2rgb(vec3(fract(wakePalette + iHuePhase + 0.17), 0.85, 0.3)), hsv2rgb(vec3(fract(wakePalette + iHuePhase + 0.25), 0.9, 0.06)), smoothstep(0.0, 0.95, length(q)));
	vec3 under = mix(ground, inp.rgb * mix(0.08, 0.6, underneath), inp.a * inputFeed);
	under *= 0.4 + 1.2 * underneath;
	vec3 c = under * exp(-dens * 0.8) + smoke;
	// Input Mix: the clean input over the top (square law)
	c = mix(c, inp.rgb, inputMix * inputMix * inp.a);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l), c, saturation * 1.1) * brightness;
	return vec4(max(c, vec3(0.0)), 1.0);
}
