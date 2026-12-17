// Tesseract: regular four-dimensional polytopes turning in 4D and cast into our space, drawn like
// a high-end motion graphics render. Every edge is a thin luminous glass rod with a studio-strip
// highlight running along it, every vertex a small white-hot point with a soft flare, and every
// 2D face a pane of clear glass that is almost invisible face-on and glows at grazing angles
// (fresnel), with an iridescent tint that shifts with the angle. Depth in 4D sets the colour and
// weight: the outer cell is bold, thick and warm gold, the inner cell (the far one in 4D) smaller,
// fainter and cool blue, so the 4D rotation visibly carries the inner cell out through the outer
// one; a soft depth of field blurs the rods in front of and behind the focus. The polytope changes
// on a slow cycle: the tesseract raises a pyramid on each of its eight cubes and becomes the
// 24-cell; the 24-cell's cubic frame melts away into the 16-cell; the 16-cell's cells swell back
// into cubes and it is a tesseract again.
// The projected vertices are worked out once per frame into a tiny state buffer, and a grid of
// screen tiles lists which edges and panes touch each tile, so every pixel visits only those; the
// glass panes and the glow are drawn at half resolution, the rods and points at full resolution,
// anti-aliased.
// The feedback buffer holds a soft bloom of the brightest light, pulled by Zoom / Rotate.
// Core controls: Zoom / Rotate push and twist the bloom, Decay sets how long it lingers, Hue
// Shift turns the palette, Input Mix shows the input as the backdrop.
// Macros: 1 4D turn speed, 2 morph speed, 3 rod thickness, 4 palette, 5 glass (pane strength),
// 6 4D depth (how strongly the inner cell shrinks), 7 glow, 8 size.

// @group Polytope
uniform float turn4 = 0.5; // @range 0 1 @macro 1 @label "4D Turn Speed"
uniform float morph = 0.5; // @range 0 1 @macro 2 @label "Morph Speed"
uniform float tube = 0.5; // @range 0 1 @macro 3 @label "Rod Thickness"
uniform float tpPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float glass = 0.5; // @range 0 1 @macro 5 @label "Glass"
uniform float depth4 = 0.5; // @range 0 1 @macro 6 @label "4D Depth"
uniform float glow = 0.5; // @range 0 1 @macro 7 @label "Glow"
uniform float size = 0.5; // @range 0 1 @macro 8 @label "Size"
// @group Look
uniform float shape = 0.0; // @range 0 3 @step 1 @int @label "Shape (0 = cycle, 1 tesseract, 2 24-cell, 3 16-cell)"
uniform float beadSize = 0.5; // @range 0 1 @step 0.05 @label "Vertex Points"
uniform float spin3 = 0.3; // @range 0 1 @step 0.05 @label "3D Turn"
uniform float backdrop = 0.5; // @range 0 1 @step 0.05 @label "Backdrop"
uniform float dofAmt = 0.5; // @range 0 1 @step 0.05 @label "Depth of Field"

float tp_bit(float i, float k)
{
	return mod(floor(i / exp2(k)), 2.0);
}

// the cycle: x = A (cube vertex) scale, y = B (axis vertex) scale, z = A visible, w = B visible
// and edge / pane weights: cube edges, cross edges, 16-cell edges (from tp_edges)
vec4 tp_verts()
{
	float hold = mix(9.0, 3.0, morph);
	float mt = mix(4.5, 1.5, morph);
	float per = hold + mt;
	float t = iTime + hold * 0.6;
	float ph = mod(floor(t / per), 3.0);
	float m = smoothstep(hold, per, mod(t, per));
	float s = floor(shape + 0.5);
	if (s > 0.5) {
		ph = s - 1.0;
		m = 0.0;
	}
	if (ph < 0.5) // tesseract -> 24-cell: a pyramid rises on every cube
		return vec4(0.5, 0.5 + 0.5 * m, 1.0, m);
	if (ph < 1.5) // 24-cell -> 16-cell: the cubes' corners sink inward
		return vec4(0.5 - 0.25 * m, 1.0, 1.0 - m, 1.0);
	// 16-cell -> tesseract
	return vec4(0.25 + 0.25 * m, 1.0 - 0.5 * m, m, 1.0 - m);
}

// x = cube edges, y = cross edges (24-cell), z = 16-cell edges
vec3 tp_edges()
{
	vec4 v = tp_verts();
	float cube = v.z * smoothstep(0.25, 0.5, v.x);
	float cross4 = v.z * v.w * smoothstep(0.5, 1.0, v.y) * smoothstep(0.25, 0.5, v.x);
	float b16 = v.w * smoothstep(0.5, 0.25, v.x) * smoothstep(0.5, 1.0, v.y);
	// in the tesseract -> 24-cell step the cube edges stay; in 24 -> 16 they fade with the corners
	return vec3(cube, cross4, b16);
}

// 4D rotation of a point (two planes at once, plus a slow third so it never repeats exactly)
vec4 tp_rot4(vec4 p)
{
	float t = iTime * (0.05 + 0.5 * turn4);
	vec2 xw = rot(vec2(p.x, p.w), t);
	vec2 yz = rot(vec2(p.y, p.z), t * 0.61);
	p = vec4(xw.x, yz.x, yz.y, xw.y);
	vec2 zw = rot(vec2(p.z, p.w), t * 0.37 + 0.6);
	return vec4(p.x, p.y, zw.x, zw.y);
}

float tp_k()
{
	return mix(4.0, 1.9, depth4);
}

// how much nearer in 4D a point is: thickens tubes and beads there
float tp_ws(float w)
{
	float k = tp_k();
	return min(k / (k - w), 1.6);
}

vec3 tp_cam()
{
	float a = iTime * 0.08 * spin3 + 0.7;
	float d = mix(7.5, 5.0, size);
	return vec3(sin(a) * d, 1.6 + 0.6 * sin(iTime * 0.05), cos(a) * d);
}

// depth of field: the blur (screen units) of a point at view depth z; the focus sits on the centre
float tp_coc(float z, float zf)
{
	return 0.0035 * dofAmt * abs(z - zf);
}

// the 4D depth cue: the inner (far in 4D) cell dim, the outer cell bold
float tp_bold(float w)
{
	return mix(0.35, 1.25, smoothstep(0.78, 1.3, tp_ws(w)));
}

// texel i (0..15 cube vertices, 16..23 axis vertices): xy = screen position (centred, aspect
// units), z = view depth, w = 4D depth
// @state tpV 24x1 full
// @step tp_vertStep -> tpV
vec4 tp_vertStep(vec2 uv)
{
	float i = floor(uv.x * 24.0);
	vec4 v = tp_verts();
	vec4 p;
	if (i < 15.5) {
		p = (vec4(tp_bit(i, 0.0), tp_bit(i, 1.0), tp_bit(i, 2.0), tp_bit(i, 3.0)) * 2.0 - 1.0) * v.x;
	} else {
		float b = i - 16.0;
		float ax = floor(b / 2.0);
		float sg = mod(b, 2.0) * 2.0 - 1.0;
		p = vec4(ax < 0.5 ? sg : 0.0, abs(ax - 1.0) < 0.5 ? sg : 0.0, abs(ax - 2.0) < 0.5 ? sg : 0.0, ax > 2.5 ? sg : 0.0) * v.y;
	}
	p = tp_rot4(p);
	float k = tp_k();
	vec3 q = p.xyz * (k / (k - p.w)) * (k - 1.0) / k * 2.65;
	vec3 ro = tp_cam();
	vec3 fw = normalize(-ro);
	vec3 rt = normalize(cross(fw, vec3(0.0, 1.0, 0.0)));
	vec3 up = cross(rt, fw);
	vec3 d = q - ro;
	float z = dot(d, fw);
	return vec4(dot(d, rt) * 1.6 / z, dot(d, up) * 1.6 / z, z, p.w);
}

vec4 tp_V(float i)
{
	return tpVAt(vec2(i, 0.0));
}

// a cube vertex index with bit k forced to b, the other bits taken from n
float tp_insert(float n, float k, float b)
{
	float lo = mod(n, exp2(k));
	float hi = floor(n / exp2(k));
	return lo + b * exp2(k) + hi * exp2(k + 1.0);
}

// the pair of axes number pi (0..5): (0,1) (0,2) (0,3) (1,2) (1,3) (2,3)
vec2 tp_pair(float pi)
{
	return vec2(pi < 2.5 ? 0.0 : (pi < 4.5 ? 1.0 : 2.0), pi < 2.5 ? pi + 1.0 : (pi < 4.5 ? pi - 1.0 : 3.0));
}

// colour by depth in 4D, with a slight shift per axis
vec3 tp_col(float w, float axis)
{
	// the far (inner) cell cool blue, the near (outer) cell warm gold, magenta between
	float wn = clamp(w * 1.6, -1.0, 1.0);
	float h = fract(tpPalette + iHuePhase + 0.4 + 0.03 * axis + wn * (wn > 0.0 ? 0.17 : 0.27));
	return hsv2rgb(vec3(h, 0.8, 1.0));
}

vec2 tp_screen(vec2 uv)
{
	return (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
}

float tp_r0()
{
	return 0.011 + 0.022 * tube;
}

// edge e (0..119): x, y = its vertices, z = its axis (colour), w = its weight (0 = absent)
// 0..31 the cube edges, 32..95 the 24-cell's axis-vertex-to-corner edges, 96..119 the 16-cell's
vec4 tp_edge(float e, vec3 ew)
{
	if (e < 31.5) {
		float ax = floor(e / 8.0);
		float i = tp_insert(mod(e, 8.0), ax, 0.0);
		return vec4(i, i + exp2(ax), ax, ew.x);
	}
	if (e < 95.5) {
		float ee = e - 32.0;
		float bi = floor(ee / 8.0);
		float ax = floor(bi / 2.0);
		return vec4(16.0 + bi, tp_insert(mod(ee, 8.0), ax, mod(bi, 2.0)), ax, ew.y);
	}
	float ee = e - 96.0;
	vec2 pq = tp_pair(floor(ee / 4.0));
	return vec4(16.0 + pq.x * 2.0 + tp_bit(ee, 0.0), 16.0 + pq.y * 2.0 + tp_bit(ee, 1.0), pq.x + tp_bit(ee, 2.0) * (pq.y - pq.x),
		    ew.z);
}

// pane f (0..175): x, y, z = its vertices, w = which side is a quad's diagonal (0 none, 1 opposite
// y, 2 opposite z); 0..47 the tesseract's squares (two triangles each), 48..143 the 24-cell's
// triangles, 144..175 the 16-cell's
vec4 tp_paneIdx(float f)
{
	if (f < 47.5) {
		float sq = floor(f / 2.0);
		float pi = floor(sq / 4.0);
		vec2 pq = tp_pair(pi);
		vec2 rs = tp_pair(5.0 - pi);
		float base = tp_bit(sq, 0.0) * exp2(rs.x) + tp_bit(sq, 1.0) * exp2(rs.y);
		if (mod(f, 2.0) < 0.5)
			return vec4(base, base + exp2(pq.x), base + exp2(pq.x) + exp2(pq.y), 1.0);
		return vec4(base, base + exp2(pq.x) + exp2(pq.y), base + exp2(pq.y), 2.0);
	}
	if (f < 143.5) {
		float ff = f - 48.0;
		float bi = floor(ff / 12.0);
		float ax = floor(bi / 2.0);
		float sg = mod(bi, 2.0);
		float r = mod(ff, 12.0);
		float qq = floor(r / 4.0);
		float q = qq < ax - 0.5 ? qq : qq + 1.0;
		float lo = min(q, ax);
		float hi = max(q, ax);
		float i0 = tp_insert(tp_insert(mod(r, 4.0), lo, q < ax ? 0.0 : sg), hi, q < ax ? sg : 0.0);
		return vec4(16.0 + bi, i0, i0 + exp2(q), 0.0);
	}
	float ff = f - 144.0;
	float o = floor(ff / 8.0);
	float a0 = o < 0.5 ? 1.0 : 0.0;
	float a1 = o < 1.5 ? 2.0 : 1.0;
	float a2 = o < 2.5 ? 3.0 : 2.0;
	return vec4(16.0 + a0 * 2.0 + tp_bit(ff, 0.0), 16.0 + a1 * 2.0 + tp_bit(ff, 1.0), 16.0 + a2 * 2.0 + tp_bit(ff, 2.0), 0.0);
}

// a pane's opacity (and its colour axis): squares fade as the pyramids rise
vec2 tp_paneWeight(float f, vec4 vv, vec3 ew)
{
	float pane = glass * 2.0;
	if (f < 47.5) {
		float pi = floor(floor(f / 2.0) / 4.0);
		vec2 pq = tp_pair(pi);
		return vec2(ew.x * (1.0 - vv.w) * pane, (pq.x + pq.y) * 0.5);
	}
	if (f < 143.5)
		return vec2(ew.y * pane * 0.5, floor(floor((f - 48.0) / 12.0) / 2.0));
	return vec2(ew.z * pane * 0.8, floor((f - 144.0) / 8.0));
}

// glow reaches this far (screen units) from a tube
float tp_glowReach()
{
	return 0.065;
}

// screen-space tiles: each tile lists (as bit masks) the edges and panes that touch it, so a pixel
// only visits those. 40 x 24 tiles, kept in rows 45..68 of tpTiles (rows 0..44 hold the finer
// tiles below); texel 5 * tile + slot: slots 0-1 the edges whose glow reaches the tile, 2-4 the
// panes (4 channels x 15 bits)
// @state tpTiles 240x69 full
// @step tp_tilesStep -> tpTiles
float tp_segDist(vec2 p, vec2 a, vec2 b)
{
	vec2 ba = b - a;
	float h = clamp(dot(p - a, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0);
	return length(p - a - ba * h);
}

vec4 tp_tileStep(vec2 px)
{
	float tx = floor(px.x / 5.0);
	float slot = px.x - tx * 5.0;
	float ty = px.y;
	float asp = iResolution.x / iResolution.y;
	vec2 c = vec2(((tx + 0.5) / 40.0 - 0.5) * asp, (ty + 0.5) / 24.0 - 0.5);
	float hd = length(vec2(asp / 80.0, 1.0 / 48.0));
	vec4 vv = tp_verts();
	vec3 ew = tp_edges();
	float r0 = tp_r0();
	vec4 res = vec4(0.0);
	for (int ch = 0; ch < 4; ch++) {
		float m = 0.0;
		for (int j = 0; j < 15; j++) {
			float fj = float(j);
			if (slot < 1.5) {
				float e = (slot * 4.0 + float(ch)) * 15.0 + fj;
				vec4 ed = tp_edge(e, ew);
				if (e > 119.5 || ed.w < 0.01)
					continue;
				vec4 a = tp_V(ed.x);
				vec4 b = tp_V(ed.y);
				float rp = r0 * 1.6 * 1.6 / min(a.z, b.z);
				if (tp_segDist(c, a.xy, b.xy) < hd + rp + tp_glowReach())
					m += exp2(fj);
			} else {
				float f = ((slot - 2.0) * 4.0 + float(ch)) * 15.0 + fj;
				if (f > 175.5 || tp_paneWeight(f, vv, ew).x < 0.01)
					continue;
				vec4 pi = tp_paneIdx(f);
				vec2 a = tp_V(pi.x).xy;
				vec2 b = tp_V(pi.y).xy;
				vec2 d = tp_V(pi.z).xy;
				// inside the triangle, or near enough one of its sides
				float s0 = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
				float s1 = (d.x - b.x) * (c.y - b.y) - (d.y - b.y) * (c.x - b.x);
				float s2 = (a.x - d.x) * (c.y - d.y) - (a.y - d.y) * (c.x - d.x);
				bool inside = (s0 >= 0.0 && s1 >= 0.0 && s2 >= 0.0) || (s0 <= 0.0 && s1 <= 0.0 && s2 <= 0.0);
				float dd = min(min(tp_segDist(c, a, b), tp_segDist(c, b, d)), tp_segDist(c, d, a));
				if (inside || dd < hd)
					m += exp2(fj);
			}
		}
		if (ch == 0)
			res.x = m;
		else if (ch == 1)
			res.y = m;
		else if (ch == 2)
			res.z = m;
		else
			res.w = m;
	}
	return res;
}

// finer tiles for the full-resolution pass: which rods (with their blur) and which vertex points
// reach each of 80 x 45 tiles (rows 0..44 of tpTiles). Texel 3 * tile + slot: slots 0-1 rods
// (4 channels x 15 bits), slot 2 points (x: 0..14, y: 15..23)
vec4 tp_nearStep(vec2 px)
{
	float tx = floor(px.x / 3.0);
	float slot = px.x - tx * 3.0;
	float ty = px.y;
	float asp = iResolution.x / iResolution.y;
	vec2 c = vec2(((tx + 0.5) / 80.0 - 0.5) * asp, (ty + 0.5) / 45.0 - 0.5);
	float hd = length(vec2(asp / 160.0, 1.0 / 90.0)) + 3.0 / iResolution.y;
	float zf = length(tp_cam());
	vec4 vv = tp_verts();
	vec3 ew = tp_edges();
	float r0 = tp_r0();
	vec4 res = vec4(0.0);
	if (slot > 1.5) {
		float rv = r0 * (0.9 + 1.2 * beadSize);
		for (int i = 0; i < 24; i++) {
			float fi = float(i);
			float vis = fi < 15.5 ? vv.z : vv.w;
			vec4 a = tp_V(fi);
			float ws = tp_ws(a.w);
			if (vis > 0.02 && length(c - a.xy) < hd + rv * ws * ws * 1.6 / a.z + tp_coc(a.z, zf)) {
				if (fi < 14.5)
					res.x += exp2(fi);
				else
					res.y += exp2(fi - 15.0);
			}
		}
		return res;
	}
	for (int ch = 0; ch < 4; ch++) {
		float m = 0.0;
		for (int j = 0; j < 15; j++) {
			float fj = float(j);
			float e = (slot * 4.0 + float(ch)) * 15.0 + fj;
			vec4 ed = tp_edge(e, ew);
			if (e > 119.5 || ed.w < 0.01)
				continue;
			vec4 a = tp_V(ed.x);
			vec4 b = tp_V(ed.y);
			float rp = r0 * 1.6 * 1.6 / min(a.z, b.z);
			if (tp_segDist(c, a.xy, b.xy) < hd + rp + max(tp_coc(a.z, zf), tp_coc(b.z, zf)))
				m += exp2(fj);
		}
		if (ch == 0)
			res.x = m;
		else if (ch == 1)
			res.y = m;
		else if (ch == 2)
			res.z = m;
		else
			res.w = m;
	}
	return res;
}

// both tile grids in one buffer
vec4 tp_tilesStep(vec2 uv)
{
	vec2 px = floor(uv * tpTilesSize);
	if (px.y < 44.5)
		return tp_nearStep(px);
	if (px.x > 199.5)
		return vec4(0.0);
	return tp_tileStep(vec2(px.x, px.y - 45.0));
}

vec2 tp_tile(vec2 uv)
{
	return vec2(floor(uv.x * 40.0) * 5.0, 45.0 + floor(uv.y * 24.0));
}

float tp_chan(vec4 t, int ch)
{
	return ch == 0 ? t.x : (ch == 1 ? t.y : (ch == 2 ? t.z : t.w));
}

// each pane's look this frame, worked out once: rgb = its tint (by 4D depth, iridescent with the
// angle, dimmed for the inner cells, times its opacity), a = its fresnel glow (clear face-on,
// glowing at grazing angles)
// @state tpP 176x1 full
// @step tp_paneStep -> tpP
vec4 tp_paneStep(vec2 uv)
{
	float f = floor(uv.x * 176.0);
	vec2 pw = tp_paneWeight(f, tp_verts(), tp_edges());
	if (pw.x < 0.01)
		return vec4(0.0);
	vec4 pi = tp_paneIdx(f);
	vec4 a = tp_V(pi.x);
	vec4 b = tp_V(pi.y);
	vec4 c = tp_V(pi.z);
	// the corners rebuilt in camera space give the pane's facing
	vec3 pa = vec3(a.xy * a.z / 1.6, a.z);
	vec3 pb = vec3(b.xy * b.z / 1.6, b.z);
	vec3 pc = vec3(c.xy * c.z / 1.6, c.z);
	vec3 n = normalize(cross(pb - pa, pc - pa));
	float facing = abs(dot(n, normalize(pa + pb + pc)));
	float fres = pow(1.0 - facing, 2.2);
	float ww = (a.w + b.w + c.w) / 3.0;
	return vec4(tp_col(ww, pw.y + 1.2 * fres - 0.4) * pw.x * tp_bold(ww), fres);
}

// a glass pane on the screen, with a faint soft rim (a quad's diagonal is not a rim)
vec3 tp_pane(vec2 s, vec4 a, vec4 b, vec4 c, vec4 look, float diag)
{
	vec2 e0 = b.xy - a.xy;
	vec2 e1 = c.xy - a.xy;
	vec2 v = s - a.xy;
	float den = e0.x * e1.y - e0.y * e1.x;
	if (abs(den) < 1e-7)
		return vec3(0.0);
	float u = (v.x * e1.y - v.y * e1.x) / den;
	float w = (e0.x * v.y - e0.y * v.x) / den;
	float m0 = 1.0 - u - w;
	if (min(min(u, w), m0) < 0.0)
		return vec3(0.0);
	float m = min(min(u + (abs(diag - 1.0) < 0.5 ? 9.0 : 0.0), w + (diag > 1.5 ? 9.0 : 0.0)), m0);
	// the fresnel glow gathers toward the pane's edges, so the middle stays mostly clear
	return look.rgb * (0.01 + look.a * (0.1 + 0.55 * exp(-m * 7.0)) + 0.06 * exp(-m * 9.0));
}

// an edge's glow (into halo4, split by 4D depth: x far, y middle, z near) and its distance from the pixel (into dmin)
void tp_glowSeg(vec2 s, vec4 a, vec4 b, float rr0, float fade, float ax, inout vec4 halo4, inout float dmin)
{
	vec2 ba = b.xy - a.xy;
	float h = clamp(dot(s - a.xy, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0);
	vec2 dv = s - a.xy - ba * h;
	float d2 = dot(dv, dv);
	float wsg = tp_ws(mix(a.w, b.w, h));
	float rp = rr0 * wsg * sqrt(wsg) * 1.6 / mix(a.z, b.z, h);
	float wn = clamp(mix(a.w, b.w, h) * 1.4, -1.0, 1.0);
	vec4 onehot = vec4(max(-wn, 0.0), 1.0 - abs(wn), max(wn, 0.0), 0.0);
	float d = sqrt(d2);
	halo4 += onehot * fade * tp_bold(mix(a.w, b.w, h)) * (rp * rp * 9.0 / (d2 + rp * rp * 9.0)) * smoothstep(tp_glowReach(), tp_glowReach() * 0.3, d);
	dmin = min(dmin, d - rp);
}

// the half-res layer: the glass panes and the glow; a = how far the nearest tube or bead is
// @state tpGlass 0.33 full
// @step tp_glassStep -> tpGlass
vec4 tp_glassStep(vec2 uv)
{
	vec2 s = tp_screen(uv);
	vec4 vv = tp_verts();
	vec3 ew = tp_edges();
	vec2 tl = tp_tile(uv);
	vec3 acc = vec3(0.0);
	// the panes over this tile
	for (int sl = 0; sl < 3; sl++) {
		vec4 t = tpTilesAt(tl + vec2(2.0 + float(sl), 0.0));
		for (int ch = 0; ch < 4; ch++) {
			float m = tp_chan(t, ch);
			float base = (float(sl) * 4.0 + float(ch)) * 15.0;
			for (int j = 0; j < 15; j++) {
				if (m < 0.5)
					break;
				if (mod(m, 2.0) > 0.5) {
					float f = base + float(j);
					vec4 pi = tp_paneIdx(f);
					acc += tp_pane(s, tp_V(pi.x), tp_V(pi.y), tp_V(pi.z), tpPAt(vec2(f, 0.0)), pi.w);
				}
				m = floor(m / 2.0);
			}
		}
	}
	// the glow round the edges over this tile, and the distance to the nearest
	float r0 = tp_r0();
	vec4 halo4 = vec4(0.0);
	float dmin = 1.0;
	for (int sl = 0; sl < 2; sl++) {
		vec4 t = tpTilesAt(tl + vec2(float(sl), 0.0));
		for (int ch = 0; ch < 4; ch++) {
			float m = tp_chan(t, ch);
			float base = (float(sl) * 4.0 + float(ch)) * 15.0;
			for (int j = 0; j < 15; j++) {
				if (m < 0.5)
					break;
				if (mod(m, 2.0) > 0.5) {
					vec4 ed = tp_edge(base + float(j), ew);
					float sc = base + float(j) > 31.5 && base + float(j) < 95.5 ? 0.85 : 1.0;
					tp_glowSeg(s, tp_V(ed.x), tp_V(ed.y), r0 * sc * (0.4 + 0.6 * ed.w), ed.w, ed.z, halo4, dmin);
				}
				m = floor(m / 2.0);
			}
		}
	}
	// the vertices' flares, and how far the nearest point is
	vec3 flareCol = mix(tp_col(0.3, 1.5), vec3(1.0), 0.35);
	float rv = r0 * (0.9 + 1.2 * beadSize);
	for (int i = 0; i < 24; i++) {
		float fi = float(i);
		float vis = fi < 15.5 ? vv.z : vv.w;
		vec4 a = tp_V(fi);
		if (vis > 0.02) {
			float ws = tp_ws(a.w);
			float rp = rv * ws * ws * 1.6 / a.z;
			float d = length(s - a.xy);
			dmin = min(dmin, d - rp);
			acc += flareCol * (rp * rp / (d * d + rp * rp) * 0.35) * vis * tp_bold(a.w);
		}
	}
	vec3 halo = tp_col(-0.7, 1.5) * halo4.x + tp_col(0.0, 1.5) * halo4.y + tp_col(0.7, 1.5) * halo4.z;
	acc += halo * (0.12 + 0.45 * glow);
	return vec4(acc, dmin);
}

vec3 tp_backdrop(vec2 uv)
{
	vec2 d = tp_screen(uv);
	float pal = tpPalette - 0.5 + iHuePhase;
	vec3 outer = hsv2rgb(vec3(fract(0.7 + pal * 0.4), 0.9, 0.16 + 0.18 * backdrop));
	vec3 inner = hsv2rgb(vec3(fract(0.78 + pal * 0.4), 0.8, 0.28 + 0.3 * backdrop));
	vec3 c = mix(inner, outer, smoothstep(0.0, 0.85, length(d)));
	// a soft floor light under the sculpture
	c += hsv2rgb(vec3(fract(0.95 + pal * 0.4), 0.7, 1.0)) * 0.18 * exp(-pow(length((d - vec2(0.0, -0.45)) * vec2(0.5, 2.2)), 2.0) * 3.0);
	return c;
}

// one edge as a thin glass rod drawn on the screen. A pixel well inside it makes it the front rod
// (hit: depth, h along it, d / projected radius; seg: its ends; info: 4D depth, axis, coverage);
// a pixel on its soft rim (anti-aliasing and depth-of-field blur) makes it the fringe in front:
// fr = depth, coverage, 4D depth, axis
void tp_seg(vec2 s, vec4 a, vec4 b, float rr0, float fade, float ax, float px, float zf, inout vec4 hit, inout vec4 seg,
	    inout vec4 info, inout vec4 fr)
{
	vec2 ba = b.xy - a.xy;
	float h = clamp(dot(s - a.xy, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0);
	vec2 dv = s - a.xy - ba * h;
	float d2 = dot(dv, dv);
	float z = mix(a.z, b.z, h);
	float w = mix(a.w, b.w, h);
	float ws = tp_ws(w);
	float rr = rr0 * ws * sqrt(ws);
	float rp = rr * 1.6 / z;
	float coc = tp_coc(z, zf);
	// a rod under a pixel wide is spread over two, so it never breaks into dashes
	float soft = px * mix(2.0, 1.2, clamp(rp / px, 0.0, 1.0)) + coc;
	float reach = rp + soft;
	if (d2 < reach * reach) {
		float d = sqrt(d2);
		// coverage, spread over the blur and dimmed as a blurred rod widens
		float cov = clamp((rp + soft * 0.5 - d) / soft, 0.0, 1.0) * fade * min(1.0, (rp + px) / (rp + coc));
		// rods under a couple of pixels wide are drawn as soft light lines only (no dotted shading)
		if (rp > 1.6 * px && d < rp - soft * 0.5 && cov > 0.6) {
			float nd = min(d / rp, 1.0);
			float zz = z - rr * sqrt(1.0 - nd * nd);
			if (zz < hit.x) {
				hit = vec4(zz, h, nd, rp / px);
				seg = vec4(a.xy, b.xy);
				info = vec4(w, ax, cov, 0.0);
			}
		} else if (cov > fr.y) {
			fr = vec4(z, cov, w, ax);
		}
	}
}

vec4 generate(vec2 uv)
{
	vec2 s = tp_screen(uv);
	vec3 bg = tp_backdrop(uv);
	vec4 inp = input(uv);
	bg = mix(bg, inp.rgb, inputMix * inp.a);
	vec4 gl = tpGlass(uv);
	vec3 layer = gl.rgb;
	vec3 col = bg + layer;
	// the half-res layer knows how far the nearest rod is: far from all of them, only glass and glow
	if (gl.a > 4.5 / iResolution.y + 0.009 * dofAmt)
		return vec4(col, 1.0);
	vec3 ew = tp_edges();
	vec4 vv = tp_verts();
	float r0 = tp_r0();
	float px = 1.0 / iResolution.y;
	vec4 hit = vec4(1e4, 0.0, 0.0, 0.0);
	vec4 seg = vec4(0.0);
	vec4 info = vec4(0.0);
	vec4 fr = vec4(1e4, 0.0, 0.0, 0.0);
	float zf = length(tp_cam());
	vec2 tl = vec2(floor(uv.x * 80.0) * 3.0, floor(uv.y * 45.0));
	for (int sl = 0; sl < 2; sl++) {
		vec4 t = tpTilesAt(tl + vec2(float(sl), 0.0));
		for (int ch = 0; ch < 4; ch++) {
			float m = tp_chan(t, ch);
			float base = (float(sl) * 4.0 + float(ch)) * 15.0;
			for (int j = 0; j < 15; j++) {
				if (m < 0.5)
					break;
				if (mod(m, 2.0) > 0.5) {
					vec4 ed = tp_edge(base + float(j), ew);
					float sc = base + float(j) > 31.5 && base + float(j) < 95.5 ? 0.85 : 1.0;
					tp_seg(s, tp_V(ed.x), tp_V(ed.y), r0 * sc * (0.4 + 0.6 * ed.w), ed.w, ed.z, px, zf, hit, seg, info, fr);
				}
				m = floor(m / 2.0);
			}
		}
	}
	vec3 ro = tp_cam();
	vec3 fw = normalize(-ro);
	vec3 rt = normalize(cross(fw, vec3(0.0, 1.0, 0.0)));
	vec3 up = cross(rt, fw);
	vec3 rd = normalize(fw * 1.6 + rt * s.x + up * s.y);
	vec3 L = normalize(vec3(-0.5, 0.8, 0.4));
	if (hit.x < 1e3) {
		// the rod's normal, rebuilt from where the pixel crosses it
		vec2 cp = mix(seg.xy, seg.zw, hit.y);
		vec2 acr = s - cp;
		acr = acr / max(length(acr), 1e-6);
		float nd = hit.z;
		vec3 n = normalize((rt * acr.x + up * acr.y) * nd - fw * sqrt(max(1.0 - nd * nd, 0.0)));
		vec3 base = tp_col(info.x, info.y);
		float bold = tp_bold(info.x);
		float dif = max(dot(n, L), 0.0);
		float spec = pow(max(dot(reflect(rd, n), L), 0.0), 60.0);
		float fres = pow(1.0 - max(dot(n, -rd), 0.0), 2.0);
		// glass rod: a luminous core, a coloured body and a hard white specular line
		// a round body, brighter where it faces the viewer
		vec3 tc = base * (0.45 + 0.35 * dif) * (0.55 + 0.45 * sqrt(max(1.0 - nd * nd, 0.0))) * bold;
		tc += mix(base, vec3(1.0), 0.6) * pow(1.0 - nd * nd, 3.0) * 0.35 * bold;
		// a studio-strip highlight running along the lit side of the rod, and a coloured rim
		float side = dot(acr, normalize(vec2(-0.5, 0.8)));
		// (only on rods wide enough to hold it, or it would alias into dashes)
		float stripe = exp(-pow((nd - 0.42) / 0.2, 2.0)) * smoothstep(-0.1, 0.3, side) * smoothstep(1.8, 4.0, hit.w);
		tc += vec3(1.0) * (stripe * 0.9 + spec * 0.8 * smoothstep(1.8, 4.0, hit.w)) + tp_col(info.x, info.y + 1.0) * fres * 0.45 * bold;
		tc += layer * 0.2;
		// the inner cell's rods are fainter, not darker
		col = mix(col, tc, info.z * mix(0.55, 1.0, smoothstep(0.35, 1.0, bold)));
	}
	// the soft rim of a rod in front: anti-aliasing, or the blur of a rod out of focus
	if (fr.y > 0.0 && fr.x < hit.x)
		col = mix(col, mix(tp_col(fr.z, fr.w), vec3(1.0), 0.35) * 1.05 * tp_bold(fr.z), fr.y * mix(0.55, 1.0, smoothstep(0.35, 1.0, tp_bold(fr.z))));
	// the vertices: small white-hot points (their flare is in the half-res layer)
	float rv = r0 * (0.9 + 1.2 * beadSize);
	vec4 pm = tpTilesAt(tl + vec2(2.0, 0.0));
	float pbits = pm.x;
	for (int i = 0; i < 24; i++) {
		float fi = float(i);
		if (i == 15)
			pbits = pm.y;
		if (pbits < 0.5 && i > 14)
			break;
		float on = mod(pbits, 2.0);
		pbits = floor(pbits / 2.0);
		if (on < 0.5)
			continue;
		float vis = fi < 15.5 ? vv.z : vv.w;
		vec4 a = tp_V(fi);
		float ws = tp_ws(a.w);
		float rp = rv * ws * ws * 1.6 / a.z;
		float coc = tp_coc(a.z, zf);
		float soft = px * 1.2 + coc;
		float d = length(s - a.xy);
		if (d < rp + soft) {
			float core = clamp((rp + soft * 0.5 - d) / soft, 0.0, 1.0) * min(1.0, (rp + px) / (rp + coc));
			col += vec3(1.0) * core * 1.2 * vis * tp_bold(a.w);
		}
	}
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 3.0 / iResolution;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 c = prev(p).rgb * pow(decay * 0.88, f60);
	vec3 g = gen(uv + vec2(px.x, px.y)).rgb + gen(uv + vec2(-px.x, px.y)).rgb + gen(uv + vec2(px.x, -px.y)).rgb
		 + gen(uv - px).rgb;
	g = max(g * 0.25 - 0.6, 0.0);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	c += g * 0.2 * (0.4 + glow);
	return vec4(min(c, vec3(2.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = gen(uv).rgb + prev(uv).rgb * (0.5 + glow);
	c = c / (1.0 + max(luma(c) - 1.0, 0.0) * 0.5);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
