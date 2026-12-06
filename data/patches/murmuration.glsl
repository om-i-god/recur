// Murmuration: a starling flock at dusk, tens of thousands of birds (a table of about 410,000 places)
// that steer by the flock around them rather than by rules about single neighbours. Every bird is
// splatted (its velocity and a count) into a field that a blur pyramid smooths; each bird then
// turns toward the local average heading (alignment), toward denser flock (cohesion), away from
// crowding (separation), and rides a slowly turning curl-noise wind, while a wandering roost keeps
// the flock over the land. A falcon strikes now and then (and on every snare): birds near it burst
// away, and the hole and the shock wave ripple through the cloud before it closes again.
// The sky is a dusk gradient (deep indigo overhead, through violet to a burning horizon over dark
// hills); the birds are soft streaks, black silhouettes against the glow or lit like embers.
// Simulation: a bird table (854x480, one bird per texel: position and velocity) moves twice per tick;
// the field (854x480: summed velocity, count) takes each bird's splat after each move and fades, so
// it doubles as the streaks you see; a 214x120 coarse field blurs it at growing radii for the
// steering. A bird whose way is taken holds for a move, birds arriving together are settled at
// random, and empty places next to birds hatch new ones, keeping the flock near its Flock Size.
// Audio: snares send the falcon (the flock scatters), kicks tighten the flock, flow speeds the
// birds up, hats ruffle them.
// Core controls: Zoom / Rotate drift the streaks' afterimage (scaled by Afterimage Drift), Decay
// sets how long it lingers, Hue Shift turns the sky, Saturation / Brightness grade the result.
// Macros: 1 cohesion (loose cloud > tight ball), 2 speed, 3 wind, 4 sky, 5 birds (silhouettes >
// embers), 6 streak length, 7 falcon.

// @state birds 854x480 full wrap
// @state field 854x480 wrap
// @state coarse 214x120 wrap
// @state clock 1x1 full
// @step tick -> clock
// @step fade -> field
// @step fly -> birds
// @step rebin -> birds
// @scatter splat birds -> field accumulate
// @step fly -> birds
// @step rebin -> birds
// @scatter splat birds -> field accumulate
// @step coarsen -> coarse x4

// @group Flock
uniform float cohesion = 0.5; // @range 0 1 @macro 1 @label "Cohesion (Cloud > Ball)"
uniform float speed = 0.6; // @range 0.35 0.85 @macro 2 @label "Speed"
uniform float wind = 0.5; // @range 0 1 @macro 3 @label "Wind"
uniform float skyTime = 0.5; // @range 0 1 @macro 4 @label "Sky (Late Dusk > Sunset)"
uniform float birdTone = 0.5; // @range 0 1 @macro 5 @label "Birds (Silhouettes > Embers)"
uniform float streak = 0.5; // @range 0 1 @macro 6 @label "Streak Length"
uniform float falcon = 0.5; // @range 0 1 @macro 7 @label "Falcon"
// @group Birds
uniform float flockSize = 0.12; // @range 0.05 0.3 @step 0.01 @label "Flock Size (Share of the Table)"
uniform float alignment = 2.0; // @range 0 3 @step 0.05 @label "Alignment"
uniform float separation = 1.0; // @range 0 2 @step 0.05 @label "Separation"
uniform float roost = 0.7; // @range 0 1 @step 0.05 @label "Roost Pull"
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

// a bird: .xy position (0..1, wrapping), .z velocity x, .w velocity y + 2 (so .w > 0 = alive);
// velocity in table texels per move (under 1)
vec2 mm_vel(vec4 a) { return vec2(a.z, a.w - 2.0); }

// the roost the flock circles over, in uv
vec2 mm_roost(float t)
{
	return vec2(0.5 + 0.2 * sin(t * 0.071 + iSeed * 6.2832) + 0.07 * sin(t * 0.19),
		    0.5 + 0.08 * sin(t * 0.053 + 1.3) + 0.04 * sin(t * 0.17 + 4.0));
}

// the clock: x = ticks since the start, y = share of table texels holding a bird (sampled),
// zw = the flock's centre (density-weighted, from the coarse field)
vec4 tick(vec2 uv)
{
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
	vec2 centre = acc.z > 0.001 ? acc.xy / acc.z : vec2(0.5, 0.45);
	return vec4(c.x + 1.0, n / 336.0, centre);
}

// the field fades between ticks: what it keeps is the birds' recent path, the streak
vec4 fade(vec2 uv)
{
	return field(uv) * mix(0.25, 0.75, clamp(streak, 0.0, 1.0));
}

// a curl-noise wind: divergence-free, so it swirls the flock without bunching it
vec2 mm_wind(vec2 p, float t)
{
	vec2 q = p * vec2(1.4 * birdsSize.x / birdsSize.y, 1.4) + vec2(t * 0.05, -t * 0.03);
	float e = 0.03;
	float n0 = noise(q) + 0.5 * noise(q * 2.3 + 7.0 + t * 0.07);
	float nx = noise(q + vec2(e, 0.0)) + 0.5 * noise((q + vec2(e, 0.0)) * 2.3 + 7.0 + t * 0.07);
	float ny = noise(q + vec2(0.0, e)) + 0.5 * noise((q + vec2(0.0, e)) * 2.3 + 7.0 + t * 0.07);
	return vec2(ny - n0, -(nx - n0)) / e;
}

// the falcon: where it is (uv) and how hard it strikes now (0..1); it dives at the flock's centre
// from a new side each time, on snares and every few seconds on its own
vec3 mm_falcon(vec2 centre)
{
	float period = 7.0;
	float k = floor(iTime / period);
	float ph = fract(iTime / period);
	vec3 r = mm_hash3(vec3(k, 3.7, 11.0 + iSeed * 50.0));
	float idle = smoothstep(0.0, 0.08, ph) * smoothstep(0.35, 0.12, ph) * 0.6;
	float s = max(idle, clamp(iSnare, 0.0, 1.0) * 1.3) * falcon;
	float ang = r.x * 6.2832 + iTime * 0.4;
	vec2 pos = centre + vec2(cos(ang), sin(ang)) * (0.03 + 0.06 * r.y) * vec2(birdsSize.y / birdsSize.x, 1.0);
	return vec3(pos, s);
}

vec4 fly(vec2 uv)
{
	vec2 bin = floor(uv * birdsSize);
	vec4 a = birdsAt(bin);
	vec3 rnd = mm_hash3(vec3(bin, rc_mod(iTime * 60.0, 4096.0) + 91.0 * iSeed));
	vec4 ck = clockAt(vec2(0.0, 0.0));
	if (a.w <= 0.0) {
		vec3 r2 = mm_hash3(rnd * 517.3 + bin.yxx);
		vec2 jit = (bin + 0.2 + 0.6 * r2.yz) * birdsTexel;
		// at the start (or if the flock is ever lost), a few circling flocks are laid down at once
		if (ck.x < 2.5 || ck.y < flockSize * 0.05) {
			vec2 asp = vec2(birdsSize.x / birdsSize.y, 1.0);
			float inside = 0.0;
			vec2 v0 = vec2(0.0, 0.0);
			for (int i = 0; i < 3; i++) {
				float fi = float(i);
				vec2 c = mm_roost(iTime) + vec2(0.17 * (fi - 1.0), 0.06 * sin(fi * 2.1 + iSeed * 9.0));
				vec2 d = (uv - c) * asp;
				float wob = 0.75 + 0.25 * noise(d * 9.0 + fi * 3.0 + iSeed * 20.0);
				float rr = length(d / vec2(0.13 + 0.03 * fi, 0.07 + 0.02 * fi));
				float m = step(rr, wob);
				inside = max(inside, m);
				v0 += m * normalize(vec2(-d.y, d.x) * (fi == 1.0 ? -1.0 : 1.0) + vec2(0.6, 0.1) + 1e-4);
			}
			if (inside < 0.5 || rnd.x > 0.55)
				return vec4(0.0, 0.0, 0.0, 0.0);
			vec2 v = normalize(v0 + 1e-4) * speed;
			return vec4(jit, v.x, v.y + 2.0);
		}
		// hatch next to a bird, flying with it, while the flock is under its size
		float deficit = clamp(flockSize - ck.y, 0.0, 1.0);
		float k = floor(r2.x * 7.999);
		float kk = k + step(3.5, k);
		vec4 par = birdsAt(bin + vec2(rc_mod(kk, 3.0), floor(kk / 3.0)) - 1.0);
		if (par.w > 0.0 && rnd.x < deficit * 1.5)
			return vec4(jit, par.z + (rnd.y - 0.5) * 0.1, par.w + (rnd.z - 0.5) * 0.1);
		return vec4(0.0, 0.0, 0.0, 0.0);
	}
	vec2 p = a.xy;
	vec2 v = mm_vel(a);
	vec2 asp = vec2(birdsSize.x / birdsSize.y, 1.0);
	// the flock around the bird, from the coarse field (blurred at growing radii: rgb; local: a)
	vec2 e = coarseTexel;
	vec4 c = coarse(p);
	vec4 cx1 = coarse(p + vec2(e.x, 0.0));
	vec4 cx0 = coarse(p - vec2(e.x, 0.0));
	vec4 cy1 = coarse(p + vec2(0.0, e.y));
	vec4 cy0 = coarse(p - vec2(0.0, e.y));
	vec2 avg = c.rg / max(c.b, 0.001);
	float kick = clamp(iKick, 0.0, 1.0);
	vec2 coh = vec2(cx1.b - cx0.b, cy1.b - cy0.b) / (c.b + 0.4);
	vec2 sep = -vec2(cx1.a - cx0.a, cy1.a - cy0.a) / (c.a + 0.6);
	float crowd = smoothstep(1.0, 3.0, c.a);
	vec2 steer = alignment * 0.06 * (avg - v) * step(0.05, c.b);
	steer += coh * mix(0.005, 0.05, cohesion) * (1.0 + 2.0 * kick);
	steer += sep * separation * 0.05 * (0.3 + crowd);
	steer += mm_wind(p, iTime) * 0.01 * (0.2 + wind * 1.6);
	// the roost: a pull that grows with distance, so the flock wanders but never leaves the sky
	vec2 tr = mm_roost(iTime) - p;
	tr -= floor(tr + 0.5);
	steer += tr * asp * roost * 0.05 * smoothstep(0.08, 0.3, length(tr * asp));
	// the edges of the sky turn birds back (the world wraps, but a flock split across an edge reads wrong)
	vec2 edge = smoothstep(0.1, 0.0, p) - smoothstep(0.9, 1.0, p);
	steer += edge * vec2(0.08, 0.05);
	// the falcon: a burst away from it, strongest close in
	vec3 f = mm_falcon(ck.zw);
	vec2 fd = (p - f.xy);
	fd -= floor(fd + 0.5);
	fd *= asp;
	float fl = length(fd);
	steer += f.z * 0.5 * fd / (fl + 0.002) * exp(-fl * fl / 0.006);
	// hats ruffle the flock
	steer += (rnd.xy - 0.5) * 0.08 * clamp(iHat, 0.0, 1.0);
	v += steer;
	// settle toward cruising speed (faster with flow); never more than a table texel per move
	float cruise = speed * (1.0 + 0.4 * clamp(iFlow, 0.0, 1.0));
	float sp = length(v);
	float nsp = clamp(mix(sp, cruise, 0.05), 0.15, 0.92);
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
			float key = mm_hash3(vec3(rc_mod(nb, birdsSize), salt)).x;
			if (a.w > 0.0 && abs(d.x) + abs(d.y) < 0.5 && key < bestKey) {
				best = a;
				bestKey = key;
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

// the coarse field: first a 4x4 box of the fine field (rgb summed velocity and count, a = the same
// count kept unblurred for separation), then blurred at growing radii for alignment and cohesion
vec4 coarsen(vec2 uv)
{
	if (iStep < 0.5) {
		vec2 h = fieldTexel;
		vec4 b = field(uv + vec2(h.x, h.y)) + field(uv + vec2(-h.x, h.y)) + field(uv + vec2(h.x, -h.y)) + field(uv - h);
		b *= 4.0 / (2.0 + 4.0 * clamp(streak, 0.0, 1.0)); // roughly per bird, whatever the streak length
		return vec4(b.rgb, b.b);
	}
	vec2 o = coarseTexel * 0.5 * exp2(iStep - 1.0);
	vec4 c = coarse(uv);
	vec4 b = 0.25 * (coarse(uv + vec2(o.x, o.y)) + coarse(uv + vec2(-o.x, o.y)) + coarse(uv + vec2(o.x, -o.y)) + coarse(uv - o));
	return vec4(b.rgb, c.a);
}

vec3 mm_sky(vec2 uv)
{
	float h = iHuePhase + (skyTime - 0.5) * 0.12;
	float y = uv.y; // 0 at the top
	float late = 1.0 - clamp(skyTime, 0.0, 1.0);
	vec3 top = hsv2rgb(vec3(fract(h + 0.68), 0.85, mix(0.22, 0.12, late)));
	vec3 mid = hsv2rgb(vec3(fract(h + 0.82), 0.75, mix(0.5, 0.3, late)));
	vec3 low = hsv2rgb(vec3(fract(h + 0.96), 0.85, mix(0.85, 0.6, late)));
	vec3 hor = hsv2rgb(vec3(fract(h + 0.07), 0.9, 1.0));
	vec3 c = mix(top, mid, smoothstep(0.0, 0.55, y));
	c = mix(c, low, smoothstep(0.45, 0.8, y));
	c = mix(c, hor, smoothstep(0.7, 0.92, y) * mix(1.0, 0.75, late));
	// the sun, low and soft, slowly moving along the horizon
	vec2 sp = vec2(0.68 + 0.05 * sin(iTime * 0.01), 0.9);
	vec2 d = (uv - sp) * vec2(iResolution.x / iResolution.y, 1.0);
	float glow = exp(-dot(d, d) * 18.0) * 0.6 + exp(-dot(d, d) * 260.0) * 0.6;
	c += hsv2rgb(vec3(fract(h + 0.1), 0.6, 1.0)) * glow * sun * mix(1.0, 0.5, late);
	// a faint band of cloud
	float cl = noise(vec2(uv.x * 3.0 + iTime * 0.004, uv.y * 14.0)) * smoothstep(0.55, 0.75, y) * smoothstep(0.9, 0.75, y);
	c = mix(c, c * 0.75 + hsv2rgb(vec3(fract(h + 0.9), 0.7, 0.35)) * 0.25, cl * 0.6);
	return c;
}

vec3 mm_compose(vec2 uv)
{
	vec3 c = mm_sky(uv);
	// the birds: soft streaks (the fading field), dark against the glow or lit like embers
	vec4 f = field(uv);
	float ink = 1.0 - exp(-f.b * 1.6);
	float h = iHuePhase + (skyTime - 0.5) * 0.12;
	vec3 ember = hsv2rgb(vec3(fract(h + 0.06 + 0.05 * f.r), 0.75, 1.0)) * 1.2;
	vec3 sil = c * (1.0 - ink * 0.93);
	vec3 lit = c * (1.0 - ink * 0.45) + ember * ink;
	float tone = clamp(birdTone, 0.0, 1.0);
	c = mix(sil, lit, tone * tone * tone);
	// dark hills along the bottom, in front of the flock
	float x = uv.x;
	float ridge = 0.93 - 0.035 * noise(vec2(x * 3.0, 1.0)) - 0.02 * noise(vec2(x * 11.0, 5.0)) - 0.006 * noise(vec2(x * 60.0, 9.0));
	float land = smoothstep(ridge - 0.002, ridge + 0.002, uv.y) * hills;
	vec3 landCol = hsv2rgb(vec3(fract(h + 0.72), 0.6, 0.05));
	c = mix(c, landCol + mm_sky(vec2(uv.x, ridge)) * 0.05, land);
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
