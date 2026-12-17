// Mandelbulb: the power-8 Mandelbulb as a glowing fractal planet hanging in deep space. The
// camera orbits it slowly, drifting in and out, so its bulbs, cauliflower crowns and spiralling
// tendrils turn past in crisp fine detail. The surface is coloured by orbit traps in a bold
// palette that changes across every lobe, lit by a warm key and a cool fill with soft ambient
// occlusion in the crevices; the deepest folds glow from within, a hot rim of light wraps the
// silhouette and a soft halo spills into a dim nebula behind it. The bulb breathes slowly (a twist
// of each iteration's angle and a drift of its seed), so the planet morphs, its lobes swelling,
// parting and closing.
// The fractal is raymarched in two passes: a coarse march into a 0.4-scale state buffer finds the
// surface, then every full-resolution pixel restarts from its neighbours' nearest hit and finishes
// the march, normal, occlusion and colour itself, so edges and detail stay crisp. The orbit phase is integrated in a 1x1 state, so changing speed never jumps.
// Core controls: Zoom / Rotate push and turn a fading afterimage of the glow, Decay sets how long
// it lasts (with Afterglow), Hue Shift turns the palette over time, Input Mix shows the input in
// the space behind the planet.
// Macros: 1 orbit speed, 2 morph (how far the bulb breathes), 3 approach (camera distance),
// 4 palette, 5 rim glow, 6 inner glow (crevices), 7 twist, 8 afterglow.

// @state mbOrbit 1x1 full
// @state mbHit 0.4 full
// @step mb_advance -> mbOrbit
// @step mb_coarse -> mbHit

// @group Planet
uniform float orbitSpeed = 0.5; // @range 0 1 @macro 1 @label "Orbit Speed"
uniform float morph = 0.5; // @range 0 1 @macro 2 @label "Morph (Breathing)"
uniform float approach = 0.5; // @range 0 1 @macro 3 @label "Approach"
uniform float mbPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float rimGlow = 0.5; // @range 0 1 @macro 5 @label "Rim Glow"
uniform float innerGlow = 0.5; // @range 0 1 @macro 6 @label "Inner Glow"
uniform float twist = 0.0; // @range -1 1 @macro 7 @label "Twist"
uniform float afterglow = 0.5; // @range 0 1 @macro 8 @label "Afterglow"
// @group Look
uniform float exposure = 1.0; // @range 0.4 2 @step 0.05 @label "Exposure"
uniform float nebula = 0.5; // @range 0 1 @step 0.05 @label "Background Nebula"
uniform float occlusion = 0.6; // @range 0 1 @step 0.05 @label "Ambient Occlusion"

// the slow breathing: a twist of the azimuth and a drift of the seed point, both wandering
vec4 mb_morph()
{
	float t = iTime;
	float tw = twist * 0.3 + morph * (0.1 * sin(t * 0.11) + 0.035 * sin(t * 0.29 + 1.3));
	vec3 off = morph * 0.035 * vec3(sin(t * 0.07), sin(t * 0.093 + 1.0), cos(t * 0.061 + 2.0));
	return vec4(off, tw);
}

// distance to the power-8 bulb (the trig-free triplex form); trap = min |z| per axis and min |z|^2
float mb_de(vec3 p, vec4 mo, float iters, out vec4 trap)
{
	vec3 w = p;
	vec3 c = p + mo.xyz;
	float m = dot(w, w);
	trap = vec4(abs(w), m);
	float dz = 1.0;
	for (int i = 0; i < 6; i++) {
		dz = 8.0 * m * m * m * sqrt(m) * dz + 1.0;
		w.xz = rot(w.xz, mo.w);
		float x = w.x; float x2 = x * x; float x4 = x2 * x2;
		float y = w.y; float y2 = y * y; float y4 = y2 * y2;
		float z = w.z; float z2 = z * z; float z4 = z2 * z2;
		float k3 = x2 + z2;
		float k2 = inversesqrt(max(k3 * k3 * k3 * k3 * k3 * k3 * k3, 1e-24));
		float k1 = x4 + y4 + z4 - 6.0 * y2 * z2 - 6.0 * x2 * y2 + 2.0 * z2 * x2;
		float k4 = x2 - y2 + z2;
		w.x = c.x + 64.0 * x * y * z * (x2 - z2) * k4 * (x4 - 6.0 * x2 * z2 + z4) * k1 * k2;
		w.y = c.y + -16.0 * y2 * k3 * k4 * k4 + k1 * k1;
		w.z = c.z + -8.0 * y * k4 * (x4 * x4 - 28.0 * x4 * x2 * z2 + 70.0 * x4 * z4 - 28.0 * x2 * z2 * z4 + z4 * z4) * k1 * k2;
		m = dot(w, w);
		trap = min(trap, vec4(abs(w), m));
		if (m > 256.0 || float(i) >= iters - 1.0)
			break;
	}
	return 0.25 * log(m) * sqrt(m) / dz;
}

vec4 mb_advance(vec2 uv)
{
	vec4 v = mbOrbit(uv);
	return vec4(v.x + iDelta * (0.02 + 0.16 * orbitSpeed), 0.0, 0.0, 1.0);
}

// the camera: position and basis
vec3 mb_eye()
{
	float ph = mbOrbit(vec2(0.5, 0.5)).x + 0.7;
	float dist = mix(4.7, 2.8, approach) * (1.0 + 0.09 * sin(iTime * 0.045 + 0.5));
	float el = 0.55 + 0.3 * sin(ph * 0.61 + 0.4);
	return dist * vec3(cos(el) * sin(ph), sin(el), cos(el) * cos(ph));
}

vec3 mb_ray(vec2 uv, vec3 eye)
{
	vec2 s = (uv - 0.5) * vec2(iResolution.x / iResolution.y, -1.0);
	vec3 fw = normalize(-eye + vec3(0.0, -0.05, 0.0));
	vec3 rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
	vec3 up = cross(fw, rt);
	return normalize(fw * 1.45 + rt * s.x + up * s.y);
}

// bounding sphere entry/exit
vec2 mb_sphere(vec3 ro, vec3 rd)
{
	float b = dot(ro, rd);
	float c = dot(ro, ro) - 1.3 * 1.3;
	float h = b * b - c;
	if (h < 0.0)
		return vec2(-1.0, -1.0);
	h = sqrt(h);
	return vec2(max(-b - h, 0.0), -b + h);
}

// coarse march: .x where the ray's cone first touches the bulb (a safe restart for every pixel it
// covers), .y where it then reaches it (-1 = misses)
vec4 mb_coarse(vec2 uv)
{
	// half the texels (a checkerboard, alternating) are refreshed each frame, and only once per
	// frame (.z keeps the frame it was refreshed in): the camera moves slowly and every pixel
	// restarts a little short of the surface anyway
	vec4 old = mbHit(uv);
	vec2 cell = floor(uv * mbHitSize);
	if (iFrame > 2.0 && (old.z == iFrame || mod(cell.x + cell.y + iFrame, 2.0) > 0.5))
		return old;
	vec3 eye = mb_eye();
	vec3 rd = mb_ray(uv, eye);
	vec2 se = mb_sphere(eye, rd);
	if (se.y < 0.0)
		return vec4(-1.0, -1.0, iFrame, 1.0);
	vec4 pw = mb_morph();
	float t = se.x;
	float tc = -1.0;
	float th = -1.0;
	float px = 2.0 / mbHitSize.y;
	vec4 tr;
	for (int i = 0; i < 64; i++) {
		float d = mb_de(eye + rd * t, pw, 4.0, tr);
		if (tc < 0.0 && d < px * t)
			tc = t;
		if (d < px * t * 0.25) {
			th = t;
			break;
		}
		t += d * 0.95;
		if (t > se.y)
			break;
	}
	return vec4(tc, th, iFrame, 1.0);
}

vec3 mb_pal(float x)
{
	float h = mbPalette - 0.5 + iHuePhase;
	vec3 a = hsv2rgb(vec3(fract(0.78 + h), 0.85, 1.0)); // violet
	vec3 b = hsv2rgb(vec3(fract(0.95 + h), 0.8, 1.0)); // magenta
	vec3 c = hsv2rgb(vec3(fract(0.08 + h), 0.9, 1.0)); // amber
	vec3 d = hsv2rgb(vec3(fract(0.50 + h), 0.75, 1.0)); // cyan
	x = fract(x);
	vec3 col = mix(a, b, smoothstep(0.0, 0.25, x));
	col = mix(col, c, smoothstep(0.25, 0.5, x));
	col = mix(col, d, smoothstep(0.5, 0.75, x));
	return mix(col, a, smoothstep(0.75, 1.0, x));
}

vec3 mb_background(vec2 uv, vec3 rd)
{
	float h = mbPalette - 0.5 + iHuePhase;
	vec3 deep = hsv2rgb(vec3(fract(0.70 + h), 0.9, 0.16));
	vec3 warm = hsv2rgb(vec3(fract(0.88 + h), 0.8, 0.30));
	float n = noise(rd.xy * 3.0 + rd.z * 1.7 + 4.0) * 0.6 + noise(rd.yz * 7.0 + 1.0) * 0.4;
	vec3 c = mix(deep, warm, smoothstep(0.35, 0.9, n) * nebula);
	c *= 0.7 + 0.5 * smoothstep(-0.6, 0.8, rd.y);
	// faint stars
	vec2 sg = floor(uv * vec2(iResolution.x, iResolution.y) / 3.0);
	float st = fract(sin(dot(sg, vec2(12.9898, 78.233))) * 43758.5453);
	c += vec3(0.8, 0.85, 1.0) * smoothstep(0.9965, 1.0, st) * 0.7;
	return c;
}

vec4 generate(vec2 uv)
{
	vec3 eye = mb_eye();
	vec3 rd = mb_ray(uv, eye);
	vec2 se = mb_sphere(eye, rd);
	// the nearest coarse hit among the four half-res texels around this pixel
	vec2 base = (floor(uv * mbHitSize - 0.5) + 0.5) * mbHitTexel;
	vec4 h00 = mbHit(base);
	vec4 h10 = mbHit(base + vec2(mbHitTexel.x, 0.0));
	vec4 h01 = mbHit(base + vec2(0.0, mbHitTexel.y));
	vec4 h11 = mbHit(base + mbHitTexel);
	float big = 1e5;
	float t0 = min(min(h00.x < 0.0 ? big : h00.x, h10.x < 0.0 ? big : h10.x),
		       min(h01.x < 0.0 ? big : h01.x, h11.x < 0.0 ? big : h11.x));
	// a soft halo from how near the ray passes the planet
	float cpa = length(eye - rd * dot(eye, rd));
	float halo = exp(-max(cpa - 0.95, 0.0) * 5.0) * 0.07;
	vec3 bg = mb_background(uv, rd);
	vec3 hcol = mb_pal(0.15 + 0.1 * sin(iTime * 0.05));
	bg += hcol * halo * (0.6 + 1.6 * rimGlow) * 3.0;
	if (t0 > big * 0.5 || se.y < 0.0)
		return vec4(bg, 1.0);

	vec4 pw = mb_morph();
	float pxs = 1.0 / iResolution.y;
	// inside the surface's face (all four neighbours reached it at nearly one distance) the march
	// restarts right at it; near the silhouette, where the cones first touched
	float thMin = min(min(h00.y, h10.y), min(h01.y, h11.y));
	float thMax = max(max(h00.y, h10.y), max(h01.y, h11.y));
	bool onFace = thMin > 0.0 && thMax < thMin * 1.02;
	float t = max(onFace ? thMin * 0.995 : t0 * 0.985, se.x);
	float hit = -1.0;
	vec4 tr;
	float dh = 0.0;
	// grazing rays near the silhouette take many small steps: let them, and if one runs out of
	// steps, keep the closest approach when it came within a pixel and a half (thin tendrils)
	float best = 1e5;
	float tBest = t;
	vec4 trBest = vec4(1.0, 1.0, 1.0, 1.0);
	float dBest = 0.0;
	float tFar = (thMax > 0.0 ? thMax : t0) * 1.04;
	for (int i = 0; i < 24; i++) {
		float d = mb_de(eye + rd * t, pw, 6.0, tr);
		dh = d;
		if (d < pxs * t * 0.7) {
			hit = t;
			break;
		}
		if (d / t < best) {
			best = d / t;
			tBest = t;
			trBest = tr;
			dBest = d;
		}
		t += d * 0.9;
		// past every surface the neighbours found and pulling away: open space
		if (t > se.y || (t > tFar && d > pxs * t * 4.0))
			break;
	}
	if (hit < 0.0 && best < pxs * 1.5) {
		hit = tBest;
		t = tBest;
		tr = trBest;
		dh = dBest;
	}
	if (hit < 0.0)
		return vec4(bg, 1.0);

	vec3 p = eye + rd * t;
	vec4 trap = tr;
	// normal from three forward differences
	float e = max(pxs * t * 0.5, 0.0004);
	vec4 dummy;
	vec3 n = normalize(vec3(mb_de(p + vec3(e, 0.0, 0.0), pw, 6.0, dummy), mb_de(p + vec3(0.0, e, 0.0), pw, 6.0, dummy),
				mb_de(p + vec3(0.0, 0.0, e), pw, 6.0, dummy)) - dh);
	// ambient occlusion: the orbit trap's closeness to the core plus a probe along the normal
	float ao = clamp(pow(trap.w, 1.6) * 1.1, 0.0, 1.0);
	float occ = 0.0;
	occ += (0.04 - mb_de(p + n * 0.04, pw, 5.0, dummy)) * 1.2;
	ao = mix(1.0, ao * clamp(1.0 - occ * 18.0, 0.0, 1.0), occlusion);

	// orbit-trap colour across the surface: four bold inks laid down by how the orbit ran
	float hp = mbPalette - 0.5 + iHuePhase;
	vec3 inkA = hsv2rgb(vec3(fract(0.72 + hp), 0.8, 0.95)); // violet
	vec3 inkB = hsv2rgb(vec3(fract(0.48 + hp), 0.85, 0.95)); // teal
	vec3 inkC = hsv2rgb(vec3(fract(0.90 + hp), 0.85, 1.0)); // magenta
	vec3 inkD = hsv2rgb(vec3(fract(0.10 + hp), 0.9, 1.0)); // gold
	vec3 albedo = mix(inkA, inkB, smoothstep(0.15, 0.85, trap.y));
	albedo = mix(albedo, inkC, smoothstep(0.35, 0.05, trap.z) * 0.85);
	albedo = mix(albedo, inkD, smoothstep(0.8, 0.45, trap.w));
	float key = trap.w * 0.9 + trap.y * 0.6 + 0.25 * trap.x;

	// the lights ride with the camera: a warm key high on the left, a cool fill low on the right
	vec3 cf = normalize(-eye);
	vec3 cr = normalize(cross(vec3(0.0, 1.0, 0.0), cf));
	vec3 cu = cross(cf, cr);
	vec3 L1 = normalize(-cr * 0.65 + cu * 0.75 - cf * 0.55);
	vec3 L2 = normalize(cr * 0.8 - cu * 0.35 - cf * 0.2);
	float dif = clamp(dot(n, L1), 0.0, 1.0);
	float fil = clamp(dot(n, L2), 0.0, 1.0);
	float fre = pow(clamp(1.0 + dot(n, rd), 0.0, 1.0), 5.0);
	vec3 hv = normalize(L1 - rd);
	float spe = pow(clamp(dot(n, hv), 0.0, 1.0), 24.0) * dif;
	float sky = 0.5 + 0.5 * n.y;

	vec3 keyCol = vec3(1.3, 1.1, 0.9);
	vec3 fillCol = mb_pal(0.55) * 0.55;
	vec3 col = albedo * (keyCol * 1.25 * dif * (0.3 + 0.7 * ao) + fillCol * fil * ao + mb_pal(0.8) * 0.12 * sky * ao);
	col += vec3(1.0, 0.95, 0.9) * spe * 0.6 * ao;
	// the deep folds glow from inside
	vec3 inner = mb_pal(key + 0.3) * 1.5;
	col += inner * pow(1.0 - ao, 3.0) * (0.1 + 0.9 * innerGlow);
	// a hot rim of light around the silhouette
	col += hcol * fre * (0.2 + 1.6 * rimGlow) * (0.4 + 0.6 * ao);
	col *= exposure * 1.15;
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 old = prev(p).rgb;
	vec3 g = gen(uv).rgb;
	// only the glow lingers: an afterimage of the brightest light
	vec3 glow = max(old - vec3(0.6), vec3(0.0));
	glow *= pow(decay * 0.92, f60) * afterglow;
	vec3 c = g + glow * 0.8;
	vec4 inp = input(uv);
	float bgMask = 1.0 - smoothstep(0.05, 0.4, luma(g));
	c = mix(c, inp.rgb, inputMix * inp.a * bgMask);
	return vec4(min(c, vec3(4.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// soft filmic shoulder so the glow blooms instead of clipping
	c = c / (1.0 + 0.25 * c) * 1.2;
	vec2 d = uv - 0.5;
	c *= 1.0 - 0.45 * dot(d, d);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
