// Ferrofluid: a product shot of magnetic liquid. A pool of glossy black ferrofluid sits on a
// seamless studio sweep; over the magnet beneath it the liquid rises into a crown of sharp
// spikes, tallest in the middle, each one drawn up from the pool on a smooth fillet. The spikes
// ripple in waves running out from the centre, lean and sway as the field shifts, and the whole
// crown pulses. The liquid is black as ink and mirror-glossy: saturated rim lights from behind
// draw bright coloured edges up every spike, a big soft top light lays a sheen over the crown,
// and the backdrop glows in a vivid gradient behind it.
// The scene is raymarched (spikes as true cones fused into the mound), drawn in Generate; the
// feedback buffer keeps a short soft motion trail.
// Core controls: Zoom / Rotate drift the motion trail, Decay sets how long the trail lasts, Hue
// Shift turns the backdrop and rim lights, Input Mix shows the input as the studio reflected in
// the liquid.
// Macros: 1 field strength (spike height), 2 ripple, 3 lean, 4 palette, 5 spike density,
// 6 pulse, 7 rim light, 8 camera height.

// @group Ferrofluid
uniform float field = 0.5; // @range 0 1 @macro 1 @label "Field Strength"
uniform float ripple = 0.5; // @range 0 1 @macro 2 @label "Ripple"
uniform float lean = 0.5; // @range 0 1 @macro 3 @label "Lean"
uniform float ffPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float density = 0.5; // @range 0 1 @macro 5 @label "Spike Density"
uniform float pulse = 0.5; // @range 0 1 @macro 6 @label "Pulse"
uniform float rimLight = 0.5; // @range 0 1 @macro 7 @label "Rim Light"
uniform float camHeight = 0.5; // @range 0 1 @macro 8 @label "Camera Height"
// @group Studio
uniform float spin = 0.3; // @range 0 1 @step 0.05 @label "Turntable"
uniform float topLight = 0.6; // @range 0 1 @step 0.05 @label "Top Light"
uniform float trail = 0.3; // @range 0 1 @step 0.05 @label "Motion Trail"

float ff_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float ff_spacing()
{
	return mix(0.19, 0.11, density);
}

// the mound the spikes stand on (and the flat pool round it)
float ff_mound(float r)
{
	float pool = 0.045;
	return pool + (0.1 + 0.26 * field) * exp(-r * r / 0.2) * smoothstep(0.92, 0.6, r);
}

// exact cone, tip at the origin, opening downward to depth h; c = (sin, cos) of the half angle
float ff_cone(vec3 p, vec2 c, float h)
{
	vec2 q = vec2(h * c.x / c.y, -h);
	vec2 w = vec2(length(p.xz), p.y);
	vec2 a = w - q * clamp(dot(w, q) / dot(q, q), 0.0, 1.0);
	vec2 b = w - q * vec2(clamp(w.x / q.x, 0.0, 1.0), 1.0);
	float k = sign(q.y);
	float d = min(dot(a, a), dot(b, b));
	float s = max(k * (w.x * q.y - w.y * q.x), k * (w.y - q.y));
	return sqrt(d) * sign(s);
}

float ff_smin(float a, float b, float k)
{
	float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
	return mix(b, a, h) - k * h * (1.0 - h);
}

// one spike from lattice centre c; p is already in the leaning (sheared) frame
float ff_spike(vec3 p, vec2 c, float pulseK)
{
	float t = iTime;
	float rc = length(c);
	float crown = exp(-rc * rc / 0.22);
	float hj = ff_hash(c * 7.1 + 3.0);
	float wave = sin(t * 2.2 - rc * 9.0 + hj * 0.8);
	float h = (0.05 + (0.22 + 0.5 * field) * crown) * (0.85 + 0.25 * hj);
	h *= pulseK + ripple * 0.22 * wave;
	vec3 q = p - vec3(c.x, ff_mound(rc) + h, c.y);
	float rb = ff_spacing() * 0.32;
	// cut just below the base, so every cone stays inside its own lattice cell
	return max(ff_cone(q, vec2(rb, h) * inversesqrt(rb * rb + h * h), h + 0.08), -(q.y + h + 0.01));
}

// k: the frame's lean (xy) and pulse (z), worked out once per pixel
float ff_map(vec3 p, vec3 k)
{
	float r = length(p.xz);
	// the pool: a flat disc of liquid with a rounded meniscus at its rim (an exact distance, so
	// the rim never steps)
	vec2 pq = vec2(r - (0.98 - 0.04), p.y - (0.045 - 0.04));
	float dpool = length(max(pq, vec2(0.0))) + min(max(pq.x, pq.y), 0.0) - 0.04;
	// the mound rising from it over the magnet
	float dm = max((p.y - ff_mound(r)) * 0.7, r - 0.93);
	float d = min(dpool, dm);
	// the floor under the pool
	d = max(d, -p.y);
	// beyond the crown only the pool is there
	if (r > 1.0 + 0.2 * lean)
		return d;
	// the field leans every spike together in a slow swing: the whole space is sheared, so the
	// lattice leans with its spikes
	vec2 lv = k.xy;
	vec3 ps = vec3(p.x - lv.x * p.y, p.y, p.z - lv.y * p.y);
	// far above the crown's envelope: no need to look at the spikes yet
	float rs = length(ps.xz);
	float env = ff_mound(rs) + (0.05 + (0.22 + 0.5 * field) * exp(-rs * rs / 0.3)) * 1.75 + 0.04;
	float de = (p.y - env) * 0.5;
	if (de > 0.02)
		return min(de, d);
	if (rs > 0.95)
		return d;
	// nearest spikes on a hex lattice
	float s = ff_spacing();
	vec2 sz = vec2(1.0, 1.7320508) * s;
	vec2 pa = ps.xz / sz;
	vec2 ca = (floor(pa) + 0.5) * sz;
	vec2 cb = (floor(pa - 0.5) + 1.0) * sz;
	bool aFirst = dot(ps.xz - ca, ps.xz - ca) < dot(ps.xz - cb, ps.xz - cb);
	vec2 c1 = aFirst ? ca : cb;
	vec2 c2 = aFirst ? cb : ca;
	float sp = 10.0;
	if (length(c1) < 0.82)
		sp = ff_spike(ps, c1, k.z);
	// (a neighbour's cone is never wider than half a cell: skip it when it cannot be nearer)
	if (length(c2) < 0.82 && length(ps.xz - c2) - s * 0.43 < sp)
		sp = min(sp, ff_spike(ps, c2, k.z));
	// and the neighbour beside it in the same row
	vec2 c3 = c1 + vec2(ps.x > c1.x ? sz.x : -sz.x, 0.0);
	if (length(c3) < 0.82 && length(ps.xz - c3) - s * 0.43 < sp)
		sp = min(sp, ff_spike(ps, c3, k.z));
	// the shear stretches distances: scale back so the march stays safe
	sp *= inversesqrt(1.0 + dot(lv, lv) * 1.5);
	// never step into a cell whose spike was not looked at: the nearest such cell is past its
	// bisector with this one (every cone stays inside its own cell)
	// (the bisector with neighbour n sits s/2 - v.n away; the row neighbour and the nearer
	// diagonal are the ones looked at, so the other diagonal is the nearest unseen one)
	vec2 v = ps.xz - c1;
	float bd = v.x * 0.5 + v.y * 0.8660254;
	float cd = v.x * 0.5 - v.y * 0.8660254;
	float edge = s * 0.5 - min(abs(bd), abs(cd));
	// (a cone, cut just below its base, is never wider than 0.42 of a cell)
	edge = edge * 0.9 + s * 0.07;
	return min(ff_smin(d, sp, 0.035), edge);
}

vec3 ff_normal(vec3 p, vec3 k)
{
	vec2 e = vec2(0.001, -0.001);
	return normalize(e.xyy * ff_map(p + e.xyy, k) + e.yyx * ff_map(p + e.yyx, k) + e.yxy * ff_map(p + e.yxy, k) + e.xxx * ff_map(p + e.xxx, k));
}

// a vivid sweep: hot at the horizon (h, b), deepening overhead (a), the floor (f)
vec3 ff_backdrop(float y, float x, vec3 a, vec3 b, vec3 h, vec3 f)
{
	vec3 c = mix(h, b, smoothstep(0.0, 0.35, y));
	c = mix(c, a, smoothstep(0.3, 1.0, y));
	c = mix(f, c, smoothstep(-0.35, 0.0, y));
	return c * (0.95 + 0.6 * exp(-x * x * 2.5));
}

// the studio as the liquid sees it
// (the colours are worked out once per pixel: a b h f the backdrop, ra rb the rim lights, kc the kicker)
vec3 ff_env(vec3 d, vec3 a, vec3 b, vec3 h, vec3 f, vec3 rimA, vec3 rimB, vec3 kc)
{
	// dark studio: only the backdrop behind the liquid and the lights show in it
	vec3 c = ff_backdrop(d.y, d.x, a, b, h, f) * 0.5 * smoothstep(-0.1, 0.6, d.z) * smoothstep(-0.25, 0.1, d.y);
	// rim lights: tall strips behind and to either side
	vec2 hd = normalize(d.xz + vec2(0.0001, 0.0));
	float ra = smoothstep(0.86, 0.97, dot(hd, normalize(vec2(-0.85, 0.5)))) * smoothstep(-0.15, 0.05, d.y) * smoothstep(0.9, 0.5, d.y);
	float rb = smoothstep(0.86, 0.97, dot(hd, normalize(vec2(0.85, 0.5)))) * smoothstep(-0.15, 0.05, d.y) * smoothstep(0.9, 0.5, d.y);
	c += (rimA * ra + rimB * rb) * (2.0 + 6.0 * rimLight);
	// a big soft box overhead
	float top = smoothstep(0.9, 0.93, d.y) * smoothstep(0.22, 0.19, abs(d.x)) * smoothstep(-0.05, 0.0, d.z) * smoothstep(0.38, 0.33, d.z);
	c += vec3(1.0, 0.97, 0.92) * top * (1.0 + 6.0 * topLight);
	// a warm kicker low at the front
	float kick = smoothstep(0.965, 0.985, dot(d, normalize(vec3(0.45, 0.25, -1.0))));
	c += kc * kick * 6.0;
	vec4 inp = input(vec2(0.5 + d.x * 0.5, 0.5 - d.y * 0.5));
	c = mix(c, inp.rgb * 2.5, inputMix * inp.a);
	return c;
}

// the liquid's look at a surface point: ink black with mirror gloss
vec3 ff_shade(vec3 p, vec3 rd, vec3 k, vec3 a, vec3 b, vec3 h, vec3 f, vec3 rimA, vec3 rimB, vec3 kc)
{
	vec3 n = ff_normal(p, k);
	vec3 rf = reflect(rd, n);
	float fr = 0.05 + 0.95 * pow(1.0 - max(dot(n, -rd), 0.0), 5.0);
	vec3 lc = vec3(0.004, 0.004, 0.006) + ff_env(rf, a, b, h, f, rimA, rimB, kc) * mix(0.1, 1.0, fr);
	// the liquid sits in its own shadow near the floor
	return lc * mix(0.6, 1.0, smoothstep(0.0, 0.12, p.y));
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 sp = vec2((uv.x - 0.5) * asp, 0.5 - uv.y);
	float camY = mix(0.45, 1.7, camHeight);
	float ang = iTime * 0.08 * spin;
	vec3 ro = vec3(3.6 * sin(ang), camY, -3.6 * cos(ang));
	vec3 ta = vec3(0.0, 0.22, 0.0);
	vec3 fw = normalize(ta - ro);
	vec3 rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
	vec3 up = cross(fw, rt);
	vec3 rd = normalize(fw * 2.3 + rt * sp.x + up * sp.y);
	// the field this frame: every spike leans together in a slow swing (the whole space is
	// sheared, so the lattice leans with its spikes), and the crown pulses
	float tt = iTime;
	vec3 k = vec3(vec2(sin(tt * 0.45) + 0.4 * sin(tt * 1.13), 0.6 * sin(tt * 0.33 + 1.3)) * 0.16 * lean,
		      1.0 + pulse * 0.3 * (0.5 * sin(tt * 1.3)));

	// the studio sweep: floor in front, curving up into the backdrop
	float tf = rd.y < 0.0 ? -ro.y / rd.y : 1e5;
	vec3 col;
	vec3 fp = ro + rd * tf;
	// an infinity cove: one seamless gradient from the floor up the backdrop
	float pal = ffPalette - 0.5 + iHuePhase;
	vec3 ca = hsv2rgb(vec3(fract(0.7 + pal * 0.5), 0.95, 0.55));
	vec3 cb = hsv2rgb(vec3(fract(0.97 + pal * 0.5), 0.9, 0.95));
	vec3 ch = hsv2rgb(vec3(fract(0.05 + pal * 0.5), 0.9, 1.0));
	vec3 cf = hsv2rgb(vec3(fract(0.92 + pal * 0.5), 0.95, 0.6));
	vec3 rimA = hsv2rgb(vec3(fract(0.92 + pal * 0.5), 0.9, 1.0));
	vec3 rimB = hsv2rgb(vec3(fract(0.5 + pal * 0.5), 0.9, 1.0));
	vec3 kc = hsv2rgb(vec3(fract(0.1 + pal * 0.3), 0.7, 1.0));
	col = ff_backdrop(sp.y * 1.7 + 0.25, sp.x, ca, cb, ch, cf);
	if (tf < 1e4) {
		// soft contact shadow round the pool
		float rf = length(fp.xz);
		col *= mix(0.6, 1.0, smoothstep(0.95, 1.7, rf));
		// the glossy floor mirrors the rim lights faintly
		if (rf < 2.5)
			col += ff_env(reflect(rd, vec3(0.0, 1.0, 0.0)), ca, cb, ch, cf, rimA, rimB, kc) * 0.05 * smoothstep(2.5, 1.0, rf);
	}
	// bounding cylinder round the pool, capped just above the tallest spike
	float ymax = 0.2 + 0.26 * field + (0.05 + (0.22 + 0.5 * field) * 1.1) * 1.5 + 0.1;
	vec2 oxz = ro.xz;
	vec2 dxz = rd.xz;
	float qa = dot(dxz, dxz);
	float qb = dot(oxz, dxz);
	float cr = 1.02;
	float disc = qb * qb - qa * (dot(oxz, oxz) - cr * cr);
	float hit = 0.0;
	if (disc > 0.0) {
		float sq = sqrt(disc);
		float t = (-qb - sq) / qa;
		float tEnd = (-qb + sq) / qa;
		if (rd.y < 0.0) {
			t = max(t, (ymax - ro.y) / rd.y);
			tEnd = min(tEnd, -ro.y / rd.y + 0.01);
		}
		t = max(t, 0.0);
		tEnd = min(tEnd, tf);
		// the pool's flat top is a plane: rays that reach it inside the rim stop there exactly
		// (no slow grazing march across a flat surface)
		float plane = 0.0;
		if (rd.y < 0.0) {
			float tp = (0.045 - ro.y) / rd.y;
			vec3 pp = ro + rd * tp;
			if (tp < tEnd && length(pp.xz) < 0.94) {
				tEnd = tp;
				plane = 1.0;
			}
		}
		float d = 1.0;
		// for the silhouette's anti-aliasing: the ray's closest pass (distance per unit of t)
		float pix = 1.4 / (iResolution.y * 2.3);
		float best = 1e5;
		float tBest = t;
		// over-relaxed sphere tracing: stride further than the distance allows, and step back
		// whenever the two spheres no longer overlap
		float omega = 1.5;
		float prevD = 0.0;
		float stepLen = 0.0;
		for (int i = 0; i < 44; i++) {
			if (t > tEnd)
				break;
			vec3 p = ro + rd * t;
			d = ff_map(p, k);
			if (omega > 1.0 && d + prevD < stepLen) {
				t -= stepLen - stepLen / omega;
				stepLen = stepLen / omega;
				omega = 1.0;
				prevD = 0.0;
				continue;
			}
			if (d < 0.0004 * t) {
				hit = 1.0;
				break;
			}
			float ratio = d / t;
			if (ratio < best) {
				best = ratio;
				tBest = t;
			}
			stepLen = clamp(d * 0.85, 0.0015, 0.2) * omega;
			prevD = d;
			t += stepLen;
		}
		// a ray that ran out of steps threading between spikes is on a surface
		if (hit < 0.5 && d < 0.0006 * t && t < tEnd)
			hit = 1.0;
		// one that ran out of steps past the crown finishes against the pool alone (cheap), so
		// the far rim stays whole
		if (hit < 0.5 && plane < 0.5 && t < tEnd) {
			for (int j = 0; j < 12; j++) {
				vec3 p = ro + rd * t;
				vec2 pq = vec2(length(p.xz) - 0.94, p.y - 0.005);
				float dp = length(max(pq, vec2(0.0))) + min(max(pq.x, pq.y), 0.0) - 0.04;
				if (dp < 0.0004 * t) {
					hit = 1.0;
					break;
				}
				if (dp / t < best) {
					best = dp / t;
					tBest = t;
				}
				t += dp;
				if (t > tEnd)
					break;
			}
		}
		// a ray still threading the spikes when the steps run out lands on the pool's top
		if (hit < 0.5 && plane > 0.5) {
			hit = 1.0;
			t = tEnd;
		}
		if (hit > 0.5) {
			col = ff_shade(ro + rd * t, rd, k, ca, cb, ch, cf, rimA, rimB, kc);
		} else if (best < pix && ro.y + rd.y * tBest > 0.03) {
			// a near miss: blend in the edge it grazed, by how much of the pixel it covers
			float cover = 1.0 - best / pix;
			col = mix(col, ff_shade(ro + rd * tBest, rd, k, ca, cb, ch, cf, rimA, rimB, kc), cover * cover * (3.0 - 2.0 * cover));
		}
	}
	col = vec3(1.0) - exp(-col * 1.6);
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	// the trail holds still at the resting Zoom (1.01) and drifts as Zoom / Rotate move off it
	vec2 p = rot(uv - 0.5, rotate) / (zoom / 1.01) + 0.5;
	vec3 pr = prev(p).rgb;
	if (hueShift != 0.0)
		pr = hue_rotate(pr, hueShift * 0.2);
	float keep = pow(clamp(trail * decay * 0.9, 0.0, 0.95), f60);
	return vec4(mix(gen(uv).rgb, pr, keep), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// a gentle vignette like a lens on a set
	vec2 d = uv - 0.5;
	c *= 1.0 - 0.35 * dot(d, d);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
