// Apollonian: a drift through a 3D Apollonian packing, the inversion fractal. Spheres nest inside
// the gaps between spheres, smaller and smaller, forever: every sphere is kissed by its neighbours
// and every gap between them holds a whole new packing in miniature. Each sphere is lit like a
// pearl or a glass bead: a soft milky body, an iridescent nacre sheen that turns from rose to gold
// to sea-green as the surface curves away, a crisp white highlight and a fresnel rim; the gaps fall
// into soft occlusion and the far spheres melt into a luminous coloured haze. The camera drifts
// slowly through the packing, turning as it goes.
// The packing is ray-marched into a buffer at 0.6 of the render size, a third of it each frame, and
// Generate scales it up; the feedback buffer keeps a soft bloom of the highlights that trails as
// the camera drifts; Output lays it over.
// Core controls: Zoom / Rotate push and twist the bloom, Decay sets how long it trails, Hue Shift
// turns the nacre's colours, Input Mix shows the input mirrored in the beads.
// Macros: 1 drift speed, 2 packing (how tightly the spheres nest), 3 turn, 4 palette, 5 pearl >
// glass, 6 iridescence, 7 bloom, 8 haze.

// @group Packing
uniform float apSpeed = 0.5; // @range 0 1 @macro 1 @label "Drift Speed"
uniform float apPack = 0.5; // @range 0 1 @macro 2 @label "Packing"
uniform float apTurn = 0.5; // @range 0 1 @macro 3 @label "Turn"
uniform float apPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float apGlass = 0.5; // @range 0 1 @macro 5 @label "Pearl > Glass"
uniform float apIrid = 0.5; // @range 0 1 @macro 6 @label "Iridescence"
uniform float apBloom = 0.5; // @range 0 1 @macro 7 @label "Bloom"
uniform float apHaze = 0.5; // @range 0 1 @macro 8 @label "Haze"
// @group Light
uniform float apHazeHue = 0.83; // @range 0 1 @step 0.01 @label "Haze Colour"
uniform float apSpec = 0.7; // @range 0 1 @step 0.05 @label "Highlights"
uniform float apDepth = 6.0; // @range 4 8 @step 1 @int @label "Depth (Levels)"
uniform float apFov = 0.5; // @range 0 1 @step 0.05 @label "Field of View"

float ap_s()
{
	return 1.08 + 0.22 * apPack;
}

// the packing: fold space into a cube cell, invert it in a sphere, repeat. x = distance,
// y = orbit trap (how close the orbit came to the cell's centre), z = to a cell plane, w = how far
// it was shrunk (which generation of the packing the surface belongs to)
vec4 ap_map(vec3 p, float depth)
{
	float s = ap_s();
	float scale = 1.0;
	vec4 trap = vec4(1000.0);
	for (int i = 0; i < 8; i++) {
		if (float(i) >= depth)
			break;
		p = -1.0 + 2.0 * fract(0.5 * p + 0.5);
		float r2 = dot(p, p);
		trap = min(trap, vec4(abs(p), r2));
		float k = s / r2;
		p *= k;
		scale *= k;
	}
	return vec4(0.25 * (abs(p.y)) / scale, trap.w, trap.x, trap.z);
}

vec3 ap_haze(vec3 rd)
{
	float h = apHazeHue + iHuePhase * 0.5;
	vec3 a = hsv2rgb(vec3(fract(h - 0.05), 0.9, 0.45));
	vec3 b = hsv2rgb(vec3(fract(h + 0.08), 0.75, 0.95));
	return mix(a, b, smoothstep(-0.6, 0.8, rd.y));
}

// The packing is ray-marched into a buffer at 0.6 of the render size (a full-size march every
// frame costs too much), each texel at most once per frame (a slow frame's second tick keeps it:
// w holds the frame it was drawn in), and Generate scales it up with a little sharpening.
// @state apScene 0.6 full
// @step ap_render -> apScene
vec3 ap_shade(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, -1.0);
	float T = iTime * (0.01 + 0.08 * apSpeed);
	// the camera drifts along a slow closed loop inside the packing
	vec3 ro = vec3(2.8 * cos(0.1 + 0.33 * T), 0.4 + 0.3 * cos(0.37 * T), 2.8 * cos(0.5 + 0.35 * T));
	vec3 ta = vec3(1.9 * cos(1.2 + 0.41 * T), 0.4 + 0.1 * cos(0.27 * T), 1.9 * cos(2.0 + 0.38 * T));
	float roll = 0.2 * cos(0.1 * T) + (apTurn - 0.5) * T * 0.5;
	vec3 fw = normalize(ta - ro);
	vec3 rt = normalize(cross(fw, vec3(sin(roll), cos(roll), 0.0)));
	vec3 up = cross(rt, fw);
	float fov = 0.6 + 0.6 * apFov;
	vec3 rd = normalize(fw + (q.x * rt + q.y * up) * fov);

	float t = 0.01;
	float hit = 0.0;
	vec4 m = vec4(0.0);
	// stop where the haze has swallowed everything (far plates and all)
	float hk = 0.004 + 0.04 * apHaze;
	float tmax = min(12.0, sqrt(2.8 / hk));
	for (int i = 0; i < 80; i++) {
		// far away the finest generation is lost in the haze anyway: skip it there
		m = ap_map(ro + rd * t, apDepth - step(4.5, t));
		if (m.x < 0.0011 * t) {
			hit = 1.0;
			break;
		}
		t += m.x;
		if (t > tmax)
			break;
	}
	vec3 haze = ap_haze(rd);
	vec3 col = haze;
	if (hit > 0.5) {
		vec3 p = ro + rd * t;
		float e = 0.0004 * t;
		float dd = apDepth - step(4.5, t);
		vec3 n = normalize(vec3(1.0, -1.0, -1.0) * ap_map(p + vec3(e, -e, -e), dd).x
			+ vec3(-1.0, -1.0, 1.0) * ap_map(p + vec3(-e, -e, e), dd).x
			+ vec3(-1.0, 1.0, -1.0) * ap_map(p + vec3(-e, e, -e), dd).x
			+ vec3(1.0, 1.0, 1.0) * ap_map(p + vec3(e, e, e), dd).x);
		float ct = clamp(-dot(n, rd), 0.0, 1.0);
		// the body: a milky colour that differs from bead to bead (from the orbit trap)
		float tv = clamp(m.y, 0.0, 1.0);
		float h0 = apPalette + iHuePhase;
		float bh = h0 + 0.15 * m.w + 0.35 * m.z + 0.1 * tv;
		vec3 body = hsv2rgb(vec3(fract(bh), 0.5, 1.0));
		// occlusion: orbits that fall deep into the gaps darken
		float ao = 0.3 + 0.7 * smoothstep(0.0, 0.3, m.y);
		vec3 ld = normalize(vec3(0.5, 0.8, -0.3));
		float wrap = 0.5 + 0.5 * dot(n, ld);
		vec3 hv = normalize(ld - rd);
		float spec = pow(max(dot(n, hv), 0.0), 140.0) * (0.5 + 3.0 * apSpec);
		float sheen = pow(max(dot(n, hv), 0.0), 12.0);
		float fres = pow(1.0 - ct, 2.5);
		// nacre: a thin-film sheen that sweeps through the palette as the surface curves away
		float ph = bh + 0.1 + (1.0 - ct) * (0.2 + 0.6 * apIrid);
		vec3 nacre = hsv2rgb(vec3(fract(ph), 0.75, 1.0));
		vec3 refl = reflect(rd, n);
		vec3 env = ap_haze(refl);
		vec3 pearl = body * (0.3 + 0.8 * wrap) + nacre * (0.2 + 0.9 * fres) * (0.3 + 0.9 * apIrid)
			+ vec3(1.0) * sheen * 0.3;
		vec3 glass = body * body * 0.25 + env * (0.15 + 1.0 * fres) + nacre * (0.2 + fres) * 0.6 * apIrid
			+ body * pow(max(dot(-n, ld), 0.0), 2.0) * 0.5;
		vec3 c = mix(pearl, glass, apGlass) * ao;
		c += vec3(1.0, 0.98, 0.95) * spec * ao;
		if (inputMix > 0.0) {
			vec4 inp = input(clamp(vec2(0.5) + refl.xy * vec2(0.5, -0.5), 0.0, 1.0));
			c = mix(c, inp.rgb * (0.4 + body * 0.6), inputMix * inp.a * (0.3 + 0.7 * fres));
		}
		float fd = 1.0 - exp(-t * t * hk);
		col = mix(c, haze, fd);
	}
	return col;
}

vec4 ap_render(vec2 uv)
{
	vec4 old = apScene(uv);
	// a third of the 16-texel tiles (in diagonal bands) are redrawn each frame, the rest on the next
	// two: the camera drifts far less than a texel in three frames, so the tiles never show
	vec2 tile = floor(uv * apSceneSize / 16.0);
	float due = fract((tile.x + 2.0 * tile.y + iFrame) / 3.0) < 0.2 ? 1.0 : 0.0;
	if (old.w > 0.5 && (due < 0.5 || abs(old.w - (iFrame + 1.0)) < 0.5))
		return old;
	return vec4(ap_shade(uv), iFrame + 1.0);
}

vec4 generate(vec2 uv)
{
	vec2 tx = apSceneTexel;
	vec3 c = apScene(uv).rgb;
	vec3 nb = apScene(uv + vec2(tx.x, 0.0)).rgb + apScene(uv - vec2(tx.x, 0.0)).rgb
		+ apScene(uv + vec2(0.0, tx.y)).rgb + apScene(uv - vec2(0.0, tx.y)).rgb;
	c = max(c + (c - nb * 0.25) * 0.6, vec3(0.0));
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 c = prev(p).rgb * pow(decay * mix(0.8, 0.95, apBloom), f60);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	vec3 g = gen(uv).rgb;
	vec3 bright = max(g - vec3(0.95), vec3(0.0));
	return vec4(min(max(c, bright), vec3(3.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	vec3 c = gen(uv).rgb;
	vec3 b = (prev(uv + vec2(px.x * 2.5, px.y)).rgb + prev(uv - vec2(px.x * 2.5, px.y)).rgb
		+ prev(uv + vec2(-px.x, px.y * 2.5)).rgb + prev(uv - vec2(-px.x, px.y * 2.5)).rgb) * 0.25;
	c += b * (0.1 + 0.7 * apBloom);
	c = c / (1.0 + 0.2 * max(c - vec3(0.85), vec3(0.0)));
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
