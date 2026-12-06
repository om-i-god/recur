// Lenia: Bert Chan's continuous cellular automaton. Every cell holds a density between 0 and 1;
// each tick it looks at its neighbourhood through a smooth ring-shaped kernel (radius about 13
// cells, sampled on symmetric rings of taps) and grows or shrinks by a Gaussian growth function
// of what it sees. From that single rule come soft creatures that glide, turn, divide, collide
// and die. The Species macro moves between known creature-supporting worlds: Orbium (single ring,
// the classic glider) through to Hydrogeminium (three rings, colonies that divide and spread);
// Vitality widens or narrows the growth band so creatures swell and split or thin out and fade.
// A census of the world (a 16 x 9 grid of zones) keeps it alive: a zone that has emptied, or
// frozen, gets a fresh patch of noise, from which new creatures hatch.
// The world state holds density (r), growth (g), a glowing trail (b) and recent change (a); the
// zones state holds each zone's mass, activity and reseed clock.
// Core controls: Zoom and Rotate gently drift the whole world (scaled by Drift), Decay sets how
// long the glowing trails last, Hue Shift turns the palette over time, Saturation and
// Brightness grade it, Input Mix seeds life where the input is bright.
// Audio: the overall flow quickens time, kicks swell the creatures (a wider growth band for a
// moment) and flash their bodies, snares hatch a new patch of life, hats sparkle on the
// growing edges.
// Macros: 1 species (Orbium > Hydrogeminium), 2 vitality, 3 creature size, 4 palette, 5 reseeding,
// 6 glow.

// @group Lenia
uniform float species = 0.0; // @range 0 1 @macro 1 @label "Species (Orbium > Hydrogeminium)"
uniform float vitality = 0.5; // @range 0 1 @macro 2 @label "Vitality (Fade > Divide)"
uniform float creatureSize = 1.0; // @range 0.75 1.3 @macro 3 @label "Creature Size"
uniform float lePalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float reseed = 0.0; // @range 0 1 @macro 5 @label "Reseeding"
uniform float glow = 0.6; // @range 0 1 @macro 6 @label "Glow"
// @group World
uniform float timeRate = 1.0; // @range 0.3 1.5 @step 0.05 @label "Time Rate"
uniform float drift = 0.0; // @range 0 1 @step 0.05 @label "Drift (Zoom / Rotate Strength)"
uniform float trail = 0.5; // @range 0 1 @step 0.05 @label "Trail Length"
uniform float rim = 0.6; // @range 0 1.5 @step 0.05 @label "Rim Light"
uniform float ground = 0.5; // @range 0 1 @step 0.05 @label "Ground Brightness"

// @state world 0.25 wrap
// @state zones 16x9 full
// @step grow -> world
// @step census -> zones

float le_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// 0 = Orbium, 1 = Hydrogeminium; held near each end so most of the macro sits on a known world
float le_sp()
{
	return smoothstep(0.2, 0.8, species);
}

// kernel radius in world texels (13 for Orbium, 18 for Hydrogeminium at 180 rows), by Creature Size
float le_radius()
{
	return mix(13.0, 18.0, le_sp()) * creatureSize * worldSize.y / 180.0;
}

// Lenia's kernel core (Chan's "quad4" polynomial bump on 0..1, as his animals were found with)
float le_core(float x)
{
	float q = clamp(4.0 * x * (1.0 - x), 0.0, 1.0);
	q *= q;
	return q * q;
}

// the ring kernel at r (0..1 of the radius): one ring (Orbium) blending to three rings with peaks
// 1/2, 1, 2/3 (Hydrogeminium)
float le_kernel(float r)
{
	float k1 = le_core(r);
	float br = r * 3.0;
	float idx = floor(br);
	float b = idx < 0.5 ? 0.5 : (idx < 1.5 ? 1.0 : 0.667);
	float k3 = b * le_core(fract(br));
	return mix(k1, k3, le_sp());
}

// growth centre / width: Orbium mu 0.15 sigma 0.015, Hydrogeminium mu 0.26 sigma 0.036; Vitality
// widens or narrows the band around the species' own (a kick widens it for a moment)
vec2 le_growth()
{
	float mu = mix(0.15, 0.26, le_sp());
	float sg = mix(0.015, 0.036, le_sp());
	sg *= mix(0.86, 1.18, vitality) * (1.0 + 0.12 * iKick);
	return vec2(mu, sg);
}

// a patch of noise centred at c with radius rad (world texels): Chan's random-cube seed, softened
float le_patch(vec2 uv, vec2 c, float rad, float salt)
{
	vec2 d = (uv - c) * worldSize;
	d -= worldSize * floor(d / worldSize + 0.5); // nearest copy on the torus
	float r = length(d) / rad;
	if (r > 1.0)
		return -1.0;
	vec2 cell = floor(d / max(rad * 0.18, 1.0));
	float n = le_hash(cell + salt * 37.0);
	float n2 = le_hash(cell * 1.7 + salt * 11.0 + 3.0);
	return clamp(n * 0.85 + n2 * 0.3, 0.0, 1.0) * smoothstep(1.0, 0.6, r);
}

// the tick a zone's clock must reach to reseed (1.5 .. 6 s, sooner with more Reseeding)
float le_zone_due(vec2 zc)
{
	float base = mix(360.0, 70.0, reseed);
	return floor(base * (0.7 + 0.6 * le_hash(zc * 1.3 + 17.0)));
}

// Orbium unicaudatus (Chan's animals list, 20 x 20 cells), 4 bits a cell, five cells to a float
vec4 le_orbium_row(float y)
{
	if (y < 0.5)
		return vec4(0.0, 256.0, 0.0, 4.0);
	if (y < 1.5)
		return vec4(0.0, 78624.0, 4625.0, 4.0);
	if (y < 2.5)
		return vec4(0.0, 353601.0, 209715.0, 82.0);
	if (y < 3.5)
		return vec4(0.0, 423761.0, 135442.0, 179.0);
	if (y < 4.5)
		return vec4(135168.0, 288339.0, 2.0, 1377.0);
	if (y < 5.5)
		return vec4(204800.0, 279586.0, 3.0, 3328.0);
	if (y < 6.5)
		return vec4(78340.0, 414464.0, 70.0, 9984.0);
	if (y < 7.5)
		return vec4(8992.0, 549888.0, 136.0, 32768.0);
	if (y < 8.5)
		return vec4(912.0, 688896.0, 1706.0, 24576.0);
	if (y < 9.5)
		return vec4(1152.0, 757760.0, 11485.0, 81920.0);
	if (y < 10.5)
		return vec4(2304.0, 892928.0, 36862.0, 143360.0);
	if (y < 11.5)
		return vec4(3328.0, 1015808.0, 323583.0, 143360.0);
	if (y < 12.5)
		return vec4(6144.0, 1003520.0, 589823.0, 82450.0);
	if (y < 13.5)
		return vec4(28672.0, 864256.0, 712159.0, 78645.0);
	if (y < 14.5)
		return vec4(155648.0, 598016.0, 638157.0, 9286.0);
	if (y < 15.5)
		return vec4(331776.0, 401409.0, 563898.0, 4950.0);
	if (y < 16.5)
		return vec4(131072.0, 340516.0, 424071.0, 581.0);
	if (y < 17.5)
		return vec4(0.0, 345138.0, 349798.0, 35.0);
	if (y < 18.5)
		return vec4(0.0, 275216.0, 144452.0, 1.0);
	return vec4(0.0, 135168.0, 70178.0, 0.0);
}

// one cell of the Orbium (0..1); outside its 20 x 20 box, 0
float le_orbium_cell(vec2 c)
{
	if (c.x < 0.0 || c.y < 0.0 || c.x > 19.0 || c.y > 19.0)
		return 0.0;
	vec4 row = le_orbium_row(c.y);
	float k = floor(c.x / 5.0);
	float f = k < 0.5 ? row.x : (k < 1.5 ? row.y : (k < 2.5 ? row.z : row.w));
	float i = c.x - k * 5.0;
	for (int n = 0; n < 4; n++) {
		if (float(n) < i)
			f = floor(f / 16.0);
	}
	return (f - 16.0 * floor(f / 16.0)) / 15.0;
}

// an Orbium stamped at c (0..1 over the world), turned by ang, scaled to the kernel radius
float le_orbium(vec2 uv, vec2 c, float ang, float R)
{
	vec2 d = (uv - c) * worldSize;
	d -= worldSize * floor(d / worldSize + 0.5);
	d = rot(d, ang) * (13.0 / R) + 10.0;
	if (d.x < -1.0 || d.y < -1.0 || d.x > 21.0 || d.y > 21.0)
		return -1.0;
	vec2 i = floor(d - 0.5);
	vec2 f = d - 0.5 - i;
	float a = le_orbium_cell(i);
	float b = le_orbium_cell(i + vec2(1.0, 0.0));
	float e = le_orbium_cell(i + vec2(0.0, 1.0));
	float g = le_orbium_cell(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(e, g, f.x), f.y);
}

vec4 grow(vec2 uv)
{
	// gentle drift of the world (pixel-space rotation)
	vec2 asp = vec2(worldSize.x / worldSize.y, 1.0);
	vec2 p = (uv - 0.5) * asp;
	p = rot(p, -rotate * drift) / pow(max(zoom, 0.5), drift);
	vec2 c0 = p / asp + 0.5;
	vec4 s = world(c0);
	float R = le_radius();

	if (s.a < 0.5) {
		// fresh start: a dozen patches of noise scattered over the world, so creatures hatch at once
		float a0 = 0.0;
		for (int i = 0; i < 12; i++) {
			float fi = float(i);
			vec2 c = vec2(le_hash(vec2(fi, iSeed * 97.0)), le_hash(vec2(fi + 31.0, iSeed * 53.0)));
			float pa = le_patch(uv, c, R * (1.0 + 0.5 * le_hash(vec2(fi, 7.0))), fi + iSeed * 13.0);
			a0 = max(a0, pa);
		}
		a0 = 0.0;
		for (int i = 0; i < 8; i++) {
			float fi = float(i);
			vec2 c = vec2(le_hash(vec2(fi, iSeed * 97.0)), le_hash(vec2(fi + 31.0, iSeed * 53.0)));
			a0 = max(a0, le_orbium(uv, c, fi * 2.4, R));
		}
		return vec4(a0, 0.0, a0 * 0.5, 1.0);
	}

	// the neighbourhood through the ring kernel: rings of taps at (j + 0.5) / 10 of the radius, more
	// taps on the wider rings, every other ring turned half a step (each tap's bilinear read covers
	// a little area, and the rings stay mirror-symmetric)
	float sum = 0.0;
	float wsum = 0.0;
	for (int j = 0; j < 4; j++) {
		float r = (float(j) + 0.5) / 10.0;
		float w = le_kernel(r) * r / 12.0;
		float off = 0.5 * rc_mod(float(j), 2.0);
		for (int i = 0; i < 12; i++) {
			float th = (float(i) + off) * 6.2831853 / 12.0;
			vec2 o = vec2(cos(th), sin(th)) * r * R * worldTexel;
			sum += world(c0 + o).r * w;
		}
		wsum += w * 12.0;
	}
	for (int j = 4; j < 7; j++) {
		float r = (float(j) + 0.5) / 10.0;
		float w = le_kernel(r) * r / 24.0;
		float off = 0.5 * rc_mod(float(j), 2.0);
		for (int i = 0; i < 24; i++) {
			float th = (float(i) + off) * 6.2831853 / 24.0;
			vec2 o = vec2(cos(th), sin(th)) * r * R * worldTexel;
			sum += world(c0 + o).r * w;
		}
		wsum += w * 24.0;
	}
	for (int j = 7; j < 10; j++) {
		float r = (float(j) + 0.5) / 10.0;
		float w = le_kernel(r) * r / 32.0;
		float off = 0.5 * rc_mod(float(j), 2.0);
		for (int i = 0; i < 32; i++) {
			float th = (float(i) + off) * 6.2831853 / 32.0;
			vec2 o = vec2(cos(th), sin(th)) * r * R * worldTexel;
			sum += world(c0 + o).r * w;
		}
		wsum += w * 32.0;
	}
	float u = sum / max(wsum, 0.000001);
	sum = 0.0; wsum = 0.0; // DBGDENSE
	for (int yy = -13; yy <= 13; yy++) {
		for (int xx = -13; xx <= 13; xx++) {
			float rr = length(vec2(float(xx), float(yy))) / 13.0;
			if (rr < 1.0) {
				float kk = le_core(rr);
				sum += worldAt(floor(uv * worldSize) + vec2(float(xx), float(yy))).r * kk;
				wsum += kk;
			}
		}
	}
	u = sum / wsum; // DBGDENSE

	vec2 ms = le_growth();
	float du = u - ms.x;
	// Chan's quad4 growth: a smooth bump of width 3 sigma around mu, mapped to -1..1
	float gq = max(0.0, 1.0 - du * du / (9.0 * ms.y * ms.y));
	gq *= gq;
	float G = 2.0 * gq * gq - 1.0;
	// Lenia's T = 10 (dt 0.1 per tick), quickened by the music's flow
	float dt = 0.1 * timeRate * (1.0 + 0.6 * iFlow);
	float a = clamp(s.r + dt * G, 0.0, 1.0);

	// reseeding: the census marks a zone whose clock has run out (empty or frozen too long); that
	// tick a fresh patch of noise replaces what is there
	vec2 zc = floor(uv * zonesSize);
	vec4 z = zonesAt(zc);
	float due = le_zone_due(zc);
	if (z.z > due - 0.5 && z.z < due + 0.5) {
		vec2 jitter = vec2(le_hash(zc + floor(iTime)), le_hash(zc.yx + floor(iTime) + 5.0)) - 0.5;
		vec2 c = (zc + 0.5 + jitter * 0.6) / zonesSize;
		float pa = le_patch(uv, c, R * (1.0 + 0.4 * le_hash(zc + 9.0)), iTime + zc.x * 3.0 + zc.y * 7.0);
		if (pa >= 0.0)
			a = pa;
	}
	// a snare hatches a patch somewhere new (one place per quarter second)
	if (iSnare > 0.45) {
		float slot = floor(iTime * 4.0);
		vec2 c = vec2(le_hash(vec2(slot, 1.0 + iSeed)), le_hash(vec2(slot, 2.0 + iSeed)));
		float pa = le_patch(uv, c, R * 0.9, slot);
		if (pa >= 0.0)
			a = max(a, pa);
	}
	// the input sows density where it is bright
	vec4 inp = input(uv);
	//a = max(a, inputMix * inp.a * smoothstep(0.5, 0.95, luma(inp.rgb)) * le_hash(uv * worldSize + iTime));

	// trail: a softly spreading memory of where bodies have been
	vec2 tx = worldTexel;
	float nb = (world(c0 + vec2(tx.x, 0.0)).b + world(c0 - vec2(tx.x, 0.0)).b + world(c0 + vec2(0.0, tx.y)).b
		+ world(c0 - vec2(0.0, tx.y)).b) * 0.25;
	float keep = mix(0.9, 0.995, trail) * mix(0.97, 1.0, decay);
	float tr = max(mix(s.b, nb, 0.5) * keep, a);
	float change = mix(s.a - 1.0, abs(a - s.r), 0.05);
	return vec4(a, G, 0.0, 1.0); // DBG2
}

// census of a zone: x = mass, y = activity, z = reseed clock (ticks), w = 1
vec4 census(vec2 uv)
{
	vec2 zc = floor(uv * zonesSize);
	vec4 z = zones(uv);
	float mass = 0.0;
	float act = 0.0;
	for (int j = 0; j < 5; j++) {
		for (int i = 0; i < 5; i++) {
			vec2 q = (zc + (vec2(float(i), float(j)) + 0.5) / 5.0) / zonesSize;
			vec4 w = world(q);
			mass += w.r;
			act += max(w.a - 1.0, 0.0);
		}
	}
	mass /= 25.0;
	act /= 25.0;
	// a zone counts toward reseeding while it is empty, frozen (alive but barely changing) or
	// flooded (a uniform blanket of life)
	float dead = mass < 0.004 ? 1.0 : 0.0;
	float frozen = (mass >= 0.004 && act < 0.0004) ? 1.0 : 0.0;
	float flooded = mass > 0.55 ? 1.0 : 0.0;
	float due = le_zone_due(zc);
	float clock = z.z;
	if (dead + frozen + flooded > 0.0)
		clock = clock >= due ? 0.0 : clock + 1.0;
	else
		clock = 0.0;
	return vec4(mass, act, clock, 1.0);
}

// B-spline (smooth) sample of the world's density from four bilinear reads
vec4 le_smooth(vec2 uv)
{
	vec2 t = uv * worldSize - 0.5;
	vec2 f = fract(t);
	vec2 i = floor(t);
	vec2 f2 = f * f;
	vec2 f3 = f2 * f;
	vec2 w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0;
	vec2 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
	vec2 w2 = (1.0 + 3.0 * f + 3.0 * f2 - 3.0 * f3) / 6.0;
	vec2 w3 = f3 / 6.0;
	vec2 g0 = w0 + w1;
	vec2 g1 = w2 + w3;
	vec2 h0 = (i - 0.5 + w1 / g0) * worldTexel + 0.5 * worldTexel;
	vec2 h1 = (i + 1.5 + w3 / g1) * worldTexel + 0.5 * worldTexel;
	vec4 a = world(vec2(h0.x, h0.y));
	vec4 b = world(vec2(h1.x, h0.y));
	vec4 c = world(vec2(h0.x, h1.y));
	vec4 d = world(vec2(h1.x, h1.y));
	return g0.y * (g0.x * a + g1.x * b) + g1.y * (g0.x * c + g1.x * d);
}

vec4 output(vec2 uv)
{
	if (uv.x > -1.0) return vec4(world(uv).rrr, 1.0); // DBG
	vec4 s = le_smooth(uv);
	float a = clamp(s.r, 0.0, 1.0);
	float G = s.g;
	vec2 tx = worldTexel * 1.5;
	float gx = world(uv + vec2(tx.x, 0.0)).r - world(uv - vec2(tx.x, 0.0)).r;
	float gy = world(uv + vec2(0.0, tx.y)).r - world(uv - vec2(0.0, tx.y)).r;
	float edge = clamp(length(vec2(gx, gy)) * 2.5, 0.0, 1.0);
	// a soft halo: the density read wider
	vec2 hx = worldTexel * 4.0;
	float halo = (world(uv + vec2(hx.x, hx.y)).r + world(uv + vec2(-hx.x, hx.y)).r + world(uv + vec2(hx.x, -hx.y)).r
		+ world(uv - hx).r) * 0.25;

	float h = lePalette + iHuePhase;
	// deep ground with the trails glowing in it
	vec3 groundCol = hsv2rgb(vec3(fract(h + 0.62 + 0.04 * sin(uv.x * 2.1 + iTime * 0.05)), 0.9, 0.05 + 0.12 * ground));
	vec3 trailCol = hsv2rgb(vec3(fract(h + 0.75), 0.9, 1.0));
	vec3 c = groundCol + trailCol * clamp(s.b - a, 0.0, 1.0) * 0.35 * glow;
	// bodies: hot where they are growing, cooler where they are fading, white-hot in the dense core
	float gr = clamp(G * 0.5 + 0.5, 0.0, 1.0);
	vec3 coolCol = hsv2rgb(vec3(fract(h + 0.88), 0.95, 1.0));
	vec3 hotCol = hsv2rgb(vec3(fract(h + 0.08), 0.9, 1.0));
	vec3 bodyCol = mix(coolCol, hotCol, smoothstep(0.25, 0.85, gr));
	bodyCol = mix(bodyCol, vec3(1.0, 0.97, 0.9), smoothstep(0.75, 1.0, a) * 0.5);
	c += hsv2rgb(vec3(fract(h + 0.95), 0.85, 1.0)) * halo * glow * 0.55;
	c = mix(c, bodyCol * (0.6 + 0.6 * a + 0.5 * iKick), smoothstep(0.02, 0.5, a));
	// rim light on the creatures' edges, sparkling with the hats on the growing side
	vec3 rimCol = hsv2rgb(vec3(fract(h + 0.45), 0.6, 1.0));
	c += rimCol * edge * rim * (0.35 + 0.9 * iHat * gr);
	float l = luma(c);
	c = mix(vec3(l, l, l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
