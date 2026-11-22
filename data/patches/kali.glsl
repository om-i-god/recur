// Kali: a kaleidoscopic IFS (Kali's "abs / dot - offset" fold, 10 iterations) folded into
// N-way mirror symmetry. Glowing filaments on black; the feedback pulls the trails outward
// in a slow tunnel and turns their colour, so every filament leaves a rainbow wake.
// Macros: 1 fold scale, 2 offset, 3 colour cycle, 4 symmetry.

// @group Kali
uniform float foldScale = 2.0; // @range 1.0 3.0 @macro 1 @label "Fold Scale"
uniform float offset = 0.55; // @range 0.35 0.75 @macro 2 @label "Offset"
uniform float colourCycle = 0.5; // @range 0 1 @macro 3 @label "Colour Cycle"
uniform float symmetry = 5.0; // @range 2 8 @macro 4 @label "Symmetry"
// @group Trails
uniform float tunnel = 1.004; // @range 1 1.04 @step 0.001 @label "Tunnel"
uniform float swirl = 0.008; // @range -0.03 0.03 @step 0.001 @label "Swirl"
uniform float trailHue = 0.006; // @range 0 0.03 @step 0.001 @label "Trail Hue Drift"
uniform float trailKeep = 0.95; // @range 0.8 1 @step 0.005 @label "Trail Length"

vec2 kali_fold(vec2 p, float n)
{
	float seg = 6.28318 / n;
	float a = mod(atan(p.y, p.x) + 3.14159, seg) - 0.5 * seg;
	return vec2(cos(abs(a)), sin(abs(a))) * length(p);
}

vec4 generate(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	p = rot(p, iTime * 0.07);
	p = kali_fold(p, floor(symmetry + 0.5));
	vec3 q = vec3(p * foldScale, 0.25 * sin(iTime * 0.13));
	vec3 par = vec3(offset + 0.08 * sin(iTime * 0.18), 0.55, 0.8);
	float cyc = iTime * (0.01 + 0.15 * colourCycle);
	float last = 0.0;
	vec3 col = vec3(0.0);
	for (int i = 0; i < 10; i++) {
		q = abs(q) / dot(q, q) - par;
		float l = length(q);
		float edge = exp(-5.0 * abs(l - last));
		last = l;
		col += hsv2rgb(vec3(fract(float(i) * 0.09 + cyc), 0.85, 1.0)) * edge;
	}
	col = col * 0.5;
	return vec4(col * col, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 d = uv - 0.5;
	vec2 p = rot(d, rotate + swirl) / (zoom * tunnel) + 0.5;
	vec3 c = prev(p).rgb * (decay * trailKeep);
	c = hue_rotate(c, hueShift + trailHue);
	// the brighter of trail and fractal wins whole, so overlapping hues stay pure instead of greying
	vec3 g = gen(uv).rgb;
	c = mix(c, g, step(luma(c), luma(g)));
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}
