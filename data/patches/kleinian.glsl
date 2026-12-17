// Kleinian: the limit set of a Kleinian group, as in the book Indra's Pearls. A great glowing ring
// holds glossy pearls of every size: the biggest kiss the rim and each other, every gap between them
// fills with smaller pearls, and those strings curl into spiral chains of ever smaller beads that
// nest down into a white-hot lace. The pearls are lit spheres in jewel colours (gold, coral, ruby,
// magenta: each size its own hue) with a specular glint and a coloured rim; the lace and the ring burn
// white with a cyan glow over a deep indigo, and outside the ring the whole figure is seen again,
// mirrored in it like a reflection in dark water. At the ring's kissing point the chains shrink into
// a single star of light.
// The picture is Maskit's slice (Mumford, Series & Wright): each pixel runs through the group's
// generators with Jos Leys's fold until it settles, escapes or lands on the limit set. Every step is a
// Moebius map, so the pixel also carries the map's derivatives, which give the exact distance to the
// lace (crisp at any size) and each pearl's own sphere normal. A Moebius view folds the group's
// infinite strip into the ring. Parameters drift: the pearls roll round the ring (sliding the view
// along the strip, so new chains swell from the kissing point), the trace breathes and the twist
// leans so the spirals tighten and loosen.
// Core controls: Zoom / Rotate drift the glowing afterimage (scaled by Afterglow Drift), Decay sets
// how long that afterimage lasts, Hue Shift turns the palette over time, Saturation / Brightness
// grade it, Input Mix shows the input inside the pearls.
// Macros: 1 roll (how fast the pearls travel), 2 breathe (how far the trace swings), 3 twist (spiral
// lean), 4 palette, 5 lace glow, 6 pearl gloss, 7 depth (how many generations of pearls), 8 spin.

// @group Kleinian
uniform float roll = 0.5; // @range 0 1 @macro 1 @label "Roll"
uniform float breathe = 0.5; // @range 0 1 @macro 2 @label "Breathe"
uniform float twist = 0.5; // @range 0 1 @macro 3 @label "Twist"
uniform float klPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float laceGlow = 0.5; // @range 0 1 @macro 5 @label "Lace Glow"
uniform float gloss = 0.5; // @range 0 1 @macro 6 @label "Pearl Gloss"
uniform float depthGen = 0.5; // @range 0 1 @macro 7 @label "Depth"
uniform float spin = 0.5; // @range 0 1 @macro 8 @label "Spin"
// @group Look
uniform float necklaceSize = 1.0; // @range 0.6 1.6 @step 0.01 @label "Size"
uniform float trace = 1.9175; // @range 1.905 1.93 @step 0.0005 @label "Trace (Maskit a)"
uniform float spaceGlow = 0.5; // @range 0 1 @step 0.05 @label "Space Glow"
uniform float afterDrift = 0.2; // @range 0 1 @step 0.05 @label "Afterglow Drift (Zoom / Rotate Strength)"

// generator a of Maskit's group (with the half-turn this gives the whole group): inversion, then a shift
vec2 kl_transA(vec2 z, float a, float b)
{
	float iR = 1.0 / dot(z, z);
	z *= -iR;
	z.x = -b - z.x;
	z.y = a + z.y;
	return z;
}

vec2 kl_cmul(vec2 p, vec2 q) { return vec2(p.x * q.x - p.y * q.y, p.x * q.y + p.y * q.x); }
vec2 kl_cdiv(vec2 p, vec2 q) { return vec2(p.x * q.x + p.y * q.y, p.y * q.x - p.x * q.y) / dot(q, q); }

// Jos Leys's Maskit iteration. Every step is a Moebius map (translations, the half-turn, and
// transA(z) = 1/z + (-b + ia)), so alongside z it carries the whole map's derivative h' and h''/h'.
// An escaped point lies in a disc that the map sends onto a half-plane; there the Poincare density
// of the disc is |h'| / depth, and its log-gradient gives the point's place in its disc.
// (a point that runs out of iterations is on the limit set: y = 1000 + n)
// hp, q: the derivative and h''/h' of the view map that produced z, so everything is in view units.
// Returns x = that density (view units; 0 for settled points), y = iterations (negative when escaped),
// zw = the gradient of the density's log (view units)
vec4 kl_maskit(vec2 z, vec2 hp, vec2 q, float a, float b, float maxIt)
{
	float f = b < 0.0 ? -1.0 : 1.0;
	vec2 lz = z + vec2(1.0, 0.0);
	vec2 llz = z - vec2(1.0, 0.0);
	float n = 0.0;
	float esc = 0.0;
	float settled = 0.0;
	for (int i = 0; i < 64; i++) {
		if (float(i) >= maxIt)
			break;
		// wrap into the period strip -1..1 (slanted by the twist): a translation
		z.x = z.x + f * b / a * z.y;
		z.x = z.x - 2.0 * floor((z.x + 1.0) * 0.5);
		z.x = z.x - f * b / a * z.y;
		// above the separation line: the half-turn about (-b/2, a/2)
		if (z.y >= a * 0.5 + f * (2.0 * a - 1.95) / 4.0 * sign(z.x + b * 0.5) * (1.0 - exp(-(7.2 - (1.95 - a) * 15.0) * abs(z.x + b * 0.5)))) {
			z = vec2(-b, a) - z;
			hp = -hp;
		}
		// transA: g' = -1/z^2, g''/g' = -2/z
		q -= 2.0 * kl_cdiv(hp, z);
		hp = -kl_cdiv(hp, kl_cmul(z, z));
		z = kl_transA(z, a, b);
		n += 1.0;
		if (dot(z - llz, z - llz) < 1e-9) {
			settled = 1.0;
			break;
		}
		if (z.y < 0.0 || z.y > a) {
			esc = 1.0;
			break;
		}
		llz = lz;
		lz = z;
	}
	float sg = z.y < 0.0 ? -1.0 : 1.0;
	float depth = max(z.y < 0.0 ? -z.y : z.y - a, 1e-6);
	float lam = esc > 0.5 ? length(hp) / depth : 0.0;
	// grad log|h'| = (Re q, -Im q); grad depth = sg * (Im h', Re h')
	vec2 gl = vec2(q.x, -q.y) - sg * vec2(hp.y, hp.x) / depth;
	// a point that neither settled nor escaped in time sits on the limit set itself (y = 1000 + n)
	return vec4(lam, esc > 0.5 ? -n : (settled > 0.5 ? n : 1000.0 + n), gl);
}

float kl_aspect() { return iResolution.x / iResolution.y; }

// colours by hue offset (turns) from the palette, as saturated HSV
vec3 kl_hue(float t, float sat, float val)
{
	return hsv2rgb(vec3(fract(t + klPalette - 0.5 + iHuePhase), sat, val));
}

vec4 generate(vec2 uv)
{
	float h = 0.9; // the Moebius pole sits this far below the strip, in the empty half-plane
	float scale = 1.04 / h / necklaceSize;
	vec2 sp = (uv - 0.5) * vec2(kl_aspect(), 1.0);
	// spin the whole necklace slowly about its centre, then move to the Moebius plane
	sp = rot(sp, iTime * mix(-0.05, 0.05, spin));
	vec2 w = sp * scale - vec2(0.0, 0.5 / h);
	float t = iTime;
	// trace a + ib wanders inside the band where Jos Leys's fold draws the group cleanly
	float a = clamp(trace + 0.0125 * breathe * 2.0 * sin(t * 0.13) + 0.006 * clamp(iMid, 0.0, 1.0), 1.903, 1.932);
	float b = mix(0.045, 0.085, clamp(twist + 0.3 * sin(t * 0.071), 0.0, 1.0));
	// z = c + 1 / conj(w): the strip's two edges become two circles, one inside the other, kissing
	// at one point; the strip's period copies roll round the crescent between them as c slides
	vec2 c = vec2(t * mix(0.0, 0.16, roll) + 0.37, -h);
	float iw = 1.0 / max(dot(w, w), 1e-8);
	vec2 z = c + vec2(w.x, -w.y) * iw;
	// outside the main circle (the empty half-plane below the strip) the lace is seen again, mirrored
	// in the circle like a reflection in still water, dimmer and cooler, so the frame is never empty
	float outside = step(z.y, 0.0);
	float rimPx = abs(z.y) / (scale / iResolution.y * iw); // distance to the main circle, pixels
	z.y = abs(z.y);
	// the view map z = c + 1/we (we = w, or its mirror image for the reflection): derivative -1/we^2
	vec2 we = outside > 0.5 ? kl_cdiv(vec2(1.0, 0.0), z - c) : w;
	vec2 hp0 = -kl_cdiv(vec2(1.0, 0.0), kl_cmul(we, we));
	vec2 q0 = -2.0 * kl_cdiv(vec2(1.0, 0.0), we);
	float maxIt = mix(30.0, 64.0, depthGen);
	vec4 m = kl_maskit(z, hp0, q0, a, b, maxIt);
	float onSet = step(999.0, m.y);
	float pxw = scale / iResolution.y; // one screen pixel in view units
	float esc = step(m.y, 0.0);
	float dpx = esc > 0.5 ? 1.0 / max(m.x * pxw, 1e-6) : (onSet > 0.5 ? 0.0 : 1e3); // distance to the lace in pixels
	float n = abs(m.y) - 1000.0 * onSet;
	float esc0 = step(m.y, 0.0);

	// space (settled points): a deep dark gradient, faintly tinted by how long each point took
	float r = length(sp);
	// the ground keeps to the cool side (teal, indigo, violet) whatever the palette, so it never browns
	float gh = 0.66 + 0.1 * sin(6.2832 * (klPalette - 0.5 + iHuePhase));
	vec3 space = mix(hsv2rgb(vec3(gh, 0.85, 0.2)), hsv2rgb(vec3(gh + 0.06, 0.9, 0.06)), smoothstep(0.05, 0.95, r));
	// inside the lace-bounded regions, points near the lace take longer to settle: terraces of
	// colour climb toward the boundary, so each region reads as a deep bowl rimmed with light
	float terr = clamp((n - 2.0) / 14.0, 0.0, 1.0);
	space += hsv2rgb(vec3(fract(gh - 0.04 + terr * 0.2), 0.85, 1.0)) * pow(terr, 1.6) * 0.55 * spaceGlow * (1.0 - esc0);
	vec3 col = space;

	if (esc > 0.5) {
		// a pearl: the density's log-gradient over the density is the normalised radius (exact for a
		// disc), and its direction points out from the pearl's centre, so each disc is lit as a sphere
		float lam = m.x * pxw; // in screen pixels
		float rho = clamp(length(m.zw) / max(m.x, 1e-8), 0.0, 1.0);
		// carry the direction back to the screen: undo the spin
		vec2 dir = rot(m.zw, -iTime * mix(-0.05, 0.05, spin));
		dir = length(dir) > 0.0 ? dir / length(dir) : vec2(0.0, 0.0);
		vec3 nrm = vec3(dir * rho, sqrt(max(1.0 - rho * rho, 0.0)));
		vec3 L = normalize(vec3(-0.45, -0.55, 0.7)); // upper left (uv runs down the screen)
		float diff = max(dot(nrm, L), 0.0);
		float spec = pow(max(dot(reflect(-L, nrm), vec3(0.0, 0.0, 1.0)), 0.0), mix(12.0, 60.0, gloss));
		// the disc's radius in pixels: each size of pearl (each generation of the nesting) its own hue
		float R = 2.0 / max(lam * (1.0 - rho * rho), 1e-6);
		float gen = log2(max(R, 1.0));
		vec3 base = kl_hue(0.13 - (7.0 - gen) * 0.075, 0.88, 1.0);
		vec4 inp = input(uv);
		base = mix(base, inp.rgb, inputMix * inp.a * 0.8);
		vec3 pearl = base * (0.18 + 0.85 * diff);
		pearl += base * pow(rho, 4.0) * 0.6; // coloured rim light
		pearl += vec3(1.0, 0.97, 0.92) * spec * mix(0.4, 1.1, gloss);
		// soft anti-aliased edge against the lace
		// the half-plane around the whole figure is one giant disc too: that stays space
		col = mix(col, pearl, smoothstep(0.3, 1.5, dpx));
	}
	// the lace: the limit set itself, a crisp white-hot line with a coloured glow
	float kick = 1.0 + 0.8 * clamp(iKick, 0.0, 1.0);
	float core = exp(-dpx * dpx * 0.6);
	float halo = exp(-dpx * mix(0.6, 0.18, laceGlow));
	col += vec3(1.0, 0.96, 0.9) * core * 0.9 * kick;
	col += kl_hue(0.53 + n * 0.01, 0.75, 1.0) * halo * mix(0.25, 0.8, laceGlow) * kick;
	vec3 refl = mix(vec3(luma(col), luma(col), luma(col)), col, 0.5) * 0.22;
	col = mix(col, space + refl * (1.0 - smoothstep(0.4, 0.72, r)), outside);
	// the main circle's rim: a fine bright line with a wide coloured glow
	col += vec3(1.0, 0.95, 0.9) * exp(-rimPx * rimPx * 0.3) * 0.7 + kl_hue(0.53, 0.75, 1.0) * exp(-rimPx * 0.06) * 0.35 * (0.6 + outside);
	return vec4(col, 1.0);
}

// a soft bloom of the picture, so the lace and pearls light the dark discs and the space around them
vec3 kl_bloom(vec2 uv)
{
	vec2 t = vec2(1.0 / kl_aspect(), 1.0) * 0.018;
	vec3 b = vec3(0.0, 0.0, 0.0);
	for (int i = 0; i < 8; i++) {
		float ang = float(i) * 0.7854 + 0.39;
		vec2 d = vec2(cos(ang), sin(ang)) * t;
		b += gen(uv + d).rgb + 0.6 * gen(uv + d * 2.6).rgb;
	}
	b /= 12.8;
	return max(b - vec3(0.12, 0.12, 0.12), vec3(0.0, 0.0, 0.0));
}

vec4 feedback(vec2 uv)
{
	vec3 c = gen(uv).rgb + kl_bloom(uv) * mix(0.4, 1.4, laceGlow);
	vec2 p = rot(uv - 0.5, rotate * afterDrift) / pow(zoom, afterDrift) + 0.5;
	vec3 ghost = prev(p).rgb * (decay - 0.35);
	ghost = hue_rotate(ghost, hueShift * 0.5);
	return vec4(max(c, ghost), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l, l, l), c, saturation) * brightness;
	c = c / (1.0 + 0.15 * c);
	return vec4(c * 1.1, 1.0);
}
