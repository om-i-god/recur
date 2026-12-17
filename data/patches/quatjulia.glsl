// Quaternion Julia: a 3D slice of a quaternion Julia set floating in a studio, cast in polished
// liquid metal: a pagoda of ridged rings and bulbs. Its lobes bud, swell, pinch and stack into one
// another without ever stopping as the set's constant glides on a slow closed path through the
// connected, richly lobed region, so the sculpture is always melting from one form into the next.
// Every ring is coloured by an orbit trap (how close its orbit came to the origin), in two-tone
// bands that follow the folds, and mirrors a vivid studio of light bars and a coloured horizon,
// with white-hot highlights and fresnel rims; deep creases fall into soft occlusion. A soft halo
// glows round the silhouette.
// Generate ray-marches the set inside its bounding sphere; the feedback buffer keeps a bloom of
// the highlights and the halo that trails as the shape moves; Output lays it over the picture.
// Core controls: Zoom / Rotate push and twist the bloom, Decay sets how long it trails, Hue Shift
// turns the trap colours, Input Mix shows the input mirrored in the metal.
// Macros: 1 morph speed, 2 morph reach (how near the edge of the connected region the constant
// glides: smoother > lacier), 3 orbit (camera turn), 4 palette, 5 metal (glass > chrome), 6 trap
// colour bands, 7 bloom / halo, 8 slice (which 3D slice of the 4D set is shown).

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

// the set's constant. A quaternion Julia set's shape depends only on the constant's real part and
// the length of its imaginary part (a complex constant c); the direction of the imaginary part only
// turns the shape within the 4D space. So c glides just inside the edge of the Mandelbrot set's main
// cardioid, where the Julia sets are connected and most richly lobed (from the rabbit's three-fold
// buds round to the basilica's chains), and the imaginary direction turns slowly. Reach sets how
// close to the edge it glides (closer = lacier).
vec4 qj_c()
{
	float t = iTime * (0.02 + 0.16 * qjSpeed) + 1.3;
	float inset = 0.76 + 0.16 * qjReach;
	// u runs 0..2: round the main cardioid from the rabbit's buds to its neck at -0.75 (u = 1), then
	// on round the period-2 bulb toward the basilica's chains
	float u = 0.75 + 0.6 * sin(t) + 0.05 * sin(t * 2.7);
	vec2 cc;
	if (u < 1.0) {
		float th = mix(1.75, 3.14159, u);
		cc = vec2(0.5 * cos(th) - 0.25 * cos(2.0 * th), 0.5 * sin(th) - 0.25 * sin(2.0 * th)) * inset;
	} else {
		float ph = (u - 1.0) * 1.7;
		cc = vec2(-1.0, 0.0) + vec2(cos(ph), sin(ph)) * 0.25 * inset;
	}
	float a1 = 0.6 + 0.4 * sin(t * 0.61);
	float a2 = t * 0.37;
	vec3 dir = vec3(cos(a1) * cos(a2), cos(a1) * sin(a2), sin(a1));
	return vec4(cc.x, dir * cc.y);
}

// distance to the set (x) and its orbit trap (yzw = the orbit's closest approach to the three
// axes; trapR = its smallest |z|^2)
vec4 qj_map(vec3 p, vec4 c, out float trapR)
{
	// the 3D slice is turned through the 4th dimension, so the set's own symmetry breaks into
	// lopsided, sculptural lobes
	float sa = (qjSlice - 0.5) * 1.0;
	vec4 z = vec4(p.x * cos(sa), p.y, p.z, p.x * sin(sa));
	float md2 = 1.0;
	float mz2 = dot(z, z);
	vec4 trap = vec4(abs(z.xyz), mz2);
	for (int i = 0; i < 11; i++) {
		md2 *= 4.0 * mz2;
		z = vec4(z.x * z.x - z.y * z.y - z.z * z.z - z.w * z.w, 2.0 * z.x * z.y, 2.0 * z.x * z.z, 2.0 * z.x * z.w) + c;
		trap = min(trap, vec4(abs(z.xyz), dot(z, z)));
		mz2 = dot(z, z);
		if (mz2 > 64.0)
			break;
	}
	trapR = trap.w;
	return vec4(0.25 * sqrt(mz2 / md2) * log(mz2), trap.xyz);
}

float qj_dist(vec3 p, vec4 c)
{
	float tr = 0.0;
	return qj_map(p, c, tr).x;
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

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, -1.0);
	vec4 c = qj_c();
	// the camera orbits slowly, bobbing above and below the equator
	float an = iTime * (0.02 + 0.2 * qjOrbit) + 0.6;
	float dist = mix(3.4, 2.2, qjZoomIn);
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
	if (disc > 0.0) {
		float sq = sqrt(disc);
		float t = max(-b - sq, 0.0);
		float tEnd = -b + sq;
		float hit = 0.0;
		float tr = 0.0;
		vec4 m = vec4(0.0);
		float eps = 0.0006 + 0.0012 * (1.0 - qjDetail);
		for (int i = 0; i < 90; i++) {
			vec3 p = ro + rd * t;
			m = qj_map(p, c, tr);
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
			vec3 n = normalize(vec3(1.0, -1.0, -1.0) * qj_dist(p + vec3(e, -e, -e), c)
				+ vec3(-1.0, -1.0, 1.0) * qj_dist(p + vec3(-e, -e, e), c)
				+ vec3(-1.0, 1.0, -1.0) * qj_dist(p + vec3(-e, e, -e), c)
				+ vec3(1.0, 1.0, 1.0) * qj_dist(p + vec3(e, e, e), c));
			// orbit-trap colour: bands following the folds
			float bands = 0.3 + 1.2 * qjBands;
			float tv = clamp(tr * 1.8, 0.0, 1.0);
			// two-tone anodised metal: the outer skin in one hue, the orbit trap's bands running into a
			// second, complementary hue deep in the folds
			float hA = 0.55 + qjPalette + iHuePhase;
			float w = 0.5 + 0.5 * sin(6.2832 * (tv * (0.6 + 1.6 * bands) + 0.3 * m.y));
			w = smoothstep(0.25, 0.75, w) * smoothstep(0.95, 0.35, tv);
			vec3 base = mix(hsv2rgb(vec3(fract(hA), 0.75, 1.0)), hsv2rgb(vec3(fract(hA + 0.5 + 0.1 * m.z), 0.85, 1.0)), w);
			// occlusion from how deep the orbit fell (creases trap tightly) and a step off the surface
			float occ = clamp(qj_dist(p + n * 0.06, c) / 0.06, 0.0, 1.0);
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
			glow = 0.0;
		}
	}
	// the halo round the silhouette
	vec3 hc = hsv2rgb(vec3(fract(qjPalette + iHuePhase + 0.55), 0.7, 1.0));
	col += hc * glow * (0.15 + 0.6 * qjBloom);
	return vec4(col, 1.0);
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
