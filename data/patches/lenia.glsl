// Lenia: Bert Chan's continuous cellular automaton. Every cell holds a density between 0 and 1;
// each tick it looks at its neighbourhood through a smooth ring-shaped kernel (radius 13 cells on
// a quarter-size world, read on ten symmetric rings of taps) and grows or shrinks by a smooth
// growth bump around what it sees. From that single rule come soft creatures that glide, wheel,
// split, collide and die. The world opens with a brood of about twenty hatchlings spread across
// it, swimming within a second or two: real Orbia (Chan's own Orbium unicaudatus pattern) in the
// orbia worlds, patches of noise where a world grows from noise. The Species macro moves between
// five worlds from Chan's catalogue, each held on a plateau: Scutium (gliding shields),
// Gyrorbium (orbia that wheel), Orbium (the classic glider), Parorbium (orbia that split in two)
// and Hydrogeminium (three rings, dividing colonies); Vitality narrows or widens the growth band
// so creatures thin and fade or swell and divide. A census of the world (16 x 9 zones) keeps it
// alive: a zone that has emptied, frozen or flooded hatches a newcomer (mostly an Orbium,
// sometimes a patch of noise), and where colliding creatures explode into a spreading soup a
// blight sweeps through and withers it (only the soup: a crowd of gliders is left to swim). Zones
// reseed within a second or two, so the field stays busy. The creatures glow with a soft bloom over
// a luminous, slowly drifting deep-water backdrop (teal into violet). The view sits a touch closer
// than the whole world, so the creatures read larger.
// The world state holds density (r), growth (g), a glowing trail (b) and recent change (a); the
// zones state holds each zone's mass, activity, reseed clock and blight, plus the view's drift.
// Core controls: Zoom magnifies and Rotate turns the view while it slowly pans across the
// (wrapping) world, all scaled by Drift (the creatures themselves are never resampled), Decay
// sets how long the glowing trails last, Hue Shift turns the palette over time, Saturation and
// Brightness grade it, Input Mix seeds life where the input is bright.
// Audio: the overall flow quickens time, kicks swell the creatures (a wider growth band for a
// moment) and flash their bodies, snares hatch a new patch of life, hats sparkle on the
// growing edges.
// Macros: 1 species, 2 vitality (fade > divide), 3 creature size, 4 palette, 5 reseeding, 6 glow.

// @group Lenia
uniform float species = 0.5; // @range 0 1 @macro 1 @label "Species (Scutium > Gyrorbium > Orbium > Parorbium > Hydrogeminium)"
uniform float vitality = 0.5; // @range 0 1 @macro 2 @label "Vitality (Fade > Divide)"
uniform float creatureSize = 1.0; // @range 0.75 1.3 @macro 3 @label "Creature Size"
uniform float lePalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float reseed = 0.5; // @range 0 1 @macro 5 @label "Reseeding"
uniform float glow = 0.6; // @range 0 1 @macro 6 @label "Glow"
// @group World
uniform float timeRate = 1.0; // @range 0.3 2 @step 0.05 @label "Time Rate"
uniform float drift = 0.3; // @range 0 1 @step 0.05 @label "Drift (Zoom / Rotate Strength)"
uniform float trail = 0.5; // @range 0 1 @step 0.05 @label "Trail Length"
uniform float rim = 0.6; // @range 0 1.5 @step 0.05 @label "Rim Light"
uniform float ground = 0.5; // @range 0 1 @step 0.05 @label "Ground Brightness"

// @state world 0.25 wrap
// @state zones 17x9 full
// @step grow -> world
// @step census -> zones

float le_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// Chan's species (his animals list): mu, sigma, kernel radius at 180 rows, rings (0 = one, 1 = three)
vec4 le_set(float k)
{
	if (k < 0.5)
		return vec4(0.29, 0.05, 13.0, 0.0); // Scutium solidus: a shield that glides (sigma a touch over Chan's 0.045, at which few hatchlings take)
	if (k < 1.5)
		return vec4(0.156, 0.0224, 13.0, 0.0); // Gyrorbium gyrans: an orbium that wheels around
	if (k < 2.5)
		return vec4(0.15, 0.015, 13.0, 0.0); // Orbium unicaudatus: the classic glider
	if (k < 3.5)
		return vec4(0.174, 0.022, 13.0, 0.0); // Parorbium dividuus: orbia that split in two
	return vec4(0.26, 0.036, 18.0, 1.0); // Hydrogeminium natans: three rings, dividing colonies
}

// the world the Species macro picks: five known worlds at 0, 1/4, 1/2, 3/4 and 1, each held over a
// plateau so the macro rests on creature-supporting parameters and only glides between them briefly
vec4 le_params()
{
	float t = clamp(species, 0.0, 1.0) * 4.0;
	float k = min(floor(t), 3.0);
	float f = smoothstep(0.3, 0.7, t - k);
	return mix(le_set(k), le_set(k + 1.0), f);
}

// kernel radius in world texels (13, or 18 for Hydrogeminium, at 180 rows), by Creature Size
float le_radius(vec4 pm)
{
	return pm.z * creatureSize * worldSize.y / 180.0;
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
float le_kernel(float r, float rings)
{
	float k1 = le_core(r);
	float br = r * 3.0;
	float idx = floor(br);
	float b = idx < 0.5 ? 0.5 : (idx < 1.5 ? 1.0 : 0.667);
	float k3 = b * le_core(fract(br));
	return mix(k1, k3, rings);
}

// growth centre / width of the species; Vitality widens or narrows the band around the species' own
// (a kick widens it for a moment)
vec2 le_growth(vec4 pm)
{
	float mu = pm.x;
	float sg = pm.y;
	sg *= mix(0.95, 1.18, vitality) * (1.0 + 0.12 * iKick);
	return vec2(mu, sg);
}

// a patch of noise centred at c with radius rad (world texels): Chan's random seed, smoothed
float le_patch(vec2 uv, vec2 c, float rad, float salt)
{
	vec2 d = (uv - c) * worldSize;
	d -= worldSize * floor(d / worldSize + 0.5); // nearest copy on the torus
	float r = length(d) / rad;
	if (r > 1.0)
		return -1.0;
	vec2 q = d / max(rad * 0.22, 1.0) + salt * 7.3;
	float n = noise(q) * 0.75 + noise(q * 2.3 + 5.1) * 0.45;
	return clamp(n * 1.1 - 0.15, 0.0, 1.0) * smoothstep(1.0, 0.6, r);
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

// the zone grid: 16 x 9 zones; the census keeps its globals (view turn and pan) in a 17th column
vec2 le_zone(vec2 uv)
{
	return floor(uv * vec2(16.0, 9.0));
}

// the tick a zone's clock must reach to reseed (about 0.7 .. 5 s, sooner with more Reseeding)
float le_zone_due(vec2 zc)
{
	float base = mix(130.0, 24.0, reseed);
	return floor(base * (0.7 + 0.6 * le_hash(zc * 1.3 + 17.0)));
}

// the blight at uv, blended smoothly between zone centres (so withering never shows the zone grid)
float le_blight(vec2 uv)
{
	vec2 t = uv * vec2(16.0, 9.0) - 0.5;
	vec2 i = floor(t);
	vec2 f = smoothstep(0.0, 1.0, t - i);
	float a = zonesAt(vec2(rc_mod(i.x, 16.0), rc_mod(i.y, 9.0))).w;
	float b = zonesAt(vec2(rc_mod(i.x + 1.0, 16.0), rc_mod(i.y, 9.0))).w;
	float c = zonesAt(vec2(rc_mod(i.x, 16.0), rc_mod(i.y + 1.0, 9.0))).w;
	float d = zonesAt(vec2(rc_mod(i.x + 1.0, 16.0), rc_mod(i.y + 1.0, 9.0))).w;
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

vec4 grow(vec2 uv)
{
	vec4 s = world(uv);
	vec4 pm = le_params();
	float R = le_radius(pm);

	if (s.a < 0.5) {
		// fresh start: a brood across the whole world, one hatchling to each cell of a 6 x 4 grid (set
		// a little off its centre and turned its own way, so it never reads as a grid), each the
		// kind its world takes to: Scutium grows out of patches of noise (few take, so it gets an
		// 8 x 5 grid), Hydrogeminium out of noise and Orbia alike, the orbia worlds from Orbia
		// (Gyrorbium's noise boils over into a soup, and Parorbium wants its Orbia a size up). A
		// few cells are left empty
		float sp = clamp(species, 0.0, 1.0) * 4.0;
		vec2 grid = sp < 0.5 ? vec2(8.0, 5.0) : vec2(6.0, 4.0);
		vec2 cell = floor(uv * grid);
		float h0 = le_hash(cell + iSeed * 61.0);
		float h1 = le_hash(cell.yx + 7.3 + iSeed * 23.0);
		float h2 = le_hash(cell * 1.7 + 3.1 + iSeed * 41.0);
		float noisy = sp < 0.5 ? 0.85 : (sp < 1.5 ? 0.1 : (sp < 3.5 ? 0.35 : 0.5));
		vec2 c = (cell + 0.5 + (vec2(h0, h1) - 0.5) * 0.3) / grid;
		float a0 = 0.0;
		if (h2 > 0.08) {
			float pa = h2 < noisy ? le_patch(uv, c, R * (0.8 + 0.3 * h0), h1 * 50.0 + iSeed * 13.0)
				: le_orbium(uv, c, h0 * 6.2832, R * (1.0 + 0.3 * smoothstep(2.3, 3.0, sp) * step(sp, 3.5)));
			a0 = max(pa, 0.0);
		}
		return vec4(a0, 0.0, a0 * 0.5, 1.0);
	}

	// the neighbourhood through the ring kernel: ten rings of taps at (j + 0.5) / 10 of the radius,
	// more taps on the wider rings (12, 24, 32), every other ring turned half a step, so the taps
	// stay mirror-symmetric and each bilinear read covers a little of the ring's area
	float sum = 0.0;
	float wsum = 0.0;
	for (int j = 0; j < 4; j++) {
		float fj = float(j);
		float r = (fj + 0.5) / 10.0;
		float w = le_kernel(r, pm.w) * r;
		float off = 0.5 * rc_mod(fj, 2.0);
		float rs = 0.0;
		for (int i = 0; i < 12; i++) {
			float th = (float(i) + off) * 0.5235988;
			rs += world(uv + vec2(cos(th), sin(th)) * (r * R) * worldTexel).r;
		}
		sum += rs * (w / 12.0);
		wsum += w;
	}
	for (int j = 4; j < 7; j++) {
		float fj = float(j);
		float r = (fj + 0.5) / 10.0;
		float w = le_kernel(r, pm.w) * r;
		float off = 0.5 * rc_mod(fj, 2.0);
		float rs = 0.0;
		for (int i = 0; i < 24; i++) {
			float th = (float(i) + off) * 0.2617994;
			rs += world(uv + vec2(cos(th), sin(th)) * (r * R) * worldTexel).r;
		}
		sum += rs * (w / 24.0);
		wsum += w;
	}
	for (int j = 7; j < 10; j++) {
		float fj = float(j);
		float r = (fj + 0.5) / 10.0;
		float w = le_kernel(r, pm.w) * r;
		float off = 0.5 * rc_mod(fj, 2.0);
		float rs = 0.0;
		for (int i = 0; i < 32; i++) {
			float th = (float(i) + off) * 0.1963495;
			rs += world(uv + vec2(cos(th), sin(th)) * (r * R) * worldTexel).r;
		}
		sum += rs * (w / 32.0);
		wsum += w;
	}
	float u = sum / max(wsum, 0.000001);

	vec2 ms = le_growth(pm);
	float du = u - ms.x;
	// Chan's quad4 growth: a smooth bump of width 3 sigma around mu, mapped to -1..1
	float gq = max(0.0, 1.0 - du * du / (9.0 * ms.y * ms.y));
	gq *= gq;
	float G = 2.0 * gq * gq - 1.0;
	// Lenia's T: 20 ticks per unit of time by default, quickened by the music's flow
	float dt = 0.05 * timeRate * (1.0 + 0.6 * iFlow);
	// a blight: where the census found a whole neighbourhood carpeted (colliding Orbia explode into a
	// spreading soup), life there withers away and clears room for new hatchlings
	G = mix(G, -1.0, le_blight(uv));
	float a = clamp(s.r + dt * G, 0.0, 1.0);
	vec2 zc = le_zone(uv);

	// reseeding: the census marks a zone whose clock has run out (empty, frozen or flooded too long);
	// that tick a hatchling lands near its centre, replacing what is there: mostly an Orbium,
	// sometimes a patch of noise (the neighbouring zones are checked too, so a hatchling is never
	// clipped to its zone's square)
	for (int k = 0; k < 9; k++) {
		vec2 zk = vec2(rc_mod(zc.x + rc_mod(float(k), 3.0) - 1.0, 16.0), rc_mod(zc.y + floor(float(k) / 3.0) - 1.0, 9.0));
		float due = le_zone_due(zk);
		float clk = zonesAt(zk).z;
		if (clk > due - 0.5 && clk < due + 0.5) {
			float ep = floor(iTime * 0.37);
			vec2 jitter = vec2(le_hash(zk + ep), le_hash(zk.yx + ep + 5.0)) - 0.5;
			vec2 c = (zk + 0.5 + jitter * 0.6) / vec2(16.0, 9.0);
			float pa = le_hash(zk * 0.7 + ep * 3.1) < 0.7 ? le_orbium(uv, c, ep * 1.7 + zk.x, R)
				: le_patch(uv, c, R * (0.7 + 0.4 * le_hash(zk + 9.0)), ep + zk.x * 3.0 + zk.y * 7.0);
			if (pa >= 0.0)
				a = pa;
		}
	}
	// a snare hatches a patch somewhere new (one place per quarter second)
	if (iSnare > 0.45) {
		float slot = floor(iTime * 4.0);
		vec2 c = vec2(le_hash(vec2(slot, 1.0 + iSeed)), le_hash(vec2(slot, 2.0 + iSeed)));
		float pa = le_patch(uv, c, R * 0.8, slot);
		if (pa >= 0.0)
			a = max(a, pa);
	}
	// the input sows density where it is bright
	vec4 inp = input(uv);
	a = max(a, inputMix * inp.a * smoothstep(0.5, 0.95, luma(inp.rgb)) * le_hash(uv * worldSize + iTime));

	// trail: a softly spreading memory of where bodies have been
	vec2 tx = worldTexel;
	float nb = (world(uv + vec2(tx.x, 0.0)).b + world(uv - vec2(tx.x, 0.0)).b + world(uv + vec2(0.0, tx.y)).b
		+ world(uv - vec2(0.0, tx.y)).b) * 0.25;
	float keep = mix(0.9, 0.995, trail) * mix(0.97, 1.0, decay);
	float tr = max(mix(s.b, nb, 0.5) * keep, a);
	float change = mix(s.a - 1.0, abs(a - s.r), 0.05);
	return vec4(a, G, tr, 1.0 + change);
}

// census of a zone: x = mass, y = activity, z = reseed clock (ticks), w = blight (0 / 1); the 17th column keeps the
// view: x = turn (radians), yz = pan (0..1, wrapping)
vec4 census(vec2 uv)
{
	vec2 zc = floor(uv * zonesSize);
	vec4 z = zonesAt(zc);
	if (zc.x > 15.5) {
		// Rotate turns the view, and the world slowly pans along a wandering heading (by Drift)
		float turn = z.x + rotate * drift * 0.25;
		float head = iTime * 0.021 + iSeed * 6.2831853;
		vec2 pan = fract(z.yz + vec2(cos(head), sin(head)) * drift * 0.0005);
		return vec4(rc_mod(turn, 6.2831853), pan, 1.0);
	}
	float mass = 0.0;
	float act = 0.0;
	for (int j = 0; j < 5; j++) {
		for (int i = 0; i < 5; i++) {
			vec2 q = (zc + (vec2(float(i), float(j)) + 0.5) / 5.0) / vec2(16.0, 9.0);
			vec4 w = world(q);
			mass += w.r;
			act += max(w.a - 1.0, 0.0);
		}
	}
	mass /= 25.0;
	act /= 25.0;
	// a zone counts toward reseeding while it is empty, frozen (alive but barely changing) or
	// flooded (a uniform blanket of life)
	float dead = mass < 0.012 ? 1.0 : 0.0;
	float frozen = (mass >= 0.012 && act < 0.0004) ? 1.0 : 0.0;
	float flooded = mass > 0.5 ? 1.0 : 0.0;
	float due = le_zone_due(zc);
	float clock = z.z;
	if (dead + frozen + flooded > 0.0)
		clock = clock >= due ? 0.0 : clock + 1.0;
	else
		clock = 0.0;
	// blight: set when this zone and its four neighbours (last tick's census) are all thick with life,
	// which a lone creature never makes but a soup does; lifted once the zone has nearly emptied
	vec4 ze = zonesAt(vec2(rc_mod(zc.x + 1.0, 16.0), zc.y));
	vec4 zw = zonesAt(vec2(rc_mod(zc.x + 15.0, 16.0), zc.y));
	vec4 zn = zonesAt(vec2(zc.x, rc_mod(zc.y + 1.0, 9.0)));
	vec4 zs = zonesAt(vec2(zc.x, rc_mod(zc.y + 8.0, 9.0)));
	float nb = 0.25 * (ze.x + zw.x + zn.x + zs.x);
	float blight = z.w;
	if (mass > 0.2 && nb > 0.15)
		blight = 1.0;
	// it spreads through a soup zone to zone, so a whole carpet withers in a sweeping wave
	if (mass > 0.18 && max(max(ze.w, zw.w), max(zn.w, zs.w)) > 0.5)
		blight = 1.0;
	if (mass < 0.015)
		blight = 0.0;
	return vec4(mass, act, clock, blight);
}

// B-spline (smooth) sample of the world from four bilinear reads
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
	vec2 h0 = (i - 0.5 + w1 / g0 + 0.5) * worldTexel;
	vec2 h1 = (i + 1.5 + w3 / g1 + 0.5) * worldTexel;
	vec4 a = world(vec2(h0.x, h0.y));
	vec4 b = world(vec2(h1.x, h0.y));
	vec4 c = world(vec2(h0.x, h1.y));
	vec4 d = world(vec2(h1.x, h1.y));
	return g0.y * (g0.x * a + g1.x * b) + g1.y * (g0.x * c + g1.x * d);
}

vec4 output(vec2 uv)
{
	// the view drifts over the (wrapping) world: turned by Rotate, panned slowly, magnified by Zoom
	vec4 gl = zonesAt(vec2(16.0, 0.0));
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 p = rot((uv - 0.5) * asp, gl.x) / (1.1 * clamp(pow(max(zoom, 0.5), 10.0 * drift), 0.8, 1.6));
	vec2 q = p / asp + 0.5 + gl.yz;

	vec4 s = le_smooth(q);
	float a = clamp(s.r, 0.0, 1.0);
	float G = s.g;
	// edge strength from the smooth density's screen-space slope (one world texel spans about four
	// pixels, so the slope is scaled back up to per-texel)
	float edge = clamp(length(vec2(dFdx(s.r), dFdy(s.r))) * iResolution.y / worldSize.y * 4.0, 0.0, 1.0);
	// a soft halo: the density read wider, and a bloom wider still
	vec2 hx = worldTexel * 4.0;
	float halo = (world(q + vec2(hx.x, hx.y)).r + world(q + vec2(-hx.x, hx.y)).r + world(q + vec2(hx.x, -hx.y)).r
		+ world(q - hx).r) * 0.25;
	vec2 bx = worldTexel * 11.0;
	float bloom = (world(q + vec2(bx.x, 0.0)).r + world(q - vec2(bx.x, 0.0)).r + world(q + vec2(0.0, bx.y)).r
		+ world(q - vec2(0.0, bx.y)).r + world(q + bx * 0.7).r + world(q - bx * 0.7).r
		+ world(q + vec2(bx.x, -bx.y) * 0.7).r + world(q + vec2(-bx.x, bx.y) * 0.7).r) * 0.125;
	bloom = 0.6 * bloom + 0.4 * halo;

	// palette (at 0.5): a glowing deep-sea backdrop (indigo into teal and violet, slowly drifting),
	// violet trails, bodies magenta where fading and orange where growing, gold-white in the dense
	// core, cyan rims
	float h = lePalette - 0.5 + iHuePhase;
	// the deep stays in the blues, violets and magentas whatever the palette, so it always reads as
	// a luminous water the creatures swim in; it drifts with the view
	vec2 wq = (q - gl.yz) * vec2(3.0, 2.0);
	float n1 = noise(wq + vec2(iTime * 0.03, -iTime * 0.02));
	float n2 = noise(wq * 2.3 - vec2(iTime * 0.05, 1.7));
	float neb = n1 * 0.65 + n2 * 0.35;
	float gh = 0.6 + 0.3 * fract(h + 0.25);
	vec3 deepA = hsv2rgb(vec3(gh - 0.15, 0.85, 0.1 + 0.22 * ground));
	vec3 deepB = hsv2rgb(vec3(min(gh + 0.1, 0.88), 0.8, 0.14 + 0.3 * ground));
	vec3 groundCol = mix(deepA, deepB, smoothstep(0.25, 0.8, neb)) * (0.75 + 0.5 * uv.y);
	vec3 trailCol = hsv2rgb(vec3(fract(h + 0.76), 0.9, 1.0));
	vec3 c = groundCol + trailCol * clamp(s.b - a, 0.0, 1.0) * 0.6 * glow;
	float gr = clamp(G * 0.5 + 0.5, 0.0, 1.0);
	vec3 coolCol = hsv2rgb(vec3(fract(h + 0.87), 0.9, 1.0));
	vec3 hotCol = hsv2rgb(vec3(fract(h + 0.06), 0.95, 1.0));
	vec3 bodyCol = mix(coolCol, hotCol, smoothstep(0.3, 0.9, gr));
	bodyCol = mix(bodyCol, vec3(1.0, 0.92, 0.7), smoothstep(0.7, 1.0, a) * 0.6);
	c += hsv2rgb(vec3(fract(h + 0.92), 0.85, 1.0)) * halo * glow * 0.9;
	c += hsv2rgb(vec3(fract(h + 0.98), 0.8, 1.0)) * bloom * glow * 1.3;
	c = mix(c, bodyCol * (0.85 + 0.55 * a + 0.6 * iKick), smoothstep(0.03, 0.4, a));
	// rim light on the creatures' edges, sparkling with the hats on the growing side
	vec3 rimCol = hsv2rgb(vec3(fract(h + 0.5), 0.75, 1.0));
	c += rimCol * edge * rim * (0.45 + 1.0 * iHat * gr);
	float l = luma(c);
	c = mix(vec3(l, l, l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
