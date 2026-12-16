// Origami: a flock of folded paper cranes drifting through soft light. Every crane is a real folded
// model (a kite-shaped keel, a slim neck ending in the folded-down head, a slim raised tail and two
// broad wings, each wing creased along its spine), cut from bold coloured paper: vermilion,
// tangerine, gold and rose, with a few teal and cream birds. Each facet catches the light at
// its own angle, so the folds read crisp: sunlit faces glow, faces turned away go deep, and paper
// lit from behind glows through. Many small cranes drift far off in the blue haze, a few pass close
// and large, softly out of focus, and every crane flaps gently, banks and slowly turns as it goes,
// under a luminous sky with a warm light pouring in from the upper left in soft rays.
// The scene is drawn fresh each frame (each crane's pose is worked out once per tick into a small
// table, with a coarse screen map of which cranes can reach each tile, so a pixel only folds the
// few cranes over it); the feedback only adds a dreamy afterimage when Decay is
// raised above its rest (0.97): then Zoom / Rotate drift that afterimage. Hue Shift turns the
// paper colours over time, Input Mix prints the input onto the cranes' paper.
// Macros: 1 drift speed, 2 flock size, 3 wing flap, 4 palette, 5 turning, 6 soft focus,
// 7 light (rays and glow), 8 crane size.

// @group Flock
uniform float drift = 0.5; // @range 0 1 @macro 1 @label "Drift Speed"
uniform float flock = 0.5; // @range 0 1 @macro 2 @label "Flock Size"
uniform float flap = 0.5; // @range 0 1 @macro 3 @label "Wing Flap"
uniform float oriPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float turning = 0.5; // @range 0 1 @macro 5 @label "Turning"
uniform float focus = 0.5; // @range 0 1 @macro 6 @label "Soft Focus"
uniform float glow = 0.5; // @range 0 1 @macro 7 @label "Light"
uniform float craneSize = 0.5; // @range 0 1 @macro 8 @label "Crane Size"
// @group Look
uniform float lightX = 0.15; // @range 0 1 @step 0.01 @label "Light Position"
uniform float haze = 0.5; // @range 0 1 @step 0.05 @label "Distance Haze"
uniform float creases = 0.5; // @range 0 1 @step 0.05 @label "Crease Lines"
uniform float fibre = 0.5; // @range 0 1 @step 0.05 @label "Paper Fibre"

// signed distance to a 2D triangle (negative inside)
float or_sdtri(vec2 p, vec2 p0, vec2 p1, vec2 p2)
{
	vec2 e0 = p1 - p0;
	vec2 e1 = p2 - p1;
	vec2 e2 = p0 - p2;
	vec2 v0 = p - p0;
	vec2 v1 = p - p1;
	vec2 v2 = p - p2;
	vec2 q0 = v0 - e0 * clamp(dot(v0, e0) / max(dot(e0, e0), 1e-8), 0.0, 1.0);
	vec2 q1 = v1 - e1 * clamp(dot(v1, e1) / max(dot(e1, e1), 1e-8), 0.0, 1.0);
	vec2 q2 = v2 - e2 * clamp(dot(v2, e2) / max(dot(e2, e2), 1e-8), 0.0, 1.0);
	float s = sign(e0.x * e2.y - e0.y * e2.x);
	vec2 d = min(min(vec2(dot(q0, q0), s * (v0.x * e0.y - v0.y * e0.x)),
	                 vec2(dot(q1, q1), s * (v1.x * e1.y - v1.y * e1.x))),
	                 vec2(dot(q2, q2), s * (v2.x * e2.y - v2.y * e2.x)));
	return -sqrt(d.x) * sign(d.y);
}

float or_seg(vec2 p, vec2 a, vec2 b)
{
	vec2 pa = p - a;
	vec2 ba = b - a;
	return length(pa - ba * clamp(dot(pa, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0));
}

// the sky behind the flock
vec3 or_sky(vec2 q, float asp)
{
	vec2 lp = vec2((lightX - 0.5) * asp, 0.62);
	float d = length(q - lp);
	vec3 top = vec3(0.05, 0.16, 0.55);
	vec3 mid = vec3(0.13, 0.46, 0.92);
	vec3 low = vec3(0.55, 0.78, 1.0);
	vec3 c = mix(low, mid, smoothstep(-0.55, 0.05, q.y));
	c = mix(c, top, smoothstep(0.05, 0.6, q.y + 0.25 * q.x / asp));
	// the warm light pouring in
	vec3 warm = vec3(1.0, 0.78, 0.45);
	c += warm * (0.55 * exp(-d * 2.6) + 0.5 * exp(-d * 9.0)) * (0.5 + glow);
	// soft rays fanning from the light
	vec2 r = q - lp;
	float ang = atan(r.y, r.x);
	float rays = noise(vec2(ang * 9.0, iTime * 0.12)) * noise(vec2(ang * 23.0 + 4.0, iTime * 0.2 + 3.0));
	c += warm * rays * 0.4 * glow * exp(-d * 1.1) * smoothstep(0.02, 0.3, d);
	return c;
}

// one facet of a crane: p and the corners are in crane units (view space, y up, z away). Adds the
// facet's normal (xyz) and its crease/tint term (w) to acc, weighted so the nearest facet wins and
// blurred edges blend; its coverage goes to cov and the weight to wsum.
void or_facet(vec2 p, vec3 a, vec3 b, vec3 c, float blur, float px, float fid,
              inout vec4 acc, inout float wsum, inout float cov)
{
	float sd = or_sdtri(p, a.xy, b.xy, c.xy);
	if (sd > blur + px)
		return;
	float cv = smoothstep(blur + px, -blur - px, sd);
	vec3 n = normalize(cross(b - a, c - a));
	n = n.z > 0.0 ? -n : n;
	// depth at p on the facet's plane (barycentric)
	vec2 e0 = b.xy - a.xy;
	vec2 e1 = c.xy - a.xy;
	vec2 v = p - a.xy;
	float den = e0.x * e1.y - e0.y * e1.x;
	den = abs(den) < 1e-6 ? 1e-6 : den;
	float lb = (v.x * e1.y - v.y * e1.x) / den;
	float lc = (e0.x * v.y - e0.y * v.x) / den;
	float z = a.z + lb * (b.z - a.z) + lc * (c.z - a.z);
	// the crisp crease at the facet's edge, and a little tint of its own
	float crease = smoothstep(px * 1.6, 0.0, abs(sd)) * (1.0 - smoothstep(0.0, 0.02, blur));
	float tint = 0.94 + 0.12 * fract(fid * 0.618);
	float w = cv * exp(-50.0 * clamp(z, -1.0, 1.0));
	acc += vec4(n, tint * (1.0 + 0.35 * creases * crease)) * w;
	wsum += w;
	cov = max(cov, cv);
}

// paper lit by the warm key light, the sky fill and light shining through from behind
vec3 or_shade(vec3 paper, vec3 n, vec3 lightDir)
{
	float lam = dot(n, lightDir);
	vec3 warm = vec3(1.0, 0.85, 0.65);
	// shade keeps the paper's hue: shadowed faces go deep and saturated, lit faces glow
	vec3 col = mix(paper * paper * 0.5, paper * warm * 1.15, smoothstep(0.0, 1.0, max(lam, 0.0))) + paper * 0.1;
	col += paper * paper * max(-lam, 0.0) * 0.55;
	col += paper * vec3(0.25, 0.4, 0.7) * 0.22 * max(-n.y, 0.0);
	col += warm * 0.35 * pow(max(dot(reflect(lightDir, n), vec3(0.0, 0.0, 1.0)), 0.0), 12.0);
	return col;
}

// the flock's clocks: x = drift, y = wing beats; they run at the knobs' speeds, so turning a
// knob (or a sound driving it) changes the pace without jolting anyone
// @state clock 1x1 full
// @step tick -> clock
vec4 tick(vec2 uv)
{
	return clock(vec2(0.5)) + iDelta * vec4(0.3 + 2.4 * drift, 0.5 + flap, 0.0, 0.0);
}

// every crane's pose, worked out once per tick: column i is crane i; row 0 = centre, size, shown;
// rows 1-3 = its axes in view space (x forward, y up, z right wing) with the wing tip's lift,
// spread and the paper pick in w; row 4 = the folded model's outline box on screen (crane units)
// @state cranes 40x5 full
// @step pose -> cranes
vec4 pose(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float t = iTime;
	vec4 clk = clock(vec2(0.5));
	float fi = floor(uv.x * 40.0);
	float row = floor(uv.y * 5.0);
	float f = fi / 39.0;
	// each crane's own numbers (incommensurate steps, cheap and even)
	vec4 ha = fract(fi * vec4(0.4142136, 0.7320508, 0.6457513, 0.3166248) + vec4(0.13, 0.71, 0.37, 0.55));
	vec4 hb = fract(fi * vec4(0.6055513, 0.1231056, 0.3588989, 0.8989795) + vec4(0.29, 0.43, 0.61, 0.07));
	float h1 = ha.x;
	float h2 = ha.y;
	float shown = (ha.w > mix(0.4, 1.0, flock) && fi < 36.5) ? 0.0 : 1.0;
	// size: many small and far, a few large and near
	float s = mix(0.035, 0.42, pow(f, 2.2)) * mix(0.7, 1.35, craneSize);
	// heading: mostly left to right, some the other way
	float dir = ha.z < 0.7 ? 1.0 : -1.0;
	float span = asp + 4.0 * s;
	float speed = (0.012 + 0.02 * h2) * (0.4 + 3.0 * s);
	float cx = fract(fract(fi * 0.618 + 0.21 * h1) + dir * clk.x * speed / span) * span - span * 0.5;
	// the flock streams along a gentle curve; near birds wander wider
	float band = 0.14 * sin(cx * 1.3 + t * 0.07) - 0.12 * cx;
	float cy = band + (hb.y - 0.5) * mix(0.35, 1.1, smoothstep(0.04, 0.25, s));
	cy += 0.03 * sin(t * 0.4 + fi) * (0.5 + 4.0 * s);
	if (row < 0.5)
		return vec4(cx, cy, s, shown);
	// pose: heading turns slowly, banking with it; a gentle flap
	float yaw = (dir > 0.0 ? 0.0 : 3.1416) + (0.35 + 0.9 * turning) * sin(t * (0.12 + 0.12 * h2) + fi * 2.3) + 0.5 * (h1 - 0.5);
	float roll = 0.18 * sin(t * 0.3 + fi * 1.7) * (0.5 + turning);
	float elev = mix(0.2, 0.8, hb.z);
	float wa = 0.28 + (0.1 + 0.35 * flap) * sin(clk.y * (1.0 + 0.7 * h2) + fi * 3.1);
	float cyw = cos(yaw), syw = sin(yaw);
	float cr = cos(roll), sr = sin(roll);
	float ce = cos(elev), se = sin(elev);
	// view = Rx(elev) * Rz(roll) * Ry(yaw), as columns for x, y, z
	vec3 ax = vec3(cyw, 0.0, syw);
	vec3 az = vec3(-syw, 0.0, cyw);
	ax = vec3(ax.x * cr - ax.y * sr, ax.x * sr + ax.y * cr, ax.z);
	vec3 ay = vec3(-sr, cr, 0.0);
	az = vec3(az.x * cr - az.y * sr, az.x * sr + az.y * cr, az.z);
	ax = vec3(ax.x, ax.y * ce - ax.z * se, ax.y * se + ax.z * ce);
	ay = vec3(ay.x, ay.y * ce - ay.z * se, ay.y * se + ay.z * ce);
	az = vec3(az.x, az.y * ce - az.z * se, az.y * se + az.z * ce);
	if (row < 1.5)
		return vec4(ax, 0.84 * sin(wa));
	if (row < 2.5)
		return vec4(ay, 0.84 * cos(wa));
	if (row < 3.5)
		return vec4(az, hb.x);
	// the outline box: every outer corner of the model
	vec2 w0 = (-ax * 0.12 + ay * (0.84 * sin(wa))).xy;
	vec2 w1 = az.xy * (0.84 * cos(wa));
	vec2 c0 = w0 + w1;
	vec2 c1 = w0 - w1;
	vec2 c2 = (ax * 0.62 + ay * 0.44).xy;
	vec2 c3 = (ax * 0.73 + ay * 0.27).xy;
	vec2 c4 = (-ax * 0.66 + ay * 0.42).xy;
	vec2 c5 = (-ay * 0.2).xy;
	vec2 c6 = (ax * 0.26).xy;
	vec2 c7 = (-ax * 0.26).xy;
	vec2 lo = min(min(min(c0, c1), min(c2, c3)), min(min(c4, c5), min(c6, c7)));
	vec2 hi = max(max(max(c0, c1), max(c2, c3)), max(max(c4, c5), max(c6, c7)));
	return vec4(lo, hi);
}

// which cranes can reach each 20-pixel tile of the screen: crane i is bit (i - 10c) of channel c,
// so a pixel only visits the few cranes over its tile
// @state tiles 64x36 full
// @step tile -> tiles
vec4 tile(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 t0 = floor(uv * tilesSize);
	vec2 lo = vec2((t0.x / tilesSize.x - 0.5) * asp, 0.5 - (t0.y + 1.0) / tilesSize.y);
	vec2 hi = vec2(((t0.x + 1.0) / tilesSize.x - 0.5) * asp, 0.5 - t0.y / tilesSize.y);
	float pxs = 1.0 / iResolution.y;
	vec4 mask = vec4(0.0);
	for (int i = 0; i < 40; i++) {
		float fi = float(i);
		float cu = (fi + 0.5) / 40.0;
		vec4 p0 = cranes(vec2(cu, 0.1));
		vec4 bx = cranes(vec2(cu, 0.9));
		float s = p0.z;
		float pad = 0.002 + 0.03 * focus * smoothstep(0.17, 0.4, s) + pxs + 0.06 * s;
		vec2 blo = p0.xy + bx.xy * s - pad;
		vec2 bhi = p0.xy + bx.zw * s + pad;
		if (p0.w < 0.5 || bhi.x < lo.x || bhi.y < lo.y || blo.x > hi.x || blo.y > hi.y)
			continue;
		float c = floor(fi / 10.0);
		float bit = exp2(fi - c * 10.0);
		mask += bit * vec4(c < 0.5 ? 1.0 : 0.0, abs(c - 1.0) < 0.5 ? 1.0 : 0.0, abs(c - 2.0) < 0.5 ? 1.0 : 0.0, c > 2.5 ? 1.0 : 0.0);
	}
	return mask;
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = vec2((uv.x - 0.5) * asp, 0.5 - uv.y);
	vec3 c = or_sky(q, asp);
	vec3 skyHaze = mix(vec3(0.3, 0.6, 1.0), vec3(0.95, 0.85, 0.75), exp(-length(q - vec2((lightX - 0.5) * asp, 0.62)) * 1.8));
	vec3 lightDir = normalize(vec3(-0.55, 0.65, -0.55));
	float pxs = 1.0 / iResolution.y;
	vec4 inp = input(uv);
	vec4 mask = tiles((floor(uv * tilesSize) + 0.5) * tilesTexel);
	for (int ci = 0; ci < 4; ci++) {
	float bits = ci == 0 ? mask.x : (ci == 1 ? mask.y : (ci == 2 ? mask.z : mask.w));
	for (int k = 0; k < 10; k++) {
		if (bits < 0.5)
			break;
		float bit = bits - 2.0 * floor(bits * 0.5);
		bits = floor(bits * 0.5);
		if (bit < 0.5)
			continue;
		float fi = float(ci * 10 + k);
		float cu = (fi + 0.5) / 40.0;
		vec4 p0 = cranes(vec2(cu, 0.1));
		float s = p0.z;
		vec2 lp = (q - p0.xy) / s;
		float blur = (0.002 + 0.03 * focus * smoothstep(0.17, 0.4, s)) / s;
		float px = pxs / s;
		float m = blur + px;
		if (dot(lp, lp) > (0.9 + m) * (0.9 + m))
			continue;
		vec4 p1 = cranes(vec2(cu, 0.3));
		vec4 p2 = cranes(vec2(cu, 0.5));
		vec4 p3 = cranes(vec2(cu, 0.7));
		vec3 ax = p1.xyz;
		vec3 ay = p2.xyz;
		vec3 az = p3.xyz;
		// the model's corners in view space
		vec3 bF = ax * 0.2;
		vec3 bB = -ax * 0.2;
		vec3 kl = -ay * 0.2;
		vec3 sR = -ay * 0.02 + az * 0.07;
		vec3 sL = -ay * 0.02 - az * 0.07;
		vec3 nb = ax * 0.03 - ay * 0.18;
		vec3 nr = ax * 0.13 - ay * 0.07 + az * 0.04;
		vec3 nt = ax * 0.62 + ay * 0.44;
		vec3 hd = ax * 0.57 + ay * 0.37 - az * 0.01;
		vec3 bk = ax * 0.73 + ay * 0.27;
		vec3 tb = -ax * 0.03 - ay * 0.18;
		vec3 tr = -ax * 0.13 - ay * 0.07 + az * 0.04;
		vec3 tt = -ax * 0.66 + ay * 0.42;
		vec3 wf = ax * 0.26;
		vec3 wb = -ax * 0.26;
		vec3 wr = ay * 0.045;
		vec3 wtR = -ax * 0.12 + ay * p1.w + az * p2.w;
		vec3 wtL = -ax * 0.12 + ay * p1.w - az * p2.w;
		vec4 acc = vec4(0.0);
		float wsum = 0.0;
		float cov = 0.0;
		// each part is only folded where it can reach
		if (dot(lp, lp) < (0.21 + m) * (0.21 + m)) {
			or_facet(lp, bF, kl, sR, blur, px, 1.0, acc, wsum, cov);
			or_facet(lp, bB, kl, sR, blur, px, 2.0, acc, wsum, cov);
			or_facet(lp, bF, kl, sL, blur, px, 3.0, acc, wsum, cov);
			or_facet(lp, bB, kl, sL, blur, px, 4.0, acc, wsum, cov);
		}
		if (or_seg(lp, (bF.xy + nb.xy) * 0.5, nt.xy) < 0.14 + m) {
			or_facet(lp, nb, nr, nt, blur, px, 5.0, acc, wsum, cov);
			or_facet(lp, nr, bF, nt, blur, px, 6.0, acc, wsum, cov);
		}
		if (length(lp - nt.xy) < 0.21 + m)
			or_facet(lp, nt, hd, bk, blur, px, 7.0, acc, wsum, cov);
		if (or_seg(lp, (bB.xy + tb.xy) * 0.5, tt.xy) < 0.14 + m) {
			or_facet(lp, tb, tr, tt, blur, px, 8.0, acc, wsum, cov);
			or_facet(lp, tr, bB, tt, blur, px, 9.0, acc, wsum, cov);
		}
		if (or_sdtri(lp, wf.xy, wb.xy, wtR.xy) < 0.05 + m) {
			or_facet(lp, wf, wr, wtR, blur, px, 10.0, acc, wsum, cov);
			or_facet(lp, wr, wb, wtR, blur, px, 11.0, acc, wsum, cov);
		}
		if (or_sdtri(lp, wf.xy, wb.xy, wtL.xy) < 0.05 + m) {
			or_facet(lp, wf, wr, wtL, blur, px, 12.0, acc, wsum, cov);
			or_facet(lp, wr, wb, wtL, blur, px, 13.0, acc, wsum, cov);
		}
		if (cov <= 0.0)
			continue;
		// paper
		float pick = p3.w;
		float hue = pick < 0.22 ? 0.99 : (pick < 0.4 ? 0.055 : (pick < 0.56 ? 0.125 : (pick < 0.72 ? 0.93 : (pick < 0.82 ? 0.47 : 0.1))));
		float sat = pick < 0.82 ? 0.88 : 0.1;
		vec3 paper = hsv2rgb(vec3(fract(hue + (oriPalette - 0.5) * 0.4 + iHuePhase), sat, 1.0));
		paper = mix(paper, inp.rgb, inputMix * inp.a);
		paper *= 0.93 + 0.14 * fibre * noise(lp * vec2(40.0, 6.0) + fi * 13.0);
		acc /= max(wsum, 1e-30);
		vec3 col = or_shade(paper, normalize(acc.xyz + vec3(0.0, 0.0, -1e-4)), lightDir) * acc.w;
		// distance haze: far cranes melt into the blue
		col = mix(col, skyHaze, (1.0 - smoothstep(0.03, 0.16, s)) * (0.1 + 0.4 * haze));
		c = mix(c, col, cov);
	}
	}
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 g = gen(uv).rgb;
	float keep = smoothstep(0.97, 1.0, decay) * 0.85;
	vec3 o = prev(p).rgb;
	if (hueShift != 0.0)
		o = hue_rotate(o, hueShift);
	return vec4(mix(g, max(g, o), keep), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.3 * dot(q, q) * 1.6;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
