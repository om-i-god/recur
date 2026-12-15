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
	float pool = 0.045 * sqrt(clamp((0.98 - r) / 0.1, 0.0, 1.0));
	return pool + (0.1 + 0.26 * field) * exp(-r * r / 0.2);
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
float ff_spike(vec3 p, vec2 c)
{
	float t = iTime;
	float rc = length(c);
	float crown = exp(-rc * rc / 0.22);
	float hj = ff_hash(c * 7.1 + 3.0);
	float wave = sin(t * 2.2 - rc * 9.0 + hj * 0.8);
	float beat = 0.5 + 0.5 * sin(t * 1.3);
	float h = (0.05 + (0.22 + 0.5 * field) * crown) * (0.85 + 0.25 * hj);
	h *= 1.0 + ripple * 0.22 * wave + pulse * 0.3 * (beat - 0.5);
	vec3 q = p - vec3(c.x, ff_mound(rc) + h, c.y);
	float rb = ff_spacing() * 0.36;
	return ff_cone(q, vec2(rb, h) * inversesqrt(rb * rb + h * h), h + 0.08);
}

float ff_map(vec3 p)
{
	float r = length(p.xz);
	float mh = ff_mound(r);
	float d = (p.y - mh) * 0.7;
	// the floor under the pool
	d = max(d, -p.y);
	// the field leans every spike together in a slow swing: the whole space is sheared, so the
	// lattice leans with its spikes
	float t = iTime;
	vec2 lv = vec2(sin(t * 0.45) + 0.4 * sin(t * 1.13), 0.6 * sin(t * 0.33 + 1.3)) * 0.16 * lean;
	vec3 ps = vec3(p.x - lv.x * p.y, p.y, p.z - lv.y * p.y);
	// far above the crown's envelope: no need to look at the spikes yet
	float rs = length(ps.xz);
	float env = ff_mound(rs) + (0.05 + (0.22 + 0.5 * field) * exp(-rs * rs / 0.3)) * 1.75 + 0.04;
	float de = (p.y - env) * 0.4;
	if (de > 0.03)
		return de;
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
		sp = ff_spike(ps, c1);
	if (length(c2) < 0.82 && length(ps.xz - c2) < s * 0.9)
		sp = min(sp, ff_spike(ps, c2));
	// and the neighbour beside it in the same row
	vec2 c3 = c1 + vec2(ps.x > c1.x ? sz.x : -sz.x, 0.0);
	if (length(c3) < 0.82 && length(ps.xz - c3) < s * 0.9)
		sp = min(sp, ff_spike(ps, c3));
	// the shear stretches distances: scale back so the march stays safe
	sp *= inversesqrt(1.0 + dot(lv, lv) * 1.5);
	// never step past the edge of this spike's cell, where a neighbour may stand closer
	float b2 = (dot(ps.xz - c2, ps.xz - c2) - dot(ps.xz - c1, ps.xz - c1)) / (2.0 * length(c2 - c1));
	float b3 = (dot(ps.xz - c3, ps.xz - c3) - dot(ps.xz - c1, ps.xz - c1)) / (2.0 * sz.x);
	float edge = min(b2, b3) * 0.7 + 0.012;
	return min(ff_smin(d, sp, 0.035), edge);
}

vec3 ff_normal(vec3 p)
{
	vec2 e = vec2(0.001, -0.001);
	return normalize(e.xyy * ff_map(p + e.xyy) + e.yyx * ff_map(p + e.yyx) + e.yxy * ff_map(p + e.yxy) + e.xxx * ff_map(p + e.xxx));
}

vec3 ff_backdrop(float y, float x)
{
	float pal = ffPalette - 0.5 + iHuePhase;
	// a vivid sweep: hot at the horizon, deepening overhead
	vec3 a = hsv2rgb(vec3(fract(0.7 + pal * 0.5), 0.95, 0.55));
	vec3 b = hsv2rgb(vec3(fract(0.97 + pal * 0.5), 0.9, 0.95));
	vec3 h = hsv2rgb(vec3(fract(0.05 + pal * 0.5), 0.9, 1.0));
	vec3 f = hsv2rgb(vec3(fract(0.92 + pal * 0.5), 0.95, 0.6));
	vec3 c = mix(h, b, smoothstep(0.0, 0.35, y));
	c = mix(c, a, smoothstep(0.3, 1.0, y));
	c = mix(f, c, smoothstep(-0.35, 0.0, y));
	return c * (0.95 + 0.6 * exp(-x * x * 2.5));
}

// the studio as the liquid sees it
vec3 ff_env(vec3 d)
{
	float pal = ffPalette - 0.5 + iHuePhase;
	// dark studio: only the backdrop behind the liquid and the lights show in it
	vec3 c = ff_backdrop(d.y, d.x) * 0.5 * smoothstep(-0.1, 0.6, d.z) * smoothstep(-0.25, 0.1, d.y);
	// rim lights: tall strips behind and to either side
	vec3 rimA = hsv2rgb(vec3(fract(0.92 + pal * 0.5), 0.9, 1.0));
	vec3 rimB = hsv2rgb(vec3(fract(0.5 + pal * 0.5), 0.9, 1.0));
	vec2 hd = normalize(d.xz + vec2(0.0001, 0.0));
	float ra = smoothstep(0.86, 0.97, dot(hd, normalize(vec2(-0.85, 0.5)))) * smoothstep(-0.15, 0.05, d.y) * smoothstep(0.9, 0.5, d.y);
	float rb = smoothstep(0.86, 0.97, dot(hd, normalize(vec2(0.85, 0.5)))) * smoothstep(-0.15, 0.05, d.y) * smoothstep(0.9, 0.5, d.y);
	c += (rimA * ra + rimB * rb) * (2.0 + 6.0 * rimLight);
	// a big soft box overhead
	float top = smoothstep(0.9, 0.93, d.y) * smoothstep(0.22, 0.19, abs(d.x)) * smoothstep(-0.05, 0.0, d.z) * smoothstep(0.38, 0.33, d.z);
	c += vec3(1.0, 0.97, 0.92) * top * (1.0 + 6.0 * topLight);
	// a warm kicker low at the front
	float kick = smoothstep(0.965, 0.985, dot(d, normalize(vec3(0.45, 0.25, -1.0))));
	c += hsv2rgb(vec3(fract(0.1 + pal * 0.3), 0.7, 1.0)) * kick * 6.0;
	vec4 inp = input(vec2(0.5 + d.x * 0.5, 0.5 - d.y * 0.5));
	c = mix(c, inp.rgb * 2.5, inputMix * inp.a);
	return c;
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

	// the studio sweep: floor in front, curving up into the backdrop
	float tf = rd.y < 0.0 ? -ro.y / rd.y : 1e5;
	vec3 col;
	vec3 fp = ro + rd * tf;
	// an infinity cove: one seamless gradient from the floor up the backdrop
	col = ff_backdrop(sp.y * 1.7 + 0.25, sp.x);
	if (tf < 1e4) {
		// soft contact shadow round the pool
		float rf = length(fp.xz);
		col *= mix(0.5, 1.0, smoothstep(0.9, 2.4, rf));
		// the glossy floor mirrors the rim lights faintly
		col += ff_env(reflect(rd, vec3(0.0, 1.0, 0.0))) * 0.05 * smoothstep(2.5, 1.0, rf);
	}
	// march the liquid inside its bounding sphere
	// bounding cylinder round the pool, capped just above the tallest spike
	float ymax = 0.2 + 0.26 * field + (0.05 + (0.22 + 0.5 * field) * 1.1) * 1.5 + 0.1;
	vec2 oxz = ro.xz;
	vec2 dxz = rd.xz;
	float ca = dot(dxz, dxz);
	float cb = dot(oxz, dxz);
	float cr = 1.02;
	float disc = cb * cb - ca * (dot(oxz, oxz) - cr * cr);
	float hit = 0.0;
	if (disc > 0.0) {
		float sq = sqrt(disc);
		float t = (-cb - sq) / ca;
		float tEnd = (-cb + sq) / ca;
		if (rd.y < 0.0) {
			t = max(t, (ymax - ro.y) / rd.y);
			tEnd = min(tEnd, -ro.y / rd.y + 0.01);
		}
		t = max(t, 0.0);
		tEnd = min(tEnd, tf);
		float d = 1.0;
		for (int i = 0; i < 64; i++) {
			if (t > tEnd)
				break;
			vec3 p = ro + rd * t;
			d = ff_map(p);
			if (d < 0.0004 * t) {
				hit = 1.0;
				break;
			}
			t += clamp(d * 0.75, 0.0012, 0.06);
			if (t > tEnd)
				break;
		}
		// a ray that ran out of steps threading between spikes is on a surface
		if (hit < 0.5 && d < 0.0006 * t && t < tEnd)
			hit = 1.0;
		if (hit > 0.5) {
			vec3 p = ro + rd * t;
			vec3 n = ff_normal(p);
			vec3 rf = reflect(rd, n);
			float fr = 0.05 + 0.95 * pow(1.0 - max(dot(n, -rd), 0.0), 5.0);
			vec3 e = ff_env(rf);
			// ink-black base, mirror gloss on top
			vec3 lc = vec3(0.004, 0.004, 0.006) + e * mix(0.1, 1.0, fr);
			// the liquid sits in its own shadow near the floor
			lc *= mix(0.6, 1.0, smoothstep(0.0, 0.12, p.y));
			col = lc;
		}
	}
	col = vec3(1.0) - exp(-col * 1.6);
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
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
