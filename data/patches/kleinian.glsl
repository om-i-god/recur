// Kleinian: an Indra's Pearls plate. Chains of glass pearls wind into double spirals, each pair of
// neighbours kissing, every gap strung with smaller pearls and those with smaller still, down to a
// fine white lace that curls round the spiral eyes. The pearls are deep violet glass with an
// iridescent thin-film rim and a small hard glint, and like the jewels of Indra's net each larger
// pearl mirrors the plate around it: the neighbouring chains and lace appear inside it, shrunk
// toward its middle. The dark spaces between the arms are etched into faint nested crescents.
// The picture is the limit set of a group on the boundary of Maskit's slice (Mumford, Series &
// Wright), near trace a = 1.90 + 0.05i where the chains wind tightest: each pixel runs through the
// group's generators with Jos Leys's fold until it escapes, settles or stays on the limit set. Every
// step is a Moebius map, so the pixel also carries the map's derivatives, which give the exact
// distance to the lace (crisp at any size), each pearl's own sphere normal, and the pearl's circle
// for the mirror (an inversion through it, evaluated as a second pass). The view is framed on the
// double spiral and drifts slowly round it, breathing in and out and turning; the trace and twist
// drift inside the band where the fold draws the group cleanly, so the spirals tighten and loosen.
// Core controls: Zoom / Rotate drift the glowing afterimage (scaled by Afterglow Drift), Decay sets
// how long that afterimage lasts, Hue Shift turns the palette over time, Saturation / Brightness
// grade it, Input Mix shows the input inside the pearls.
// Macros: 1 roll (how fast the view drifts), 2 breathe (how far the trace swings), 3 twist (how
// tightly the chains wind), 4 palette, 5 lace glow, 6 pearl gloss, 7 depth (how many generations of
// pearls), 8 spin.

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
uniform float necklaceSize = 1.0; // @range 0.6 1.6 @step 0.01 @label "Zoom"
uniform float trace = 1.906; // @range 1.9 1.912 @step 0.0005 @label "Trace (Maskit a)"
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
	// loop constants: the slant of the period strip and Jos Leys's separation line
	float slant = f * b / a;
	float sepB = f * (2.0 * a - 1.95) * 0.25;
	float sepC = -(7.2 - (1.95 - a) * 15.0);
	vec2 shift = vec2(-b, a);
	vec2 lz = z + vec2(1.0, 0.0);
	vec2 llz = z - vec2(1.0, 0.0);
	float n = 0.0;
	float esc = 0.0;
	float settled = 0.0;
	for (int i = 0; i < 64; i++) {
		if (float(i) >= maxIt)
			break;
		// wrap into the period strip -1..1 (slanted by the twist): a translation
		float xs = z.x + slant * z.y;
		xs -= 2.0 * floor((xs + 1.0) * 0.5);
		z.x = xs - slant * z.y;
		// above the separation line: the half-turn about (-b/2, a/2)
		float u = z.x + b * 0.5;
		if (z.y >= a * 0.5 + sepB * sign(u) * (1.0 - exp(sepC * abs(u)))) {
			z = shift - z;
			hp = -hp;
		}
		// transA(z) = 1/z + (-b + ia): g' = -1/z^2, g''/g' = -2/z
		vec2 inv = vec2(z.x, -z.y) / dot(z, z);
		q -= 2.0 * kl_cmul(hp, inv);
		hp = -kl_cmul(hp, kl_cmul(inv, inv));
		z = inv + shift;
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

// the plate at view point w, without the reflections inside the big pearls (what those reflect):
// pr = (a, b, view centre), spinA = the view's turn, pxw = one screen pixel in view units here
vec3 kl_scene(vec2 w, vec4 pr, float spinA, float pxw, float gh, vec3 space)
{
	vec2 z = pr.zw + w;
	vec2 hp0 = vec2(1.0, 0.0);
	vec2 q0 = vec2(0.0, 0.0);
	vec4 m = kl_maskit(z, hp0, q0, pr.x, pr.y, 28.0);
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
		vec2 dir = rot(m.zw, -spinA);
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
	vec2 sp = (uv - 0.5) * vec2(kl_aspect(), 1.0);
	float t = iTime;
	// trace a + ib wanders inside the band where Jos Leys's fold draws the group cleanly
	// (near its dense corner: a ~ 1.90, b ~ 0.05, where the chains wind into tight double spirals)
	float a = clamp(trace + 0.006 * breathe * 2.0 * sin(t * 0.13) + 0.004 * clamp(iMid, 0.0, 1.0), 1.9, 1.912);
	float b = mix(0.045, 0.06, clamp(twist + 0.3 * sin(t * 0.071), 0.0, 1.0));
	// the view: framed on the double spiral where the pearl chains wind in, drifting slowly round
	// it, breathing in and out and turning, so the frame is always full of winding lace
	float spinA = t * mix(-0.05, 0.05, spin);
	float rt = t * mix(0.0, 0.12, roll);
	float scale = 0.62 * (1.0 + 0.1 * sin(rt * 0.7 + 1.0)) / necklaceSize;
	vec2 cen = vec2(-b * 0.5, a * 0.5) + vec2(0.16 * sin(rt), 0.09 * sin(rt * 1.3 + 0.6));
	vec2 w = rot(sp, spinA) * scale;
	vec2 z = cen + w;
	float outside = 0.0;
	float rimPx = 1e3;
	vec2 hp0 = vec2(1.0, 0.0);
	vec2 q0 = vec2(0.0, 0.0);
	float maxIt = mix(24.0, 56.0, depthGen);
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
		// jewel tone, brighter toward the lace
		float band = n;
		float lift = smoothstep(2.0, 34.0, band);
		vec3 tone = hsv2rgb(vec3(fract(gh + 0.07 * sin(band * 0.55)), mix(0.85, 0.65, lift), mix(0.14, 0.55, lift * lift) * (0.6 + 0.8 * spaceGlow)));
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
		if (R > 26.0) {
			vec2 dw = m.zw / max(length(m.zw), 1e-8); // outward, view units
			float Rw = 2.0 / max(m.x * (1.0 - rho * rho), 1e-8);
			vec2 cw = w - dw * rho * Rw;
			vec2 d = w - cw;
			float k = Rw * Rw / max(dot(d, d), 1e-10);
			vec3 seen = kl_scene(cw + d * k, vec4(a, b, cen), spinA, pxw * k, gh, space);
			float clear = smoothstep(26.0, 70.0, R) * smoothstep(0.98, 0.6, rho);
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

	return vec4(col, 1.0);
}

// a soft bloom of the picture, so the lace and pearls light the dark discs and the space around them
vec3 kl_bloom(vec2 uv)
{
	vec2 t = vec2(1.0 / kl_aspect(), 1.0) * 0.018;
	vec3 b = vec3(0.0, 0.0, 0.0);
	// eight taps on a ring between the two radii the glow spans (directions as constants: no trig)
	b += gen(uv + vec2(0.924, 0.383) * t * 1.8).rgb + gen(uv + vec2(-0.383, 0.924) * t * 1.8).rgb;
	b += gen(uv + vec2(-0.924, -0.383) * t * 1.8).rgb + gen(uv + vec2(0.383, -0.924) * t * 1.8).rgb;
	b += gen(uv + vec2(0.383, 0.924) * t).rgb + gen(uv + vec2(-0.924, 0.383) * t).rgb;
	b += gen(uv + vec2(-0.383, -0.924) * t).rgb + gen(uv + vec2(0.924, -0.383) * t).rgb;
	b /= 8.0;
	return max(b - vec3(0.3, 0.3, 0.3), vec3(0.0, 0.0, 0.0));
}

vec4 feedback(vec2 uv)
{
	vec3 c = gen(uv).rgb + kl_bloom(uv) * mix(0.25, 0.9, laceGlow);
	vec2 p = rot(uv - 0.5, rotate * afterDrift) / pow(zoom, afterDrift) + 0.5;
	vec3 ghost = prev(p).rgb * (decay - 0.35);
	if (hueShift != 0.0)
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
