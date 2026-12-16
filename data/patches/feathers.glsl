// Feathers: a peacock's train in full display, filling the frame. Rows of eye-spot feathers fan out
// from below the frame, the eyes growing larger toward the top as the fan opens, every row set in
// the gaps of the row below. Each eye is the real thing: a deep blue-violet heart notched where the
// shaft meets it, a ring of bright turquoise, a band of bronze, a broad band of green-gold and a pale
// fringe, all built of fine radial barbs that shimmer. Between the eyes the loose golden-green barbs
// of the feathers beneath flow out from their shafts in fine chevrons. A breeze sways the whole
// train in slow waves and the barbs flutter, and the colours are iridescent: as the feathers move,
// green slides to gold, turquoise to royal blue, and a soft sheen travels across the fan.
// The train is drawn fresh each frame; the feedback only adds a dreamy afterimage when Decay is
// raised above its rest (0.97): then Zoom / Rotate drift that afterimage. Hue Shift turns the
// plumage's colours over time, Input Mix shows the input through the eyes' hearts.
// Macros: 1 breeze, 2 eye size (how many eyes), 3 iridescence, 4 palette, 5 bloom (the fan slowly
// unfurling outward), 6 barb detail, 7 sheen, 8 fan spread.

// @group Plumage
uniform float breeze = 0.5; // @range 0 1 @macro 1 @label "Breeze"
uniform float eyeSize = 0.5; // @range 0 1 @macro 2 @label "Eye Size"
uniform float iridescence = 0.5; // @range 0 1 @macro 3 @label "Iridescence"
uniform float plumePalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float bloom = 0.5; // @range 0 1 @macro 5 @label "Bloom"
uniform float barbDetail = 0.5; // @range 0 1 @macro 6 @label "Barb Detail"
uniform float sheen = 0.5; // @range 0 1 @macro 7 @label "Sheen"
uniform float spread = 0.5; // @range 0 1 @macro 8 @label "Fan Spread"
// @group Look
uniform float fanCentre = 0.5; // @range 0 1 @step 0.01 @label "Fan Centre"
uniform float depthShade = 0.5; // @range 0 1 @step 0.05 @label "Depth Shading"
uniform float flutter = 0.5; // @range 0 1 @step 0.05 @label "Barb Flutter"

// iridescent plumage colours; k walks the colour as the feather turns
vec3 fe_irid(vec3 a, vec3 b, float k)
{
	return mix(a, b, 0.5 + 0.5 * sin(k));
}

// one feather's loose barbs at eye-space point e: strand brightness (x), its barb's own number (y),
// and how far this feather's barbs reach here (z)
vec3 fe_barbs(vec2 e, vec2 id, float freq, float fl)
{
	float sx = e.x + fl * (0.5 + abs(e.x));
	float asx = abs(sx);
	// long silky strands, leaving the shaft at a shallow angle and curving out
	float bp = (asx - 0.32 * e.y - 0.05 * e.y * e.y) * freq * 1.25;
	bp += 0.6 * noise(vec2(bp * 0.5, e.y * 1.5 + id.x * 7.0));
	float aa = clamp(1.0 - fwidth(bp) * 1.2, 0.0, 1.0);
	float bh = fract(sin(floor(bp) * 17.13 + id.x * 3.7 + id.y * 9.1 + (sx > 0.0 ? 5.0 : 0.0)) * 43758.5453);
	float strand = 0.5 + 0.5 * cos(fract(bp) * 6.2832);
	strand = mix(0.45, pow(strand, 2.0), aa);
	// strands vary in length: the feather's edge is ragged
	float reach = smoothstep(2.0 + 0.5 * bh, 1.1, length(vec2(e.x, e.y * 0.8)));
	return vec3(strand * (0.6 + 0.4 * bh), bh, reach);
}

// the train's clocks: x = the breeze, y = the bloom; they run at the knobs' speeds, so turning a
// knob (or a sound driving it) changes the pace without a jolt
// @state clock 1x1 full
// @step tick -> clock
vec4 tick(vec2 uv)
{
	return clock(vec2(0.5)) + iDelta * vec4(0.35 + 0.6 * breeze, 0.01 + 0.08 * bloom, 0.0, 0.0);
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = vec2((uv.x - 0.5) * asp, 0.5 - uv.y);
	float t = iTime;
	vec4 clk = clock(vec2(0.5));
	float hp = (plumePalette - 0.5) * 0.25 + iHuePhase;
	// the fan's centre sits below the frame
	vec2 cen = vec2((fanCentre - 0.5) * asp, -1.25);
	vec2 p = q - cen;
	float r = length(p);
	float lr = log(r);
	float th = atan(p.x, p.y) / mix(1.3, 0.75, spread);
	// the breeze: slow waves run out along the fan
	float wave = sin(clk.x - lr * 5.0 + th * 2.0) + 0.5 * sin(clk.x * 2.4 - lr * 9.0 + 1.3);
	th += wave * (0.006 + 0.02 * breeze);
	// log-polar lattice: eyes keep their shape as they grow outward
	float cell = mix(0.24, 0.13, 1.0 - eyeSize);
	float a = th / cell;
	float b = (lr / cell - clk.y) / 0.8;
	// the two feathers around this point (each row sits in the gaps of the last); the nearer owns the eye
	float k0 = floor(b);
	float offA = 0.5 * mod(k0, 2.0);
	float offB = 0.5 * mod(k0 + 1.0, 2.0);
	vec2 idA = vec2(floor(a - offA + 0.5) + offA, k0);
	vec2 idB = vec2(floor(a - offB + 0.5) + offB, k0 + 1.0);
	// eye space: x across the feather, y along it toward the tip (eye radius ~1)
	vec2 eA = vec2((a - idA.x) / 0.34, (b - idA.y) * 0.8 / 0.46);
	vec2 eB = vec2((a - idB.x) / 0.34, (b - idB.y) * 0.8 / 0.46);
	bool nearA = dot(eA, eA) < dot(eB, eB);
	vec2 e = nearA ? eA : eB;
	vec2 id = nearA ? idA : idB;
	float eh = fract(sin(dot(id, vec2(12.9898, 78.233))) * 43758.5453);
	// each feather catches the light at its own angle as it sways
	float turn = clk.x * 0.6 + eh * 6.283 + wave * 1.4;
	float irk = 0.3 + 1.6 * iridescence;
	float kk = turn * irk;
	vec3 green = hsv2rgb(vec3(fract(0.3 + hp), 0.9, 0.85));
	vec3 gold = hsv2rgb(vec3(fract(0.14 + hp), 0.85, 0.95));
	vec3 teal = hsv2rgb(vec3(fract(0.46 + hp), 0.9, 0.75));
	vec3 bronzeC = hsv2rgb(vec3(fract(0.08 + hp), 0.85, 0.7));
	float freq = mix(8.0, 16.0, barbDetail);
	float flA = flutter * 0.04 * sin(t * 2.1 + eA.y * 3.0 + idA.x * 5.0 + idA.y * 2.0) * (0.3 + breeze);
	float flB = flutter * 0.04 * sin(t * 2.1 + eB.y * 3.0 + idB.x * 5.0 + idB.y * 2.0) * (0.3 + breeze);

	// the deeper plumage, glimpsed between the strands
	vec3 c = hsv2rgb(vec3(fract(0.43 + hp), 0.85, 0.1 + 0.08 * noise(vec2(a, b) * 3.0 + t * 0.1)));
	// loose barbs of both feathers, crossing where they overlap
	vec3 sA = fe_barbs(eA, idA, freq, flA);
	vec3 sB = fe_barbs(eB, idB, freq, flB);
	float lA = sA.x * sA.z;
	float lB = sB.x * sB.z;
	float lv = max(lA, lB);
	float lh = lA > lB ? sA.y : sB.y;
	float ky = lA > lB ? eA.y : eB.y;
	float k = sin(lh * 6.283 + kk * 0.8) * 0.8 + ky * 0.35 + wave * 0.5;
	vec3 barbCol = fe_irid(green, gold, k * irk);
	barbCol = mix(barbCol, bronzeC, 0.15 + 0.15 * sin(k * 1.3 + 2.0));
	barbCol = mix(barbCol, teal, 0.2 + 0.2 * sin(k * 0.9 + 4.0));
	barbCol = mix(barbCol, teal, 0.3 * smoothstep(-0.8, -1.8, ky));
	c = mix(c, barbCol, lv);

	// the eye: rings painted along the strands, sitting lower toward the shaft the deeper they go;
	// each feather tilts a little its own way, and the eye is a teardrop, broad at the top
	e = rot(e, (eh - 0.5) * 0.25 + wave * 0.06);
	e.x /= 1.0 + 0.16 * clamp(e.y, -1.0, 1.0);
	float d0 = length(e);
	vec2 ee = vec2(e.x, e.y + 0.24 * (1.0 - min(d0, 1.0)));
	float de = length(ee);
	vec3 so = nearA ? sA : sB;
	float bp = (e.y * 0.6 - 0.8 * abs(e.x) + 0.1 * e.x * e.x) * freq * 1.8;
	float aa = clamp(1.0 - fwidth(bp) * 1.2, 0.0, 1.0);
	float full = mix(0.92, 0.86 + 0.14 * cos(fract(bp) * 6.2832), aa);
	// each strand's coloured part ends at its own length: a soft, hairy fringe
	float fringe = 0.98 + 0.14 * so.y;
	float inEye = smoothstep(fringe, fringe - 0.04, de);
	vec3 core = mix(hsv2rgb(vec3(fract(0.7 + hp), 0.95, 0.2)), hsv2rgb(vec3(fract(0.66 + hp), 0.95, 0.55)), smoothstep(0.34, 0.0, length(ee - vec2(-0.06, 0.12))));
	vec3 blue = fe_irid(hsv2rgb(vec3(fract(0.5 + hp), 0.85, 1.0)), hsv2rgb(vec3(fract(0.58 + hp), 0.9, 1.0)), kk);
	vec3 bronze = fe_irid(hsv2rgb(vec3(fract(0.075 + hp), 0.9, 0.62)), hsv2rgb(vec3(fract(0.03 + hp), 0.8, 0.42)), kk + 1.0);
	vec3 ring = fe_irid(green, gold, kk + 2.0 + 0.8 * ee.y + 1.2 * ee.x * irk);
	vec3 rim = hsv2rgb(vec3(fract(0.1 + hp), 0.6, 0.85));
	// heart-shaped core, notched where the shaft comes in
	float dc = length(vec2(ee.x * 1.1, ee.y * 1.05)) + 0.2 * exp(-ee.x * ee.x * 30.0) * smoothstep(0.0, -0.3, ee.y);
	float dr = de + 0.03 * (so.y - 0.5);
	vec3 ec = mix(bronzeC, rim, smoothstep(1.02, 0.97, dr));
	ec = mix(ec, ring * (0.75 + 0.4 * smoothstep(0.92, 0.66, dr)), smoothstep(0.965, 0.935, dr));
	ec = mix(ec, bronze, smoothstep(0.67, 0.6, dr));
	ec = mix(ec, blue * (1.2 - 0.45 * smoothstep(0.36, 0.56, dr)), smoothstep(0.56, 0.5, dr));
	ec = mix(ec, core, smoothstep(0.42, 0.36, dc));
	vec4 inp = input(uv);
	ec = mix(ec, inp.rgb, inputMix * inp.a * smoothstep(0.42, 0.36, dc));
	// each eye domes a little: lit toward the top, a touch darker at the foot
	ec *= 0.85 + 0.3 * smoothstep(0.9, -0.2, length(ee - vec2(-0.25, 0.5)));
	// a soft shadow of the eye on the barbs around it
	c *= 1.0 - depthShade * 0.45 * smoothstep(1.5, 1.0, de) * (1.0 - inEye);
	// the shaft, a pale golden quill, running from below up into the eye's notch
	float shaft = smoothstep(0.03 + fwidth(a) * 4.5, 0.0, abs(e.x)) * smoothstep(-0.3, -0.45, ee.y);
	c = mix(c, hsv2rgb(vec3(fract(0.12 + hp), 0.35, 1.0)), shaft * 0.75);
	// past the rim the eye's colour runs out along its strands and fades into the loose barbs
	float bleed = smoothstep(1.45, 1.0, de) * (1.0 - inEye) * so.x * so.z;
	c = mix(c, mix(ring, bronzeC, 0.3) * 1.1, bleed * 0.7);
	c = mix(c, ec * full, inEye);
	// the sheen: a soft band of light sweeping over the fan as it sways, glinting on the strands
	float sh = 0.5 + 0.5 * sin(th * 4.0 - lr * 3.0 + t * 0.3 + wave * 0.8);
	c *= 0.85 + sheen * 0.5 * sh * sh;
	// where the light catches, the iridescence slides: green toward turquoise, gold toward green
	c = hue_rotate(c, 0.06 * irk * (sh * sh - 0.3));
	c += vec3(1.0, 0.95, 0.75) * sheen * 0.25 * pow(sh, 6.0) * mix(lv, full - 0.6, inEye);
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 g = gen(uv).rgb;
	float keep = smoothstep(0.97, 1.0, decay) * 0.85;
	vec3 o = prev(p).rgb;
	if (hueShift != 0.0)
		o = hue_rotate(o, hueShift);
	return vec4(mix(g, max(g, o), keep), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.3 * dot(q, q) * 1.6;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
