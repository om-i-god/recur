// Tunnel: a flight down a tiled neon tunnel. The walls are a polar texture of glowing coloured
// panels set in dark grout, ribs of light race toward you, and the far end burns as a hot
// coloured core. The tunnel twists as it goes and its cross-section morphs from round to square.
// The panels sit in glowing neon frames, and the feedback streams the brightest of them out over
// the dark panels, so the flight leaves comet tails behind every lit tile and frame.
// Core controls: Zoom / Rotate pull and spin the trails (Zoom outward = trails rush toward you),
// Decay sets how long a trail lasts, Hue Shift turns the trails' colour, Input Mix shows the
// input on the walls.
// Macros: 1 flight speed, 2 twist, 3 shape (round > square), 4 panels around, 5 palette,
// 6 trail length.

// @group Tunnel
uniform float flight = 0.5; // @range 0 1 @macro 1 @label "Flight Speed"
uniform float twist = 0.4; // @range -0.6 1.4 @macro 2 @label "Twist"
uniform float shape = 0.5; // @range 0 1 @macro 3 @label "Shape (Round > Square)"
uniform float panels = 14.0; // @range 6 22 @macro 4 @label "Panels Around"
uniform float tunnelPalette = 0.5; // @range 0 1 @macro 5 @label "Palette"
uniform float trailKeep = 0.93; // @range 0.86 1 @macro 6 @label "Trail Length"
// @group Walls
uniform float ribs = 3.0; // @range 1 6 @step 0.05 @label "Rows Along Depth"
uniform float grout = 0.14; // @range 0.04 0.3 @step 0.01 @label "Neon Frame Width"
uniform float hueSpread = 0.35; // @range 0 1 @step 0.01 @label "Panel Hue Spread"
uniform float coreGlow = 1.0; // @range 0 2 @step 0.05 @label "Core Glow"
// @group Trails
uniform float rush = 1.012; // @range 1 1.03 @step 0.001 @label "Trail Rush"
uniform float spin = 0.0; // @range -0.02 0.02 @step 0.001 @label "Trail Spin"

float tn_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec4 generate(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float t = iTime;
	// cross-section: p-norm from a circle (2) to a rounded square (10)
	float n = 2.0 + 8.0 * shape * shape;
	vec2 ap = abs(p) + 1e-4;
	float r = pow(pow(ap.x, n) + pow(ap.y, n), 1.0 / n);
	float z = 0.35 / max(r, 1e-3);
	float travel = t * (0.1 + 2.2 * flight);
	float a = atan(p.y, p.x) / 6.28318 + 0.5;
	vec2 w = vec2(a * floor(panels + 0.5) + twist * z * 0.6 + 0.03 * t, (z + travel) * ribs);
	vec2 cell = floor(w);
	vec2 f = fract(w);
	float h = tn_hash(mod(cell, vec2(floor(panels + 0.5), 4096.0)));
	// panels in grout, each panel lit from its own centre
	float edge = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y));
	float pane = smoothstep(grout * 0.5, grout * 0.5 + 0.06, edge);
	float hue = tunnelPalette + hueSpread * h + 0.04 * cell.y;
	vec3 col = hsv2rgb(vec3(fract(hue), 0.85 + 0.15 * h, 1.0));
	float glow = 0.65 + 0.35 * smoothstep(0.5, 0.0, length(f - 0.5));
	// racing ribs of light: every few rows a ring flashes white-hot
	float ribLight = smoothstep(0.75, 1.0, sin((z + travel) * ribs * 0.7 - t * 2.0) * 0.5 + 0.5);
	// about half the panels are lit neon, the rest are deep coloured glass the trails stream over
	float lit = step(0.45, fract(h * 7.31 + floor(cell.y * 0.5) * 0.37));
	vec3 deep = hsv2rgb(vec3(fract(tunnelPalette + 0.72 + 0.15 * h), 0.95, 0.5));
	col = mix(deep * glow, col * glow * (1.0 + 0.3 * step(0.85, h)), lit) + vec3(1.0, 0.95, 0.9) * ribLight * 0.45 * lit;
	col *= pane;
	// the frames between panels are neon bars in the complementary colour
	float bar = smoothstep(0.0, grout * 0.5, edge);
	col += hsv2rgb(vec3(fract(tunnelPalette + 0.5 + 0.1 * sin(z * 0.5 - t)), 0.75, 0.6 + 0.4 * bar)) * (1.0 - pane);
	// the far end: a hot coloured core that eats the tiles before they alias
	float core = exp(-r * 9.0);
	vec3 coreCol = hsv2rgb(vec3(fract(tunnelPalette + 0.12 + 0.05 * sin(t * 0.3)), 0.7, 1.0));
	col = mix(col, coreCol * 1.4 * coreGlow, smoothstep(0.08, 0.0, r) * min(coreGlow, 1.0));
	col += coreCol * core * coreGlow * 0.6;
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 d = uv - 0.5;
	vec2 p = rot(d, rotate + spin) / (zoom * rush) + 0.5;
	vec3 c = prev(p).rgb * (decay * trailKeep);
	c = hue_rotate(c, hueShift);
	// the brighter of trail and wall wins whole, so trails fill the grout without greying the panels
	vec3 g = gen(uv).rgb;
	c = mix(c, g, step(luma(c), luma(g)));
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}
