// Galaxy: a grand-design spiral galaxy turning in a coloured nebula. A blazing gold bulge sits at
// the centre; around it a tilted disc carries two (or more) logarithmic spiral arms of blue-white
// stars with dark dust lanes on their inner edges. The arms are density waves: the pattern turns
// slowly while the stars themselves orbit faster near the core and slower outside, so the feedback
// smears every star, knot and dust cloud into orbit streaks that wind with the disc. Along the
// arms new stars are born in hot pink nebulae that flare up and cool to blue clusters.
// Core controls: Zoom slowly breathes the disc toward or away from you, Rotate adds to the orbit
// speed, Decay sets how long the orbit streaks last, Hue Shift turns the whole palette, Input
// Mix lays the input into the nebula behind the galaxy.
// Macros: 1 spin, 2 arm tightness (pitch), 3 star birth, 4 palette, 5 tilt, 6 bulge,
// 7 dust lanes, 8 streaks.

// @group Galaxy
uniform float spin = 0.5; // @range 0 1 @macro 1 @label "Spin"
uniform float pitch = 0.5; // @range 0 1 @macro 2 @label "Arms Open > Tight"
uniform float birth = 0.5; // @range 0 1 @macro 3 @label "Star Birth"
uniform float galaxyPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float tilt = 0.5; // @range 0 1 @macro 5 @label "Tilt"
uniform float bulge = 0.5; // @range 0 1 @macro 6 @label "Bulge"
uniform float dust = 0.5; // @range 0 1 @macro 7 @label "Dust Lanes"
uniform float streaks = 0.5; // @range 0 1 @macro 8 @label "Orbit Streaks"
// @group Disc
uniform float arms = 2.0; // @range 1 5 @step 1 @int @label "Arms"
uniform float discSize = 0.68; // @range 0.3 0.9 @step 0.01 @label "Disc Size"
uniform float nebula = 0.5; // @range 0 1 @step 0.05 @label "Background Nebula"
uniform float stars = 0.5; // @range 0 1 @step 0.05 @label "Field Stars"
uniform float exposure = 1.7; // @range 0.5 3 @step 0.05 @label "Exposure"

float gx_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// screen uv -> disc plane (the disc is tipped back by Tilt and turned a little on screen)
vec2 gx_disc(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	p = rot(p, 0.45);
	p.y /= mix(1.0, 0.38, tilt);
	return p / discSize;
}

vec2 gx_screen(vec2 q)
{
	vec2 p = q * discSize;
	p.y *= mix(1.0, 0.38, tilt);
	p = rot(p, -0.45);
	return p / vec2(iResolution.x / iResolution.y, 1.0) + 0.5;
}

// orbital angular speed: a flat rotation curve, so the inner disc laps the outer
float gx_omega(float r)
{
	return (0.15 + 0.9 * spin) / (r + 0.12);
}

vec4 generate(vec2 uv)
{
	vec2 q = gx_disc(uv);
	float r = length(q);
	float th = atan(q.y, q.x);
	float hue = galaxyPalette - 0.5 + iHuePhase;
	float t = iTime;
	// the density wave: logarithmic spiral arms turning at the (slow) pattern speed
	float tp = mix(0.25, 0.95, pitch);
	float m = floor(arms + 0.5);
	float pat = th - log(r + 0.02) / tp - t * 0.06 * (0.3 + spin);
	float wave = 0.5 + 0.5 * cos(m * pat);
	float arm = pow(wave, 3.0);
	// mottled star clouds along the arms (they get sheared into streaks by the feedback)
	vec2 sp = q * 9.0;
	float clump = noise(sp + vec2(t * 0.05, 0.0)) * 0.6 + noise(sp * 2.7) * 0.4;
	float disc = exp(-r * 2.2) * smoothstep(1.25, 0.6, r);
	float lane = pow(0.5 + 0.5 * cos(m * pat + 0.9), 6.0) * smoothstep(0.08, 0.3, r) * dust;
	vec3 armCol = hsv2rgb(vec3(fract(hue + 0.6), 0.65, 1.0));
	vec3 discCol = hsv2rgb(vec3(fract(hue + 0.72), 0.75, 1.0));
	vec3 c = discCol * disc * 0.35;
	c += armCol * arm * disc * (0.6 + 0.9 * clump) * 1.6;
	// dust: a deep red-brown absorption on the inner edge of each arm
	c *= 1.0 - 0.75 * lane;
	c += hsv2rgb(vec3(fract(hue + 0.02), 0.9, 0.25)) * lane * disc;
	// the bulge: a blazing gold core, flattened with the disc
	float b = exp(-r * mix(14.0, 5.0, bulge));
	c += hsv2rgb(vec3(fract(hue + 0.12), mix(0.75, 0.2, b), 1.0)) * (b * 2.2 + exp(-r * 40.0) * 2.0);
	// star birth: knots on the arms flare pink and cool to blue clusters
	vec2 kq = rot(q, -t * 0.06 * (0.3 + spin) / m) * 11.0;
	vec2 cell = floor(kq);
	vec2 jit = vec2(gx_hash(cell), gx_hash(cell + 7.3));
	vec2 kd = kq - cell - 0.2 - 0.6 * jit;
	float kh = gx_hash(cell + 3.1);
	float life = fract(t * (0.15 + 0.25 * kh) + kh * 9.0);
	float flare = smoothstep(0.0, 0.06, life) * exp(-life * 4.0);
	float onArm = smoothstep(0.35, 0.8, wave) * step(1.0 - 0.85 * birth, kh) * smoothstep(0.15, 0.3, r) * smoothstep(1.1, 0.7, r);
	float kd2 = dot(kd, kd);
	vec3 hot = mix(hsv2rgb(vec3(fract(hue + 0.88), 0.75, 1.0)), hsv2rgb(vec3(fract(hue + 0.58), 0.55, 1.0)), smoothstep(0.1, 0.5, life));
	c += hot * onArm * (flare * 3.0 + 0.25) * (exp(-kd2 * 90.0) + 0.25 * exp(-kd2 * 30.0));
	// background: a coloured nebula haze and field stars on the sky (not the disc plane)
	vec2 sk = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float neb = noise(rot(sk, 0.6) * 2.2 + vec2(t * 0.01, 0.0)) * 0.5 + noise(rot(sk, -0.9) * 3.7 + 5.0) * 0.3 + noise(sk * 7.1 - vec2(0.0, t * 0.015)) * 0.2;
	vec3 bg = mix(hsv2rgb(vec3(fract(hue + 0.75), 0.9, 0.55)), hsv2rgb(vec3(fract(hue + 0.5), 0.9, 0.5)), smoothstep(0.3, 0.7, neb));
	bg *= (0.35 + 0.6 * neb) * nebula * 1.9;
	vec2 sc = floor(uv * iResolution / 3.0);
	float st = step(1.0 - 0.006 * stars, gx_hash(sc)) * (0.5 + 0.5 * sin(t * 3.0 + gx_hash(sc + 1.7) * 40.0));
	bg += vec3(st);
	c += bg * (1.0 - smoothstep(0.0, 0.6, disc));
	return vec4(min(c * 0.5, vec3(1.0)), 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	// stars orbit: each point of the disc turns at its own speed, so the streaks wind
	vec2 q = gx_disc(uv);
	float r = length(q);
	// only the disc orbits: the sky behind it stays put
	float w = (gx_omega(r) * 0.0035 * smoothstep(1.15, 0.8, r) + rotate * 0.3) * f60;
	vec2 p = gx_screen(rot(q, -w));
	p = (p - 0.5) / pow(zoom, 0.25) + 0.5;
	vec3 tr = prev(p).rgb;
	if (hueShift != 0.0)
		tr = hue_rotate(tr, hueShift * 0.3);
	vec3 g = gen(uv).rgb * 2.0;
	vec4 inp = input(uv);
	g = mix(g, max(g, inp.rgb * 0.8), inp.a * inputMix);
	float keep = pow(mix(0.55, 0.94, streaks) * mix(0.85, 1.0, (decay - 0.8) / 0.2), f60);
	// a streak never outshines the newest light much: blend toward the fresh frame, keep the brighter trail
	vec3 c = mix(g, max(g, tr), keep);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	c = vec3(1.0) - exp(-c * exposure * 1.6);
	float l = luma(c);
	c = mix(vec3(l), c, saturation * 1.1) * brightness;
	return vec4(c, 1.0);
}
