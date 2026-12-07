// Liquefy: the picture turns to liquid. The input image is poured into a real fluid as its dye and
// melts: its bright parts are heavy and sink, its dark parts rise, so the picture slumps into
// drips, rolls into curls and pools along the bottom, while slow eddies stir it and the live
// input keeps flowing back in at a rate you set, from a picture that only shivers to one that is
// almost all melt. The liquid is lit with a glossy sheen.
// The simulation is stable fluids: velocity advected through itself, vorticity confinement, a
// density-driven pull (brightness is weight), a Jacobi pressure solve repeated every tick and a
// projection; the colour is carried with MacCormack advection (clamped), so the picture stays
// crisp as it melts. With no input bound, a bold moving poster of coloured rings and bands melts
// instead.
// Core controls: Zoom spreads the liquid outward from the centre above its resting 1.01 and
// gathers it in below, Rotate swirls it, so a game controller's left stick stirs the picture. Decay sets how much
// of the melt survives against the refresh, Hue Shift turns the colours of the melt, Input Feed
// (1 by default) pours the input in, Input Mix lays the clean input over the result (square law:
// halfway is a quarter).
// Audio: kicks send a pulse outward through the liquid, snares spin up the curls, the music's flow stirs
// harder and slows the refresh so the picture melts further while it plays.
// Macros: 1 refresh rate, 2 melt (how hard brightness pulls down), 3 curl, 4 stir, 5 viscosity,
// 6 gloss, 7 colour turn, 8 scale of the eddies.

// @group Liquid
uniform float refresh = 0.5; // @range 0 1 @macro 1 @label "Refresh Rate"
uniform float melt = 0.5; // @range 0 1 @macro 2 @label "Melt"
uniform float curlAmt = 0.5; // @range 0 1 @macro 3 @label "Curl"
uniform float stirAmt = 0.5; // @range 0 1 @macro 4 @label "Stir"
uniform float viscosity = 0.5; // @range 0 1 @macro 5 @label "Viscosity"
uniform float gloss = 0.5; // @range 0 1 @macro 6 @label "Gloss"
uniform float colourTurn = 0.5; // @range 0 1 @macro 7 @label "Colour Turn"
uniform float eddyScale = 0.5; // @range 0 1 @macro 8 @label "Eddy Scale"
// @group Flow
uniform float stickStir = 1.0; // @range 0 2 @step 0.05 @label "Stick Stir Strength"
uniform float kickPulse = 1.0; // @range 0 2 @step 0.05 @label "Kick Pulse"
uniform float vividness = 0.4; // @range 0 1 @step 0.05 @label "Vividness"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float posterSpeed = 0.5; // @range 0 1 @step 0.05 @label "Poster Speed (no input)"

// state: vel.xy = velocity in vel texels per tick, vel.z = curl, vel.w = ticks since a fresh start;
// pres.r = pressure, pres.g = divergence; dye.rgb = the liquid's colour
// @state vel 0.25
// @state pres 0.25
// @state dye 0.75
// @step forces -> vel
// @step divergence -> pres
// @step jacobi -> pres x12
// @step project -> vel
// @step advectDye -> dye

// with no input: a bold poster of coloured rings and bands drifting under the liquid
vec3 lq_poster(vec2 uv)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	float t = iTime * (0.02 + 0.12 * posterSpeed) + iSeed * 20.0;
	vec2 p = (uv - 0.5) * asp;
	vec2 c1 = vec2(0.45 * sin(t * 0.7), 0.2 * cos(t * 0.53));
	float rings = length(p - c1) * 7.0 - t * 1.5;
	float bands = (p.x * 0.8 + p.y * 1.4) * 4.0 + t;
	float h = floor(rings) * 0.17 + 0.08 * sin(bands);
	vec3 a = hsv2rgb(vec3(fract(h + iHuePhase), 0.9, 1.0));
	vec3 b = hsv2rgb(vec3(fract(floor(bands) * 0.23 + 0.5 + iHuePhase), 0.95, 0.75));
	float pick = step(0.5, fract(bands * 0.5 + 0.2 * sin(rings)));
	vec3 col = mix(a, b, pick * smoothstep(0.15, 0.9, length(p - c1)));
	// dark outlines between the rings and a field of light dots on the bands, so every fold and
	// curl of the melt shows
	float fr = fract(rings);
	col *= 1.0 - 0.85 * smoothstep(0.07, 0.0, min(fr, 1.0 - fr));
	vec2 gd = fract(p * 15.0) - 0.5;
	col = mix(col, vec3(1.0, 0.97, 0.9), smoothstep(0.2, 0.14, length(gd)) * pick * 0.85);
	// three bright discs
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec2 d = vec2(0.6 * sin(t * (0.4 + 0.1 * fi) + fi * 2.1), 0.32 * cos(t * (0.5 + 0.07 * fi) + fi));
		col = mix(col, hsv2rgb(vec3(fract(0.15 + fi * 0.3 + iHuePhase), 0.85, 1.0)), smoothstep(0.13, 0.12, length(p - d)));
	}
	return col;
}

// what is poured in: the input (by Input Feed), else the poster
vec3 lq_source(vec2 uv)
{
	vec4 inp = input(uv);
	float a = inp.a * inputFeed;
	if (a >= 0.999)
		return inp.rgb;
	return mix(lq_poster(uv), inp.rgb, a);
}

// the sticks: Zoom rests at its default 1.01 (no push), spreads outward above it and gathers inward
// below it (-1..1 at the ends of its range); Rotate swirls (-1..1)
vec2 lq_stick()
{
	float z = zoom - 1.01;
	return vec2(z > 0.0 ? z / 0.04 : z / 0.06, rotate / 0.05);
}

// Zoom as a radial push: the fluid is incompressible, so a push straight out from the centre would
// only be cancelled by the pressure solve; instead it carries the picture along (uv per tick), the way
// Zoom spreads or gathers a feedback picture, while the eddies keep turning
vec2 lq_drift(vec2 p)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 rel = (p - 0.5) * asp;
	float rr = length(rel);
	float prof = smoothstep(0.85, 0.1, rr) * smoothstep(0.0, 0.1, rr);
	return rel / (rr + 0.0001) * (lq_stick().x * stickStir + iKick * kickPulse * 0.6) * prof * 0.004 / asp;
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
	v = mix(v, (l.xy + r.xy + b.xy + t.xy) * 0.25, 0.04 + 0.3 * viscosity);
	// vorticity confinement
	vec2 eta = vec2(abs(r.z) - abs(l.z), abs(t.z) - abs(b.z)) * 0.5;
	vec2 nrm = eta / (length(eta) + 0.0001);
	v += (0.02 + 0.2 * curlAmt) * (1.0 + 1.5 * iSnare) * vec2(nrm.y, -nrm.x) * c.z;
	// melt: brightness is weight, so bright parts sink and dark parts rise (down is +y); the
	// pressure solve turns a uniform pull into nothing, only the differences move
	float wgt = luma(dye(uv).rgb);
	v.y += (0.004 + 0.07 * melt) * wgt * g;
	// slow eddies stir the liquid (stronger with the music's flow)
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	float sc = mix(4.5, 1.6, eddyScale);
	float at = iTime * 0.07 + iSeed * 40.0;
	vec2 ap = uv * asp * sc;
	vec2 swirl = vec2(sin(ap.y * 1.3 + at * 2.0 + 1.7 * sin(ap.x * 0.9 - at)), cos(ap.x * 1.1 - at * 1.7 + 1.7 * sin(ap.y * 1.2 + at)));
	v += swirl * (0.003 + 0.03 * stirAmt) * (1.0 + 1.5 * iFlow) * g;
	// the sticks: Rotate swirls round the centre (Zoom carries the dye: see _drift)
	vec2 rel = (uv - 0.5) * asp;
	float rr = length(rel);
	float prof = smoothstep(0.75, 0.05, rr) * smoothstep(0.0, 0.08, rr);
	vec2 radial = rel / (rr + 0.0001);
	vec2 sk = lq_stick();
	v += vec2(-radial.y, radial.x) * sk.y * 0.5 * prof * stickStir * g;
	float sp = length(v);
	// the liquid drags (thicker with Viscosity), so it slumps and drips instead of churning
	v *= min(1.0, 1.6 * g / (sp + 0.0001)) * mix(0.985, 0.95, viscosity);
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
	vec3 src = lq_source(uv);
	// a fresh start opens on the picture itself
	if (vel(uv).w < 1.5)
		return vec4(src, 1.0);
	// MacCormack advection, clamped to the texels it came from
	vec2 off = vel(uv).xy * velTexel + lq_drift(uv);
	vec2 p = uv - off;
	vec3 fwd = dye(p).rgb;
	vec2 q = uv + off;
	vec3 back = dye(q - vel(q).xy * velTexel - lq_drift(q)).rgb;
	vec3 res = fwd + 0.5 * (dye(uv).rgb - back);
	vec2 i0 = floor(p * dyeSize - 0.5);
	vec3 s00 = dyeAt(i0).rgb;
	vec3 s10 = dyeAt(i0 + vec2(1.0, 0.0)).rgb;
	vec3 s01 = dyeAt(i0 + vec2(0.0, 1.0)).rgb;
	vec3 s11 = dyeAt(i0 + vec2(1.0, 1.0)).rgb;
	res = clamp(res, min(min(s00, s10), min(s01, s11)), max(max(s00, s10), max(s01, s11)));
	// the melt slowly turns colour (Hue Shift), and the picture flows back in at the refresh rate
	if (hueShift != 0.0)
		res = hue_rotate(res, hueShift * 0.1);
	float rate = 0.0007 * pow(100.0, refresh) * (1.0 - 0.6 * iFlow);
	rate += (1.0 - decay) * 0.1;
	// the picture pours back in drifting patches, so crisp fresh picture and deep melt sit side by side
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	float pour = noise(uv * asp * 2.2 + vec2(iTime * 0.05, iSeed * 31.0 - iTime * 0.03));
	rate *= 0.15 + 2.2 * smoothstep(0.35, 0.75, pour);
	res = mix(res, src, clamp(rate, 0.0, 1.0));
	return vec4(clamp(res, 0.0, 4.0), 1.0);
}

vec4 generate(vec2 uv)
{
	return vec4(0.0, 0.0, 0.0, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec3 c = dye(uv).rgb;
	if (abs(colourTurn - 0.5) > 0.001)
		c = hue_rotate(c, colourTurn - 0.5);
	// vividness: push the melt's colours apart
	float l = luma(c);
	c = max(mix(vec3(l), c, 1.0 + vividness), vec3(0.0));
	// a glossy sheen on the liquid: light glancing off the slopes of the colour
	vec2 o = dyeTexel * 1.5; // two output pixels at the 0.75 dye scale
	float lx = luma(dye(uv + vec2(o.x, 0.0)).rgb) - luma(dye(uv - vec2(o.x, 0.0)).rgb);
	float ly = luma(dye(uv + vec2(0.0, o.y)).rgb) - luma(dye(uv - vec2(0.0, o.y)).rgb);
	vec3 n = normalize(vec3(-lx * 10.0, -ly * 10.0, 1.0));
	float spec = pow(clamp(dot(n, normalize(vec3(-0.4, -0.5, 0.75))), 0.0, 1.0), 30.0);
	float shade = clamp(dot(n, normalize(vec3(-0.3, -0.4, 0.85))), 0.0, 1.0);
	c = c * mix(1.0, 0.55 + 0.5 * shade, gloss) + vec3(1.0, 0.97, 0.92) * spec * gloss * 0.9;
	// Input Mix: the clean input over the top (square law)
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inputMix * inp.a);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(max(c, vec3(0.0)), 1.0);
}
