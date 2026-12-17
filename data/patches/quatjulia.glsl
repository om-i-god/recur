// Quaternion Julia: a 3D section of a cubic quaternion Julia set (z -> z^3 + c over the
// quaternions) floating in a studio, cast in polished liquid metal. The constant is one of the
// classic organic quaternion constants, with its imaginary part spread over i, j and k and turning
// slowly, and the section is a slice through 4D that turns about the set's centre, so the
// sculpture is lopsided and lumpy: swirling lobes, cut-through windows and curling fins that melt
// continuously from one form into the next. Colour comes from orbit traps that ignore the set's
// own symmetry, so two-tone bands of hot colour marble across the folds; the metal mirrors a
// vivid studio of light bars and a coloured horizon, with white-hot highlights and fresnel rims,
// and a soft halo glows round the silhouette.
// The set is ray-marched inside its bounding sphere into a half-size buffer, half of it each frame,
// and Generate scales it up; the feedback buffer keeps a bloom of the highlights and the halo that trails as the shape
// moves; Output lays it over the picture.
// Core controls: Zoom / Rotate push and twist the bloom, Decay sets how long it trails, Hue Shift
// turns the trap colours, Input Mix shows the input mirrored in the metal.
// Macros: 1 morph speed, 2 morph reach (how big the constant grows: fuller > lacier, more deeply
// cut), 3 orbit (camera turn), 4 palette, 5 metal (glass > chrome), 6 trap colour bands, 7 bloom /
// halo, 8 slice (how far the 4D section is turned).

// @group Julia
uniform float qjSpeed = 0.5; // @range 0 1 @macro 1 @label "Morph Speed"
uniform float qjReach = 0.5; // @range 0 1 @macro 2 @label "Morph Reach"
uniform float qjOrbit = 0.5; // @range 0 1 @macro 3 @label "Orbit Speed"
uniform float qjPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float qjMetal = 0.5; // @range 0 1 @macro 5 @label "Metal (Glass > Chrome)"
uniform float qjBands = 0.5; // @range 0 1 @macro 6 @label "Trap Bands"
uniform float qjBloom = 0.5; // @range 0 1 @macro 7 @label "Bloom / Halo"
uniform float qjSlice = 0.5; // @range 0 1 @macro 8 @label "4D Slice"
// @group Studio
uniform float qjZoomIn = 0.5; // @range 0 1 @step 0.05 @label "Camera Distance"
uniform float qjBgHue = 0.78; // @range 0 1 @step 0.01 @label "Backdrop Colour"
uniform float qjSpec = 0.7; // @range 0 1 @step 0.05 @label "Highlights"
uniform float qjDetail = 0.5; // @range 0 1 @step 0.05 @label "Surface Detail"

// the set's constant: one of the classic organic quaternion constants (Paul Bourke's
// (-0.291, -0.399, 0.339, 0.437)), its imaginary part turning slowly through the three imaginary
// directions while its size breathes a little; Reach sets how big it grows (bigger = lacier, more
// deeply cut lobes), always inside the connected region
vec4 qj_c()
{
	float t = iTime * (0.02 + 0.16 * qjSpeed) + 5.3;
	float cr = -0.291 + 0.06 * sin(t * 0.83);
	float ci = (0.6 + 0.24 * qjReach) * (1.0 + 0.06 * sin(t * 1.27 + 1.0));
	vec3 d = normalize(vec3(-0.399, 0.339, 0.437));
	d.xy = rot(d.xy, t * 0.31);
	d.yz = rot(d.yz, t * 0.23 + 0.4 * sin(t * 0.5));
	return vec4(cr, d * ci);
}

// the 3D section: a slice through 4D that turns slowly about the set's centre, so the
// sculpture is lopsided, lumpy and never the same from one minute to the next
// one axis of the section (k = 0, 1, 2 for x, y, z; 3 = its offset, kept at the set's centre so
// no stray piece of the set floats free beside it), worked out once per pixel
vec4 qj_axis(float k)
{
	float t = iTime * (0.02 + 0.16 * qjSpeed) + 4.0;
	vec4 z = vec4(k < 0.5 ? 1.0 : 0.0, abs(k - 1.0) < 0.5 ? 1.0 : 0.0, abs(k - 2.0) < 0.5 ? 1.0 : 0.0,
		0.0);
	z.xw = rot(z.xw, (qjSlice - 0.5) * 1.4 + 0.35 + 0.25 * sin(t * 0.37));
	z.zw = rot(z.zw, 0.5 + 0.35 * sin(t * 0.29 + 2.0));
	return z;
}

vec4 qj_mul(vec4 a, vec4 b)
{
	return vec4(a.x * b.x - dot(a.yzw, b.yzw), a.x * b.yzw + b.x * a.yzw + cross(a.yzw, b.yzw));
}

// distance to the cubic quaternion Julia set z -> z^3 + c (x), and its orbit traps: y = closest
// approach to a point off the axes (so the colour does not follow the set's rings), z = to the
// j-k plane; trapR = smallest |z|^2
vec4 qj_map(vec3 p, vec4 c, vec4 ax, vec4 ay, vec4 az, vec4 ao, out float trapR)
{
	vec4 z = p.x * ax + p.y * ay + p.z * az + ao;
	float md2 = 1.0;
	float mz2 = dot(z, z);
	vec2 trap = vec2(1e3);
	float tr = mz2;
	for (int i = 0; i < 9; i++) {
		md2 *= 9.0 * mz2 * mz2;
		z = qj_mul(qj_mul(z, z), z) + c;
		mz2 = dot(z, z);
		trap = min(trap, vec2(length(z - vec4(0.2, 0.35, -0.25, 0.1)), length(z.zw)));
		tr = min(tr, mz2);
		if (mz2 > 64.0)
			break;
	}
	trapR = tr;
	return vec4(0.25 * sqrt(mz2 / md2) * log(mz2), trap, 0.0);
}

float qj_dist(vec3 p, vec4 c, vec4 ax, vec4 ay, vec4 az, vec4 ao)
{
	float tr = 0.0;
	return qj_map(p, c, ax, ay, az, ao, tr).x;
}

// the studio the metal mirrors: a deep floor, a hot horizon, a coloured sky with light bars overhead
// and a coloured softbox to one side
vec3 qj_env(vec3 d)
{
	float h = qjBgHue + iHuePhase * 0.5;
	vec3 sky = mix(hsv2rgb(vec3(fract(h + 0.1), 0.85, 0.9)), hsv2rgb(vec3(fract(h - 0.04), 0.9, 0.35)), smoothstep(0.0, 0.9, d.y));
	vec3 floorC = hsv2rgb(vec3(fract(h - 0.14), 0.9, 0.12));
	vec3 c = mix(floorC, sky, smoothstep(-0.1, 0.06, d.y));
	c += hsv2rgb(vec3(fract(h + 0.2), 0.55, 1.0)) * exp(-abs(d.y) * 16.0) * 1.1;
	float a = atan(d.x, d.z);
	float bars = smoothstep(0.86, 0.95, abs(sin(a * 3.0))) * smoothstep(0.3, 0.6, d.y);
	c += vec3(1.0, 0.98, 0.95) * bars * 2.0;
	c += hsv2rgb(vec3(fract(h + 0.42), 0.8, 1.0)) * smoothstep(0.75, 0.95, dot(d, normalize(vec3(-1.0, 0.25, 0.2)))) * 1.4;
	return c;
}

vec3 qj_bg(vec2 q)
{
	float h = qjBgHue + iHuePhase * 0.5;
	float r = length(q);
	vec3 a = hsv2rgb(vec3(fract(h), 0.9, 0.75));
	vec3 b = hsv2rgb(vec3(fract(h - 0.1), 0.95, 0.3));
	return mix(a, b, smoothstep(0.0, 0.9, r));
}

vec4 qj_shade(vec2 uv)
{
	float onSet = 0.0;
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, -1.0);
	vec4 c = qj_c();
	vec4 ax = qj_axis(0.0);
	vec4 ay = qj_axis(1.0);
	vec4 az = qj_axis(2.0);
	vec4 a0 = qj_axis(3.0);
	// the camera orbits slowly, bobbing above and below the equator
	float an = iTime * (0.02 + 0.2 * qjOrbit) + 0.6;
	float dist = mix(3.7, 2.6, qjZoomIn);
	vec3 ro = vec3(sin(an), 0.35 * sin(an * 0.7), cos(an)) * dist;
	vec3 fw = normalize(-ro);
	vec3 rt = normalize(cross(fw, vec3(0.0, 1.0, 0.0)));
	vec3 up = cross(rt, fw);
	vec3 rd = normalize(fw * 1.4 + q.x * rt + q.y * up);

	vec3 col = qj_bg(q);
	// the bounding sphere
	float b = dot(ro, rd);
	float cc = dot(ro, ro) - 2.25;
	float disc = b * b - cc;
	float glow = 0.0;
	float glowFade = 0.0;
	if (disc > 0.0) {
		float sq = sqrt(disc);
		// the halo fades out before the bounding sphere's rim, so it never shows as a disc
		glowFade = smoothstep(0.0, 0.9, sq);
		float t = max(-b - sq, 0.0);
		float tEnd = -b + sq;
		float hit = 0.0;
		float tr = 0.0;
		vec4 m = vec4(0.0);
		float eps = 0.0006 + 0.0012 * (1.0 - qjDetail);
		for (int i = 0; i < 72; i++) {
			vec3 p = ro + rd * t;
			m = qj_map(p, c, ax, ay, az, a0, tr);
			glow = max(glow, exp(-m.x * 22.0));
			if (m.x < eps * t) {
				hit = 1.0;
				break;
			}
			t += m.x;
			if (t > tEnd)
				break;
		}
		if (hit > 0.5) {
			vec3 p = ro + rd * t;
			float e = 0.0005 * t;
			vec3 n = normalize(vec3(1.0, -1.0, -1.0) * qj_dist(p + vec3(e, -e, -e), c, ax, ay, az, a0)
				+ vec3(-1.0, -1.0, 1.0) * qj_dist(p + vec3(-e, -e, e), c, ax, ay, az, a0)
				+ vec3(-1.0, 1.0, -1.0) * qj_dist(p + vec3(-e, e, -e), c, ax, ay, az, a0)
				+ vec3(1.0, 1.0, 1.0) * qj_dist(p + vec3(e, e, e), c, ax, ay, az, a0));
			// orbit-trap colour: bands following the folds
			float bands = 0.3 + 1.2 * qjBands;
			float tv = clamp(m.y * 1.1, 0.0, 1.0);
			// two-tone anodised metal: the outer skin in one hue, the orbit trap's bands running into a
			// second, complementary hue deep in the folds
			float hA = 0.55 + qjPalette + iHuePhase;
			float w = 0.5 + 0.5 * sin(6.2832 * (tv * (0.5 + 1.2 * bands) + 0.4 * m.z));
			w = smoothstep(0.3, 0.7, w);
			vec3 base = mix(hsv2rgb(vec3(fract(hA), 0.75, 1.0)), hsv2rgb(vec3(fract(hA + 0.5 + 0.1 * tv), 0.85, 1.0)), w);
			// occlusion from how deep the orbit fell (creases trap tightly) and a step off the surface
			float occ = clamp(tr * 2.5, 0.0, 1.0);
			float ao = clamp(0.25 + 0.75 * occ, 0.0, 1.0) * clamp(0.5 + 2.0 * sqrt(tr), 0.0, 1.0);
			vec3 ld = normalize(vec3(0.6, 0.8, 0.3));
			vec3 ld2 = normalize(-ro + vec3(0.0, 1.0, 0.0));
			float dif = max(dot(n, ld), 0.0);
			float dif2 = max(dot(n, ld2), 0.0);
			vec3 refl = reflect(rd, n);
			float ct = clamp(-dot(n, rd), 0.0, 1.0);
			float fres = 0.04 + 0.96 * pow(1.0 - ct, 5.0);
			float metal = 0.1 + 0.85 * qjMetal;
			vec3 env = qj_env(refl);
			// metal: the reflection tinted by the trap colour; glass: a bright body with a clear reflection
			// coloured chrome: the studio's light, tinted by the trap colour, over a lit body
			vec3 s = base * (0.08 + 0.55 * dif + 0.3 * dif2) * ao * (1.0 - 0.6 * metal);
			vec3 envT = mix(vec3(luma(env)), env, 0.3) * base * 1.7;
			s += envT * metal * ao;
			s += env * fres * ao * 0.8;
			// glass: light caught inside the body glows through its thin edges, and the studio's
			// reflection sits crisp on top
			float glass = 1.0 - metal;
			s += base * (0.2 + 0.9 * pow(1.0 - ct, 1.5)) * glass * (0.5 + 0.5 * ao) * 1.1;
			s += env * (0.1 + 0.9 * fres) * glass * 0.6;
			float sp = pow(max(dot(refl, ld), 0.0), 90.0) + 0.6 * pow(max(dot(refl, ld2), 0.0), 40.0);
			s += vec3(1.0, 0.97, 0.93) * sp * (0.5 + 2.0 * qjSpec) * ao;
			if (inputMix > 0.0) {
				vec4 inp = input(clamp(vec2(0.5) + refl.xy * vec2(0.5, -0.5), 0.0, 1.0));
				s = mix(s, inp.rgb * (0.5 + base), inputMix * inp.a * (0.3 + 0.7 * fres));
			}
			col = s;
			onSet = 1.0;
			glow = 0.0;
		}
	}
	// the halo round the silhouette
	vec3 hc = hsv2rgb(vec3(fract(qjPalette + iHuePhase + 0.55), 0.7, 1.0));
	col += hc * glow * glowFade * (0.15 + 0.6 * qjBloom);
	return vec4(col, onSet);
}

// The sculpture is ray-marched into a half-size buffer (a full-size march of the
// cubic set costs too much) once per frame (a slow frame's second tick keeps it: w holds the frame
// it was drawn in), and Generate scales it up with a little sharpening.
// @state qjScene 0.5 full
// @step qj_render -> qjScene
vec4 qj_render(vec2 uv)
{
	vec4 old = qjScene(uv);
	// w = the frame it was drawn in, negative where it shows the set
	if (abs(abs(old.w) - (iFrame + 1.0)) < 0.5)
		return old;
	// half the 16-texel tiles (a checkerboard) are redrawn each frame, the other half the next: the
	// sculpture moves far less than a texel in a frame, so the tiles never show
	vec2 tile = floor(uv * qjSceneSize / 16.0);
	if (abs(old.w) > 0.5 && fract((tile.x + tile.y + iFrame) * 0.5) > 0.25)
		return old;
	vec4 sh = qj_shade(uv);
	vec3 c = sh.rgb;
	// where this texel showed the set last frame too, blend with it: the finest inner swirls
	// (which a half-size march catches only some frames) settle instead of sparkling, while the
	// silhouette, where set meets backdrop, stays sharp
	if (sh.w > 0.5 && old.w < -0.5)
		c = mix(c, old.rgb, 0.55);
	return vec4(c, (iFrame + 1.0) * (sh.w > 0.5 ? -1.0 : 1.0));
}

vec4 generate(vec2 uv)
{
	vec2 tx = qjSceneTexel;
	vec3 c = qjScene(uv).rgb;
	vec3 nb = qjScene(uv + vec2(tx.x, 0.0)).rgb + qjScene(uv - vec2(tx.x, 0.0)).rgb
		+ qjScene(uv + vec2(0.0, tx.y)).rgb + qjScene(uv - vec2(0.0, tx.y)).rgb;
	return vec4(max(c + (c - nb * 0.25) * 0.25, vec3(0.0)), 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 c = prev(p).rgb * pow(decay * mix(0.82, 0.96, qjBloom), f60);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	vec3 g = gen(uv).rgb;
	vec3 bright = max(g - vec3(0.9), vec3(0.0));
	return vec4(min(max(c, bright), vec3(3.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	vec3 c = gen(uv).rgb;
	vec3 b = (prev(uv + vec2(px.x * 2.5, px.y)).rgb + prev(uv - vec2(px.x * 2.5, px.y)).rgb
		+ prev(uv + vec2(-px.x, px.y * 2.5)).rgb + prev(uv - vec2(-px.x, px.y * 2.5)).rgb) * 0.25;
	c += b * (0.1 + 0.6 * qjBloom);
	c = c / (1.0 + 0.2 * max(c - vec3(0.85), vec3(0.0)));
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
