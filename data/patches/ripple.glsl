// Ripple: a wave tank. The 2D wave equation runs on a water surface (height and last height,
// leapfrog in time, gently damped) in a medium with lenses (rounded regions where waves travel
// slower, so they bend and focus), a barrier with slits (the waves diffract through and interfere)
// and drifting walls. Two dippers bob on the surface to send out rings that cross into
// interference fringes, and pebbles drop in: the music's hits drop them (a kick is a big low drop,
// a snare a splash, hats a scatter of small droplets) and in silence a light rain keeps falling.
// The output lights it like sun on a pool: the surface refracts a boldly coloured tiled floor,
// focuses light into bright caustic lines wherever it curves, and glints where the sun catches it;
// lenses show as tinted glass, walls as solid lit stone.
// Core controls: Zoom and Rotate drift the lenses, slits and walls through the water (scaled by
// Obstacle Drift; the water stays put), Decay sets how long waves ring before they die down, Hue
// Shift turns the palette over time, Input Mix lets the input's bright areas push the water.
// Macros: 1 dippers (off > slow swell > fast ripples), 2 lenses, 3 slits and walls, 4 palette,
// 5 rain, 6 caustic strength.
// Audio: kicks drop big pebbles, snares splash, hats scatter droplets; the overall flow speeds the
// dippers up.

// @state wave 0.5 full
// @state trig 2x1 full
// @state cam 2x1 full
// @step view -> cam
// @step listen -> trig
// @step ripple -> wave x4

// @group Ripple
uniform float dippers = 0.5; // @range 0 1 @macro 1 @label "Dippers (Off > Swell > Ripples)"
uniform float lenses = 0.5; // @range 0 1 @macro 2 @label "Lenses"
uniform float walls = 0.5; // @range 0 1 @macro 3 @label "Slits & Walls"
uniform float paletteTurn = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float rainfall = 0.5; // @range 0 1 @macro 5 @label "Rain"
uniform float causticGain = 0.5; // @range 0 1 @macro 6 @label "Caustics"
// @group Tank
uniform float obstacleDrift = 0.4; // @range 0 1 @step 0.05 @label "Obstacle Drift (Zoom / Rotate Strength)"
uniform float pebbleSize = 1.0; // @range 0.4 2 @step 0.05 @label "Pebble Size"
uniform float tileScale = 1.0; // @range 0.4 2.5 @step 0.05 @label "Floor Tile Size"
uniform float glint = 1.0; // @range 0 2 @step 0.05 @label "Sun Glint"

// state layout
//   wave: r = surface height now, g = surface height one substep ago, b = the medium's wave speed
//         squared and a = 1 + its wall amount (worked out on the first substep of a tick, the
//         obstacles only move between ticks; a = 0: not seeded yet)
//   trig: texel 0 = the drum envelopes last tick (kick, snare, hat); texel 1 = what drops this
//         tick (x kick pebble, y snare splash, z hat droplets, w rain drop), each its strength
//   cam:  texel 0: x = obstacle angle, y = log obstacle scale, z = obstacle time (advances with the
//         drift); texel 1: where the two dippers are this tick (xy, zw)

float rp_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// the dippers: two points bobbing in phase, so their rings interfere (uv)
vec4 rp_dippers()
{
	vec2 d0 = vec2(0.2 + 0.04 * sin(iTime * 0.06 - 1.0), 0.5 - (0.07 + 0.04 * sin(iTime * 0.07)) + 0.15 * sin(iTime * 0.045));
	vec2 d1 = vec2(0.2 + 0.04 * sin(iTime * 0.06 + 1.0), 0.5 + (0.07 + 0.04 * sin(iTime * 0.07)) + 0.15 * sin(iTime * 0.045));
	return vec4(d0, d1);
}

vec4 view(vec2 uv)
{
	if (uv.x > 0.5)
		return rp_dippers();
	vec4 c = camAt(vec2(0.0, 0.0));
	float k = obstacleDrift;
	float ang = c.x + rotate * k * 0.5;
	ang = rc_mod(ang + 3.14159265, 6.2831853) - 3.14159265;
	float aim = clamp((zoom - 1.01) * 20.0 * k, -0.4, 0.6);
	float ot = c.z + iDelta * (0.6 + 2.0 * k);
	return vec4(ang, mix(c.y, aim, 0.03), rc_mod(ot, 10000.0), 1.0);
}

vec4 listen(vec2 uv)
{
	vec4 last = trigAt(vec2(0.0, 0.0));
	vec3 now = vec3(iKick, iSnare, iHat);
	if (uv.x < 0.5)
		return vec4(now, 1.0);
	// a hit is an envelope jumping up since last tick
	vec3 jump = max(now - last.xyz, 0.0);
	vec3 fire = step(vec3(0.12, 0.12, 0.08), jump) * now;
	float tick = floor(iTime * 60.0 + 0.5);
	float rain = step(1.0 - mix(0.0, 0.09, rainfall), rp_hash(vec2(tick, 7.7 + iSeed * 13.0)));
	return vec4(fire, rain);
}

// the medium at screen point uv (aspect-correct units p): x = wave speed squared (Courant number),
// y = 1 inside a wall, z = lens amount (for drawing)
vec3 rp_medium(vec2 uv)
{
	vec4 cm = camAt(vec2(0.0, 0.0));
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 p = rot((uv - 0.5) * asp, -cm.x) / exp(cm.y);
	float t = cm.z;
	// lenses: three soft discs that wander slowly
	float lens = 0.0;
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec2 c = vec2(0.55 * sin(t * (0.05 + 0.013 * fi) + fi * 2.1), 0.3 * cos(t * (0.04 + 0.011 * fi) + fi * 1.3));
		float r = 0.13 + 0.035 * sin(t * 0.07 + fi * 3.0);
		lens = max(lens, smoothstep(r, r * 0.6, length((p - c) * vec2(1.0, 1.25))));
	}
	lens *= smoothstep(0.0, 0.2, lenses) * 0.85;
	// a barrier with two slits, slowly swinging, and a short drifting wall
	float wall = 0.0;
	float wOn = smoothstep(0.05, 0.25, walls);
	vec2 bp = rot(p - vec2(0.05 + 0.3 * sin(t * 0.031), 0.0), 0.35 * sin(t * 0.023));
	float slitGap = mix(0.1, 0.045, walls);
	float slitSep = 0.16 + 0.06 * sin(t * 0.05);
	float inSlit = max(step(abs(bp.y - slitSep * 0.5), slitGap * 0.5), step(abs(bp.y + slitSep * 0.5), slitGap * 0.5));
	wall = max(wall, step(abs(bp.x), 0.012) * (1.0 - inSlit) * wOn);
	vec2 wp = rot(p - vec2(-0.6 + 0.1 * sin(t * 0.04), 0.25 * cos(t * 0.035)), 1.2 + t * 0.02);
	wall = max(wall, step(abs(wp.x), 0.01) * step(abs(wp.y), 0.18 * smoothstep(0.4, 0.9, walls)) * wOn);
	float c2 = mix(0.45, 0.2, lens);
	return vec3(c2, wall, lens);
}

// a drop: a smooth dimple of radius r (uv units, aspect-correct) at c
float rp_drop(vec2 uv, vec2 c, float r)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 d = (uv - c) * asp;
	return exp(-dot(d, d) / (r * r));
}

vec4 ripple(vec2 uv)
{
	vec2 px = floor(uv * waveSize);
	vec4 c = waveAt(px);
	vec3 m = (iStep < 0.5 || c.a < 0.5) ? rp_medium(uv) : vec3(c.b, c.a - 1.0, 0.0);
	if (m.y > 0.5)
		return vec4(0.0, 0.0, m.x, 1.0 + m.y);
	float h = c.r;
	vec4 n4 = waveAt(px + vec2(1.0, 0.0)) + waveAt(px - vec2(1.0, 0.0)) + waveAt(px + vec2(0.0, 1.0)) +
		  waveAt(px - vec2(0.0, 1.0));
	float lap = n4.r - 4.0 * h;
	// velocity, with a touch of viscosity that calms only the finest (grid-sized) ripples
	float vel = h - c.g;
	// damping: Decay sets how long waves ring; the tank's rim soaks them up
	float damp = mix(0.008, 0.0004, clamp((decay - 0.8) * 5.0, 0.0, 1.0));
	vec2 e = min(uv, 1.0 - uv);
	damp += 0.12 * (1.0 - smoothstep(0.0, 0.05, min(e.x, e.y)));
	float hn = h + vel * (1.0 - damp) + m.x * lap;
	float t = iTime + iStep / 240.0;
	// dippers: two points bobbing in phase, so their rings interfere (placed once a tick by view; a
	// dimple of radius 0.006 is nothing past 0.04)
	float dOn = smoothstep(0.02, 0.15, dippers);
	if (dOn > 0.0) {
		vec4 dcs = camAt(vec2(1.0, 0.0));
		vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
		vec2 q0 = (uv - dcs.xy) * asp;
		vec2 q1 = (uv - dcs.zw) * asp;
		if (min(dot(q0, q0), dot(q1, q1)) < 0.0016) {
			float freq = mix(1.0, 9.0, dippers) * (1.0 + 0.5 * iFlow);
			float bob = sin(t * freq * 6.2831853) * 0.35 * dOn;
			hn += (rp_drop(uv, dcs.xy, 0.006) + rp_drop(uv, dcs.zw, 0.006)) * bob;
		}
	}
	if (iStep < 0.5) {
		vec4 f = trigAt(vec2(1.0, 0.0));
		float tick = floor(iTime * 60.0 + 0.5);
		vec2 r1 = vec2(rp_hash(vec2(tick, 1.3)), rp_hash(vec2(tick, 2.9)));
		vec2 r2 = vec2(rp_hash(vec2(tick, 4.1)), rp_hash(vec2(tick, 5.7)));
		vec2 r4 = vec2(rp_hash(vec2(tick, 8.3)), rp_hash(vec2(tick, 9.1)));
		float sz = pebbleSize;
		// a kick is one big low pebble, a snare a mid splash, a rain drop a small one
		hn -= rp_drop(uv, 0.15 + 0.7 * r1, 0.045 * sz) * 3.0 * f.x;
		hn -= rp_drop(uv, 0.1 + 0.8 * r2, 0.022 * sz) * 2.4 * f.y;
		hn -= rp_drop(uv, 0.05 + 0.9 * r4, 0.014 * sz) * 2.4 * f.w;
		// hats scatter four droplets
		for (int k = 0; k < 4; k++) {
			vec2 rk = vec2(rp_hash(vec2(tick, 11.0 + float(k))), rp_hash(vec2(tick, 21.0 + float(k))));
			hn -= rp_drop(uv, 0.05 + 0.9 * rk, 0.008 * sz) * 2.0 * f.z;
		}
		// the input's bright areas press the water down as they appear
		vec4 inp = input(uv);
		hn -= inputMix * inp.a * luma(inp.rgb) * 0.004;
	}
	// fresh start: the tank begins with a few rings already spreading
	if (c.a < 0.5) {
		hn = 0.0;
		for (int k = 0; k < 4; k++) {
			vec2 rk = vec2(rp_hash(vec2(iSeed * 97.0, float(k))), rp_hash(vec2(float(k), iSeed * 53.0)));
			vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
			float d = length((uv - (0.15 + 0.7 * rk)) * asp);
			hn += sin(d * 70.0) * exp(-d * 6.0) * 0.6 * smoothstep(0.35, 0.0, d);
		}
		return vec4(hn, hn, m.x, 1.0 + m.y);
	}
	hn = clamp(hn, -3.0, 3.0);
	return vec4(hn, h, m.x, 1.0 + m.y);
}

vec4 generate(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }
vec4 feedback(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }

// the pool floor at screen point q: a deep colour wash under fine tile lines
vec3 rp_floor(vec2 q, float hue)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 p = q * asp * 18.0 / tileScale;
	vec2 f = abs(fract(p) - 0.5);
	float grout = smoothstep(0.44, 0.49, max(f.x, f.y));
	float w1 = noise(q * 2.5 + vec2(iTime * 0.02, 0.0));
	float w2 = noise(q * 1.3 - vec2(0.0, iTime * 0.015) + 7.0);
	vec3 a = hsv2rgb(vec3(fract(hue + 0.58), 0.95, 0.62));
	vec3 b = hsv2rgb(vec3(fract(hue + 0.78), 0.9, 0.55));
	vec3 c = hsv2rgb(vec3(fract(hue + 0.5), 0.9, 0.6));
	vec3 col = mix(mix(a, b, smoothstep(0.3, 0.7, w1)), c, smoothstep(0.45, 0.8, w2) * 0.7);
	return col * (1.0 - grout * 0.35);
}

vec4 output(vec2 uv)
{
	vec2 tx = waveTexel;
	vec4 w0 = wave(uv);
	float h = w0.r;
	float hl = wave(uv - vec2(tx.x, 0.0)).r;
	float hr = wave(uv + vec2(tx.x, 0.0)).r;
	float hu = wave(uv - vec2(0.0, tx.y)).r;
	float hd = wave(uv + vec2(0.0, tx.y)).r;
	float hul = wave(uv - tx).r;
	float hdr = wave(uv + tx).r;
	vec2 g = vec2(hr - hl, hd - hu) * 0.5;
	// curvature of the surface: where it curves like a lens the floor gets focused light
	float hxx = hr + hl - 2.0 * h;
	float hyy = hd + hu - 2.0 * h;
	float hxy = 0.5 * (hdr + hul - hr - hl - hu - hd + 2.0 * h);
	float k = mix(5.0, 18.0, causticGain);
	float det = (1.0 + k * hxx) * (1.0 + k * hyy) - k * k * hxy * hxy;
	float caustic = clamp(1.0 / max(abs(det), 0.12), 0.0, 6.0);
	float hue = paletteTurn - 0.5 + iHuePhase;
	vec2 rq = uv + g * 0.06;
	vec3 fl = rp_floor(rq, hue);
	vec3 light = hsv2rgb(vec3(fract(hue + 0.47), 0.35, 1.0));
	vec3 col = fl * (0.35 + 0.65 * caustic) + light * max(caustic - 1.0, 0.0) * 0.45 * (0.5 + causticGain);
	// lenses: tinted glass; walls: lit stone (the medium as the simulation stored it this tick: b is the
	// wave speed squared, mix(0.45, 0.2, lens); a is 1 + the wall; near a wall it is worked out again
	// at full resolution so the stone keeps crisp edges)
	vec3 m = vec3(w0.b, 0.0, clamp((0.45 - w0.b) * 4.0, 0.0, 1.0));
	if (w0.a > 1.0 || wave(uv + vec2(tx.x, -tx.y) * 2.0).a > 1.0)
		m = rp_medium(uv);
	if (m.z > 0.0)
		col = mix(col, col * hsv2rgb(vec3(fract(hue + 0.12), 0.7, 1.4)), m.z * 0.5);
	vec3 n = normalize(vec3(-g * 9.0, 1.0));
	vec3 sun = normalize(vec3(0.4, -0.5, 0.75));
	float spec = pow(clamp(dot(reflect(-sun, n), vec3(0.0, 0.0, 1.0)), 0.0, 1.0), 80.0);
	col += vec3(1.0, 0.97, 0.9) * spec * glint * 0.9;
	if (m.y > 0.0) {
		float wallEdge = rp_medium(uv + vec2(tx.x, -tx.y) * 2.0).y;
		vec3 stone = hsv2rgb(vec3(fract(hue + 0.08), 0.85, 0.95)) * (0.7 + 0.5 * (1.0 - wallEdge));
		col = mix(col, stone, m.y);
	}
	float l = luma(col);
	col = mix(vec3(l), col, saturation) * brightness;
	return vec4(col, 1.0);
}
