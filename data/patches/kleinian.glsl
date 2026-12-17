// Kleinian: an Indra's Pearls plate. A glowing ring is packed with glass pearls of every size, each
// gap filled by smaller pearls and those gaps by smaller still, down to a fine white lace: the limit
// set of the Apollonian Kleinian group. Like the jewels of Indra's net, every large pearl mirrors the
// whole plate around it: the surrounding pearls and lace appear inside it, shrunk toward its middle,
// seen through deep violet glass with an iridescent thin-film rim and a small hard glint. The view
// looks at the band between the ring's heart and its rim and drifts slowly round it.
// The picture is Maskit's slice at the cusp a = 2 (Mumford, Series & Wright): each pixel runs through
// the group's generators with Jos Leys's fold until it escapes, lands in one of the round tiles or
// stays on the limit set. Every step is a Moebius map, so the pixel also carries the map's derivatives,
// which give the exact distance to the lace (crisp at any size), each pearl's own sphere normal, and
// the pearl's circle for the mirror (an inversion through it, evaluated as a second pass). A Moebius
// view folds the group's infinite strip into the ring. The pearls roll round the ring as the view
// slides along the strip, the trace breathes and the perspective shifts which generation is largest.
// Core controls: Zoom / Rotate drift the glowing afterimage (scaled by Afterglow Drift), Decay sets
// how long that afterimage lasts, Hue Shift turns the palette over time, Saturation / Brightness
// grade it, Input Mix shows the input inside the pearls.
// Macros: 1 roll (how fast the pearls travel), 2 breathe (how far the trace swings), 3 perspective
// (which generation of pearls is largest), 4 palette, 5 lace glow, 6 pearl gloss, 7 depth (how many
// generations of pearls), 8 spin.

// @group Kleinian
uniform float roll = 0.5; // @range 0 1 @macro 1 @label "Roll"
uniform float breathe = 0.5; // @range 0 1 @macro 2 @label "Breathe"
uniform float twist = 0.5; // @range 0 1 @macro 3 @label "Perspective"
uniform float klPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float laceGlow = 0.5; // @range 0 1 @macro 5 @label "Lace Glow"
uniform float gloss = 0.5; // @range 0 1 @macro 6 @label "Pearl Gloss"
uniform float depthGen = 0.5; // @range 0 1 @macro 7 @label "Depth"
uniform float spin = 0.5; // @range 0 1 @macro 8 @label "Spin"
// @group Look
uniform float necklaceSize = 1.0; // @range 0.6 1.6 @step 0.01 @label "Size"
uniform float trace = 2.0; // @range 1.975 2.0 @step 0.001 @label "Trace (Maskit a)"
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

// the settled component's round tiles in the strip (the Apollonian strip packing at a = 2): the
// big pair at (+-1/2, a/2), radius a/4, and the four at (+-1, a/6) and (+-1, 5a/6), radius a/6.
// Returns (centre, radius) of the tile holding z, or radius 0
vec3 kl_tile(vec2 z, float a)
{
	vec2 c1 = vec2(z.x < 0.0 ? -0.5 : 0.5, a * 0.5);
	if (dot(z - c1, z - c1) < a * a * 0.0625)
		return vec3(c1, a * 0.25);
	vec2 c2 = vec2(z.x < 0.0 ? -1.0 : 1.0, z.y < a * 0.5 ? a / 6.0 : a * 5.0 / 6.0);
	if (dot(z - c2, z - c2) < a * a / 36.0)
		return vec3(c2, a / 6.0);
	return vec3(0.0, 0.0, 0.0);
}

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
		// the round tiles of the settled component (exact for the Apollonian group, a = 2): stop there
		// and light them as pearls too
		if (kl_tile(z, a).z > 0.0) {
			esc = 2.0;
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
	if (esc > 1.5) {
		// a round tile: density 2R / (R^2 - |z - C|^2)
		vec3 tl = kl_tile(z, a);
		vec2 zc = z - tl.xy;
		float den = max(tl.z * tl.z - dot(zc, zc), 1e-7);
		lam = length(hp) * 2.0 * tl.z / den;
		gl = vec2(q.x, -q.y) + kl_cmul(vec2(hp.x, -hp.y), 2.0 * zc / den);
	}
	// a point that neither settled nor escaped in time sits on the limit set itself (y = 1000 + n)
	return vec4(lam, esc > 0.5 ? -n : (settled > 0.5 ? n : 1000.0 + n), gl);
}

float kl_aspect() { return iResolution.x / iResolution.y; }

// colours by hue offset (turns) from the palette, as saturated HSV
vec3 kl_hue(float t, float sat, float val)
{
	return hsv2rgb(vec3(fract(t + klPalette - 0.5 + iHuePhase), sat, val));
}

// the plate at view point w, without the reflections inside the big pearls (what those reflect):
// pr = (a, pole x, pole distance h, spin angle), pxw = one screen pixel in view units here
vec3 kl_scene(vec2 w, vec4 pr, float pxw, float gh, vec3 space)
{
	vec2 c = vec2(pr.y, -pr.z);
	float iw = 1.0 / max(dot(w, w), 1e-8);
	vec2 z = c + vec2(w.x, -w.y) * iw;
	if (z.y <= 0.0)
		return space * 2.2 + hsv2rgb(vec3(fract(gh - 0.1), 0.6, 0.12)); // the night beyond the ring
	vec2 hp0 = -kl_cdiv(vec2(1.0, 0.0), kl_cmul(w, w));
	vec2 q0 = -2.0 * kl_cdiv(vec2(1.0, 0.0), w);
	vec4 m = kl_maskit(z, hp0, q0, pr.x, 0.0, 40.0);
	float onSet = step(999.0, m.y);
	float esc = step(m.y, 0.0);
	float dpx = esc > 0.5 ? 1.0 / max(m.x * pxw, 1e-6) : (onSet > 0.5 ? 0.0 : 1e3);
	float n = abs(m.y) - 1000.0 * onSet;
	vec3 col = space;
	if (esc < 0.5 && onSet < 0.5) {
		float lift = smoothstep(2.0, 34.0, n);
		col = hsv2rgb(vec3(fract(gh + 0.07 * sin(n * 0.55)), mix(0.85, 0.65, lift), mix(0.14, 0.55, lift * lift) * (0.6 + 0.8 * spaceGlow)));
	}
	if (esc > 0.5) {
		float rho = clamp(length(m.zw) / max(m.x, 1e-8), 0.0, 1.0);
		vec2 dir = rot(m.zw, -pr.w);
		dir = length(dir) > 0.0 ? dir / length(dir) : vec2(0.0, 0.0);
		vec3 nrm = vec3(dir * rho, sqrt(max(1.0 - rho * rho, 0.0)));
		vec3 L = normalize(vec3(-0.45, -0.55, 0.7));
		float diff = max(dot(nrm, L), 0.0);
		float R = 2.0 / max(m.x * pxw * (1.0 - rho * rho), 1e-6);
		float gen = log2(max(R, 1.0));
		vec3 tint = hsv2rgb(vec3(fract(gh - 0.12 + 0.045 * gen + (klPalette - 0.5) * 0.6), 0.45, 1.0));
		vec3 film = hsv2rgb(vec3(fract(gh - 0.1 + rho * 0.25 + gen * 0.05), 0.55, 0.95));
		vec3 pearl = mix(space * 1.5, tint * 0.45, 0.6) * (0.4 + 0.6 * diff) + film * pow(rho, 2.5) * 0.5;
		col = mix(col, pearl, smoothstep(0.3, 1.5, dpx));
	}
	col += vec3(1.0, 0.96, 0.9) * exp(-dpx * dpx * 0.6) * 0.45;
	col += hsv2rgb(vec3(fract(gh - 0.14), 0.75, 1.0)) * exp(-dpx * mix(1.2, 0.5, laceGlow)) * mix(0.08, 0.3, laceGlow);
	return col;
}

vec4 generate(vec2 uv)
{
	// the Moebius pole sits this far below the strip, in the empty half-plane: moving it changes which
	// generation of pearls is drawn largest
	float h = mix(0.55, 1.6, clamp(twist + 0.25 * sin(iTime * 0.071), 0.0, 1.0));
	float scale = 0.95 / h / necklaceSize; // the ring a little taller than the frame, so the packing fills it
	vec2 sp = (uv - 0.5) * vec2(kl_aspect(), 1.0);
	// spin the whole necklace slowly about its centre, then move to the Moebius plane
	// the frame looks at the band between the ring's middle and its rim, where the pearls nest
	// into ever smaller generations, and the spin carries that view slowly round the ring
	sp = rot(sp * 0.8 + vec2(0.0, -0.22), iTime * mix(-0.05, 0.05, spin));
	vec2 w = sp * scale - vec2(0.0, 0.5 / h);
	float t = iTime;
	// trace a + ib wanders inside the band where Jos Leys's fold draws the group cleanly
	float a = clamp(trace - 0.02 * breathe * (0.5 + 0.5 * sin(t * 0.13)) - 0.006 * clamp(iMid, 0.0, 1.0), 1.975, 2.0);
	float b = 0.0;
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

	// the ground keeps to the cool side (teal, indigo, violet) whatever the palette, so it never browns
	float r = length(sp);
	float gh = 0.66 + 0.1 * sin(6.2832 * (klPalette - 0.5 + iHuePhase));
	vec3 space = mix(hsv2rgb(vec3(gh, 0.85, 0.16)), hsv2rgb(vec3(gh + 0.06, 0.9, 0.05)), smoothstep(0.05, 0.95, r));
	vec3 col = space;
	if (esc0 < 0.5 && onSet < 0.5) {
		// the lace-bounded regions drain toward a parabolic point; how long each point takes carves
		// them into nested crescents that echo the circles, like etched crystal: each terrace its own
		// jewel tone, brighter toward the lace, with a fine glowing edge between terraces
		float band = n;
		float lift = smoothstep(2.0, 34.0, band);
		vec3 tone = hsv2rgb(vec3(fract(gh + 0.07 * sin(band * 0.55)), mix(0.85, 0.65, lift), mix(0.14, 0.55, lift * lift) * (0.6 + 0.8 * spaceGlow)));
		float edge = clamp(abs(dFdx(band)) + abs(dFdy(band)), 0.0, 1.0);
		tone += hsv2rgb(vec3(fract(gh - 0.12), 0.45, 1.0)) * edge * mix(0.12, 0.35, lift);
		col = tone;
	}

	if (esc > 0.5 && outside < 0.5) {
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
		float spec = pow(max(dot(reflect(-L, nrm), vec3(0.0, 0.0, 1.0)), 0.0), mix(30.0, 120.0, gloss));
		// the disc's radius in pixels: each size of pearl (each generation of the nesting) its own tint
		float R = 2.0 / max(lam * (1.0 - rho * rho), 1e-6);
		float gen = log2(max(R, 1.0));
		// glass: a deep, lightly tinted translucent body, an iridescent thin-film rim whose colour
		// turns with the angle round the pearl, light gathered inside opposite the glint, and a small
		// hard glint; each size of pearl a neighbouring tint of the lace's cool palette
		vec3 tint = hsv2rgb(vec3(fract(gh - 0.12 + 0.045 * gen + (klPalette - 0.5) * 0.6), 0.45, 1.0));
		vec4 inp = input(uv);
		tint = mix(tint, inp.rgb, inputMix * inp.a * 0.8);
		float fres = pow(rho, 2.5);
		float ang = atan(dir.y, dir.x);
		vec3 film = hsv2rgb(vec3(fract(gh - 0.1 + 0.12 * sin(ang * 2.0 + gen) + rho * 0.25), 0.55, 0.95));
		vec3 pearl = mix(space * 1.5, tint * 0.4, 0.55) * (0.35 + 0.65 * diff);
		// Indra's net: a large pearl mirrors the whole plate around it. The pixel is reflected
		// through the pearl's circle (inversion, so the surrounding pearls and lace appear inside it,
		// shrunk toward its middle) and the plate seen there shows through the glass
		if (R > 14.0) {
			vec2 dw = m.zw / max(length(m.zw), 1e-8); // outward, view units
			float Rw = 2.0 / max(m.x * (1.0 - rho * rho), 1e-8);
			vec2 cw = w - dw * rho * Rw;
			vec2 d = w - cw;
			float k = Rw * Rw / max(dot(d, d), 1e-10);
			vec3 seen = kl_scene(cw + d * k, vec4(a, c.x, h, iTime * mix(-0.05, 0.05, spin)), pxw * k, gh, space);
			float clear = smoothstep(14.0, 60.0, R) * smoothstep(0.98, 0.6, rho);
			pearl = mix(pearl, seen * mix(vec3(1.0, 1.0, 1.0), tint, 0.35) * 0.75 + tint * 0.04, clear * 0.85);
		}
		pearl += film * fres * 0.5;
		pearl += tint * 0.32 * smoothstep(0.2, -0.7, dot(nrm.xy, L.xy)) * smoothstep(0.95, 0.4, rho);
		pearl += vec3(1.0, 0.98, 0.95) * spec * mix(0.5, 1.2, gloss);
		pearl += vec3(0.9, 0.95, 1.0) * pow(diff, 6.0) * 0.12;
		// soft anti-aliased edge against the lace
		col = mix(col, pearl, smoothstep(0.3, 1.5, dpx));
	}
	// the lace: the limit set itself, a crisp white-hot line with a coloured glow
	float kick = 1.0 + 0.8 * clamp(iKick, 0.0, 1.0);
	float core = exp(-dpx * dpx * 0.6);
	float halo = exp(-dpx * mix(1.2, 0.5, laceGlow));
	col += vec3(1.0, 0.96, 0.9) * core * 0.45 * kick;
	col += hsv2rgb(vec3(fract(gh - 0.14), 0.75, 1.0)) * halo * mix(0.08, 0.3, laceGlow) * kick;
	// outside the ring only the mirrored lace and terraces show, faint, fading toward the edges
	col = mix(col, space, outside);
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
	return max(b - vec3(0.3, 0.3, 0.3), vec3(0.0, 0.0, 0.0));
}

vec4 feedback(vec2 uv)
{
	vec3 c = gen(uv).rgb + kl_bloom(uv) * mix(0.25, 0.9, laceGlow);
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
