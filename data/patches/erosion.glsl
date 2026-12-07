// Erosion: a living landscape carved by water in real time. A mountain heightfield (seeded from
// fractal noise) is rained on; the water runs downhill through a grid of virtual pipes (the
// hydraulic erosion model of Mei, Decaudin and Hu 2007: terrain + water + suspended sediment +
// outflow flux), picks up soil where it runs fast and steep, drops it where it slows, and so cuts
// branching river valleys, fills lakes and builds deltas into the sea as you watch. Loose slopes
// slump (thermal erosion), and a slow tectonic uplift pushes the land back towards a drifting
// mountain range so it never wears flat. Drifting storm cells rain hardest; kicks burst them.
// The output lights the relief (hill shade, ridge/valley shading, cloud shadows) in a bold
// hypsometric palette, with glinting water that turns muddy where it carries silt and white
// where it rushes.
// Core controls: Zoom moves the camera in and out, Rotate turns the view (both scaled by View
// Drift; the land itself stays put), Decay sets how long water lingers before it evaporates, Hue
// Shift turns the palette over time, Input Mix raises mountains where the input is bright.
// Macros: 1 rain, 2 soil softness (gentle hills > deep canyons), 3 sea level, 4 palette,
// 5 storms, 6 uplift.
// Audio: kicks burst the storm cells into cloudbursts, the overall flow (iFlow) thickens the rain,
// snares flash lightning across the land, hats make the water glint.

// @state land 0.4 full wrap
// @state flux 0.4 full wrap
// @state fluxd 0.4 full wrap
// @state cam 1x1 full
// @step view -> cam
// @step flowOrth -> flux
// @step flowDiag -> fluxd
// @step erode1 -> land
// @step flowOrth -> flux
// @step flowDiag -> fluxd
// @step erode2 -> land

// @group Erosion
uniform float rain = 0.5; // @range 0 1 @macro 1 @label "Rain"
uniform float softness = 0.5; // @range 0 1 @macro 2 @label "Soil Softness (Hills > Canyons)"
uniform float seaLevel = 0.3; // @range 0 0.6 @macro 3 @label "Sea Level"
uniform float paletteTurn = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float storms = 0.5; // @range 0 1 @macro 5 @label "Storms"
uniform float uplift = 0.5; // @range 0 1 @macro 6 @label "Uplift"
// @group Land
uniform float relief = 1.0; // @range 0.3 2 @step 0.05 @label "Relief Shading"
uniform float viewDrift = 0.35; // @range 0 1 @step 0.05 @label "View Drift (Zoom / Rotate Strength)"
uniform float waterGlint = 1.0; // @range 0 2 @step 0.05 @label "Water Glint"
uniform float cloudShadow = 0.5; // @range 0 1 @step 0.05 @label "Cloud Shadows"

// state layout
//   land:  r = rock height b (in cells), g = water depth d, b = suspended sediment s,
//          a = 1 + the uplift target (the slowly morphing range); 0 = not seeded yet
//   flux:  outflow to the left, right, up (-y) and down (+y) neighbours
//   fluxd: outflow to the diagonal neighbours (-1,-1), (+1,-1), (-1,+1), (+1,+1); eight pipes
//          instead of Mei's four, so rivers wander in every direction rather than along the grid
//   cam:  x = view angle, y = log view scale, zw = pan offset (uv)

#define ER_HMAX 48.0

float er_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// value noise that tiles with period `per` (lattice units), so the wrapped world has no seam
float er_vnoise(vec2 p, vec2 per, float sd)
{
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	vec2 i0 = rc_mod(i, per);
	vec2 i1 = rc_mod(i + 1.0, per);
	float a = er_hash(vec2(i0.x, i0.y) + sd);
	float b = er_hash(vec2(i1.x, i0.y) + sd);
	float c = er_hash(vec2(i0.x, i1.y) + sd);
	float d = er_hash(vec2(i1.x, i1.y) + sd);
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// the mountain range the land is pushed towards: ridged fractal noise, 0..1, tiling over uv
float er_range(vec2 uv, float sd)
{
	vec2 per = vec2(4.0, 2.0);
	float h = 0.0;
	float amp = 0.55;
	float tot = 0.0;
	vec2 wp = vec2(er_vnoise(uv * vec2(8.0, 4.0), vec2(8.0, 4.0), sd + 3.1), er_vnoise(uv * vec2(8.0, 4.0), vec2(8.0, 4.0), sd + 7.9)) - 0.5;
	vec2 q = uv + wp * 0.06;
	for (int i = 0; i < 7; i++) {
		float n = er_vnoise(q * per, per, sd + float(i) * 13.7);
		float ridge = 1.0 - abs(n * 2.0 - 1.0);
		h += amp * mix(n, ridge * ridge, 0.65);
		tot += amp;
		amp *= 0.52;
		per *= 2.0;
	}
	h /= tot;
	// big continental swell under the detail, so there is sea, lowland and high ground at once
	float swell = er_vnoise(uv * vec2(2.0, 1.0), vec2(2.0, 1.0), sd + 91.0);
	float raw = (h - 0.45) * 2.0 + (swell - 0.5) * 1.5 + 0.45;
	float x = (raw - 0.45) * 1.5;
	return 0.5 + 0.62 * x / (1.0 + abs(x));
}

// the target terrain, morphing slowly between successive ranges (about 50 s each)
float er_target(vec2 uv, float t)
{
	float ph = t / 50.0;
	float k = floor(ph);
	float w = smoothstep(0.0, 1.0, fract(ph));
	float sd = iSeed * 517.0;
	float a = er_range(uv, sd + k * 37.0);
	float b = er_range(uv, sd + (k + 1.0) * 37.0);
	float h = mix(a, b, w);
	vec4 inp = input(uv);
	h = max(h, inputMix * inp.a * luma(inp.rgb) * 0.9);
	return h * ER_HMAX;
}

// storm cells: soft drifting discs of heavy rain, 0..~1 (wrapped distance)
float er_storm(vec2 uv, float t)
{
	vec2 asp = vec2(16.0 / 9.0, 1.0);
	float s = 0.0;
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec2 c = fract(vec2(0.31 * fi + t * (0.011 + 0.004 * fi) + iSeed, 0.57 * fi + 0.2 * sin(t * 0.05 + fi * 2.1)));
		vec2 d = abs(uv - c);
		d = min(d, 1.0 - d) * asp;
		float r = 0.16 + 0.05 * sin(t * 0.13 + fi * 4.0);
		s += smoothstep(r, r * 0.2, length(d));
	}
	return s;
}

vec4 view(vec2 uv)
{
	vec4 c = cam(uv);
	float k = viewDrift;
	float ang = c.x + rotate * k * 0.6;
	ang = rc_mod(ang + 3.14159265, 6.2831853) - 3.14159265;
	// Zoom sets where the camera sits (eased); 1.01 (the default) is the resting height
	float aim = clamp((zoom - 1.01) * 22.0 * k, -0.25, 0.9);
	float sc = mix(c.y, aim, 0.03);
	// slow fly-over: the pan heading turns over a couple of minutes
	float hd = iTime * 0.05 + iSeed * 6.28;
	vec2 pan = fract(c.zw + vec2(cos(hd), sin(hd)) * 0.00025 * (0.3 + k));
	return vec4(ang, sc, pan);
}

// surface height (rock + water) of the cell at px
float er_surf(vec2 px)
{
	vec4 c = landAt(px);
	return c.r + c.g;
}

// virtual pipes (Mei et al.): each outflow keeps its momentum and is pushed by the drop in surface
// height to that neighbour, then scaled so no more water leaves than the cell holds. Eight pipes
// rather than Mei's four; the orthogonal ones are solved first and the diagonal ones share what
// water is left, so the two half-steps together never overdraw a cell.
vec4 er_drop4(vec2 px, float h, vec2 a, vec2 b, vec2 c, vec2 d)
{
	return h - vec4(er_surf(px + a), er_surf(px + b), er_surf(px + c), er_surf(px + d));
}

vec4 flowOrth(vec2 uv)
{
	vec2 px = floor(uv * landSize);
	vec4 c = landAt(px);
	if (c.a < 0.5)
		return vec4(0.0, 0.0, 0.0, 0.0);
	float h = c.r + c.g;
	vec4 o = max(fluxAt(px) * 0.992 + 0.2 * er_drop4(px, h, vec2(-1.0, 0.0), vec2(1.0, 0.0), vec2(0.0, -1.0), vec2(0.0, 1.0)), 0.0);
	vec4 dg = max(fluxdAt(px) * 0.992 + 0.1 * er_drop4(px, h, vec2(-1.0, -1.0), vec2(1.0, -1.0), vec2(-1.0, 1.0), vec2(1.0, 1.0)), 0.0);
	float tot = dot(o, vec4(1.0, 1.0, 1.0, 1.0)) + dot(dg, vec4(1.0, 1.0, 1.0, 1.0));
	return o * min(1.0, c.g / max(tot, 1e-6));
}

vec4 flowDiag(vec2 uv)
{
	vec2 px = floor(uv * landSize);
	vec4 c = landAt(px);
	if (c.a < 0.5)
		return vec4(0.0, 0.0, 0.0, 0.0);
	float h = c.r + c.g;
	vec4 dg = max(fluxdAt(px) * 0.992 + 0.1 * er_drop4(px, h, vec2(-1.0, -1.0), vec2(1.0, -1.0), vec2(-1.0, 1.0), vec2(1.0, 1.0)), 0.0);
	float left = max(c.g - dot(fluxAt(px), vec4(1.0, 1.0, 1.0, 1.0)), 0.0);
	return dg * min(1.0, left / max(dot(dg, vec4(1.0, 1.0, 1.0, 1.0)), 1e-6));
}

// one erosion substep (two per tick: the rates and the pipes' pull are sized for that, half as much
// again as for three); `part` (0..1) staggers which rows refresh the costly uplift target, so each
// substep refreshes one band of 8 rows in 24 (whole bands keep GPU tiles together) and the whole
// target is fresh every 12 ticks (it morphs over tens of seconds, so nobody sees the lag)
vec4 er_erode(vec2 uv, float part)
{
	vec2 px = floor(uv * landSize);
	vec4 c = landAt(px);
	float t = iTime;
	if (c.a < 0.5) {
		// fresh start: the range itself, with the sea already filled in
		float b0 = er_target(uv, t);
		float sea0 = seaLevel * ER_HMAX;
		return vec4(b0, max(sea0 - b0, 0.0) + 0.02, 0.0, b0 + 1.0);
	}
	float tick = floor(t * 60.0 + 0.5);
	float tgt = rc_mod(floor(px.y / 8.0) + tick * 2.0 + part, 24.0) < 0.5 ? er_target(uv, t) : c.a - 1.0;
	vec4 f = fluxAt(px);
	vec4 fd = fluxdAt(px);
	// inflows: each neighbour's outflow towards this cell
	float inL = fluxAt(px + vec2(-1.0, 0.0)).y;
	float inR = fluxAt(px + vec2(1.0, 0.0)).x;
	float inU = fluxAt(px + vec2(0.0, -1.0)).w;
	float inD = fluxAt(px + vec2(0.0, 1.0)).z;
	float inUL = fluxdAt(px + vec2(-1.0, -1.0)).w;
	float inUR = fluxdAt(px + vec2(1.0, -1.0)).z;
	float inDL = fluxdAt(px + vec2(-1.0, 1.0)).y;
	float inDR = fluxdAt(px + vec2(1.0, 1.0)).x;
	float d0 = c.g;
	float fin = inL + inR + inU + inD + inUL + inUR + inDL + inDR;
	float fout = dot(f, vec4(1.0, 1.0, 1.0, 1.0)) + dot(fd, vec4(1.0, 1.0, 1.0, 1.0));
	float d = max(d0 + fin - fout, 0.0);
	// velocity (cells per substep) from the water passing through, over the mean depth
	float dm = max(0.5 * (d0 + d), 0.03);
	vec2 v = vec2(inL - f.x + f.y - inR, inU - f.z + f.w - inD);
	v += 0.7071 * vec2(inUL + inDL - inUR - inDR - fd.x + fd.y - fd.z + fd.w,
			   inUL + inUR - inDL - inDR - fd.x - fd.y + fd.z + fd.w);
	v *= 0.5 / dm;
	float sp = length(v);
	v *= min(1.0, 0.9 / max(sp, 1e-5));
	sp = min(sp, 0.9);
	// rock slope
	float bl = landAt(px + vec2(-1.0, 0.0)).r;
	float br = landAt(px + vec2(1.0, 0.0)).r;
	float bu = landAt(px + vec2(0.0, -1.0)).r;
	float bd = landAt(px + vec2(0.0, 1.0)).r;
	vec2 g = vec2(br - bl, bd - bu) * 0.5;
	float sinA = length(g) / sqrt(1.0 + dot(g, g));
	// sediment travels with the water (semi-Lagrangian, from the previous substep)
	float s = land(uv - v * landTexel).b;
	float b = c.r;
	// carrying capacity: fast, steep, shallow-ish water carries most
	float soft = mix(0.25, 1.6, softness);
	float cap = 1.6 * max(sinA, 0.08) * sp * clamp(d * 4.0, 0.0, 1.0) * soft;
	float ks = 0.0375 * soft;
	float kd = 0.075;
	if (cap > s) {
		float e = min(ks * (cap - s), 0.06);
		b -= e;
		s += e;
	} else {
		float e = kd * (s - cap);
		b += e;
		s -= e;
	}
	// thermal erosion: loose rock slides off slopes steeper than the talus angle (symmetric, so the
	// land neither gains nor loses)
	float talus = mix(1.3, 0.7, softness);
	vec4 dn = vec4(bl, br, bu, bd) - c.r;
	vec4 slide = sign(dn) * max(abs(dn) - talus, 0.0);
	b += 0.18 * (slide.x + slide.y + slide.z + slide.w);
	// soil creep: slow hillslope diffusion rounds off single-cell rills and pits
	b += mix(0.0018, 0.0006, softness) * (dn.x + dn.y + dn.z + dn.w);
	// uplift: the land is pushed back towards the slowly morphing range, so it never wears flat
	float up = mix(0.00003, 0.0006, uplift * uplift);
	b += (tgt - b) * up;
	// rain: a fine drizzle everywhere, heavy in the storm cells, cloudbursts on kicks; it thickens
	// with the music's flow
	float storm = er_storm(uv, t);
	float drizzle = mix(0.00006, 0.0006, rain) * (1.0 + 1.5 * iFlow);
	float burst = storm * (mix(0.0, 0.009, storms) * (0.4 + rain) + 0.045 * iKick * (0.3 + storms));
	d += drizzle + burst;
	// evaporation (Decay sets how long water lingers)
	// a film that dries as fast as the drizzle falls, so only water that gathers runs on as rivers
	float evap = mix(0.006, 0.0006, clamp((decay - 0.8) * 5.0, 0.0, 1.0));
	d = max(d * (1.0 - evap) - drizzle * 0.85, 0.0);
	// the sea: below sea level the water stands at sea level (rivers drain into it)
	float sea = seaLevel * ER_HMAX;
	d = b < sea ? max(d, sea - b) : d;
	// out at sea the currents carry the silt away (else the sea would slowly fill in)
	s *= b < sea - 1.0 ? 0.94 : 1.0;
	d = min(d, ER_HMAX);
	s = clamp(s, 0.0, 2.0);
	b = clamp(b, -4.0, ER_HMAX * 1.3);
	return vec4(b, d, s, tgt + 1.0);
}

vec4 erode1(vec2 uv) { return er_erode(uv, 0.0); }
vec4 erode2(vec2 uv) { return er_erode(uv, 1.0); }

vec4 generate(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }
vec4 feedback(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }

// hypsometric tint, h = 0 (sea floor) .. 1 (peaks)
vec3 er_hypso(float h, float hue)
{
	// each tint is only worked out where it shows (the ramps overlap little, the terrain is smooth,
	// so whole tiles take the same branches)
	vec3 c = hsv2rgb(vec3(fract(hue + 0.09), 1.0, 1.0)); // amber
	if (h < 0.42) {
		vec3 c0 = hsv2rgb(vec3(fract(hue + 0.30), 0.95, 0.55)); // lowland green
		vec3 c1 = hsv2rgb(vec3(fract(hue + 0.17), 0.95, 0.85)); // yellow-green
		c = mix(mix(c0, c1, smoothstep(0.0, 0.22, h)), c, smoothstep(0.2, 0.42, h));
	}
	if (h > 0.4)
		c = mix(c, hsv2rgb(vec3(fract(hue + 0.99), 0.95, 0.85)), smoothstep(0.4, 0.62, h)); // red rock
	if (h > 0.6)
		c = mix(c, hsv2rgb(vec3(fract(hue + 0.86), 0.8, 0.8)), smoothstep(0.6, 0.8, h)); // violet heights
	vec3 c5 = vec3(1.0, 0.95, 1.0); // snow
	return mix(c, c5, smoothstep(0.82, 0.95, h));
}

vec4 output(vec2 uv)
{
	vec4 cm = camAt(vec2(0.0, 0.0));
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	float sc = exp(cm.y) * 1.05;
	vec2 w = rot((uv - 0.5) * asp, cm.x) / (asp * sc) + 0.5 + cm.zw;
	vec2 tx = landTexel;
	vec4 c = land(w);
	float b = c.r;
	float d = c.g;
	vec4 nl = land(w - vec2(tx.x, 0.0));
	vec4 nr = land(w + vec2(tx.x, 0.0));
	vec4 nu = land(w - vec2(0.0, tx.y));
	vec4 nd = land(w + vec2(0.0, tx.y));
	float bl = nl.r;
	float br = nr.r;
	float bu = nu.r;
	float bd = nd.r;
	// lighting: the view rotates, so the sun turns with it (shading stays readable)
	vec2 g = rot(vec2(br - bl, bd - bu) * 0.5, -cm.x);
	vec3 n = normalize(vec3(-g * 2.2 * relief, 1.0));
	vec3 sun = normalize(vec3(-0.6, -0.55, 0.6));
	float lit = clamp(dot(n, sun), 0.0, 1.0);
	float curv = (bl + br + bu + bd - 4.0 * b); // > 0 in valleys
	float hue = paletteTurn - 0.5 + iHuePhase;
	float sea = seaLevel * ER_HMAX;
	float hn = clamp((b - sea) / max(ER_HMAX * 0.9 - sea, 1.0), 0.0, 1.0);
	vec3 rock = er_hypso(hn, hue);
	// the land: hill shade, ridges lit, valleys shaded
	float shade = 0.25 + 1.0 * lit;
	shade *= clamp(1.0 - curv * 0.12 * relief, 0.55, 1.3);
	vec3 col = rock * shade;
	// water: depth tints from turquoise to deep blue, silt turns it amber, speed whitens it (only where
	// there is water to see: none shows below 0.05)
	if (d > 0.05) {
		vec4 f = flux(w);
		vec4 fd = fluxd(w);
		vec2 vel = (vec2(f.y - f.x, f.w - f.z) + 0.7071 * vec2(fd.y + fd.w - fd.x - fd.z, fd.z + fd.w - fd.x - fd.y)) / max(d, 0.03);
		float speed = clamp(length(vel) * 0.8, 0.0, 1.0);
		float depth = clamp(d / 3.0, 0.0, 1.0);
		vec3 shallow = hsv2rgb(vec3(fract(hue + 0.49), 0.85, 1.0));
		vec3 deep = hsv2rgb(vec3(fract(hue + 0.63), 0.95, 0.55));
		vec3 water = mix(shallow, deep, sqrt(depth));
		water = mix(water, hsv2rgb(vec3(fract(hue + 0.08), 0.9, 1.0)), clamp(c.b * 2.5, 0.0, 0.55));
		water = mix(water, hsv2rgb(vec3(fract(hue + 0.52), 0.35, 1.0)), smoothstep(0.3, 1.0, speed) * 0.7);
		// water surface normal for glints
		float wl = bl + nl.g;
		float wr = br + nr.g;
		float wu = bu + nu.g;
		float wd = bd + nd.g;
		vec2 wg = rot(vec2(wr - wl, wd - wu) * 0.5, -cm.x);
		float ripple = noise(w * landSize * 0.7 + iTime * vec2(1.3, -0.9)) - 0.5;
		vec3 wn = normalize(vec3(-wg * 2.0 + ripple * 0.35 * (0.4 + speed), 1.0));
		vec3 hv = normalize(sun + vec3(0.0, 0.0, 1.0));
		float spec = pow(clamp(dot(wn, hv), 0.0, 1.0), 60.0) * waterGlint * (1.0 + 2.0 * iHat);
		float wa = smoothstep(0.05, 0.35, d);
		col = mix(col, water * (0.75 + 0.35 * lit), wa) + vec3(1.0, 0.97, 0.9) * spec * wa;
	}
	// coast surf line
	float coast = smoothstep(0.0, 0.5, d) * (1.0 - smoothstep(0.5, 1.4, d)) * step(b, sea + 0.5);
	col += vec3(0.8, 1.0, 1.0) * coast * 0.25;
	// cloud shadows of the storm cells
	float st = er_storm(fract(w), iTime);
	col *= 1.0 - cloudShadow * 0.35 * clamp(st, 0.0, 1.0) * (0.5 + 0.5 * storms);
	// lightning on snares: a cold flash across the land, brightest on the peaks
	if (iSnare > 0.0)
		col += hsv2rgb(vec3(fract(hue + 0.7), 0.35, 1.0)) * iSnare * iSnare * (0.15 + 0.5 * lit) * 0.8;
	float l = luma(col);
	col = mix(vec3(l), col, saturation) * brightness;
	return vec4(col, 1.0);
}
