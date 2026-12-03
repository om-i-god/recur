// ASCII: the picture rendered as text-mode characters. The frame is a grid of character cells,
// and each cell shows one bitmap glyph from a sixteen-step ramp ( . , : - = + * o x % # & 8 M @)
// picked by how bright the picture is there, so the picture reads as dense type in its bright
// parts and sparse dots in its dark ones. Every glyph is drawn in the picture's own colour,
// boosted to full strength, over a darker block of the same colour (Colour Mode runs it from a
// green phosphor terminal to full colour). The screen is redrawn by a write head that sweeps
// down it row by row, a solid cursor block at its tip; the rows it has left behind fade until
// it comes round again, and now and then a cell is written with a wrong, off-colour character.
// The feedback buffer is the screen: rows keep what was last written to them until the write
// head returns.
// With an input selected the input is what gets typed: Input Feed (1 by default) puts it in
// fully, by its own alpha; an input's glyphs are picked by its colour strength as well as its
// brightness (so deep blues and reds still print as solid type) and drawn bright over near-black
// cells. Input Mix lays the clean input back over the result on a square-law curve, so halfway
// still reads as text. With no input, a turning rainbow swirl with two shaded spheres orbiting
// it is typed instead.
// Core controls: Decay (with Phosphor Fade) sets how fast old rows fade, Zoom / Rotate pull and
// turn the old rows before they are rewritten (softened by Drift), Hue Shift turns the colours.
// Macros: 1 character size, 2 refresh rate, 3 contrast, 4 colour mode (phosphor > full colour),
// 5 cell background, 6 phosphor fade, 7 glitch, 8 palette (phosphor hue and swirl colours).

// @group Text
uniform float charSize = 14.0; // @range 8 20 @macro 1 @label "Character Size (px)"
uniform float refreshRate = 2.5; // @range 0.5 4.5 @macro 2 @label "Sweeps / s"
uniform float contrast = 0.5; // @range 0 1 @macro 3 @label "Contrast"
uniform float colourMode = 0.5; // @range 0 1 @macro 4 @label "Colour Mode (Phosphor > Full)"
uniform float cellFill = 0.5; // @range 0 1 @macro 5 @label "Cell Background"
uniform float fade = 0.5; // @range 0 1 @macro 6 @label "Phosphor Fade"
uniform float glitch = 0.5; // @range 0 1 @macro 7 @label "Glitch"
uniform float asciiPalette = 0.5; // @range 0 1 @macro 8 @label "Palette"
// @group Screen
uniform float drift = 0.0; // @range 0 1 @step 0.05 @label "Drift (Zoom / Rotate Strength)"
uniform float cursor = 1.0; // @range 0 1 @step 0.05 @label "Cursor Block"
uniform float invertRamp = 0.0; // @range 0 1 @step 1 @toggle @label "Invert Ramp"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float shapeSpeed = 0.5; // @range 0 1 @step 0.05 @label "Shape Speed (no input)"

float as_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// no input: a turning rainbow swirl, banded light to dark, with two shaded spheres orbiting
vec4 generate(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float t = iTime * (0.2 + 1.6 * shapeSpeed);
	float r = length(p);
	float a = atan(p.y, p.x);
	float sw = a / 6.28318 + r * 1.6 - t * 0.12;
	float band = 0.5 + 0.5 * sin(sw * 6.28318 * 3.0);
	vec3 c = hsv2rgb(vec3(fract(asciiPalette + sw), 0.9, 0.3 + 0.7 * band * smoothstep(1.3, 0.2, r)));
	for (int i = 0; i < 2; i++) {
		float fi = float(i);
		vec2 ctr = vec2(cos(t * 0.5 + fi * 3.14159) * 0.45, sin(t * 0.5 + fi * 3.14159) * 0.22);
		float rad = 0.17 - 0.04 * fi;
		vec2 d = (p - ctr) / rad;
		float dd = dot(d, d);
		if (dd < 1.0) {
			vec3 n = vec3(d, sqrt(1.0 - dd));
			float lam = max(dot(n, normalize(vec3(-0.5, -0.5, 0.7))), 0.0);
			vec3 bc = hsv2rgb(vec3(fract(asciiPalette + 0.5 + fi * 0.2), 0.85, 1.0));
			c = bc * (0.08 + 0.92 * lam) + vec3(pow(lam, 30.0));
		}
	}
	return vec4(c, 1.0);
}

vec3 as_source(vec2 uv)
{
	vec4 inp = input(uv);
	return mix(gen(uv).rgb, inp.rgb, inp.a * inputFeed);
}

// the glyph ramp as 5x7 bitmaps: rows 0-3 in x (20 bits), rows 4-6 in y (15 bits)
vec2 as_glyph(float k)
{
	if (k < 0.5) return vec2(0.0, 0.0); // ' '
	if (k < 1.5) return vec2(0.0, 6336.0); // '.'
	if (k < 2.5) return vec2(0.0, 2182.0); // ','
	if (k < 3.5) return vec2(6336.0, 198.0); // ':'
	if (k < 4.5) return vec2(1015808.0, 0.0); // '-'
	if (k < 5.5) return vec2(31744.0, 31.0); // '='
	if (k < 6.5) return vec2(1020032.0, 132.0); // '+'
	if (k < 7.5) return vec2(1030816.0, 686.0); // '*'
	if (k < 8.5) return vec2(571392.0, 14897.0); // 'o'
	if (k < 9.5) return vec2(345088.0, 17732.0); // 'x'
	if (k < 10.5) return vec2(139891.0, 26402.0); // '%'
	if (k < 11.5) return vec2(359754.0, 10591.0); // '#'
	if (k < 12.5) return vec2(70950.0, 22837.0); // '&'
	if (k < 13.5) return vec2(476718.0, 14897.0); // '8'
	if (k < 14.5) return vec2(710513.0, 17969.0); // 'M'
	return vec2(718382.0, 30781.0); // '@'
}

// 1 where glyph k has a lit pixel at column gx (0-4), row gy (0-6)
float as_bit(float k, float gx, float gy)
{
	if (gx < 0.0 || gx > 4.0 || gy < 0.0 || gy > 6.0)
		return 0.0;
	vec2 g = as_glyph(k);
	float code = gy < 3.5 ? g.x : g.y;
	float idx = (gy < 3.5 ? gy : gy - 4.0) * 5.0 + gx;
	float v = floor(code / exp2(idx));
	return v - 2.0 * floor(v * 0.5);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 res = iResolution;
	vec2 fp = uv * res;
	float ch = floor(charSize * res.y / 720.0 + 0.5);
	vec2 cs = vec2(floor(ch * 0.6667 + 0.5), ch);
	vec2 cell = floor(fp / cs);
	float rows = ceil(res.y / cs.y);
	// the write head: which rows it passed over since the last frame
	float b1 = fract(iTime * refreshRate / 1.0);
	float b0 = fract((iTime - iDelta) * refreshRate);
	float rf = (cell.y + 0.5) / rows;
	float span = fract(b1 - b0);
	bool write = fract(rf - b0) < span || iFrame < 2.0;
	// old rows: fading, pulled and turned by Zoom / Rotate (softened by Drift)
	vec2 p = rot(uv - 0.5, rotate * drift) / mix(1.0, zoom, drift) + 0.5;
	vec3 old = hue_rotate(prev(p).rgb, hueShift) * pow(mix(1.0, decay, 0.1 + 0.6 * fade), f60);
	// an empty buffer is written in full at once
	if (dot(prev(uv).rgb, vec3(1.0)) < 0.0005)
		write = true;
	vec3 c = old;
	if (write) {
		// the cell's colour: the picture averaged over the cell
		vec2 cuv = (cell + 0.5) * cs / res;
		vec2 q = cs * 0.25 / res;
		vec3 s = (as_source(cuv + vec2(-q.x, -q.y)) + as_source(cuv + vec2(q.x, -q.y)) + as_source(cuv + vec2(-q.x, q.y)) + as_source(cuv + vec2(q.x, q.y))) * 0.25;
		s = hue_rotate(s, iHuePhase);
		// an input's glyphs follow its colour strength as well as its brightness, so saturated
		// colours (deep blue, red) still print as solid type instead of dropping to dots
		float feedA = input(cuv).a * inputFeed;
		float l = mix(luma(s), max(s.r, max(s.g, s.b)) * 0.85, 0.35 * feedA);
		float lv = clamp(pow(l, mix(1.6, 0.5, contrast)) * mix(1.0, 1.6, contrast), 0.0, 1.0);
		lv = mix(lv, 1.0 - lv, invertRamp);
		float k = floor(lv * 15.99);
		// glitch: now and then a cell is written with a wrong, off-colour character
		float sweep = floor(iTime * refreshRate);
		float gh = as_hash(cell + sweep * vec2(1.7, 3.9));
		float bad = step(1.0 - glitch * 0.07, gh);
		k = mix(k, floor(as_hash(cell * 1.3 + sweep) * 15.99), bad);
		// colours: the picture's own hue at full strength, or a phosphor tint
		vec3 hsv = rgb2hsv(s);
		vec3 full = hsv2rgb(vec3(fract(hsv.x + bad * 0.5), min(1.0, hsv.y * 1.3 + 0.25), 1.0));
		vec3 phos = hsv2rgb(vec3(fract(asciiPalette - 0.17), 0.8, 1.0));
		float cm = clamp(colourMode * 1.6, 0.0, 1.0);
		vec3 fg = mix(phos, full, cm);
		vec3 bg = fg * cellFill * mix(0.8, 0.3, feedA) * (0.4 + 0.6 * lv);
		fg *= mix(1.0, 1.25, feedA);
		// the glyph's pixel: 5x7 inside a 6x9 grid of the cell
		vec2 lc = fp - cell * cs;
		float gx = floor(lc.x / cs.x * 6.0);
		float gy = floor(lc.y / cs.y * 9.0) - 1.0;
		float on = as_bit(k, gx, gy);
		c = mix(bg, fg, on);
	}
	return vec4(max(c, vec3(0.0005)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// the cursor: a solid block riding the write head, drawn over the screen (never into it)
	vec2 res = iResolution;
	float ch = floor(charSize * res.y / 720.0 + 0.5);
	vec2 cs = vec2(floor(ch * 0.6667 + 0.5), ch);
	vec2 cell = floor(uv * res / cs);
	float rows = ceil(res.y / cs.y);
	float headRow = floor(fract(iTime * refreshRate) * rows);
	float cols = ceil(res.x / cs.x);
	float headCol = floor(fract(iTime * 0.37) * cols);
	if (cell.y == headRow && abs(cell.x - headCol) < 0.5 + 2.0 * cursor && cursor > 0.0)
		c = mix(c, vec3(1.0) - c * 0.5, cursor);
	// Input Mix: the clean input comes back on a square-law curve (halfway is a quarter), so the
	// type holds until the control is well up
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inputMix * inp.a);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
