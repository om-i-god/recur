// Menger: an endless dive into a Menger sponge. You hang above its face and sink toward it
// forever: square holes open in the face, each one walled with smaller square holes, which hold
// smaller holes still, and every hole is a square shaft dropping into the solid, crossed by side
// tunnels at every scale. The camera falls toward one corner of the pattern and turns slowly
// around it; however far you go the sponge keeps opening, because the fall is looped on the
// sponge's own self-similarity (every three-fold zoom lands exactly where it began, the finest
// holes growing in from nothing as the coarsest drift out into the haze). Each level of holes has
// its own colour, so the colours stream outward as you sink; faces are lit by a bold key light,
// the edges catch a crisp highlight, the shafts glow from below and the distance melts into a
// luminous haze.
// The sponge is raymarched in the dive's own scale, from a distance field of square cross-shaped
// holes at seven levels (holes under a few pixels close smoothly): a coarse march into a
// half-resolution state buffer, then every full-resolution pixel finishes from its neighbours'
// nearest hit, with exact axis normals and a crisp edge test. The fall and the turn are
// integrated in a 1x1 state, so changing speed never jumps.
// Core controls: Zoom / Rotate push and turn a fading afterimage of the light, Decay sets how long
// it lasts (with Afterglow), Hue Shift turns the level colours over time, Input Mix shows the
// input in the haze.
// Macros: 1 dive speed, 2 turn speed, 3 viewing angle, 4 palette, 5 shaft glow, 6 edge light,
// 7 haze, 8 afterglow.

// @state mgDive 1x1 full
// @state mgHit 0.5 full
// @step mg_advance -> mgDive
// @step mg_coarse -> mgHit

// @group Dive
uniform float dive = 0.5; // @range 0 1 @macro 1 @label "Dive Speed"
uniform float turn = 0.5; // @range 0 1 @macro 2 @label "Turn Speed"
uniform float angle = 0.5; // @range 0 1 @macro 3 @label "Viewing Angle"
uniform float mgPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float shaftGlow = 0.5; // @range 0 1 @macro 5 @label "Shaft Glow"
uniform float edgeLight = 0.5; // @range 0 1 @macro 6 @label "Edge Light"
uniform float haze = 0.5; // @range 0 1 @macro 7 @label "Haze"
uniform float afterglow = 0.5; // @range 0 1 @macro 8 @label "Afterglow"
// @group Look
uniform float exposure = 1.0; // @range 0.4 2 @step 0.05 @label "Exposure"
uniform float levelSpread = 0.16; // @range 0 0.34 @step 0.01 @label "Level Colour Spread"
uniform float occlusion = 0.6; // @range 0 1 @step 0.05 @label "Ambient Occlusion"

// x = dive phase (0..1: one three-fold zoom), y = turn angle
vec4 mg_advance(vec2 uv)
{
	vec4 v = mgDive(uv);
	float ph = fract(v.x + iDelta * (0.01 + 0.09 * dive));
	float an = fract((v.y + iDelta * (0.01 + 0.12 * turn)) / 6.2832) * 6.2832;
	return vec4(ph, an, 0.0, 1.0);
}

// distance to the sponge (solid below y = 0, holes at seven levels) in view space at dive phase ph;
// lvl = which level's hole made the nearest wall (-1 = the top face), nrm = that wall's normal.
// Holes narrower than a few pixels (foot = one pixel's width here) close smoothly, so the finest
// levels never speckle (and the march stops evaluating them).
float mg_de(vec3 p, float ph, float foot, out float lvl, out vec3 nrm)
{
	float s = exp2(-ph * 1.58496); // 3^-ph
	vec3 q = p * s;
	float d = q.y;
	lvl = -1.0;
	nrm = vec3(0.0, 1.0, 0.0);
	float sc = 1.0;
	for (int k = 0; k < 7; k++) {
		float fade = smoothstep(7.0 * foot, 20.0 * foot, 0.6667 / (sc * s));
		if (fade <= 0.0)
			break;
		vec3 a = fract(q * sc * 0.5) * 2.0 - 1.0;
		vec3 r = abs(a);
		// the finest level grows in from nothing over the loop
		float w = (k == 6 ? ph / 3.0 : 1.0 / 3.0) * fade;
		float mxy = max(r.x, r.y);
		float myz = max(r.y, r.z);
		float mzx = max(r.z, r.x);
		float c = min(mxy, min(myz, mzx)) - w;
		float dk = -c / sc;
		if (dk > d) {
			d = dk;
			lvl = float(k);
			// the wall of the nearest arm faces into the hole along the arm's wider coordinate
			vec3 ax = mxy <= myz && mxy <= mzx ? (r.x > r.y ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0))
				  : (myz <= mzx ? (r.y > r.z ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0))
						: (r.z > r.x ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
			nrm = -ax * sign(dot(a, ax));
		}
		sc *= 3.0;
	}
	return d / s;
}

vec3 mg_cam(float an, out vec3 target)
{
	float elev = mix(0.6, 1.45, angle);
	vec3 c = vec3(0.0, sin(elev), -cos(elev)) * 1.25;
	target = vec3(0.0, 0.0, 0.25);
	c.xz = rot(c.xz, an);
	target.xz = rot(target.xz, an);
	return c;
}

// the ray through uv; eye, the camera's forward and right come back too
vec3 mg_ray(vec2 uv, float an, out vec3 eye, out vec3 fw, out vec3 rt)
{
	vec3 target;
	eye = mg_cam(an, target);
	fw = normalize(target - eye);
	rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
	vec3 up = cross(fw, rt);
	vec2 sv = (uv - 0.5) * vec2(iResolution.x / iResolution.y, -1.0);
	return normalize(fw * 1.1 + rt * sv.x + up * sv.y);
}

float mg_radius()
{
	return mix(3.2, 1.9, haze);
}

// march from t until a wall (returns its distance) or out of the haze sphere (-1)
float mg_march(vec3 eye, vec3 rd, float t, float ph, float pxs, float R, float steps)
{
	float lvl;
	vec3 nn;
	for (int i = 0; i < 56; i++) {
		if (float(i) >= steps)
			break;
		vec3 p = eye + rd * t;
		float d = mg_de(p, ph, pxs * t, lvl, nn);
		if (d < pxs * t * 0.4)
			return t;
		t += d;
		if (dot(p, p) > R * R)
			return -1.0;
	}
	return dot(eye + rd * t, eye + rd * t) < R * R ? t : -1.0;
}

// coarse march at half resolution: .x wall distance (-1 = haze)
vec4 mg_coarse(vec2 uv)
{
	vec4 dv = mgDive(vec2(0.5, 0.5));
	vec3 eye;
	vec3 fw;
	vec3 rt;
	vec3 rd = mg_ray(uv, dv.y + 0.6, eye, fw, rt);
	if (rd.y >= 0.0)
		return vec4(-1.0, 0.0, 0.0, 1.0);
	// the top face is a plane: start the march there
	float t = max(0.0, -eye.y / rd.y - 0.02);
	return vec4(mg_march(eye, rd, t, dv.x, 2.0 / mgHitSize.y, mg_radius(), 56.0), 0.0, 0.0, 1.0);
}

vec3 mg_haze(vec3 rd)
{
	float h = mgPalette - 0.5 + iHuePhase;
	vec3 lo = hsv2rgb(vec3(fract(h + 0.93), 0.75, 0.95));
	vec3 hi = hsv2rgb(vec3(fract(h + 0.66), 0.85, 0.6));
	return mix(lo, hi, smoothstep(-0.3, 0.6, rd.y));
}

vec3 mg_level(float k, float ph)
{
	float h = mgPalette - 0.5 + iHuePhase;
	// k - ph: the same wall keeps its colour across the loop, so colours stream outward
	return hsv2rgb(vec3(fract(h + 0.52 + levelSpread * (k - ph)), 0.85, 1.0));
}

// the top face: a deep colour, shading slowly with distance from the dive point
vec3 mg_face(vec3 p)
{
	float h = mgPalette - 0.5 + iHuePhase;
	float r = length(p.xz);
	return hsv2rgb(vec3(fract(h + 0.69 - 0.03 * smoothstep(0.0, 2.0, r)), 0.85, 0.36));
}

vec4 generate(vec2 uv)
{
	vec4 dv = mgDive(vec2(0.5, 0.5));
	float ph = dv.x;
	float an = dv.y + 0.6;
	vec3 eye;
	vec3 fw;
	vec3 rt;
	vec3 rd = mg_ray(uv, an, eye, fw, rt);
	float R = mg_radius();
	vec3 hz = mg_haze(rd);
	float pxs = 1.0 / iResolution.y;
	// restart from the nearest of the four coarse hits around this pixel
	vec2 base = (floor(uv * mgHitSize - 0.5) + 0.5) * mgHitTexel;
	float c00 = mgHit(base).x;
	float c10 = mgHit(base + vec2(mgHitTexel.x, 0.0)).x;
	float c01 = mgHit(base + vec2(0.0, mgHitTexel.y)).x;
	float c11 = mgHit(base + mgHitTexel).x;
	float big = 1e5;
	float t0 = min(min(c00 < 0.0 ? big : c00, c10 < 0.0 ? big : c10), min(c01 < 0.0 ? big : c01, c11 < 0.0 ? big : c11));
	float hit = t0 < big * 0.5 ? mg_march(eye, rd, t0 * 0.995, ph, pxs, R, 24.0) : -1.0;
	float t = hit;
	float lvl = -1.0;
	vec3 col = hz;
	if (hit > 0.0) {
		vec3 p = eye + rd * t;
		float l2;
		vec3 nf;
		vec3 n2;
		float ft = pxs * t;
		float d0 = mg_de(p, ph, ft, lvl, nf);
		// an edge: a probe a few pixels along the face, either diagonal, leaves the solid
		vec3 ta = vec3(nf.y, nf.z, nf.x) + vec3(nf.z, nf.x, nf.y);
		vec3 tb = vec3(nf.y, nf.z, nf.x) - vec3(nf.z, nf.x, nf.y);
		float eb = pxs * t * 2.0;
		float edge = smoothstep(0.35 * eb, 0.8 * eb, -d0 + mg_de(p + ta * eb, ph, ft, l2, n2));
		edge = max(edge, smoothstep(0.35 * eb, 0.8 * eb, -d0 + mg_de(p - ta * eb, ph, ft, l2, n2)));
		edge = max(edge, smoothstep(0.35 * eb, 0.8 * eb, -d0 + mg_de(p + tb * eb, ph, ft, l2, n2)));
		edge = max(edge, smoothstep(0.35 * eb, 0.8 * eb, -d0 + mg_de(p - tb * eb, ph, ft, l2, n2)));
		// depth below the face in view units: shafts darken then glow from below
		float depth = max(-p.y, 0.0);
		vec3 base = lvl < 0.0 ? mg_face(p) : mg_level(lvl, ph);
		// the key light comes from over your shoulder and to the left, so walls facing you shine
		vec3 L = normalize(-normalize(vec3(fw.x, 0.0, fw.z)) * 0.55 + vec3(0.0, 0.7, 0.0) - rt * 0.45);
		float dif = clamp(dot(nf, L), 0.0, 1.0);
		float sky = 0.55 + 0.45 * nf.y;
		float ao = mix(1.0, exp(-depth * 6.0 / max(length(p), 0.05)), occlusion);
		col = base * (dif * 0.85 + sky * 0.25 + 0.25) * ao;
		// a soft sheen across the face, brightest around the dive point
		col += mg_haze(-rd) * 0.25 * (nf.y > 0.5 ? 1.0 : 0.0) * exp(-length(p.xz) * 1.2) * ao;
		// the shafts glow from below in the next level's colour
		vec3 glowCol = mg_level(lvl + 1.0, ph);
		col += glowCol * (1.0 - ao) * (0.15 + 1.2 * shaftGlow);
		col += mix(vec3(1.0), base, 0.4) * edge * (0.2 + 1.3 * edgeLight) * (0.4 + 0.6 * ao);
		// the haze closes in toward the edge of the dive
		float f = smoothstep(R * 0.55, R, length(p));
		col = mix(col, hz, f);
	}
	col *= exposure;
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 old = prev(p).rgb;
	vec3 g = gen(uv).rgb;
	vec3 glow = max(old - vec3(0.75), vec3(0.0)) * pow(decay * 0.92, f60) * afterglow;
	vec3 c = g + glow * 0.8;
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a * 0.6);
	return vec4(min(c, vec3(4.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	c = c / (1.0 + 0.25 * c) * 1.2;
	vec2 d = uv - 0.5;
	c *= 1.0 - 0.35 * dot(d, d);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
