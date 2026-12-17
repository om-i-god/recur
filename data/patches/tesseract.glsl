// Tesseract: regular four-dimensional polytopes turning in 4D, cast into our space like a shadow,
// built as a glass-and-light sculpture. Every edge is a glossy candy-glass tube and every vertex a
// white-hot bead; every 2D face is a pane of tinted glass, so the cells read as nested translucent
// rooms that turn inside out as the 4D rotation carries the far cell through the near one. Edges
// nearer in the fourth dimension are fatter and warmer, farther ones thinner and cooler, and the
// colours slide as the polytope turns. The polytope changes on a slow cycle: the tesseract raises
// a pyramid on each of its eight cubes and becomes the 24-cell; the 24-cell's cubic frame melts
// away into the 16-cell; the 16-cell's cells swell back into cubes and it is a tesseract again.
// The projected vertices are worked out once per frame into a tiny state buffer, and a grid of
// screen tiles lists which edges and panes touch each tile, so every pixel visits only those; the
// glass panes and the glow are drawn at half resolution, the tubes and beads at full resolution.
// The feedback buffer holds a soft bloom of the brightest light, pulled by Zoom / Rotate.
// Core controls: Zoom / Rotate push and twist the bloom, Decay sets how long it lingers, Hue
// Shift turns the palette, Input Mix shows the input as the backdrop.
// Macros: 1 4D turn speed, 2 morph speed, 3 tube thickness, 4 palette, 5 glass (pane opacity),
// 6 4D depth (how strongly the far cell shrinks), 7 glow, 8 size.

// @group Polytope
uniform float turn4 = 0.5; // @range 0 1 @macro 1 @label "4D Turn Speed"
uniform float morph = 0.5; // @range 0 1 @macro 2 @label "Morph Speed"
uniform float tube = 0.5; // @range 0 1 @macro 3 @label "Tube Thickness"
uniform float tpPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float glass = 0.5; // @range 0 1 @macro 5 @label "Glass Panes"
uniform float depth4 = 0.5; // @range 0 1 @macro 6 @label "4D Depth"
uniform float glow = 0.5; // @range 0 1 @macro 7 @label "Glow"
uniform float size = 0.5; // @range 0 1 @macro 8 @label "Size"
// @group Look
uniform float shape = 0.0; // @range 0 3 @step 1 @int @label "Shape (0 = cycle, 1 tesseract, 2 24-cell, 3 16-cell)"
uniform float beadSize = 0.5; // @range 0 1 @step 0.05 @label "Vertex Beads"
uniform float spin3 = 0.3; // @range 0 1 @step 0.05 @label "3D Turn"
uniform float backdrop = 0.5; // @range 0 1 @step 0.05 @label "Backdrop"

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
	vec3 q = p.xyz * (k / (k - p.w)) * (k - 1.0) / k * 2.5;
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

// each 4D axis has its own colour; nearness in 4D shifts it
vec3 tp_col(float w, float axis)
{
	float h = fract(tpPalette + iHuePhase + 0.4 + 0.075 * axis + 0.09 * w);
	return hsv2rgb(vec3(h, 0.8, 1.0));
}

vec2 tp_screen(vec2 uv)
{
	return (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
}

float tp_r0()
{
	return 0.03 + 0.07 * tube;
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
	return 0.09;
}

// screen-space tiles: each tile lists (as bit masks) the edges and panes that touch it, so a pixel
// only visits those. Texel 5 * tile + slot: slots 0-1 edges (4 channels x 15 bits), 2-4 panes
// @state tpTiles 200x24 full
// @step tp_tileStep -> tpTiles
float tp_segDist(vec2 p, vec2 a, vec2 b)
{
	vec2 ba = b - a;
	float h = clamp(dot(p - a, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0);
	return length(p - a - ba * h);
}

vec4 tp_tileStep(vec2 uv)
{
	float tx = floor(uv.x * 40.0);
	float slot = floor(uv.x * 200.0) - tx * 5.0;
	float ty = floor(uv.y * 24.0);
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

vec2 tp_tile(vec2 uv)
{
	return vec2(floor(uv.x * 40.0) * 5.0, floor(uv.y * 24.0));
}

float tp_chan(vec4 t, int ch)
{
	return ch == 0 ? t.x : (ch == 1 ? t.y : (ch == 2 ? t.z : t.w));
}

// a glass pane drawn flat on the screen: tinted, brightest toward its rim
vec3 tp_pane(vec2 s, vec4 a, vec4 b, vec4 c, float wgt, float axis, float diag)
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
	// a quad's diagonal is not a rim
	float m = min(min(u + (abs(diag - 1.0) < 0.5 ? 9.0 : 0.0), w + (diag > 1.5 ? 9.0 : 0.0)), m0);
	return tp_col((a.w + b.w + c.w) / 3.0, axis) * wgt * (0.055 + 0.25 * exp(-m * 9.0));
}

// an edge's glow (into halo4, by axis) and its distance from the pixel (into dmin)
void tp_glowSeg(vec2 s, vec4 a, vec4 b, float rr0, float fade, float ax, inout vec4 halo4, inout float dmin)
{
	vec2 ba = b.xy - a.xy;
	float h = clamp(dot(s - a.xy, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0);
	vec2 dv = s - a.xy - ba * h;
	float d2 = dot(dv, dv);
	float rp = rr0 * tp_ws(mix(a.w, b.w, h)) * 1.6 / mix(a.z, b.z, h);
	vec4 onehot = vec4(ax < 0.5 ? 1.0 : 0.0, abs(ax - 1.0) < 0.5 ? 1.0 : 0.0, abs(ax - 2.0) < 0.5 ? 1.0 : 0.0, ax > 2.5 ? 1.0 : 0.0);
	float d = sqrt(d2);
	halo4 += onehot * fade * (rp * rp / (d2 + rp * rp * 4.0)) * smoothstep(tp_glowReach(), tp_glowReach() * 0.4, d);
	dmin = min(dmin, d - rp);
}

// the half-res layer: the glass panes and the glow; a = how far the nearest tube or bead is
// @state tpGlass 0.5 full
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
					vec2 pw = tp_paneWeight(f, vv, ew);
					acc += tp_pane(s, tp_V(pi.x), tp_V(pi.y), tp_V(pi.z), pw.x, pw.y, pi.w);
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
	float rv = r0 * (1.2 + 1.4 * beadSize);
	for (int i = 0; i < 24; i++) {
		float fi = float(i);
		float vis = fi < 15.5 ? vv.z : vv.w;
		vec4 a = tp_V(fi);
		if (vis > 0.02)
			dmin = min(dmin, length(s - a.xy) - rv * (0.5 + 0.5 * vis) * tp_ws(a.w) * 1.6 / a.z);
	}
	vec3 halo = tp_col(0.0, 0.0) * halo4.x + tp_col(0.0, 1.0) * halo4.y + tp_col(0.0, 2.0) * halo4.z + tp_col(0.0, 3.0) * halo4.w;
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

// one edge as a shaded tube drawn on the screen: when it is the nearest so far under the pixel, it
// takes over hit (depth, h along it, d / projected radius, coverage), seg (its ends) and info
// (4D depth, axis)
void tp_seg(vec2 s, vec4 a, vec4 b, float rr0, float fade, float ax, float px, inout vec4 hit, inout vec4 seg, inout vec4 info)
{
	vec2 ba = b.xy - a.xy;
	float h = clamp(dot(s - a.xy, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0);
	vec2 dv = s - a.xy - ba * h;
	float d2 = dot(dv, dv);
	float z = mix(a.z, b.z, h);
	float w = mix(a.w, b.w, h);
	float rr = rr0 * tp_ws(w);
	float rp = rr * 1.6 / z;
	if (d2 < (rp + px) * (rp + px)) {
		float d = sqrt(d2);
		float nd = min(d / rp, 1.0);
		float zz = z - rr * sqrt(1.0 - nd * nd);
		if (zz < hit.x) {
			hit = vec4(zz, h, nd, clamp((rp + px - d) / (2.0 * px), 0.0, 1.0) * fade);
			seg = vec4(a.xy, b.xy);
			info = vec4(w, ax, 0.0, 0.0);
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
	// the half-res layer knows how far the nearest tube is: far from all of them, only glass and glow
	if (gl.a > 5.0 / iResolution.y)
		return vec4(bg + layer, 1.0);
	vec3 ew = tp_edges();
	vec4 vv = tp_verts();
	float r0 = tp_r0();
	float px = 1.0 / iResolution.y;
	vec4 hit = vec4(1e4, 0.0, 0.0, 0.0);
	vec4 seg = vec4(0.0);
	vec4 info = vec4(0.0);
	vec2 tl = tp_tile(uv);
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
					tp_seg(s, tp_V(ed.x), tp_V(ed.y), r0 * sc * (0.4 + 0.6 * ed.w), ed.w, ed.z, px, hit, seg, info);
				}
				m = floor(m / 2.0);
			}
		}
	}
	float best = hit.x;
	vec2 sh = hit.yz;
	float cover = hit.w;
	float hw = info.x;
	float hax = info.y;
	// vertex beads
	float rv = r0 * (1.2 + 1.4 * beadSize);
	float bead = 0.0;
	for (int i = 0; i < 24; i++) {
		float fi = float(i);
		float vis = fi < 15.5 ? vv.z : vv.w;
		if (vis < 0.02)
			continue;
		vec4 a = tp_V(fi);
		float rr = rv * (0.5 + 0.5 * vis) * tp_ws(a.w);
		float rp = rr * 1.6 / a.z;
		float d = length(s - a.xy);
		if (d < rp + px) {
			float nd = min(d / rp, 1.0);
			float zz = a.z - rr * sqrt(1.0 - nd * nd);
			if (zz < best) {
				best = zz;
				seg = vec4(a.xy, a.xy);
				sh = vec2(0.0, nd);
				hw = a.w;
				bead = 1.0;
				cover = clamp((rp + px - d) / (2.0 * px), 0.0, 1.0) * vis;
			}
		}
	}
	vec3 col = bg + layer;
	if (best < 1e3) {
		vec3 ro = tp_cam();
		vec3 fw = normalize(-ro);
		vec3 rt = normalize(cross(fw, vec3(0.0, 1.0, 0.0)));
		vec3 up = cross(rt, fw);
		// the tube's normal, rebuilt from where the pixel crosses it
		vec2 cp = mix(seg.xy, seg.zw, sh.x);
		vec2 acr = s - cp;
		acr = acr / max(length(acr), 1e-6);
		vec3 n = normalize((rt * acr.x + up * acr.y) * sh.y - fw * sqrt(max(1.0 - sh.y * sh.y, 0.0)));
		vec3 rd = normalize(fw * 1.6 + rt * s.x + up * s.y);
		vec3 base = bead > 0.5 ? mix(tp_col(hw, 1.5), vec3(1.0), 0.6) : tp_col(hw, hax);
		vec3 L = normalize(vec3(-0.5, 0.8, 0.4));
		vec3 L2 = normalize(vec3(0.7, -0.2, -0.6));
		float dif = max(dot(n, L), 0.0);
		float back = max(dot(n, L2), 0.0);
		float spec = pow(max(dot(reflect(rd, n), L), 0.0), 50.0);
		float fres = pow(1.0 - max(dot(n, -rd), 0.0), 2.5);
		vec3 tc = base * (0.2 + 0.75 * dif) + tp_col(hw, hax + 2.0) * back * 0.35;
		tc += vec3(1.0) * spec * 0.9 + mix(base, vec3(1.0), 0.5) * pow(max(dot(reflect(rd, n), L), 0.0), 6.0) * 0.25 + mix(base, vec3(1.0), 0.3) * fres * 0.55;
		// candy glass: light caught in the tube's core
		tc += base * pow(max(dot(n, -rd), 0.0), 3.0) * 0.35;
		tc += layer * 0.25;
		// depth: the far side of the sculpture sinks into the backdrop
		float dc = length(ro);
		tc = mix(tc, tc * 0.55 + bg * 0.3, smoothstep(dc - 1.0, dc + 2.5, best));
		col = mix(col, tc, cover);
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
