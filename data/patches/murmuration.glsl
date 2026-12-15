// Murmuration: a starling flock at dusk, one huge flock of thousands of birds (a table of 230,400
// places) seen from the ground. The flock is a thin sheet of birds in the air, and the picture is its
// projection: the birds fly on the sheet, and the sheet hangs tilted and twisted in the sky, swinging
// and rolling, so where it faces you the flock is a see-through haze of single birds and where it
// turns edge-on all its birds crowd into a near-black band. Its rim curls away from you, so the
// flock's outline is a dark lip around the haze, and thicker drifts of birds shade it in depth.
// A band of edge-on sheet runs across the flock and sweeps along it, pinching it into hourglasses, funnels and long dark tails within a second or
// two; at the start the flock swings into view edge-on, a dark streak, and opens out.
// On the sheet the flock's body is a long, bent, tapering ribbon (a teardrop, a crescent, an S) that
// stretches, swells and swings as it follows an unseen leader over the land. The birds align with
// the flock around them, stream along the body and round its curves, ease apart where crowded (holes
// close from inside) and are turned back in at its edge, which stays sharp. Turn waves run through
// the flock: a place where the birds bank sets its neighbours banking, so a dark ripple crosses the
// flock in about half a second (the falcon sets them off, and the flock's own unrest every second or
// two). A falcon stoops through now and then (and on every snare), tearing a ragged channel that
// closes behind it.
// The flock is huge, sweeping across much of the sky. The sky is a glowing dusk gradient (indigo overhead, through violet to a burning horizon over dark
// hills); the birds are black silhouettes against the glow, or lit like embers.
// Simulation: a bird table (640x360, one bird per texel: position and velocity) moves once per tick;
// the field (640x360: summed velocity, count) takes each bird's splat after its move and fades, so
// it doubles as the streaks you see; a 160x90 coarse field blurs it at growing radii for the
// steering and holds the turn waves (an excitable medium); a 2x1 clock keeps the census, the flock's
// centre and how the sheet hangs. A bird whose way is taken holds for a move, birds arriving together
// are settled at random, and empty places next to birds hatch new ones, keeping the flock near its
// Flock Size.
// Audio: snares send the falcon (the flock tears open and a wave runs out from it), kicks squeeze the
// flock tighter, flow speeds the birds up, hats ruffle them.
// Core controls: Zoom / Rotate drift the streaks' afterimage (scaled by Afterimage Drift), Decay
// sets how long it lingers, Hue Shift turns the sky, Saturation / Brightness grade the result.
// Macros: 1 cohesion (loose and long > tight and dense), 2 speed, 3 wind, 4 sky, 5 birds
// (silhouettes > embers), 6 streak length, 7 falcon, 8 sheet (flat > tumbling).

// @state birds 640x360 full wrap
// @state field 640x360 wrap
// @state coarse 160x90 wrap
// @state clock 2x1 full
// @step tick -> clock
// @step fade -> field
// @step fly -> birds
// @step rebin -> birds
// @scatter splat birds -> field accumulate
// @step coarsen -> coarse x4

// @group Flock
uniform float cohesion = 0.5; // @range 0 1 @macro 1 @label "Cohesion (Loose > Tight)"
uniform float speed = 0.6; // @range 0.35 0.85 @macro 2 @label "Speed"
uniform float wind = 0.5; // @range 0 1 @macro 3 @label "Wind"
uniform float skyTime = 0.5; // @range 0 1 @macro 4 @label "Sky (Late Dusk > Sunset)"
uniform float birdTone = 0.5; // @range 0 1 @macro 5 @label "Birds (Silhouettes > Embers)"
uniform float streak = 0.5; // @range 0 1 @macro 6 @label "Streak Length"
uniform float falcon = 0.5; // @range 0 1 @macro 7 @label "Falcon"
uniform float tumble = 0.5; // @range 0 1 @macro 8 @label "Sheet (Flat > Tumbling)"
// @group Birds
uniform float flockSize = 0.075; // @range 0.02 0.12 @step 0.01 @label "Flock Size (Share of the Table)"
uniform float alignment = 2.0; // @range 0 3 @step 0.05 @label "Alignment"
uniform float separation = 1.0; // @range 0 2 @step 0.05 @label "Separation"
uniform float roost = 0.7; // @range 0 1 @step 0.05 @label "Body Hold"
uniform float waves = 0.6; // @range 0 1 @step 0.05 @label "Turn Waves"
// @group Look
uniform float hills = 1.0; // @range 0 1 @step 0.05 @label "Hills"
uniform float sun = 0.8; // @range 0 1.5 @step 0.05 @label "Sun Glow"
uniform float afterDrift = 0.3; // @range 0 1 @step 0.05 @label "Afterimage Drift (Zoom / Rotate Strength)"

vec3 mm_hash3(vec3 p)
{
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

// a bird: .xy position on the sheet (0..1, wrapping), .z velocity x, .w velocity y + 2 (so .w > 0 =
// alive); velocity in table texels per move (under 1)
vec2 mm_vel(vec4 a) { return vec2(a.z, a.w - 2.0); }

// the leader: an unseen point the flock pours after, looping over the land; mm_lead is where it is
// (uv), mm_leadDir its heading at time t
vec2 mm_lead(float t)
{
	float s = iSeed * 6.2832;
	return vec2(0.5 + 0.17 * sin(t * 0.13 + s) + 0.05 * sin(t * 0.37 + 2.0 * s),
		    0.54 + 0.1 * sin(t * 0.097 + 1.3 + s) + 0.04 * sin(t * 0.29 + 4.0));
}
vec2 mm_leadDir(float t)
{
	float s = iSeed * 6.2832;
	vec2 d = vec2(0.17 * 0.13 * cos(t * 0.13 + s) + 0.05 * 0.37 * cos(t * 0.37 + 2.0 * s),
		      0.1 * 0.097 * cos(t * 0.097 + 1.3 + s) + 0.04 * 0.29 * cos(t * 0.29 + 4.0));
	// a swinging turn on top, so the flock wheels rather than just cruising the loop
	d = rot(d, 0.9 * sin(t * 0.41 + s) + 0.5 * sin(t * 0.83 + 1.0));
	return normalize(d * vec2(birdsSize.x / birdsSize.y, 1.0) + vec2(1e-5, 0.0));
}

// the clock, texel 0: x = ticks since the start, y = share of table texels holding a bird (sampled),
// zw = the flock's centre on the sheet (density-weighted, from the coarse field, eased); texel 1: how
// the sheet hangs in the air this tick (see mm_sheet)
vec4 tick(vec2 uv)
{
	if (uv.x > 0.5) {
		float t = iTime;
		float s = iSeed * 6.2832;
		float tb = clamp(tumble, 0.0, 1.0);
		float beta = 0.45 * sin(t * 0.08 + s) + 0.3 * sin(t * 0.23 + 2.0 * s);
		float alpha = (0.6 + 0.5 * sin(t * 0.37 + 3.0 * s) + 0.4 * sin(t * 0.93 + 1.0)) * mix(0.5, 1.25, tb);
		float twist = (2.0 * sin(t * 0.33 + 5.0 * s) + 1.3 * sin(t * 0.81 + 2.0)) * mix(0.4, 1.4, tb);
		// at the start the flock swings into view: edge-on, a dark streak, opening into its sheet
		float opening = smoothstep(0.3, 2.0, clockAt(vec2(0.0, 0.0)).x / 60.0);
		return vec4(beta + 0.7 * (1.0 - opening), mix(1.45, alpha, opening), twist * mix(0.3, 1.0, opening), tb);
	}
	vec4 c = clockAt(vec2(0.0, 0.0));
	vec2 stp = birdsSize / vec2(24.0, 14.0);
	float n = 0.0;
	for (int j = 0; j < 14; j++) {
		for (int i = 0; i < 24; i++)
			n += step(1.0, birdsAt(floor((vec2(float(i), float(j)) + 0.43) * stp)).w);
	}
	vec3 acc = vec3(0.0, 0.0, 0.0);
	for (int j2 = 0; j2 < 12; j2++) {
		for (int i2 = 0; i2 < 20; i2++) {
			vec2 q = (vec2(float(i2), float(j2)) + 0.5) / vec2(20.0, 12.0);
			float d = coarse(q).b;
			acc += vec3(q * d, d);
		}
	}
	vec2 centre = acc.z > 0.001 ? acc.xy / acc.z : mm_lead(iTime);
	if (c.x > 3.5)
		centre = mix(c.zw, centre, 0.04);
	return vec4(c.x + 1.0, n / 336.0, centre);
}

// the field fades between ticks: what it keeps is the birds' recent path, the streak
vec4 fade(vec2 uv)
{
	return field(uv) * mix(0.25, 0.75, clamp(streak, 0.0, 1.0));
}

// a curl-noise wind: divergence-free, so it ruffles the flock without bunching it
vec2 mm_wind(vec2 p, float t)
{
	// the curl of a stream function made of two crossed waves (each turning slowly)
	vec2 q = p * vec2(9.0 * birdsSize.x / birdsSize.y, 9.0);
	float a = q.x + 0.6 * q.y + t * 0.7;
	float b = q.y - 0.5 * q.x - t * 0.5 + 1.7;
	float sa = sin(a);
	float ca = cos(a);
	float sb = sin(b);
	float cb = cos(b);
	// psi = sa * sb: d/dx = ca*sb - 0.5*sa*cb, d/dy = 0.6*ca*sb + sa*cb
	return vec2(0.6 * ca * sb + sa * cb, -(ca * sb - 0.5 * sa * cb)) * 0.7;
}

// the falcon: where it is (uv) and how hard it strikes now (0..1); it dives at the flock's centre
// from a new side each time, on snares and every few seconds on its own
vec3 mm_falcon(vec2 centre)
{
	float period = 7.0;
	float k = floor(iTime / period + 0.4);
	float ph = fract(iTime / period + 0.4);
	vec3 r = mm_hash3(vec3(k, 3.7, 11.0 + iSeed * 50.0));
	float idle = smoothstep(0.0, 0.05, ph) * smoothstep(0.2, 0.08, ph) * 0.6;
	float s = max(idle, clamp(iSnare, 0.0, 1.0) * 1.3) * falcon;
	// it stoops through the flock rather than hanging in it, so the hole it tears is a channel
	float ang = r.x * 6.2832 + iTime * 0.4;
	vec2 dir = vec2(cos(ang), sin(ang));
	float run = (ph - 0.1) * 2.2 + 0.08 * sin(iTime * 2.3 + r.z * 6.0);
	vec2 pos = centre + (dir * (0.02 + 0.06 * r.y) + vec2(-dir.y, dir.x) * run * 0.6) * vec2(birdsSize.y / birdsSize.x, 1.0);
	return vec3(pos, s);
}

// a turn wave's visible phase: the birds it is passing bank hard (0 at rest or recovering, 1 banking)
float mm_bank(float w)
{
	return smoothstep(0.0, 0.03, w) * smoothstep(0.2, 0.06, w);
}

// the banking at uv, blended between the coarse texels (blending the wave itself would show a false
// front wherever a wave meets the rest)
float mm_bankAt(vec2 uv)
{
	vec2 t = uv * coarseSize - 0.5;
	vec2 i = floor(t);
	vec2 f = t - i;
	float a = mm_bank(coarseAt(i).a);
	float b = mm_bank(coarseAt(i + vec2(1.0, 0.0)).a);
	float c = mm_bank(coarseAt(i + vec2(0.0, 1.0)).a);
	float d = mm_bank(coarseAt(i + vec2(1.0, 1.0)).a);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// the flock's body on the sheet: a long, bent, tapering ribbon (a teardrop, a crescent, an S) that
// stretches, swells, bends and swings as it follows the leader. mm_bodyAt gives the signed distance
// of a point (aspect units: 1 = the sheet's height) from its edge, negative inside
// the body's width (aspect units) for a length: it keeps the body's area at what the flock fills at
// its spread (kicks squeeze it)
float mm_bodyWid(float len)
{
	float spread = mix(0.25, 0.55, clamp(cohesion, 0.0, 1.0));
	float area = flockSize / spread * (birdsSize.x / birdsSize.y) * (1.0 - 0.3 * clamp(iKick, 0.0, 1.0));
	return area / (1.5708 * len);
}

// where the body is (xy, aspect units from the sheet's centre), its heading (z) and half length (w):
// it follows the leader, but is kept whole inside the sky (the world wraps; a flock across the edge
// would come apart)
vec4 mm_bodyFrame(float t)
{
	float s = iSeed * 6.2832;
	vec2 asp = vec2(birdsSize.x / birdsSize.y, 1.0);
	float ang = 0.45 * sin(t * 0.041 + s) + 0.25 * sin(t * 0.093 + 2.0 * s);
	float len = (1.45 + 0.3 * sin(t * 0.071 + 3.0 * s) + 0.06 * sin(t * 0.17 + 1.0)) * mix(1.1, 0.9, clamp(cohesion, 0.0, 1.0));
	float hl = 0.5 * len;
	// (bends reach a little further up and down; the hills hide the bottom of the sky)
	vec2 reach = vec2(abs(cos(ang)), abs(sin(ang))) * hl + mm_bodyWid(len) + vec2(0.04, 0.1);
	vec2 lo = min(reach - vec2(0.5 * asp.x, 0.5), vec2(0.0, 0.0));
	vec2 hi = max(vec2(0.5 * asp.x, 0.37) - reach, lo);
	return vec4(clamp((mm_lead(t) - 0.5) * asp, lo, hi), ang, hl);
}

float mm_bodyAt(vec2 p, float t)
{
	float s = iSeed * 6.2832;
	vec2 asp = vec2(birdsSize.x / birdsSize.y, 1.0);
	vec4 fr = mm_bodyFrame(t);
	float hl = fr.w;
	float wid = mm_bodyWid(2.0 * hl);
	float bend = 1.0 * sin(t * 0.063 + 4.0 * s) + 0.4 * sin(t * 0.15 + 2.5);
	float sw = 1.4 * sin(t * 0.053 + 5.0 * s);
	float asym = 0.55 * sin(t * 0.077 + 1.7 + s);
	vec2 b = rot((p - 0.5) * asp - fr.xy, -fr.z);
	float xc = clamp(b.x, -hl, hl);
	float yc = bend * (xc * xc - hl * hl / 3.0) + sw * xc * (xc * xc - hl * hl * 0.6);
	float slope = 2.0 * bend * xc + sw * (3.0 * xc * xc - hl * hl * 0.6);
	float dy = (b.y - yc) / sqrt(1.0 + slope * slope);
	float u = xc / hl;
	float r = wid * 1.18 * max(1.0 - u * u, 0.0) * (1.0 + asym * u); // pointed at both ends, one fuller
	// ragged, changing edges, each side its own
	float side = step(0.0, dy) * 2.1;
	r *= 1.0 + 0.12 * (sin(u * 4.3 + t * 0.21 + s + side) + 0.6 * sin(u * 7.9 - t * 0.13 + 2.0 * side));
	float dx = b.x - xc;
	return sqrt(dy * dy + dx * dx) - r;
}

vec4 fly(vec2 uv)
{
	vec2 bin = floor(uv * birdsSize);
	vec4 a = birdsAt(bin);
	vec3 rnd = mm_hash3(vec3(bin, rc_mod(iTime * 60.0, 4096.0) + 91.0 * iSeed));
	vec4 ck = clockAt(vec2(0.0, 0.0));
	vec2 asp = vec2(birdsSize.x / birdsSize.y, 1.0);
	float spread = mix(0.25, 0.55, clamp(cohesion, 0.0, 1.0));
	if (a.w <= 0.0) {
		vec3 r2 = mm_hash3(rnd * 517.3 + bin.yxx);
		vec2 jit = (bin + 0.2 + 0.6 * r2.yz) * birdsTexel;
		// at the start (or if the flock is ever lost), the whole body is filled, already flying
		if (ck.x < 2.5 || ck.y < flockSize * 0.05) {
			if (mm_bodyAt(uv, iTime) > 0.0 || rnd.x > spread)
				return vec4(0.0, 0.0, 0.0, 0.0);
			vec2 v = mm_leadDir(iTime) * speed;
			return vec4(jit, v.x, v.y + 2.0);
		}
		// hatch next to a bird, flying with it, while the flock is under its size
		float deficit = clamp(flockSize - ck.y, 0.0, 1.0);
		float k = floor(r2.x * 7.999);
		float kk = k + step(3.5, k);
		vec4 par = birdsAt(bin + vec2(rc_mod(kk, 3.0), floor(kk / 3.0)) - 1.0);
		if (par.w > 0.0 && rnd.x < deficit * 3.0)
			return vec4(jit, par.z + (rnd.y - 0.5) * 0.1, par.w + (rnd.z - 0.5) * 0.1);
		return vec4(0.0, 0.0, 0.0, 0.0);
	}
	vec2 p = a.xy;
	vec2 v = mm_vel(a);
	// the flock around the bird, from the coarse field (velocity and count blurred wide: rgb; the turn
	// wave: a)
	vec2 e = coarseTexel;
	vec4 c = coarse(p);
	vec4 cx1 = coarse(p + vec2(e.x, 0.0));
	vec4 cx0 = coarse(p - vec2(e.x, 0.0));
	vec4 cy1 = coarse(p + vec2(0.0, e.y));
	vec4 cy0 = coarse(p - vec2(0.0, e.y));
	vec2 avg = c.rg / max(c.b, 0.001);
	float kick = clamp(iKick, 0.0, 1.0);
	// alignment: the heading of the flock around it
	vec2 steer = alignment * 0.05 * (avg - v) * step(0.05, c.b);
	// the body: where the bird is against its edge, and which way is in
	float sd = mm_bodyAt(p, iTime);
	vec2 hx = vec2(0.004 / asp.x, 0.0);
	vec2 hy = vec2(0.0, 0.004);
	vec2 g = vec2(mm_bodyAt(p + hx, iTime) - sd, mm_bodyAt(p + hy, iTime) - sd);
	g /= max(length(g), 1e-6);
	// it flies along the body, round its curves (the flow runs along the edges, so it never piles up
	// at an end), and the whole body carries it as it moves and swings
	vec2 hd = mm_leadDir(iTime);
	float circ = sin(iTime * 0.07 + iSeed * 20.0) > -0.3 ? 1.0 : -1.0;
	vec2 tang = vec2(-g.y, g.x) * circ;
	vec2 bodyV = (mm_bodyFrame(iTime + 0.5).xy - mm_bodyFrame(iTime - 0.5).xy) * birdsSize.y / 60.0;
	vec2 want = normalize(tang * 0.8 + hd * 0.6 * step(0.0, dot(tang, hd)) + 1e-4) * speed * 0.8 + bodyV;
	steer += (want - v) * 0.035 * roost;
	// the edge holds: a bird near it or outside is turned back in, the further out the harder, so the
	// outline stays sharp
	steer -= g * (smoothstep(-0.015, 0.02, sd) * 0.15 + max(sd, 0.0) * 3.0) * (0.6 + 0.4 * roost);
	// inside, the flock evens out: birds ease away from crowding (holes close from within)
	float dl = c.b * (1.0 / 16.0);
	vec2 gd = vec2(cx1.b - cx0.b, cy1.b - cy0.b) * (1.0 / 16.0) / (dl + 0.08);
	steer -= gd * 0.1 * separation * smoothstep(0.45 * spread, 1.1 * spread, dl);
	steer += mm_wind(p, iTime) * 0.012 * (0.2 + wind * 1.6);
	// the edges of the sky turn birds back (the world wraps, but a flock split across an edge reads wrong)
	vec2 edge = smoothstep(0.06, 0.0, p) - smoothstep(0.94, 1.0, p);
	steer += edge * vec2(0.08, 0.05);
	// the falcon: a burst away from it, strongest close in
	vec3 fc = mm_falcon(ck.zw);
	vec2 fd = (p - fc.xy);
	fd -= floor(fd + 0.5);
	fd *= asp;
	float fl = length(fd);
	float ragged = 0.6 + 0.8 * noise(fd / (fl + 0.001) * 1.7 + iTime * 0.7);
	steer += fc.z * 0.5 * fd / (fl + 0.002) * exp(-fl * fl / (0.003 * ragged));
	// a turn wave passing: the bird banks away from where it came from
	vec2 gw = vec2(cx1.a - cx0.a, cy1.a - cy0.a);
	steer -= gw / (length(gw) + 0.002) * mm_bankAt(p) * 0.25 * waves;
	// hats ruffle the flock
	steer += (rnd.xy - 0.5) * 0.08 * clamp(iHat, 0.0, 1.0);
	v += steer;
	// settle toward cruising speed (faster with flow); never more than a table texel per move
	float cruise = speed * (1.0 + 0.4 * clamp(iFlow, 0.0, 1.0));
	float sp = length(v);
	float nsp = clamp(mix(sp, cruise, 0.05), 0.1, 0.92);
	v = v / max(sp, 0.0001) * nsp;
	vec2 np = fract(p + v * birdsTexel);
	vec2 nb = floor(np * birdsSize);
	if (abs(nb.x - bin.x) + abs(nb.y - bin.y) > 0.5 && birdsAt(nb).w > 0.0) // the place ahead is taken: hold
		np = p;
	return vec4(np, v.x, v.y + 2.0);
}

// hands birds on to the texel they flew into; when two arrive at once the winner is drawn at random
// (a fixed order would favour one direction of flight)
vec4 rebin(vec2 uv)
{
	vec2 bin = floor(uv * birdsSize);
	vec4 own = birdsAt(bin);
	vec2 d0 = floor(fract(own.xy) * birdsSize) - bin;
	if (own.w > 0.0 && abs(d0.x) + abs(d0.y) < 0.5)
		return own;
	vec4 best = vec4(0.0, 0.0, 0.0, 0.0);
	float bestKey = 2.0;
	float salt = rc_mod(iTime * 60.0, 4096.0) + 7.0 * iStep;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 nb = bin + vec2(float(i), float(j));
			vec4 a = birdsAt(nb);
			vec2 d = floor(fract(a.xy) * birdsSize) - bin;
			if (a.w > 0.0 && abs(d.x) + abs(d.y) < 0.5) {
				float key = mm_hash3(vec3(rc_mod(nb, birdsSize), salt)).x;
				if (key < bestKey) {
					best = a;
					bestKey = key;
				}
			}
		}
	}
	return best;
}

// each bird adds its velocity and a count of 1 where it is
Splat splat(vec2 uv)
{
	vec4 a = birdsAt(floor(uv * birdsSize));
	float alive = step(1.0, a.w);
	Splat s;
	s.pos = a.xy;
	s.color = vec4(mm_vel(a), 1.0, 0.0) * alive;
	return s;
}

// the turn wave (an excitable medium on the coarse grid, in a): 0 is at rest; a wave sets it just
// above 0, then it climbs through banking (to 0.2) and a long recovery back to rest. A resting place
// inside the flock starts banking when the places around it bank; the falcon and the flock's own
// unrest set waves off. One update per call, two per tick: the waves cross the flock in about half a second
vec4 mm_waveStep(vec2 uv, vec4 cur, float dens)
{
	float w = cur.a;
	if (w > 0.0) {
		w += 0.008;
		return vec4(cur.rgb, w >= 1.0 ? 0.0 : w);
	}
	vec2 px = floor(uv * coarseSize);
	float act = 0.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			float wn = coarseAt(px + vec2(float(i), float(j))).a;
			float on = step(0.0001, wn) * step(wn, 0.1);
			act += on * (abs(float(i)) + abs(float(j)) > 1.5 ? 0.7 : 1.0);
		}
	}
	float inside = step(0.6, dens);
	if (act > 0.9 && inside > 0.5)
		w = 0.001;
	// sources: the falcon's strike, and a restless spot in the flock now and then
	vec4 ck = clockAt(vec2(0.0, 0.0));
	vec3 fc = mm_falcon(ck.zw);
	vec2 asp = vec2(coarseSize.x / coarseSize.y, 1.0);
	vec2 fd = uv - fc.xy;
	fd -= floor(fd + 0.5);
	if (fc.z > 0.35 && length(fd * asp) < 0.025 && inside > 0.5)
		w = 0.001;
	float period = mix(2.6, 0.9, waves);
	float k = floor((iTime - 0.5) / period);
	vec3 r = mm_hash3(vec3(k, 9.1, 3.0 + iSeed * 40.0));
	vec2 src = ck.zw + (r.xy - 0.5) * vec2(0.35, 0.25);
	vec2 sd = uv - src;
	sd -= floor(sd + 0.5);
	if (fract((iTime - 0.5) / period) < 0.05 && waves > 0.02 && length(sd * asp) < 0.02 && inside > 0.5)
		w = 0.001;
	return vec4(cur.rgb, w);
}

// the coarse field: first a 4x4 box of the fine field (rgb summed velocity and count), then blurred at
// growing radii for alignment and cohesion; the turn wave in a steps forward in two of the four
vec4 coarsen(vec2 uv)
{
	vec4 c = coarse(uv);
	if (iStep < 0.5) {
		vec2 h = fieldTexel;
		vec4 b = field(uv + vec2(h.x, h.y)) + field(uv + vec2(-h.x, h.y)) + field(uv + vec2(h.x, -h.y)) + field(uv - h);
		b *= 4.0 / (1.0 + 2.0 * clamp(streak, 0.0, 1.0)); // roughly per bird, whatever the streak length
		return mm_waveStep(uv, vec4(b.rgb, coarseAt(floor(uv * coarseSize)).a), b.b);
	}
	vec2 o = coarseTexel * 0.5 * exp2(iStep - 1.0);
	vec4 b = 0.25 * (coarse(uv + vec2(o.x, o.y)) + coarse(uv + vec2(-o.x, o.y)) + coarse(uv + vec2(o.x, -o.y)) + coarse(uv - o));
	vec4 own = vec4(b.rgb, coarseAt(floor(uv * coarseSize)).a);
	if (iStep > 1.5 && iStep < 2.5)
		return mm_waveStep(uv, own, c.b);
	return own;
}

// the sheet seen from the ground: the flock is a thin sheet of birds turning in the air, and the
// picture is its projection. Seen face-on it is a thin haze; where it turns edge-on, all of it
// lies along a line, a dark band. The sheet is tilted about an axis that swings slowly and twisted
// along it, so a band of edge-on sheet runs across the flock and sweeps along it as the tilt
// changes. mm_sheet maps a point of the picture to the sheet (xy) and says how much of the sheet
// is crowded into it (z, 1 face-on)
vec3 mm_sheet(vec2 uv, vec2 piv, vec4 hang)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 e = rot((uv - piv) * asp, -hang.x);
	// a slow ripple across the sheet bends the edge-on band
	float bend = 0.7 * hang.w * sin(e.x * 2.3 + e.y * 1.6 + iTime * 0.37 + iSeed * 20.0) * sin(e.y * 2.9 - e.x * 0.8 - iTime * 0.23);
	float phi = hang.y + hang.z * e.x + bend;
	float k = 1.0 / max(abs(cos(phi)), 0.08);
	e.y *= k;
	return vec3(rot(e, hang.x) / asp + piv, k);
}

vec3 mm_sky(vec2 uv)
{
	float h = iHuePhase + (skyTime - 0.5) * 0.12;
	float y = uv.y; // 0 at the top
	float late = 1.0 - clamp(skyTime, 0.0, 1.0);
	// each band's colour is only worked out where it shows (the ramps meet in narrow overlaps)
	vec3 c = hsv2rgb(vec3(fract(h + 0.82), 0.75, mix(0.62, 0.38, late))); // mid
	if (y < 0.55)
		c = mix(hsv2rgb(vec3(fract(h + 0.68), 0.85, mix(0.34, 0.18, late))), c, smoothstep(0.0, 0.55, y)); // top
	if (y > 0.45)
		c = mix(c, hsv2rgb(vec3(fract(h + 0.96), 0.85, mix(0.85, 0.6, late))), smoothstep(0.45, 0.8, y)); // low
	if (y > 0.7)
		c = mix(c, hsv2rgb(vec3(fract(h + 0.07), 0.9, 1.0)), smoothstep(0.7, 0.92, y) * mix(1.0, 0.75, late)); // horizon
	// the sun, low and soft, slowly moving along the horizon
	vec2 sp = vec2(0.68 + 0.05 * sin(iTime * 0.01), 0.9);
	vec2 d = (uv - sp) * vec2(iResolution.x / iResolution.y, 1.0);
	float glow = exp(-dot(d, d) * 18.0) * 0.6 + exp(-dot(d, d) * 260.0) * 0.6;
	c += hsv2rgb(vec3(fract(h + 0.1), 0.6, 1.0)) * glow * sun * mix(1.0, 0.5, late);
	// a faint band of cloud
	if (y > 0.55 && y < 0.9) {
		float cl = noise(vec2(uv.x * 3.0 + iTime * 0.004, uv.y * 14.0)) * smoothstep(0.55, 0.75, y) * smoothstep(0.9, 0.75, y);
		c = mix(c, c * 0.75 + hsv2rgb(vec3(fract(h + 0.9), 0.7, 0.35)) * 0.25, cl * 0.6);
	}
	return c;
}

vec3 mm_compose(vec2 uv)
{
	vec3 c = mm_sky(uv);
	// the birds: the sheet's projection. Where it faces you its birds are fine grain over a thin
	// haze; where it is edge-on (and where a turn wave passes and the birds bank) they crowd into
	// near-black bands
	vec4 ck = clockAt(vec2(0.0, 0.0));
	vec3 sh = mm_sheet(uv, ck.zw, clockAt(vec2(1.0, 0.0)));
	// (off the sheet there are no birds: the buffers wrap, but the sky does not)
	float on = step(0.0, sh.x) * step(sh.x, 1.0) * step(0.0, sh.y) * step(sh.y, 1.0);
	vec4 cs = coarse(sh.xy) * on;
	float h = iHuePhase + (skyTime - 0.5) * 0.12;
	if (cs.b > 0.002) {
		vec4 f = field(sh.xy);
		float norm = 1.0 / (1.0 + 2.0 * clamp(streak, 0.0, 1.0));
		float bank = mm_bankAt(sh.xy) * waves;
		float k = min(sh.z, 6.0) * (1.0 + 4.0 * bank);
		float fine = f.b * norm;
		float wide = cs.b * (1.0 / 16.0);
		// the sheet is not even: some of it is thicker (more birds deep), drifting with the flock
		vec2 q = sh.xy * vec2(9.0, 5.0) + iSeed * 30.0;
		float thick = 0.4 + 1.2 * (0.5 + 0.5 * sin(q.x + iTime * 0.3 + 1.3 * sin(q.y * 0.7)) * sin(q.y - iTime * 0.2 + 0.8 * sin(q.x * 0.6)));
		// at its rim the sheet curls away from you, so you look along it: the edge is a dark lip
		// and the inside, face-on, is a see-through haze of single birds
		float sd = mm_bodyAt(sh.xy, iTime);
		float lip = 1.0 + 2.2 * smoothstep(-0.07, -0.005, sd);
		float body = smoothstep(0.0, -0.1, sd);
		float dens = mix(fine, wide, 0.45 * smoothstep(1.5, 5.0, k)) * pow(k, 1.25) * thick * lip;
		float ink = 1.0 - exp(-dens * mix(1.4, 2.2, 1.0 - body));
		vec3 ember = hsv2rgb(vec3(fract(h + 0.06 + 0.05 * f.r), 0.75, 1.0)) * 1.2;
		vec3 sil = c * (1.0 - ink * 0.97);
		float inkE = 1.0 - exp(-dens * 0.8);
		vec3 lit = c * (1.0 - inkE * 0.5) + ember * inkE;
		float tone = clamp(birdTone, 0.0, 1.0);
		c = mix(sil, lit, smoothstep(0.45, 1.0, tone));
	}
	// dark hills along the bottom, in front of the flock (the ridge never rises above 0.87)
	if (uv.y > 0.86 && hills > 0.0) {
		float x = uv.x;
		float ridge = 0.93 - 0.035 * noise(vec2(x * 3.0, 1.0)) - 0.02 * noise(vec2(x * 11.0, 5.0)) - 0.006 * noise(vec2(x * 60.0, 9.0));
		float land = smoothstep(ridge - 0.002, ridge + 0.002, uv.y) * hills;
		vec3 landCol = hsv2rgb(vec3(fract(h + 0.72), 0.6, 0.05));
		c = mix(c, landCol, land);
	}
	return c;
}

vec4 generate(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }

vec4 feedback(vec2 uv)
{
	vec3 c = mm_compose(uv);
	// a light afterimage drifts with Zoom / Rotate, lengthening the streaks
	vec2 p = rot(uv - 0.5, rotate * afterDrift) / pow(zoom, afterDrift) + 0.5;
	vec3 ghost = hue_rotate(prev(p).rgb, hueShift * 0.5);
	float k = clamp((decay - 0.8) * 2.0, 0.0, 0.4);
	return vec4(mix(c, ghost, k), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l, l, l), c, saturation) * brightness;
	float vig = 1.0 - 0.25 * dot(uv - 0.5, uv - 0.5) * 2.0;
	c = c * vig / (1.0 + 0.12 * c);
	return vec4(c * 1.1, 1.0);
}
