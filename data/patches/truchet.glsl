// Truchet: a hex Truchet tiling of thick glossy tubes. Every hex carries three arcs that join
// its edge midpoints, so the tiles link into endless winding loops; tiles keep turning a
// sixth of a turn at their own moments, breaking and re-linking the loops as the tiling
// morphs. Light pulses race along the tubes, and over the coloured hex floor the feedback
// leaves zooming echoes of the tubes behind.
// Core controls: Zoom / Rotate drive the echo tunnel, Decay sets the echo length, Hue Shift
// turns the echoes' colour, Input Mix shows the input on the floor.
// Macros: 1 tile size, 2 tube width, 3 morph speed, 4 palette, 5 pulse speed, 6 echo.

// @group Tiles
uniform float tileSize = 7.0; // @range 3 11 @macro 1 @label "Tile Count"
uniform float tubeWidth = 0.13; // @range 0.06 0.2 @macro 2 @label "Tube Width"
uniform float morphSpeed = 0.5; // @range 0 1 @macro 3 @label "Morph Speed"
uniform float tilePalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float pulseSpeed = 0.5; // @range 0 1 @macro 5 @label "Pulse Speed"
uniform float echo = 0.8; // @range 0.6 1 @macro 6 @label "Echo"
// @group Look
uniform float floorLevel = 0.55; // @range 0.1 0.9 @step 0.05 @label "Floor Brightness"
uniform float pulses = 3.0; // @range 0 8 @step 1 @int @label "Pulses per Arc"
uniform float tileDrift = 0.3; // @range 0 1 @step 0.05 @label "Tiling Drift"

float tr_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// pointy-top hex grid, inradius 0.5: xy = offset from the hex centre, zw = hex id
vec4 tr_hex(vec2 p)
{
	vec2 s = vec2(1.0, 1.7320508);
	vec4 hc = floor(vec4(p, p - vec2(0.5, 1.0)) / s.xyxy) + 0.5;
	vec4 h = vec4(p - hc.xy * s, p - (hc.zw + 0.5) * s);
	if (dot(h.xy, h.xy) < dot(h.zw, h.zw))
		return vec4(h.xy, hc.xy);
	return vec4(h.zw, hc.zw + 0.5);
}

vec4 generate(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0) * tileSize;
	p += vec2(iTime * 0.13, iTime * 0.07) * tileDrift;
	vec4 hx = tr_hex(p);
	vec2 q = hx.xy;
	vec2 id = hx.zw;
	float rnd = tr_hash(id * 1.31 + 0.7);
	// each tile turns a sixth at its own moment; the turn eases, then the tile rests
	float ph = iTime * (0.05 + 0.6 * morphSpeed) + rnd * 7.0;
	float turn = (floor(ph) + smoothstep(0.0, 0.35, fract(ph)) + floor(rnd * 2.0)) * 1.0471976;
	q = rot(q, turn);
	// three arcs centred on alternate corners (circumradius 1/sqrt3), radius half a side
	float rad = 0.2886751;
	float d = 9.0;
	float ang = 0.0;
	for (int k = 0; k < 3; k++) {
		float a = 0.5235988 + 2.0943951 * float(k);
		vec2 cp = q - vec2(cos(a), sin(a)) * 0.5773503;
		float dk = abs(length(cp) - rad);
		if (dk < d) {
			d = dk;
			ang = atan(cp.y, cp.x);
		}
	}
	float aa = 1.5 * tileSize / iResolution.y;
	float tube = smoothstep(tubeWidth + aa, tubeWidth, d);
	float x = clamp(d / tubeWidth, 0.0, 1.0);
	float bulge = sqrt(1.0 - x * x);
	// hue flows across the tiling; pulses of light run along each arc
	float h = tilePalette - 0.5 + 0.06 * (id.x + id.y * 0.7) * 0.25 + iTime * 0.02;
	float pulse = pow(0.5 + 0.5 * sin(ang * pulses * 2.0 - iTime * (1.0 + 8.0 * pulseSpeed) + rnd * 6.28), 6.0);
	vec3 tubeCol = hsv2rgb(vec3(fract(h), 0.9, 0.35 + 0.65 * bulge));
	tubeCol += hsv2rgb(vec3(fract(h + 0.12), 0.5, 1.0)) * pulse * bulge * 0.9;
	tubeCol += vec3(1.0) * pow(bulge, 12.0) * 0.35;
	// floor: each hex a deep complementary colour, darker toward its rim
	float hexd = max(abs(q.x), abs(q.x * 0.5 + q.y * 0.8660254));
	hexd = max(hexd, abs(q.x * 0.5 - q.y * 0.8660254));
	vec3 floorCol = hsv2rgb(vec3(fract(h + 0.5 + 0.08 * rnd), 0.85, floorLevel * (1.0 - 0.6 * smoothstep(0.3, 0.5, hexd))));
	// a soft shadow under the tubes
	floorCol *= 0.45 + 0.55 * smoothstep(tubeWidth, tubeWidth * 1.8, d);
	return vec4(mix(floorCol, tubeCol, tube), 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 c = prev(p).rgb * (decay * echo);
	c = hue_rotate(c, hueShift + 0.004);
	// the brighter of echo and tiling wins whole: tubes trail over the floor, hues stay pure
	vec3 g = gen(uv).rgb;
	c = mix(c, g, step(luma(c), luma(g)));
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}
