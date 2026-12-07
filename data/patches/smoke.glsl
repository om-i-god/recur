// Smoke: a real stable-fluids smoke tank. Wandering emitters breathe hot coloured smoke into the
// air; it rises on its own heat, rolls into curling vortices and folds the colours of the
// emitters through each other, lit from above as soft glowing billows over a deep coloured ground.
// The simulation: velocity is advected through itself (semi-Lagrangian), kept curling by
// vorticity confinement, lifted by buoyancy from the smoke's heat, then made incompressible by a
// Jacobi pressure solve (repeated every tick) and a projection; the dye and heat are carried by the
// flow with MacCormack advection (a forward-backward correction, clamped), so the smoke keeps
// crisp edges and fine curls instead of blurring away.
// Core controls: Zoom spreads the smoke outward from the centre above its resting 1.01 and gathers
// it inward below, and Rotate swirls the air round the centre, so a game controller's left stick
// stirs the tank.
// Decay sets how long the smoke lingers, Hue Shift turns the emitters' colours, Input Mix lets the
// input's bright parts smoulder into smoke.
// Audio: kicks puff each emitter (a burst of smoke spun into a curl), snares spin up the curls,
// the overall flow speeds the emitters' wander and thickens their smoke, hats make them flicker.
// Macros: 1 emitters (1 to 6), 2 curl, 3 buoyancy, 4 palette, 5 viscosity, 6 jet strength,
// 7 lighting, 8 colour spread.

// @group Smoke
uniform float emitters = 3.5; // @range 1 6 @macro 1 @label "Emitters"
uniform float curlAmt = 0.5; // @range 0 1 @macro 2 @label "Curl"
uniform float buoyancy = 0.5; // @range 0 1 @macro 3 @label "Buoyancy"
uniform float smokePalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float viscosity = 0.5; // @range 0 1 @macro 5 @label "Viscosity"
uniform float jet = 0.5; // @range 0 1 @macro 6 @label "Jet Strength"
uniform float lighting = 0.5; // @range 0 1 @macro 7 @label "Lighting"
uniform float colourSpread = 0.5; // @range 0 1 @macro 8 @label "Colour Spread"
// @group Air
uniform float stir = 1.0; // @range 0 2 @step 0.05 @label "Stick Stir Strength"
uniform float wander = 0.5; // @range 0 1 @step 0.05 @label "Emitter Wander Speed"
uniform float puff = 1.0; // @range 0 2 @step 0.05 @label "Kick Puff"
// @group Colour
uniform float ground = 0.5; // @range 0 1 @step 0.05 @label "Ground Brightness"
uniform float glow = 1.0; // @range 0.3 2 @step 0.05 @label "Smoke Glow"

// state: emit holds the emitters (texel i: .xy where it is, .zw which way it blows) and, in its
// last texel, their clock (which runs faster with the music's flow, so it is integrated here);
// vel.xy = velocity in vel texels per tick, vel.z = its curl (from the last projection);
// pres.r = pressure, pres.g = the divergence being solved; dye.rgb = coloured smoke, dye.a = heat
// @state vel 0.25
// @state pres 0.25
// @state dye 0.75
// @state emit 8x1 full
// @step placeEmitters -> emit
// @step forces -> vel
// @step divergence -> pres
// @step jacobi -> pres x12
// @step project -> vel
// @step advectDye -> dye

float sm_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// emitter i: where it is (uv), which way it blows (unit, uv-aspect space) and its weight (0..1)
vec2 sm_emitPos(float fi, float t)
{
	float s = iSeed * 37.0 + fi * 5.31;
	float x = 0.5 + 0.36 * sin(t * (0.23 + 0.05 * fi) + s) + 0.08 * sin(t * 0.61 + s * 2.1);
	float y = 0.58 + 0.27 * sin(t * (0.17 + 0.04 * fi) + s * 1.7) + 0.07 * sin(t * 0.47 + s * 0.6);
	return vec2(x, y);
}

vec2 sm_emitDir(float fi, float t)
{
	float a = -1.5708 + 1.1 * sin(t * (0.31 + 0.07 * fi) + fi * 2.4 + iSeed * 11.0) + 0.6 * sin(t * 0.13 + fi);
	return vec2(cos(a), sin(a));
}

float sm_emitWeight(float fi)
{
	return clamp(emitters - fi, 0.0, 1.0);
}

vec3 sm_emitColour(float fi)
{
	float h = smokePalette + iHuePhase + fi * (0.06 + 0.16 * colourSpread);
	return hsv2rgb(vec3(fract(h), 0.95, 1.0));
}

vec4 placeEmitters(vec2 uv)
{
	float i = floor(uv.x * 8.0);
	float rate = (0.35 + 1.1 * wander) * (1.0 + 0.6 * iFlow);
	float tc = emitAt(vec2(7.0, 0.0)).x + iDelta * rate;
	if (i > 6.5)
		return vec4(rc_mod(tc, 10000.0), 0.0, 0.0, 1.0);
	float t = tc + iSeed * 100.0;
	return vec4(sm_emitPos(i, t), sm_emitDir(i, t));
}

// fresh start: a few big eddies already turning, and clouds of colour for them to fold
vec2 sm_seedFlow(vec2 uv)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 v = vec2(0.0);
	for (int i = 0; i < 5; i++) {
		float fi = float(i);
		vec2 c = vec2(0.15 + 0.7 * sm_hash(vec2(fi, iSeed * 91.0)), 0.15 + 0.7 * sm_hash(vec2(fi + 7.0, iSeed * 53.0)));
		vec2 q = (uv - c) * asp;
		float s = (sm_hash(vec2(fi * 3.0, iSeed * 17.0)) > 0.5) ? 1.0 : -1.0;
		v += vec2(-q.y, q.x) * exp(-dot(q, q) / 0.02) * 40.0 * s;
	}
	return v;
}

vec4 sm_seedDye(vec2 uv)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec4 d = vec4(0.0);
	for (int i = 0; i < 6; i++) {
		float fi = float(i);
		vec2 c = vec2(0.1 + 0.8 * sm_hash(vec2(fi + 3.0, iSeed * 29.0)), 0.2 + 0.7 * sm_hash(vec2(fi + 11.0, iSeed * 41.0)));
		vec2 q = (uv - c) * asp;
		float n = noise(uv * 9.0 + fi * 3.1) * 0.6 + noise(uv * 23.0 - fi) * 0.4;
		float blob = smoothstep(0.2, 0.0, length(q) * (0.8 + 0.6 * n));
		d.rgb += sm_emitColour(fi) * blob * 1.2;
		d.a += blob;
	}
	return d;
}

// the sticks: Zoom rests at its default 1.01 (no push), spreads outward above it and gathers inward
// below it (-1..1 at the ends of its range); Rotate swirls (-1..1)
vec2 sm_stick()
{
	float z = zoom - 1.01;
	return vec2(z > 0.0 ? z / 0.04 : z / 0.06, rotate / 0.05);
}

// Zoom as a radial push: the fluid is incompressible, so a push straight out from the centre would
// only be cancelled by the pressure solve; instead it carries the smoke along (uv per tick), the way
// Zoom spreads or gathers a feedback picture, while the eddies keep turning
vec2 sm_drift(vec2 p)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 rel = (p - 0.5) * asp;
	float rr = length(rel);
	float prof = smoothstep(0.85, 0.1, rr) * smoothstep(0.0, 0.1, rr);
	return rel / (rr + 0.0001) * sm_stick().x * prof * 0.004 * stir / asp;
}

vec4 forces(vec2 uv)
{
	vec2 tx = vec2(velTexel.x, 0.0);
	vec2 ty = vec2(0.0, velTexel.y);
	float g = velSize.y / 180.0; // forces are tuned on a 180-texel-high grid
	vec4 c = vel(uv);
	// self-advection: carry the velocity back along itself
	vec4 a = vel(uv - c.xy * velTexel);
	vec2 v = a.xy;
	// viscosity: blend toward the neighbours' mean
	vec4 l = vel(uv - tx);
	vec4 r = vel(uv + tx);
	vec4 b = vel(uv - ty);
	vec4 t = vel(uv + ty);
	vec2 avg = (l.xy + r.xy + b.xy + t.xy) * 0.25;
	v = mix(v, avg, 0.01 + 0.2 * viscosity * viscosity);
	// vorticity confinement: push along the curl's gradient to keep eddies spinning
	vec2 eta = vec2(abs(r.z) - abs(l.z), abs(t.z) - abs(b.z)) * 0.5;
	vec2 nrm = eta / (length(eta) + 0.0001);
	float eps = (0.02 + 0.22 * curlAmt) * (1.0 + 1.5 * iSnare);
	v += eps * vec2(nrm.y, -nrm.x) * c.z;
	// buoyancy: hot smoke rises (up is -y)
	vec4 d = dye(uv);
	v.y -= (0.004 + 0.03 * buoyancy) * min(d.a, 4.0) * g;
	// the sticks: Rotate swirls round the centre (Zoom carries the dye: see _drift)
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 rel = (uv - 0.5) * asp;
	float rr = length(rel);
	float prof = smoothstep(0.75, 0.05, rr) * smoothstep(0.0, 0.08, rr);
	vec2 radial = rel / (rr + 0.0001);
	vec2 sk = sm_stick();
	vec2 push = vec2(-radial.y, radial.x) * sk.y * 0.5;
	v += push * prof * stir * g; // (texels are square, so aspect space and texels agree)
	// a slow ambient current: big gentle eddies that keep the whole tank drifting
	float at = iTime * 0.05 + iSeed * 30.0;
	vec2 ap = uv * asp * 2.2;
	v += vec2(sin(ap.y * 1.3 + at * 2.0 + sin(ap.x * 0.9 - at)), cos(ap.x * 1.1 - at * 1.7 + sin(ap.y * 1.2 + at))) * 0.0012 * g;
	// emitters: a jet each, a spinning puff on kicks
	for (int i = 0; i < 6; i++) {
		float fi = float(i);
		vec4 e = emitAt(vec2(fi, 0.0));
		vec2 q = (uv - e.xy) * asp;
		float d2 = dot(q, q);
		if (d2 < 0.05) {
			float w = sm_emitWeight(fi);
			float blob = exp(-d2 / 0.0012);
			v += e.zw * blob * w * (0.02 + 0.1 * jet) * (1.0 + 0.8 * iFlow) * g;
			// a kick spins the puff into a curl (alternate emitters turn opposite ways)
			float pb = exp(-d2 / 0.008) * w * iKick * puff;
			v += vec2(-q.y, q.x) / (sqrt(d2) + 0.01) * pb * 0.8 * (rc_mod(fi, 2.0) - 0.5) * 2.0 * g;
		}
	}
	// keep it bounded (half floats, and the backtrace stays short)
	float sp = length(v);
	float vmax = 3.5 * g;
	v *= min(1.0, vmax / (sp + 0.0001));
	v *= 0.996;
	// .w counts ticks since the buffer started (a fresh start seeds the tank)
	if (c.w < 0.5)
		v += sm_seedFlow(uv) * g;
	return vec4(v, c.z, min(c.w + 1.0, 1000.0));
}

vec4 divergence(vec2 uv)
{
	vec2 tx = vec2(velTexel.x, 0.0);
	vec2 ty = vec2(0.0, velTexel.y);
	float dv = 0.5 * (vel(uv + tx).x - vel(uv - tx).x + vel(uv + ty).y - vel(uv - ty).y);
	// warm start from last tick's pressure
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
	vec2 v = cc.xy;
	v -= 0.5 * vec2(pres(uv + tx).r - pres(uv - tx).r, pres(uv + ty).r - pres(uv - ty).r);
	// curl (the gradient's curl is zero, so the unprojected neighbours give the projected curl)
	float cu = 0.5 * ((r.y - l.y) - (t.x - b.x));
	// walls: no flow through the edges of the tank
	vec2 px = uv * velSize;
	if (px.x < 1.0 || px.x > velSize.x - 1.0)
		v.x = 0.0;
	if (px.y < 1.0 || px.y > velSize.y - 1.0)
		v.y = 0.0;
	return vec4(v, cu, cc.w);
}

vec4 advectDye(vec2 uv)
{
	// MacCormack: forward semi-Lagrangian, then a backward pass corrects its error, clamped to the
	// texels it came from so it never overshoots
	vec2 off = vel(uv).xy * velTexel + sm_drift(uv);
	vec2 p = uv - off;
	vec4 fwd = dye(p);
	vec2 q = uv + off;
	vec4 back = dye(q - vel(q).xy * velTexel - sm_drift(q));
	vec4 res = fwd + 0.5 * (dye(uv) - back);
	vec2 pp = p * dyeSize - 0.5;
	vec2 i0 = floor(pp);
	vec4 s00 = dyeAt(i0);
	vec4 s10 = dyeAt(i0 + vec2(1.0, 0.0));
	vec4 s01 = dyeAt(i0 + vec2(0.0, 1.0));
	vec4 s11 = dyeAt(i0 + vec2(1.0, 1.0));
	vec4 mn = min(min(s00, s10), min(s01, s11));
	vec4 mx = max(max(s00, s10), max(s01, s11));
	res = clamp(res, mn, mx);
	if (vel(uv).w < 1.5)
		res = sm_seedDye(uv);
	// smoke thins (Decay), heat cools
	float keep = mix(0.988, 0.9995, clamp((decay - 0.8) * 5.0, 0.0, 1.0));
	res.rgb *= keep;
	res.a *= 0.992;
	// the ceiling vents: smoke that reaches the top thins away instead of piling up
	res *= mix(0.985, 1.0, smoothstep(0.0, 0.1, uv.y));
	// emitters breathe smoke
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec3 add = vec3(0.0);
	float heat = 0.0;
	for (int i = 0; i < 6; i++) {
		float fi = float(i);
		vec2 q2 = (uv - emitAt(vec2(fi, 0.0)).xy) * asp;
		float d2 = dot(q2, q2);
		if (d2 > 0.04)
			continue;
		float w = sm_emitWeight(fi);
		float flick = 1.0 + 0.6 * iHat * sin(fi * 7.1 + iTime * 40.0);
		float core = exp(-d2 / 0.0025) * (0.09 + 0.08 * iFlow) * flick;
		float pb = exp(-d2 / 0.004) * iKick * puff * 0.35;
		vec3 col = sm_emitColour(fi);
		add += col * (core + pb) * w;
		heat += (core * 1.4 + pb * 0.5) * w;
	}
	// the input's bright parts smoulder
	if (inputMix > 0.0) {
		vec4 inp = input(uv);
		add += inp.rgb * smoothstep(0.5, 0.95, luma(inp.rgb)) * inputMix * inp.a * 0.02;
	}
	res.rgb += add;
	res.a += heat;
	return min(res, vec4(8.0));
}

vec4 generate(vec2 uv)
{
	return vec4(0.0, 0.0, 0.0, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec4 d = dye(uv);
	vec3 s = d.rgb;
	float dens = s.r + s.g + s.b;
	// light from above: smoke facing the light is lit, its underside falls into shadow (the slope
	// is taken over a few texels so the light rolls over the billows, not the finest curls)
	vec2 o = vec2(0.0, 3.0) * dyeTexel; // four output pixels at the 0.75 dye scale
	vec3 a1 = dye(uv - o).rgb + dye(uv - 2.0 * o).rgb;
	vec3 b1 = s + dye(uv + o).rgb;
	float du = (a1.r + a1.g + a1.b - b1.r - b1.g - b1.b) * 0.5;
	float lit = clamp(1.0 - du * (0.4 + 1.2 * lighting), 0.45, 1.5);
	vec3 col = (1.0 - exp(-s * 1.6 * glow)) * lit;
	// a hot core where the smoke is thick
	col += vec3(1.0, 0.95, 0.85) * smoothstep(1.2, 3.0, dens) * 0.25 * glow;
	vec2 q = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float h = smokePalette + iHuePhase + 0.2;
	vec3 groundCol = mix(hsv2rgb(vec3(fract(h), 0.85, 0.32)), hsv2rgb(vec3(fract(h + 0.08), 0.9, 0.08)), smoothstep(0.0, 0.95, length(q)));
	groundCol *= 0.3 + 1.4 * ground;
	float cover = 1.0 - exp(-dens * 1.2);
	vec3 c = groundCol * (1.0 - cover) + col;
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l), c, saturation * 1.15) * brightness;
	return vec4(max(c, vec3(0.0)), 1.0);
}
