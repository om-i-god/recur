// Guilloche: the engraved line-work of banknotes and watch dials. A great rosette fills the
// middle of the frame: four nested bands, each a family of dozens of fine sinusoidal lines that
// weave over and under each other into petals, scallops and lace, gathering into bright rims
// where the curves crowd against their envelope. Straight guilloche borders run along the top and
// bottom edges, and the whole ground is laid with a faint wavy security pattern over a deep
// sunray-brushed dial finish. The inks are luminous: a rainbow-split iris that runs across the
// note, or a two-tone foil, glowing softly into the ground. Every line is exact and antialiased:
// where lines would crowd closer than a pixel they melt into an even sheen instead of moire.
// The bands slowly turn against each other, their amplitude breathes and their lobes morph, so
// the lace is always flowing.
// The feedback buffer holds only the ink's glow: each frame it spreads out (Zoom) and turns
// (Rotate) and fades (Decay), and the output lays it softly under the crisp lines.
// Core controls: Zoom / Rotate drift and twist the glow, Decay sets how long it lingers, Hue Shift
// turns the glow's colour, Input Mix engraves the input: line weight follows its brightness, the
// way banknote portraits are cut.
// Macros: 1 petals, 2 line density, 3 turn speed, 4 ink palette, 5 breathe, 6 morph, 7 line
// weight, 8 foil (rainbow split to two-tone foil).

// @group Engraving
uniform float petals = 6.0; // @range 3 9 @step 1 @int @macro 1 @label "Petals"
uniform float density = 0.5; // @range 0 1 @macro 2 @label "Line Density"
uniform float turnSpeed = 0.5; // @range 0 1 @macro 3 @label "Turn Speed"
uniform float inkPalette = 0.5; // @range 0 1 @macro 4 @label "Ink Palette"
uniform float breathe = 0.5; // @range 0 1 @macro 5 @label "Breathe"
uniform float morph = 0.5; // @range 0 1 @macro 6 @label "Morph"
uniform float weight = 0.5; // @range 0 1 @macro 7 @label "Line Weight"
uniform float foil = 0.5; // @range 0 1 @macro 8 @label "Foil (Iris to Two-Tone)"
// @group Look
uniform float rosetteSize = 0.47; // @range 0.3 0.6 @step 0.01 @label "Rosette Size"
uniform float borders = 1.0; // @range 0 1 @step 0.05 @label "Borders"
uniform float medallions = 1.0; // @range 0 1 @step 0.05 @label "Medallions"
uniform float security = 0.5; // @range 0 1 @step 0.05 @label "Ground Pattern"
uniform float glowAmt = 0.5; // @range 0 1 @step 0.05 @label "Ink Glow"
uniform float groundLight = 0.5; // @range 0 1 @step 0.05 @label "Ground Brightness"

// coverage of one line of width `w` px at line coordinate `psi` (lines at integers) changing `g`
// per pixel: exact where the lines are spaced out, an even sheen where they crowd
float gu_lines(float psi, float g, float w)
{
	g = max(g, 1e-5);
	float d = abs(fract(psi + 0.5) - 0.5) / g;
	float ln = 1.0 - smoothstep(w * 0.5 - 0.5, w * 0.5 + 0.5, d);
	float avg = clamp(w * g, 0.0, 1.0);
	return mix(ln, avg, smoothstep(0.2, 0.45, g));
}

// one rosette band: K lines r = R(th) + amp * sin(n th + phase), R(th) = R0 + lobe * amp * cos(m th).
// Both arcs of each sine are found analytically (asin), so the cost does not grow with K.
// returns x = coverage, y = where across the band (-1..1)
vec2 gu_band(vec2 p, float R0, float amp, float n, float m, float lobe, float K, float spin, float ph, float px, float w)
{
	float r = length(p);
	float th = atan(p.y, p.x) + spin;
	float Rt = R0 + lobe * amp * cos(m * th);
	float s = (r - Rt) / amp;
	if (abs(s) > 1.2)
		return vec2(0.0, s);
	float sc = clamp(s, -0.9995, 0.9995);
	float as = asin(sc);
	float q = 0.1591549 * K;
	float psi1 = (as - n * th + ph) * q;
	float psi2 = (3.1415927 - as - n * th + ph) * q;
	vec2 gr = p / max(r, 1e-4);
	vec2 gt = vec2(-p.y, p.x) / max(r * r, 1e-6);
	vec2 gs = (gr + lobe * amp * m * sin(m * th) * gt) / amp;
	vec2 ga = gs / sqrt(max(1.0 - sc * sc, 1e-4));
	float g1 = length(ga - n * gt) * q * px;
	float g2 = length(-ga - n * gt) * q * px;
	float c = max(gu_lines(psi1, g1, w), gu_lines(psi2, g2, w));
	// the envelope: the curves turn back at |s| = 1, so the band ends there, antialiased
	float e = px / amp;
	c *= 1.0 - smoothstep(1.0 - e, 1.0 + e, abs(s));
	return vec2(c, s);
}

// a straight border band along y = y0: K lines y = y0 + amp * sin(f x + phase)
float gu_border(vec2 p, float y0, float amp, float f, float K, float ph, float px, float w)
{
	float s = (p.y - y0) / amp;
	if (abs(s) > 1.2)
		return 0.0;
	float sc = clamp(s, -0.9995, 0.9995);
	float as = asin(sc);
	float q = 0.1591549 * K;
	float psi1 = (as - f * p.x + ph) * q;
	float psi2 = (3.1415927 - as - f * p.x + ph) * q;
	float dy = 1.0 / (amp * sqrt(max(1.0 - sc * sc, 1e-4)));
	float g1 = length(vec2(-f, dy)) * q * px;
	float g2 = length(vec2(-f, -dy)) * q * px;
	float c = max(gu_lines(psi1, g1, w), gu_lines(psi2, g2, w));
	float e = px / amp;
	return c * (1.0 - smoothstep(1.0 - e, 1.0 + e, abs(s)));
}

// how many strands a band of n lobes at radius R can carry at a crossing spacing of `sp`
float gu_k(float R, float n, float sp)
{
	return max(2.0, floor(6.2831853 * R / (2.0 * n * sp)));
}

// a hairline circle of radius R
float gu_ring(float r, float R, float px)
{
	return 1.0 - smoothstep(0.3 * px, 1.3 * px, abs(r - R));
}

// a fan band: K nested sines r = R0 + amp * (k / K) * sin(n th + ph), pinched together at the nodes
float gu_fan(vec2 p, float R0, float amp, float n, float K, float spin, float ph, float px, float w)
{
	float r = length(p);
	float s = (r - R0) / amp;
	if (abs(s) > 1.1)
		return 0.0;
	float th = atan(p.y, p.x) + spin;
	float a = n * th + ph;
	float S = sin(a);
	float Sa = abs(S) + 1e-4;
	float psi = s / (sign(S) * Sa) * K;
	vec2 gr = p / max(r, 1e-4);
	vec2 gt = vec2(-p.y, p.x) / max(r * r, 1e-6);
	vec2 g = K * (gr / amp * S - s * n * cos(a) * gt) / (Sa * Sa);
	float c = gu_lines(psi, length(g) * px, w);
	// only the strands that exist (|k| <= K), the outermost drawn to its tip
	c *= 1.0 - smoothstep(K + 0.4, K + 0.6, abs(psi));
	return c;
}

// the ink at a place: iris (a rainbow running across the note) or two-tone foil (a metallic
// gradient between two inks with a moving sheen)
vec3 gu_ink(vec2 p, float k)
{
	float h0 = inkPalette + iHuePhase;
	vec3 iris = hsv2rgb(vec3(fract(h0 + 0.58 + p.x * 0.3 + k * 0.05), 0.95, 1.0));
	float t = 0.5 + 0.5 * sin(p.x * 2.2 - p.y * 1.4 + iTime * 0.25 + k);
	vec3 a = hsv2rgb(vec3(fract(h0 + 0.6), 0.85, 1.0));
	vec3 b = hsv2rgb(vec3(fract(h0 + 0.0), 0.9, 1.0));
	vec3 tone = mix(a, b, smoothstep(0.2, 0.8, t));
	tone += vec3(1.0, 0.95, 0.85) * 0.35 * pow(0.5 + 0.5 * sin(p.x * 3.0 + p.y * 2.0 - iTime * 0.4), 8.0);
	return mix(iris, tone, foil);
}

vec3 gu_ground(vec2 p)
{
	float h0 = inkPalette + iHuePhase;
	float r = length(p);
	vec3 deep = hsv2rgb(vec3(fract(h0 + 0.14), 0.92, 0.2 + 0.3 * groundLight));
	vec3 edge = hsv2rgb(vec3(fract(h0 + 0.2), 0.95, 0.08 + 0.12 * groundLight));
	vec3 c = mix(deep, edge, smoothstep(0.1, 1.0, r));
	// sunray brushing: the dial's finish catches a soft light along one diagonal
	float a = atan(p.y, p.x);
	float ray = 0.5 + 0.5 * cos(2.0 * a - 0.9);
	float brush = 0.92 + 0.08 * noise(vec2(a * 180.0, r * 3.0));
	c *= (0.65 + 0.7 * ray * ray) * brush;
	return c;
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	float px = 1.0 / iResolution.y;
	float t = iTime;
	float sp = (0.02 + 0.16 * turnSpeed);
	float br = 0.5 + 0.5 * sin(t * 0.37);
	float br2 = 0.5 + 0.5 * sin(t * 0.29 + 2.0);
	float mo = morph * (0.6 + 0.4 * sin(t * 0.21));
	float dn = mix(0.6, 1.5, density);
	float inp = 0.0;
	if (inputMix > 0.0) {
		vec4 iv = input(uv);
		inp = luma(iv.rgb) * iv.a;
	}
	float w = mix(0.6, 1.6, weight);
	w = mix(w, mix(0.3, 3.2, inp), inputMix);
	float S = rosetteSize / 0.47;
	vec2 q = p / S;
	float pxq = px / S;
	float P = floor(petals + 0.5);
	// line spacing in pixels where the strands cross (Line Density)
	float spx = mix(5.0, 2.4, density) * pxq;
	vec3 ink = vec3(0.0);
	// the great rosette, inside out; each band's ink a step along the palette
	vec2 b0 = gu_band(q, 0.075, 0.05 * (0.85 + 0.3 * breathe * br), P, P, 0.0, gu_k(0.075, P, spx * 0.8), t * sp * 1.3, t * 0.2, pxq, w);
	vec2 b1 = gu_band(q, 0.185, 0.068 * (0.8 + 0.4 * breathe * br2), 2.0 * P, P, 0.25 + 0.6 * mo, gu_k(0.185, 2.0 * P, spx), -t * sp, -t * 0.15, pxq, w);
	float b2 = gu_fan(q, 0.31, 0.06 * (0.85 + 0.3 * breathe * br), 2.0 * P + 1.0, floor(mix(5.0, 11.0, density)), t * sp * 0.7, t * 0.35, pxq, w);
	vec2 b3 = gu_band(q, 0.415, 0.032 * (0.9 + 0.2 * breathe * br2), 4.0 * P, 2.0 * P, 0.3 * mo, gu_k(0.415, 4.0 * P, spx), -t * sp * 0.5, t * 0.3, pxq, w);
	// fine solid rules framing the bands
	float rr = length(q);
	float rule = max(gu_ring(rr, 0.458, pxq), gu_ring(rr, 0.372, pxq));
	rule = max(rule, max(gu_ring(rr, 0.248, pxq), gu_ring(rr, 0.017, pxq)));
	ink = gu_ink(p, 0.0) * b0.x;
	ink = mix(ink, gu_ink(p, 1.0), b1.x);
	ink = mix(ink, gu_ink(p, 2.0), b2);
	ink = mix(ink, gu_ink(p, 3.0), b3.x);
	ink = mix(ink, gu_ink(p, 2.5), rule * 0.8);
	float cov = max(max(max(b0.x, b1.x), max(b2, b3.x)), rule * 0.8);
	// two medallions either side, turning against the rosette
	vec2 mq = vec2(abs(p.x) - 0.665 * S, p.y) / S;
	float sd = sign(p.x);
	if (medallions > 0.0 && abs(mq.y) < 0.2 && abs(mq.x) < 0.2) {
		vec2 m0 = gu_band(mq, 0.11, 0.055 * (0.85 + 0.3 * breathe * br2), P + 2.0, P + 2.0, 0.3 * mo, gu_k(0.11, P + 2.0, spx * 0.8), -t * sp * 1.1 * sd, t * 0.25, pxq, w);
		float m1 = gu_fan(mq, 0.035, 0.03, P, floor(mix(4.0, 8.0, density)), t * sp * 1.5 * sd, -t * 0.4, pxq, w);
		float mr = max(gu_ring(length(mq), 0.172, pxq), gu_ring(length(mq), 0.07, pxq) * 0.6);
		ink = mix(ink, gu_ink(p, 3.5), m0.x * medallions);
		ink = mix(ink, gu_ink(p, 1.5), m1 * medallions);
		ink = mix(ink, gu_ink(p, 2.5), mr * 0.8 * medallions);
		cov = max(cov, max(max(m0.x, m1), mr * 0.8) * medallions);
	}
	// the borders top and bottom: two interlaced families each
	if (borders > 0.0) {
		float yb = 0.5 - 0.055;
		float ay = abs(p.y);
		float side = sign(p.y);
		float bA = gu_border(vec2(p.x, ay), yb, 0.03, 9.0, floor(26.0 * dn), t * sp * 2.0 * side, px, w);
		float bB = gu_border(vec2(p.x, ay), yb, 0.018, 23.0, floor(14.0 * dn), -t * sp * 3.0 * side + 1.0, px, w);
		float bR = max(1.0 - smoothstep(0.0, px * 1.2, abs(ay - (yb - 0.04))), 1.0 - smoothstep(0.0, px * 1.2, abs(ay - (yb + 0.04))));
		float bc = max(max(bA, bB * 0.85), bR) * borders;
		// the border passes behind the rosette
		bc *= smoothstep(0.462, 0.48, rr);
		ink = mix(ink, gu_ink(vec2(p.x, -p.y), 4.0), bc);
		cov = max(cov, bc);
	}
	// the security ground: faint wavy parallels across the whole note, outside the rosette
	float gy = p.y + 0.012 * sin(p.x * 40.0 + t * 0.3) + 0.03 * sin(p.x * 5.0 - t * 0.1);
	float gg = (1.0 + 0.48 * 40.0 * 0.012) * 140.0 * dn * px;
	float sec = gu_lines(gy * 140.0 * dn, gg, 0.9) * security * 0.45 * smoothstep(0.47, 0.5, rr);
	ink = mix(ink, gu_ink(p, 5.0) * 0.8, sec * (1.0 - cov));
	cov = max(cov, sec);
	// premultiplied: the inks are full-value colours, so the brightest channel is the coverage
	return vec4(ink, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 c = prev(p).rgb * pow(decay * 0.97, f60);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	vec4 g = gen(uv);
	c = max(c, g.rgb * 0.6);
	return vec4(min(c, vec3(2.0)), 1.0);
}

vec4 output(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	vec4 g = gen(uv);
	vec3 c = gu_ground(p);
	// the glow spreads from the lines into the ground (a little blur from neighbouring taps)
	vec2 o = vec2(2.5) / iResolution;
	vec3 glow = prev(uv).rgb * 0.4 + (prev(uv + vec2(o.x, 0.0)).rgb + prev(uv - vec2(o.x, 0.0)).rgb + prev(uv + vec2(0.0, o.y)).rgb + prev(uv - vec2(0.0, o.y)).rgb) * 0.15;
	c += glow * glowAmt * 0.45;
	vec4 inp = input(uv);
	c = mix(c, c + inp.rgb * 0.25 * inp.a, inputMix * 0.5);
	float cov = clamp(max(g.r, max(g.g, g.b)), 0.0, 1.0);
	c = c * (1.0 - cov) + g.rgb * 1.08;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
