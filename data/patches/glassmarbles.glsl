// Glass Marbles: a macro shot of glass marbles rolling on a glossy table in a studio, where the
// table sweeps up into a backdrop that turns from the table's colour through blue and violet to
// magenta. Each marble is a clear sphere with a cat's eye inside: four or six slim ribbons of
// translucent coloured glass meeting along its axis, glowing where the light comes through and
// along a soft core, tumbling as the marble rolls. The glass shows the table and the backdrop
// flipped and squeezed, with the softbox behind focused to a bright caustic near its foot; it
// mirrors the softbox in a crisp window highlight with a hot specular point, and casts a long
// shadow toward the camera, tinted by its ribbons, with a bright caustic focus burning in it. The
// lens has a shallow depth of field: the near marble and the far ones melt into soft blur while
// the middle row stays sharp.
// The picture is ray-traced in Generate; the feedback buffer holds the depth of field's blur size
// (worked out once per pixel) and a glow that gathers round the highlights and caustics and
// trails them as the marbles roll; Output gathers the blur from a disc of taps.
// Core controls: Zoom / Rotate push and twist the glow, Decay sets how long it lingers, Hue Shift
// turns the vanes' colours, Input Mix shows the input on the backdrop behind the table.
// Macros: 1 roll speed, 2 roll distance, 3 vane size, 4 palette, 5 depth of field, 6 caustics,
// 7 glow, 8 focus (near to far).

// @group Marbles
uniform float rollSpeed = 0.5; // @range 0 1 @macro 1 @label "Roll Speed"
uniform float rollReach = 0.5; // @range 0 1 @macro 2 @label "Roll Distance"
uniform float vanes = 0.5; // @range 0 1 @macro 3 @label "Vane Size"
uniform float gmPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float aperture = 0.5; // @range 0 1 @macro 5 @label "Depth of Field"
uniform float causticAmt = 0.5; // @range 0 1 @macro 6 @label "Caustics"
uniform float glowAmt = 0.5; // @range 0 1 @macro 7 @label "Glow"
uniform float focusPull = 0.5; // @range 0 1 @macro 8 @label "Focus (Near to Far)"
// @group Studio
uniform float marbleCount = 6.0; // @range 3 7 @step 1 @int @label "Marbles"
uniform float tableHue = 0.53; // @range 0 1 @step 0.01 @label "Table Colour"
uniform float lightAngle = 0.5; // @range 0 1 @step 0.01 @label "Light Angle"
uniform float sheen = 0.6; // @range 0 1 @step 0.05 @label "Table Gloss"

float gm_h1(float n) { return fract(sin(n * 91.345 + 7.13) * 43758.5453); }

vec3 gm_light()
{
	float a = (lightAngle - 0.5) * 2.0;
	return normalize(vec3(-0.45 + 0.8 * a, 0.62, 0.75));
}

float gm_time() { return iTime * (0.15 + 0.85 * rollSpeed); }

float gm_lane(float fi) { return -2.2 + fi * 2.45; }
float gm_home(float fi) { return (gm_h1(fi * 1.7) - 0.5) * 3.0; }

// marble i: centre (xyz) and radius (w)
vec4 gm_ballCalc(float fi)
{
	float t = gm_time();
	float r = 0.82 + 0.3 * gm_h1(fi * 3.1);
	float z = gm_lane(fi) + 0.12 * sin(t * 0.37 + fi * 2.0);
	float w = 0.35 + 0.25 * gm_h1(fi * 5.7);
	float amp = (1.2 + 3.0 * rollReach) * (0.6 + 0.4 * gm_h1(fi * 9.2));
	float x = gm_home(fi) + amp * sin(t * w + fi * 2.4);
	return vec4(x, r, z, r);
}

vec3 gm_vaneColCalc(float fi, float k)
{
	float h = fract(gmPalette * 0.6 + 0.7 + fi * 0.37 + k * (0.08 + 0.12 * gm_h1(fi)) + iHuePhase);
	return hsv2rgb(vec3(h, 0.85, 1.0));
}

// the marbles, worked out once per tick rather than at every pixel: column i is marble i;
// row 0 its centre and radius, row 1 its rolling turn, rows 2 and 3 its two main vane colours
// @state gmBall 8x4 full
// @step gm_ballStep -> gmBall
vec4 gm_ballStep(vec2 uv)
{
	vec2 px = floor(uv * gmBallSize);
	float fi = px.x;
	vec4 b = gm_ballCalc(fi);
	if (px.y < 0.5)
		return b;
	if (px.y < 1.5)
		return vec4((b.x - gm_home(fi)) / b.w + fi * 1.3, -(b.z - gm_lane(fi)) / b.w + fi * 0.7, 0.0, 0.0);
	return vec4(gm_vaneColCalc(fi, px.y - 2.0), 1.0);
}

// marble i: centre (xyz) and radius (w)
vec4 gm_ball(float fi) { return gmBallAt(vec2(fi, 0.0)); }

// the rolling turn of marble i: angle about z (from its x travel) and about x (from z travel)
vec2 gm_spin(float fi) { return gmBallAt(vec2(fi, 1.0)).xy; }

vec3 gm_vaneCol(float fi, float k)
{
	if (k < 1.5)
		return gmBallAt(vec2(fi, 2.0 + k)).rgb;
	return gm_vaneColCalc(fi, k);
}

float gm_isect(vec3 ro, vec3 rd, vec4 b)
{
	vec3 oc = ro - b.xyz;
	float bb = dot(oc, rd);
	float c = dot(oc, oc) - b.w * b.w;
	float h = bb * bb - c;
	if (h < 0.0)
		return -1.0;
	return -bb - sqrt(h);
}

// the camera ray through uv
void gm_cam(vec2 uv, out vec3 ro, out vec3 rd)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	p.y = -p.y;
	ro = vec3(0.0, 3.8, -9.5);
	vec3 ta = vec3(0.0, 0.9, 2.5);
	vec3 fw = normalize(ta - ro);
	vec3 rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
	vec3 up = cross(fw, rt);
	rd = normalize(fw * 2.0 + rt * p.x + up * p.y);
}

// the studio behind the table: the table sweeps up into a backdrop that lightens and warms as it
// rises, then deepens toward the top; soft out-of-focus lamps hang in front of it
vec3 gm_room(vec3 rd, float lamps)
{
	float ph = gmPalette - 0.5;
	float y = rd.y;
	// the hue walks from the table's colour round through blue and violet to magenta as it rises
	float th0 = fract(tableHue + ph * 0.2);
	float u = smoothstep(-0.04, 0.4, y);
	float hue = fract(th0 + u * fract(0.92 + ph * 0.3 - th0));
	vec3 c = hsv2rgb(vec3(hue, 0.8 - 0.15 * sin(u * 3.14159), 0.72 + 0.35 * sin(u * 3.14159)));
	// round bokeh from lamps far behind
	vec2 bp = vec2(rd.x / max(rd.z, 0.2), y) * 3.5;
	vec2 cell = floor(bp);
	vec2 f = fract(bp) - 0.5;
	float hh = rc_hash(cell + 7.0);
	vec2 off = (vec2(rc_hash(cell + 1.3), rc_hash(cell + 4.1)) - 0.5) * 0.4;
	// sharp-edged in the camera's blur, soft glows when seen bent through the glass
	float edge = lamps > 0.75 ? 0.2 : 0.0;
	float disc = smoothstep(0.32, edge, length(f - off)) * step(0.55, hh) * min(lamps, 1.0);
	c += hsv2rgb(vec3(fract(0.08 + ph * 0.3 + 0.1 * hh), 0.8, 1.0)) * disc * 1.4;
	return c;
}

// what the glass mirrors: the room, the softbox behind and a small fill lamp front-left
vec3 gm_env(vec3 rd, float lamps)
{
	vec3 c = gm_room(rd, lamps);
	vec3 L = gm_light();
	vec3 ax = normalize(cross(L, vec3(0.0, 1.0, 0.0)));
	vec3 ay = cross(ax, L);
	float d = dot(rd, L);
	vec2 q = vec2(dot(rd, ax), dot(rd, ay)) / max(d, 0.05);
	vec2 e = abs(q) - vec2(0.42, 0.26);
	float box = length(max(e, vec2(0.0))) + min(max(e.x, e.y), 0.0);
	float lit = step(0.0, d);
	c += vec3(1.0, 0.95, 0.88) * 4.0 * smoothstep(0.05, -0.02, box) * lit;
	c += vec3(1.0, 0.85, 0.7) * 0.6 * exp(-max(box, 0.0) * 7.0) * lit;
	vec3 F = normalize(vec3(-0.8, 0.5, -0.6));
	c += vec3(0.7, 0.85, 1.0) * 3.0 * smoothstep(0.985, 0.995, dot(rd, F));
	return c;
}

vec3 gm_tableBase(vec3 P)
{
	float ph = gmPalette - 0.5;
	vec3 base = hsv2rgb(vec3(fract(tableHue + ph * 0.2), 0.85, 0.75));
	// a pool of light round the marbles
	vec2 d = P.xz - vec2(0.0, 4.0);
	float pool = exp(-0.006 * dot(d, d));
	return base * (0.12 + 0.95 * pool);
}

// the table at P, seen along rd: shadowed and lit by caustics from the marbles
vec3 gm_table(vec3 P, vec3 rd, float n, float lamps)
{
	vec3 L = gm_light();
	vec3 base = gm_tableBase(P);
	float sh = 1.0;
	vec3 tint = vec3(1.0);
	vec3 caus = vec3(0.0);
	for (int i = 0; i < 7; i++) {
		float fi = float(i);
		if (fi >= n)
			break;
		vec4 b = gm_ball(fi);
		vec3 v = b.xyz - P;
		float tc = dot(v, L);
		if (tc <= 0.0)
			continue;
		float d = length(v - L * tc);
		float pen = 0.04 + 0.05 * tc;
		float occ = 1.0 - smoothstep(b.w - pen, b.w + pen, d);
		if (occ <= 0.0)
			continue;
		// glass: a dark rim and a lighter, vane-tinted middle
		float rim = smoothstep(0.35 * b.w, 0.95 * b.w, d);
		sh *= 1.0 - occ * (0.45 + 0.45 * rim);
		tint = mix(tint, gm_vaneCol(fi, 0.0), occ * (1.0 - rim) * 0.6);
		// the ball lens focuses the backlight about half a radius behind the glass
		float sz = 0.1 * b.w + 0.2 * abs(tc - 1.5 * b.w);
		float fo = exp(-d * d / (sz * sz)) * min(b.w * b.w / (sz * sz) * 0.08, 3.0);
		caus += mix(vec3(1.0, 0.95, 0.85), gm_vaneCol(fi, 1.0), 0.45) * fo * occ;
	}
	vec3 c = base * tint * (0.3 + 0.7 * sh);
	c += caus * (0.3 + 2.4 * causticAmt) * (base + 0.25);
	// glossy lacquer: the room and softbox mirrored, strongest at grazing angles
	vec3 rr = reflect(rd, vec3(0.0, 1.0, 0.0));
	float fr = 0.04 + 0.96 * pow(1.0 - max(-rd.y, 0.0), 5.0);
	// (seen bent through the glass, the cheaper room alone stands in for it)
	vec3 env = lamps > 0.5 ? gm_env(rr, lamps) : gm_room(rr, 0.0);
	c += env * fr * sheen * (0.35 + 0.65 * sh);
	return c;
}

// what a ray leaving the glass sees: the table or the room
vec3 gm_scene(vec3 ro, vec3 rd, float n)
{
	if (rd.y < -0.001)
		return gm_table(ro + rd * (-ro.y / rd.y), rd, n, 0.0);
	return gm_env(rd, 0.0);
}

// one plane of petals through the marble's axis (local frame, the ray o + d s for s in 0..1):
// returns the premultiplied colour of the petal it crosses (alpha in w), and where in s
vec4 gm_petal(vec3 o, vec3 d, float th, float fi, float k, vec3 Ll, out float s)
{
	vec2 nn = vec2(-sin(th), cos(th));
	float dn = dot(d.xy, nn);
	s = -dot(o.xy, nn) / (abs(dn) > 1e-5 ? dn : 1e-5);
	vec3 q = o + d * s;
	float size = 0.6 + 0.25 * vanes;
	float zz = q.z / size;
	// a slim ribbon of coloured glass, fading out toward its edges
	float petal = size * 0.42 * (1.0 - zz * zz);
	float rho = length(q.xy);
	float m = smoothstep(petal, petal * 0.55, rho);
	m *= step(0.0, s) * step(s, 1.0) * step(0.0, petal);
	if (s < 0.0 || s > 1.0)
		s = 2.0;
	float a = m * (0.5 + 0.35 * (1.0 - rho / max(petal, 0.02)));
	vec3 vc = gm_vaneCol(fi, k);
	// light passing through it: it glows where it faces the light, and along its spine
	float through = max(dot(normalize(q + vec3(0.0, 0.0, 1e-3)), Ll), 0.0);
	float lit = 0.7 + 1.1 * through + 0.5 * (1.0 - rho / max(petal, 0.02));
	return vec4(vc * lit * a, a);
}

vec3 gm_marble(vec3 ro, vec3 rd, float th, float fi, vec4 b, float n)
{
	vec3 L = gm_light();
	vec3 P = ro + rd * th;
	vec3 N = (P - b.xyz) / b.w;
	float cosi = max(dot(-rd, N), 0.0);
	float F = 0.04 + 0.96 * pow(1.0 - cosi, 5.0);
	// reflection: the room above, a plain table below
	vec3 rfl = reflect(rd, N);
	vec3 reflCol = rfl.y < 0.0 ? gm_tableBase(P + rfl * (-P.y / min(rfl.y, -0.01))) * 0.8 : gm_env(rfl, 0.0);
	// refraction into the glass, through the vanes, and out
	vec3 r1 = refract(rd, N, 1.0 / 1.5);
	float len = -2.0 * dot(P - b.xyz, r1);
	vec2 sp = gm_spin(fi);
	// cat's eyes: four petals (two planes) or six (three), turned by the roll
	float six = step(0.5, fract(fi * 0.5 + 0.25));
	vec3 q0 = (P - b.xyz) / b.w;
	q0.xy = rot(q0.xy, sp.x);
	q0.yz = rot(q0.yz, sp.y);
	vec3 dq = r1 * len / b.w;
	dq.xy = rot(dq.xy, sp.x);
	dq.yz = rot(dq.yz, sp.y);
	vec3 Ll = L;
	Ll.xy = rot(Ll.xy, sp.x);
	Ll.yz = rot(Ll.yz, sp.y);
	float step3 = six > 0.5 ? 1.0472 : 1.5708;
	float sA = 0.0;
	float sB = 0.0;
	float sC = 0.0;
	vec4 cA = gm_petal(q0, dq, 0.0, fi, 0.0, Ll, sA);
	vec4 cB = gm_petal(q0, dq, step3, fi, 1.0, Ll, sB);
	vec4 cC = gm_petal(q0, dq, step3 * 2.0, fi, 2.0, Ll, sC) * six;
	vec4 tc = vec4(0.0, 0.0, 0.0, 0.0);
	float ts = 0.0;
	if (sA > sB) { tc = cA; cA = cB; cB = tc; ts = sA; sA = sB; sB = ts; }
	if (sB > sC) { tc = cB; cB = cC; cC = tc; ts = sB; sB = sC; sC = ts; }
	if (sA > sB) { tc = cA; cA = cB; cB = tc; ts = sA; sA = sB; sB = ts; }
	// a soft glow where the ribbons meet along the axis, deep inside the glass
	vec2 dxy = dq.xy;
	float sc = clamp(-dot(q0.xy, dxy) / max(dot(dxy, dxy), 1e-5), 0.0, 1.0);
	vec3 qc = q0 + dq * sc;
	float zc = qc.z / (0.6 + 0.25 * vanes);
	float core = exp(-dot(qc.xy, qc.xy) * 90.0) * max(1.0 - zc * zc, 0.0);
	vec3 coreCol = mix(gm_vaneCol(fi, 0.0), gm_vaneCol(fi, 1.0), 0.5) * core * 0.9;
	vec3 acc = cA.rgb;
	float tr = 1.0 - cA.w;
	acc += tr * cB.rgb;
	tr *= 1.0 - cB.w;
	acc += tr * cC.rgb;
	tr *= 1.0 - cC.w;
	acc += coreCol * (0.4 + 0.6 * tr);
	vec3 X = P + r1 * len;
	vec3 Nx = (X - b.xyz) / b.w;
	vec3 r2 = refract(r1, -Nx, 1.5);
	if (dot(r2, r2) < 0.01)
		r2 = reflect(r1, -Nx);
	vec3 behind = gm_scene(X, r2, n) * vec3(0.9, 0.97, 1.0);
	vec3 c = mix(acc + tr * behind, reflCol, F);
	// the hot specular point
	c += vec3(1.0, 0.97, 0.9) * 6.0 * pow(max(dot(rfl, L), 0.0), 600.0);
	// the glass darkens toward its rim
	c *= 1.0 - 0.3 * pow(1.0 - cosi, 3.0);
	return c;
}

// the signed blur size at uv (near side negative, far side positive), -1 to 1
float gm_coc(vec2 uv)
{
	vec3 ro = vec3(0.0, 0.0, 0.0);
	vec3 rd = vec3(0.0, 0.0, 0.0);
	gm_cam(uv, ro, rd);
	float depth = rd.y < 0.0 ? -ro.y / rd.y : 60.0;
	for (int i = 0; i < 7; i++) {
		float fi = float(i);
		if (fi >= marbleCount)
			break;
		float t = gm_isect(ro, rd, gm_ball(fi));
		if (t > 0.0)
			depth = min(depth, t);
	}
	float focus = 8.0 + 10.0 * focusPull;
	return clamp((0.15 + 1.0 * aperture) * (depth - focus) / depth, -1.0, 1.0);
}

vec4 generate(vec2 uv)
{
	vec3 ro = vec3(0.0, 0.0, 0.0);
	vec3 rd = vec3(0.0, 0.0, 0.0);
	gm_cam(uv, ro, rd);
	float n = marbleCount;
	float best = 1e5;
	float bi = -1.0;
	vec4 bb = vec4(0.0);
	for (int i = 0; i < 7; i++) {
		float fi = float(i);
		if (fi >= n)
			break;
		vec4 b = gm_ball(fi);
		float t = gm_isect(ro, rd, b);
		if (t > 0.0 && t < best) {
			best = t;
			bi = fi;
			bb = b;
		}
	}
	vec3 c = vec3(0.0, 0.0, 0.0);
	if (bi >= 0.0) {
		c = gm_marble(ro, rd, best, bi, bb, n);
	} else if (rd.y < 0.0) {
		c = gm_table(ro + rd * (-ro.y / rd.y), rd, n, 1.0);
	} else {
		vec4 inp = input(uv);
		c = mix(gm_env(rd, 1.0), inp.rgb * 1.2, inputMix * inp.a);
	}
	// stored gently compressed (8-bit), decoded in Output
	c = c / (1.0 + c);
	c += (rc_hash(uv * iResolution + fract(iTime) * 17.0) - 0.5) / 255.0;
	return vec4(c, 1.0);
}

vec3 gm_dec(vec3 c)
{
	c = min(c, vec3(0.996));
	return c / (1.0 - c);
}

// r: the blur size here; g: the glow, gathered from the highlights, blurred and trailing
vec4 feedback(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	float f60 = iDelta * 60.0;
	float g = prev(p + vec2(px.x * 3.0, 0.0)).g + prev(p - vec2(px.x * 3.0, 0.0)).g
		+ prev(p + vec2(0.0, px.y * 3.0)).g + prev(p - vec2(0.0, px.y * 3.0)).g;
	g *= 0.25 * pow(decay * 0.85, f60);
	vec3 col = gm_dec(gen(uv).rgb);
	g += max(luma(col) - 1.5, 0.0) * 0.08 * (0.3 + 1.4 * glowAmt) * f60;
	return vec4(gm_coc(uv), min(g, 6.0), 0.0, 1.0);
}

vec4 output(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	float maxR = 16.0 * (iResolution.y / 720.0);
	float sc = prev(uv).r;
	vec3 acc = gm_dec(gen(uv).rgb);
	float wsum = 1.0;
	// gather the out-of-focus blur from a golden-angle disc of taps
	for (int i = 1; i < 13; i++) {
		float fi = float(i);
		float rr = sqrt(fi / 12.0);
		float an = fi * 2.39996;
		vec2 o = (vec2(cos(an), sin(an)) * rr * maxR) * px;
		float st = prev(uv + o).r;
		float cs = abs(st);
		// a far blur never spills over something nearer and sharper
		if (st > sc)
			cs = min(cs, abs(sc));
		float w = smoothstep(rr - 0.08, rr + 0.02, cs);
		acc += gm_dec(gen(uv + o).rgb) * w;
		wsum += w;
	}
	vec3 c = acc / wsum;
	c += vec3(1.0, 0.9, 0.75) * prev(uv).g;
	// tonemap and grade
	c = c * (2.51 * c + 0.03) / (c * (2.43 * c + 0.59) + 0.14);
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.5 * dot(q, q);
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(clamp(c, 0.0, 1.0), 1.0);
}
