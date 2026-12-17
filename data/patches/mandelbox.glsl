// Mandelbox: a slow flight through the inside of a Mandelbox, the folded box fractal. Endless
// alien architecture opens around you: vaulted chambers walled with smaller chambers, arches cut
// by spheres, buttresses and lattices of cubes repeating at every scale, receding through glowing
// coloured fog into the depths. The near walls are crisp and lit by a lantern that travels ahead
// of you, the folds carry bands of colour from their orbit traps, ambient occlusion sinks the
// crevices into shadow, and the air between the walls glows where the structure is thick, so the
// far halls dissolve into luminous haze. The camera glides on a closed loop that threads the
// open halls, banking gently, so the flight never ends.
// The fractal is raymarched in two passes: a coarse march into a 0.35-scale state buffer finds
// each wall and gathers the glowing fog, then every full-resolution pixel restarts from its
// neighbours' nearest wall and finishes the march, normal, occlusion and colour itself. The
// distance flown is integrated in a 1x1 state, so changing speed never jumps.
// Core controls: Zoom / Rotate push and turn a fading afterimage of the light, Decay sets how long
// it lasts (with Afterglow), Hue Shift turns the palette over time, Input Mix shows the input in
// the fog.
// Macros: 1 flight speed, 2 fold scale (the architecture's proportions), 3 fog depth, 4 palette,
// 5 lantern, 6 fog glow, 7 bank (roll), 8 afterglow.

// @state mxFlight 1x1 full
// @state mxHit 0.35 full
// @step mx_advance -> mxFlight
// @step mx_coarse -> mxHit

// @group Flight
uniform float flight = 0.5; // @range 0 1 @macro 1 @label "Flight Speed"
uniform float foldScale = 0.5; // @range 0 1 @macro 2 @label "Fold Scale"
uniform float fogDepth = 0.5; // @range 0 1 @macro 3 @label "Fog Depth"
uniform float mxPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float lantern = 0.5; // @range 0 1 @macro 5 @label "Lantern"
uniform float fogGlow = 0.5; // @range 0 1 @macro 6 @label "Fog Glow"
uniform float bank = 0.5; // @range 0 1 @macro 7 @label "Bank"
uniform float afterglow = 0.5; // @range 0 1 @macro 8 @label "Afterglow"
// @group Look
uniform float exposure = 1.0; // @range 0.4 2 @step 0.05 @label "Exposure"
uniform float occlusion = 0.7; // @range 0 1 @step 0.05 @label "Ambient Occlusion"
uniform float bands = 0.5; // @range 0 1 @step 0.05 @label "Colour Bands"

float mx_scale()
{
	return 2.9 + 0.2 * foldScale + 0.03 * sin(iTime * 0.05);
}

// distance to the Mandelbox; trap = min |z| per axis and min |z|^2 over the orbit
float mx_de(vec3 p, float sc, float iters, out vec4 trap)
{
	vec3 z = p;
	float dr = 1.0;
	trap = vec4(10.0, 10.0, 10.0, 10.0);
	for (int i = 0; i < 11; i++) {
		z = clamp(z, -1.0, 1.0) * 2.0 - z;
		float r2 = dot(z, z);
		float k = clamp(1.0 / max(r2, 1e-6), 1.0, 4.0);
		z *= k;
		dr *= k;
		// only the first folds colour the walls, so colour follows the big architecture
		if (i < 3)
			trap = min(trap, vec4(abs(z), r2));
		z = z * sc + p;
		dr = dr * abs(sc) + 1.0;
		if (float(i) >= iters - 1.0)
			break;
	}
	return length(z) / abs(dr);
}

vec4 mx_advance(vec2 uv)
{
	vec4 v = mxFlight(uv);
	return vec4(fract((v.x + iDelta * (0.006 + 0.028 * flight)) / 6.2832) * 6.2832, 0.0, 0.0, 1.0);
}

// the flight loop: a closed curve through the open halls (found by search, clear of every wall)
vec3 mx_path(float a)
{
	return vec3(0.7966, 0.3127, 0.9482) + vec3(0.3891, -0.7166, -0.3759) * cos(a)
	       + vec3(0.2227, 0.0184, -0.9705) * sin(a) + vec3(-0.1232, -0.1898, 0.9361) * cos(2.0 * a)
	       + vec3(-0.2104, -0.2992, -0.5237) * sin(2.0 * a);
}

float mx_phase()
{
	return mxFlight(vec2(0.5, 0.5)).x + 0.6;
}

vec3 mx_ray(vec2 uv, float a, out vec3 eye)
{
	eye = mx_path(a);
	vec3 ahead = mx_path(a + 0.12);
	vec3 fw = normalize(ahead - eye);
	vec3 upHint = normalize(vec3(0.15 * sin(a * 2.0), 1.0, 0.2));
	vec3 rt = normalize(cross(upHint, fw));
	vec3 up = cross(fw, rt);
	float roll = (bank - 0.5) * 1.2 + 0.25 * sin(a * 3.0) * bank;
	vec2 s = (uv - 0.5) * vec2(iResolution.x / iResolution.y, -1.0);
	s = rot(s, roll);
	return normalize(fw * 0.9 + rt * s.x + up * s.y);
}

float mx_far()
{
	return mix(2.0, 6.0, fogDepth);
}

// coarse march: .xyz the glowing fog gathered on the way, .w wall distance (-1 = none within reach)
vec4 mx_coarse(vec2 uv)
{
	vec3 eye;
	vec3 rd = mx_ray(uv, mx_phase(), eye);
	float sc = mx_scale();
	float far = mx_far();
	float px = 2.2 / mxHitSize.y;
	float t = 0.0;
	float hit = -1.0;
	vec3 glow = vec3(0.0);
	vec4 tr;
	float h = mxPalette - 0.5 + iHuePhase;
	for (int i = 0; i < 56; i++) {
		float d = mx_de(eye + rd * t, sc, 6.0, tr);
		// thick structure close by makes the air glow, in the colour of its orbit trap
		float g = exp(-d * 12.0) * d * exp(-t * 0.3);
		glow += hsv2rgb(vec3(fract(h + 0.8 + 0.3 * tr.w), 0.8, 1.0)) * g * 0.3;
		if (d < px * t * 0.7 + 0.0004) {
			hit = t;
			break;
		}
		t += d * 0.9;
		if (t > far)
			break;
	}
	// out of steps short of the fog: a grazing ray, close enough to a wall to start from
	if (hit < 0.0 && t < far)
		hit = t;
	return vec4(glow, hit);
}

vec3 mx_fog(vec3 rd)
{
	float h = mxPalette - 0.5 + iHuePhase;
	vec3 a = hsv2rgb(vec3(fract(h + 0.7), 0.9, 0.3));
	vec3 b = hsv2rgb(vec3(fract(h + 0.58), 0.9, 0.55));
	return mix(a, b, smoothstep(-0.6, 0.8, rd.y));
}

vec4 generate(vec2 uv)
{
	float a = mx_phase();
	vec3 eye;
	vec3 rd = mx_ray(uv, a, eye);
	float sc = mx_scale();
	float far = mx_far();
	vec2 base = (floor(uv * mxHitSize - 0.5) + 0.5) * mxHitTexel;
	vec4 h00 = mxHit(base);
	vec4 h10 = mxHit(base + vec2(mxHitTexel.x, 0.0));
	vec4 h01 = mxHit(base + vec2(0.0, mxHitTexel.y));
	vec4 h11 = mxHit(base + mxHitTexel);
	float big = 1e5;
	float t0 = min(min(h00.w < 0.0 ? big : h00.w, h10.w < 0.0 ? big : h10.w),
		       min(h01.w < 0.0 ? big : h01.w, h11.w < 0.0 ? big : h11.w));
	// the farthest neighbouring wall: where a ray that slips past a near edge lands
	float t1 = max(max(h00.w, h10.w), max(h01.w, h11.w));
	vec3 glow = mxHit(uv).xyz * (0.3 + 1.7 * fogGlow);
	vec3 fogc = mx_fog(rd);
	vec3 col = fogc;
	float pxs = 1.0 / iResolution.y;
	float hit = -1.0;
	float t = 0.0;
	vec4 tr;
	float dh = 0.0;
	float lod = 7.0;
	if (t0 < big * 0.5) {
		t = t0 * 0.993;
		bool jumped = false;
		for (int i = 0; i < 16; i++) {
			float d = mx_de(eye + rd * t, sc, lod, tr);
			dh = d;
			if (d < pxs * t * 0.6 + 0.0002) {
				hit = t;
				break;
			}
			t += d * 0.9;
			// slipped past a near edge: skip ahead to the far wall the neighbours found
			if (!jumped && t1 > t0 * 1.1 && t > t0 * 1.04 && t < t1 * 0.98) {
				t = t1 * 0.98;
				jumped = true;
			}
			if (t > far)
				break;
		}
		if (hit < 0.0 && t < far)
			hit = t;
	}
	if (hit > 0.0) {
		vec3 p = eye + rd * t;
		vec4 trap = tr;
		float e = max(pxs * t * 3.0, 0.0006);
		vec4 dm;
		vec3 n = normalize(vec3(mx_de(p + vec3(e, 0.0, 0.0), sc, lod, dm), mx_de(p + vec3(0.0, e, 0.0), sc, lod, dm),
					mx_de(p + vec3(0.0, 0.0, e), sc, lod, dm)) - dh);
		// occlusion from a probe along the normal
		float o2 = mx_de(p + n * 0.03, sc, 6.0, dm);
		float ao = clamp(0.2 + 0.8 * o2 / 0.03, 0.0, 1.0);
		ao = mix(1.0, ao * ao, occlusion);
		// orbit-trap inks: warm stone and cool stone, with rose along the folds
		float h = mxPalette - 0.5 + iHuePhase;
		vec3 inkA = hsv2rgb(vec3(fract(h + 0.55), 0.8, 0.9)); // cyan
		vec3 inkB = hsv2rgb(vec3(fract(h + 0.07), 0.85, 1.0)); // amber
		vec3 inkC = hsv2rgb(vec3(fract(h + 0.9), 0.85, 1.0)); // rose
		vec3 albedo = mix(inkA, inkB, smoothstep(0.35, 0.65, trap.w));
		albedo = mix(albedo, inkC, smoothstep(0.3, 0.05, min(trap.x, trap.z)) * (0.3 + 0.7 * bands));
		albedo *= 0.8 + 0.2 * sin(trap.y * 7.0 * bands + 1.0);
		// a warm key from high ahead, a cool sky from above, and the lantern ahead of the camera
		vec3 K = normalize(vec3(0.5, 0.8, 0.3));
		float key = clamp(dot(n, K), 0.0, 1.0);
		vec3 lp = mx_path(a + 0.08) + vec3(0.0, 0.02, 0.0);
		vec3 lv = lp - p;
		float ld = length(lv);
		vec3 L = lv / ld;
		float dif = clamp(dot(n, L), 0.0, 1.0);
		float att = 1.0 / (1.0 + ld * ld * 6.0);
		vec3 lanternCol = hsv2rgb(vec3(fract(h + 0.1), 0.5, 1.0));
		float sky = 0.5 + 0.5 * n.y;
		vec3 skyCol = hsv2rgb(vec3(fract(h + 0.62), 0.7, 0.8));
		vec3 lit = albedo * (vec3(1.0, 0.9, 0.8) * key * 0.85 + skyCol * sky * 0.35
				     + lanternCol * dif * att * (0.5 + 4.5 * lantern));
		vec3 hv = normalize(L - rd);
		lit += lanternCol * pow(clamp(dot(n, hv), 0.0, 1.0), 32.0) * dif * att * 2.5 * lantern;
		col = lit * ao;
		// glowing seams where the folds meet, like lit windows in the walls
		float seam = smoothstep(0.045, 0.0, min(min(trap.x, trap.y), trap.z));
		col += hsv2rgb(vec3(fract(h + 0.82 + 0.2 * trap.w), 0.75, 1.0)) * seam * (0.3 + 1.4 * fogGlow) * (0.4 + 0.6 * ao);
		// a rim where the wall turns away, so the arches read against the haze
		float fre = pow(clamp(1.0 + dot(n, rd), 0.0, 1.0), 4.0);
		col += fogc * fre * 0.5;
		// fog: colour deepens with distance, the far halls sink into the coloured dark
		float fd = clamp(t / far, 0.0, 1.0);
		col = mix(col, fogc, smoothstep(0.05, 1.0, fd) * 0.88);
	}
	col += glow;
	col *= exposure;
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 old = prev(p).rgb;
	vec3 g = gen(uv).rgb;
	vec3 glow = max(old - vec3(0.7), vec3(0.0)) * pow(decay * 0.92, f60) * afterglow;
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
	c *= 1.0 - 0.4 * dot(d, d);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
