// Ferrofluid: a product shot of magnetic liquid. A pool of glossy black ferrofluid sits on a
// seamless studio sweep; over the magnet beneath it the liquid rises into a crown of sharp
// spikes, tallest in the middle, each one drawn up from the pool on a smooth fillet. The spikes
// ripple in waves running out from the centre, lean and sway as the field shifts, and the whole
// crown pulses. The liquid is black as ink and mirror-glossy: saturated rim lights from behind
// draw bright coloured edges up every spike, a big soft top light lays a sheen over the crown,
// and the backdrop glows in a vivid gradient behind it.
// The scene is raymarched (spikes as true cones fused into the mound, each spike's size kept in a
// small per-cell state table), drawn in Generate; the feedback buffer keeps a short soft motion
// trail.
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
	return mix(0.25, 0.15, density);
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

// Each spike's height and tip are worked out once per tick into a small table (one texel per
// lattice cell: the left half holds the grid offset by half a cell, the right half the other),
// so the march only reads them.
// @state ffCell 32x16 full
// @step ff_cells -> ffCell
vec4 ff_cells(vec2 uv)
{
	vec2 px = floor(uv * vec2(32.0, 16.0));
	float gridB = px.x >= 16.0 ? 1.0 : 0.0;
	vec2 idx = vec2(px.x - 16.0 * gridB - 8.0, px.y - 8.0);
	float s = ff_spacing();
	vec2 sz = vec2(1.0, 1.7320508) * s;
	vec2 c = (idx + 0.5 * (1.0 - gridB)) * sz;
	float t = iTime;
	float rc = length(c);
	float crown = exp(-rc * rc / 0.22);
	float hj = ff_hash(c * 7.1 + 3.0);
	float wave = sin(t * 2.2 - rc * 9.0 + hj * 0.8);
	float pulseK = 1.0 + pulse * 0.3 * (0.5 * sin(t * 1.3));
	float h = (0.05 + (0.22 + 0.5 * field) * crown) * (0.85 + 0.25 * hj);
	h *= pulseK + ripple * 0.22 * wave;
	// the cone (tip at the origin) reaches just below the base: q is its rim in (radius, height)
	float rb = s * 0.32;
	vec2 q = vec2(rb * (h + 0.01) / h, -(h + 0.01));
	float tip = rc < 0.66 ? ff_mound(rc) + h : -10.0;
	return vec4(tip, q, 1.0 / dot(q, q));
}

// one spike from lattice centre c (table entry e: tip height, cone rim q, 1 / |q|^2): the exact
// distance to a cone opening downward from its tip; p is in the leaning frame
float ff_spike(vec3 p, vec2 c, vec4 e)
{
	vec2 q = e.yz;
	vec2 w = vec2(length(p.xz - c), p.y - e.x);
	vec2 a = w - q * clamp(dot(w, q) * e.w, 0.0, 1.0);
	vec2 b = w - q * vec2(clamp(w.x / q.x, 0.0, 1.0), 1.0);
	float d = min(dot(a, a), dot(b, b));
	float sg = max(w.y * q.x - w.x * q.y, q.y - w.y);
	return sqrt(d) * sign(sg);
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
	float e1 = exp(-r * r / 0.3);
	float mh = 0.045 + (0.1 + 0.26 * field) * e1 * sqrt(e1) * smoothstep(0.92, 0.6, r);
	float dm = max((p.y - mh) * 0.7, r - 0.93);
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
	// (measured at r rather than in the leaning frame: the lean is small, the margin covers it)
	float env = mh + (0.05 + (0.22 + 0.5 * field) * e1) * 1.75 + 0.04 + 0.6 * length(lv) * p.y;
	float de = (p.y - env) * 0.5;
	if (de > 0.02)
		return min(de, d);
	if (rs > 0.95)
		return d;
	// nearest spikes on a hex lattice
	float s = ff_spacing();
	vec2 sz = vec2(1.0, 1.7320508) * s;
	vec2 pa = ps.xz / sz;
	vec2 ia = floor(pa);
	vec2 ib = floor(pa + 0.5);
	vec2 ca = (ia + 0.5) * sz;
	vec2 cb = ib * sz;
	bool aFirst = dot(ps.xz - ca, ps.xz - ca) < dot(ps.xz - cb, ps.xz - cb);
	vec2 c1 = aFirst ? ca : cb;
	vec2 c2 = aFirst ? cb : ca;
	vec2 t1 = aFirst ? ia + 8.0 : ib + vec2(24.0, 8.0);
	vec2 t2 = aFirst ? ib + vec2(24.0, 8.0) : ia + 8.0;
	float sp = 10.0;
	sp = ff_spike(ps, c1, ffCellAt(t1));
	// (a neighbour's cone is never wider than half a cell: skip it when it cannot be nearer)
	if (length(ps.xz - c2) - s * 0.39 < sp)
		sp = min(sp, ff_spike(ps, c2, ffCellAt(t2)));
	// and the neighbour beside it in the same row
	float side = ps.x > c1.x ? 1.0 : -1.0;
	vec2 c3 = c1 + vec2(side * sz.x, 0.0);
	if (length(ps.xz - c3) - s * 0.39 < sp)
		sp = min(sp, ff_spike(ps, c3, ffCellAt(t1 + vec2(side, 0.0))));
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
	// (a cone, cut just below its base, is never wider than 0.39 of a cell)
	edge = edge * 0.9 + s * 0.1;
	return min(ff_smin(d, sp, 0.035), edge);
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
vec3 ff_shade(vec3 p, vec3 rd, vec3 n, vec3 a, vec3 b, vec3 h, vec3 f, vec3 rimA, vec3 rimB, vec3 kc)
{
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
	vec3 rd = normalize(fw * 1.95 + rt * sp.x + up * sp.y);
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
	}
	// The crown is marched only inside a tight cylinder round it; the flat pool around it is a
	// plane, and only its rounded rim gets a short, cheap march of its own.
	// (just above the tallest tip the field, ripple and pulse can raise)
	float ymax = 0.1 + 0.26 * field + (0.27 + 0.5 * field) * 1.1 * (1.0 + 0.22 * ripple + 0.15 * pulse) + 0.03;
	float hit = 0.0;
	float t = 0.0;
	vec3 n = vec3(0.0, 1.0, 0.0);
	float pix = 1.4 / (iResolution.y * 1.95);
	float best = 1e5;
	float tBest = 0.0;
	// the pool's flat top
	float tp = rd.y < 0.0 ? (0.045 - ro.y) / rd.y : 1e5;
	vec3 pp = ro + rd * tp;
	float onTop = length(pp.xz) < 0.94 ? 1.0 : 0.0;
	vec2 oxz = ro.xz;
	vec2 dxz = rd.xz;
	float qa = dot(dxz, dxz);
	float qb = dot(oxz, dxz);
	float cr = 0.82;
	float disc = qb * qb - qa * (dot(oxz, oxz) - cr * cr);
	if (disc > 0.0) {
		float sq = sqrt(disc);
		t = (-qb - sq) / qa;
		float tEnd = (-qb + sq) / qa;
		if (rd.y < 0.0)
			t = max(t, (ymax - ro.y) / rd.y);
		t = max(t, 0.0);
		tEnd = min(tEnd, tf);
		if (onTop > 0.5)
			tEnd = min(tEnd, tp);
		// and inside a cone over the crown (apex just above the tallest tip, widening to 0.85 at
		// the pool): rays through the sky between the tips skip the march altogether
		vec3 oc = ro - vec3(0.0, ymax, 0.0);
		float T = (0.85 / (ymax - 0.045)) * (0.85 / (ymax - 0.045));
		float A = dot(rd.xz, rd.xz) - T * rd.y * rd.y;
		float B = dot(oc.xz, rd.xz) - T * oc.y * rd.y;
		float C = dot(oc.xz, oc.xz) - T * oc.y * oc.y;
		float cd = B * B - A * C;
		if (cd < 0.0) {
			tEnd = -1.0;
		} else {
			float cs = sqrt(cd);
			float r0 = (-B - cs) / A;
			float r1 = (-B + cs) / A;
			float lo = min(r0, r1);
			float hi = max(r0, r1);
			// keep the lower nappe (below the apex)
			bool loOk = oc.y + lo * rd.y <= 0.0;
			bool hiOk = oc.y + hi * rd.y <= 0.0;
			if (loOk && hiOk) {
				t = max(t, lo);
				tEnd = min(tEnd, hi);
			} else if (hiOk) {
				t = max(t, hi);
			} else if (loOk) {
				tEnd = min(tEnd, lo);
			} else {
				tEnd = -1.0;
			}
		}
		float d = 1.0;
		// One loop with a single call of the distance function (it is large; one copy keeps the
		// shader small and fast). Phase 0 marches with over-relaxed sphere tracing (stride further
		// than the distance allows, step back when the spheres stop overlapping); once the ray
		// hits, or leaves with a near miss worth anti-aliasing, phases 1 to 3 take the normal's
		// three forward differences there.
		float omega = 1.5;
		float prevD = 0.0;
		float stepLen = 0.0;
		float phase = 0.0;
		float d0 = 0.0;
		vec3 pn = vec3(0.0);
		vec3 g = vec3(0.0);
		for (int i = 0; i < 27; i++) {
			if (phase < 0.5) {
				if (t > tEnd || i >= 24) {
					// out of the crown or out of steps
					if (d < 0.0006 * t && t < tEnd) {
						hit = 1.0;
						d0 = d;
						pn = ro + rd * t;
					} else if (best < pix && ro.y + rd.y * tBest > 0.03) {
						d0 = best * tBest;
						pn = ro + rd * tBest;
					} else {
						break;
					}
					phase = 1.0;
				}
			}
			vec3 e = vec3(phase == 1.0 ? 0.0012 : 0.0, phase == 2.0 ? 0.0012 : 0.0, phase == 3.0 ? 0.0012 : 0.0);
			vec3 p = phase > 0.5 ? pn + e : ro + rd * t;
			float dd = ff_map(p, k);
			if (phase > 0.5) {
				g += (e / 0.0012) * dd;
				phase += 1.0;
				if (phase > 3.5) {
					n = normalize(g - d0);
					break;
				}
				continue;
			}
			d = dd;
			if (omega > 1.0 && d + prevD < stepLen) {
				t -= stepLen - stepLen / omega;
				stepLen = stepLen / omega;
				omega = 1.0;
				prevD = 0.0;
				continue;
			}
			if (d < 0.0004 * t) {
				hit = 1.0;
				d0 = d;
				pn = ro + rd * t;
				phase = 1.0;
				continue;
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
	}
	if (hit < 0.5 && onTop > 0.5) {
		// the flat pool (the mound has flattened out to it wherever the crown's march ended)
		hit = 1.0;
		t = tp;
	} else if (hit < 0.5 && rd.y < 0.0 && (length(pp.xz) < 1.15 || length(fp.xz) < 1.15)) {
		// the rounded rim: a short march against the pool alone (only rays that pass near it)
		t = max(tp - 0.2, 0.0);
		for (int j = 0; j < 16; j++) {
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
			if (t > tf)
				break;
		}
		if (hit > 0.5) {
			vec3 p = ro + rd * t;
			vec2 rr = normalize(p.xz);
			vec2 pq = vec2(length(p.xz) - 0.94, p.y - 0.005);
			vec2 g2 = normalize(max(pq, vec2(0.0)) + vec2(0.0, 0.0001));
			n = normalize(vec3(rr.x * g2.x, g2.y, rr.y * g2.x));
		}
	}
	// one shading per pixel: the hit, or a near miss's closest pass blended in by how much of
	// the pixel the edge covers
	float cover = hit > 0.5 ? 1.0 : (best < pix && ro.y + rd.y * tBest > 0.03 ? 1.0 - best / pix : 0.0);
	if (cover > 0.0) {
		vec3 lc = ff_shade(ro + rd * (hit > 0.5 ? t : tBest), rd, n, ca, cb, ch, cf, rimA, rimB, kc);
		col = mix(col, lc, hit > 0.5 ? 1.0 : cover * cover * (3.0 - 2.0 * cover));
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
