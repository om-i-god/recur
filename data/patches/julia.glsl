// Julia: an escape-time Julia set that keeps changing shape. Its parameter glides around the
// rim of the Mandelbrot set, so the fractal melts between dragons, spirals, rabbits and dust.
// Colour is orbit-trapped: every point remembers how close its orbit came to a trap (a cross
// and a ring), and those near misses light up as glowing tendrils and nested eyes in hot colour,
// laid over smooth bands of escape speed. The feedback lets the glowing traps smear out
// behind the morph.
// Core controls: Zoom / Rotate pull and turn the trails, Decay sets how long they last, Hue Shift
// turns the trails' colour, Input Mix shows the input over the fractal.
// Macros: 1 shape (where the parameter sits on its loop), 2 magnify, 3 trap (cross > ring),
// 4 palette, 5 morph speed, 6 trail length.

// @group Julia
uniform float shapeAngle = 0.5; // @range 0 1 @macro 1 @label "Shape"
uniform float magnify = 1.0; // @range 0.5 1.5 @macro 2 @label "Magnify"
uniform float trapMix = 0.5; // @range 0 1 @macro 3 @label "Trap (Cross > Ring)"
uniform float juliaPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float morphSpeed = 0.5; // @range 0 1 @macro 5 @label "Morph Speed"
uniform float trailKeep = 0.9; // @range 0.8 1 @macro 6 @label "Trail Length"
// @group Fractal
uniform float iterations = 40.0; // @range 16 64 @step 1 @int @label "Iterations"
uniform float radius = 0.7885; // @range 0.6 0.85 @step 0.005 @label "Parameter Loop Radius"
uniform float spinRate = 0.3; // @range 0 1 @step 0.05 @label "Spin"
// @group Colour
uniform float trapGlow = 1.0; // @range 0 2 @step 0.05 @label "Trap Glow"
uniform float bandRate = 0.5; // @range 0.1 1 @step 0.05 @label "Band Density"
uniform float ground = 0.7; // @range 0.3 1 @step 0.05 @label "Ground Brightness"

vec4 generate(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0) * 2.1 / magnify;
	float t = iTime * (0.02 + 0.2 * morphSpeed);
	p = rot(p, iTime * 0.05 * spinRate);
	float ca = 6.28318 * shapeAngle + t + 0.35 * sin(t * 1.7);
	vec2 c = vec2(cos(ca), sin(ca)) * radius;
	vec2 z = p;
	float trapX = 1e3;
	float trapR = 1e3;
	float tiX = 0.0;
	float tiR = 0.0;
	float n = 0.0;
	float escaped = 0.0;
	vec2 tp = vec2(0.3 * sin(t * 2.3), 0.3 * cos(t * 1.9));
	for (int i = 0; i < 64; i++) {
		if (float(i) >= iterations)
			break;
		z = vec2(z.x * z.x - z.y * z.y, 2.0 * z.x * z.y) + c;
		float r2 = dot(z, z);
		if (r2 > 256.0) {
			// smooth escape count
			n = float(i) + 1.0 - log2(log2(r2) * 0.5);
			escaped = 1.0;
			break;
		}
		vec2 q = z - tp;
		float dx = min(abs(q.x), abs(q.y));
		float dr = abs(length(q) - 0.45);
		if (dx < trapX) {
			trapX = dx;
			tiX = float(i);
		}
		if (dr < trapR) {
			trapR = dr;
			tiR = float(i);
		}
	}
	float trap = mix(trapX, trapR, trapMix);
	float ti = mix(tiX, tiR, step(0.5, trapMix));
	float h = juliaPalette - 0.35;
	// exterior: smooth bands of escape speed, brighter toward the set
	float e = n * 0.06 * bandRate;
	float stripe = 0.5 + 0.5 * sin(n * bandRate * 2.4 - t * 6.0);
	vec3 band = hsv2rgb(vec3(fract(h + 0.6 + e + 0.12 * stripe), 0.95 - 0.15 * smoothstep(8.0, 30.0, n), ground * (0.8 + 0.2 * stripe) + (1.0 - ground) * smoothstep(2.0, 24.0, n)));
	// interior: a deep complementary fill
	vec3 inner = hsv2rgb(vec3(fract(h + 0.05), 0.95, 0.55));
	vec3 col = mix(inner, band, escaped);
	// orbit traps: glowing near-misses, hued by the iteration of closest approach
	float g = exp(-trap * 14.0) * trapGlow;
	vec3 trapCol = hsv2rgb(vec3(fract(h + ti * 0.085), 0.85, 1.0));
	col = mix(col, trapCol * 1.2, clamp(g, 0.0, 1.0));
	col += vec3(1.0, 0.95, 0.85) * exp(-trap * 60.0) * 0.4 * trapGlow;
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 d = uv - 0.5;
	vec2 sp = rot(d, rotate) / zoom + 0.5;
	vec3 c = prev(sp).rgb * (decay * trailKeep);
	c = hue_rotate(c, hueShift);
	// the brighter of trail and fractal wins whole, so the glowing traps smear over the bands
	vec3 g = gen(uv).rgb;
	c = mix(c, g, step(luma(c), luma(g)));
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}
