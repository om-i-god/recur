// Hyperspace: the jump to lightspeed. Thousands of stars stream out of a vanishing point and
// stretch into long coloured streaks as they rush past, hot white at the head and glowing in
// their own colour along the tail, over a deep saturated nebula that pours outward with them.
// The vanishing point drifts, so the whole star tunnel banks and swerves, and a bright bloom
// burns where the stars are born. The feedback pulls every frame outward from the vanishing
// point, so the streaks leave long radial wakes.
// Core controls: Zoom (times Trail Rush) pulls the wakes outward from the vanishing point, Rotate
// spins them, Decay sets how long a wake lasts, Hue Shift turns the wakes' colour, Input Mix shows
// the input over the stars.
// Macros: 1 warp speed, 2 star density, 3 streak length, 4 palette, 5 nebula, 6 vanishing point
// wander.

// @group Warp
uniform float warpSpeed = 0.5; // @range 0 1 @macro 1 @label "Warp Speed"
uniform float starDensity = 0.6; // @range 0 1 @macro 2 @label "Star Density"
uniform float streak = 0.5; // @range 0 1 @macro 3 @label "Streak Length"
uniform float hyperPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float nebula = 0.6; // @range 0 1 @macro 5 @label "Nebula"
uniform float wander = 0.4; // @range 0 1 @macro 6 @label "Vanishing Point Wander"
// @group Stars
uniform float starSize = 1.0; // @range 0.4 2.5 @step 0.05 @label "Star Size"
uniform float starHueSpread = 0.3; // @range 0 1 @step 0.01 @label "Star Hue Spread"
uniform float coreBloom = 1.0; // @range 0 2 @step 0.05 @label "Core Bloom"
// @group Trails
uniform float trailKeep = 0.9; // @range 0.7 1 @step 0.005 @label "Wake Length"
uniform float rushOut = 1.015; // @range 1 1.06 @step 0.001 @label "Trail Rush"

// dark yellows read as olive: lift the value of a deep colour as its hue nears yellow
vec3 hs_deep(float hue, float s, float v)
{
	float d = abs(fract(hue - 0.16 + 0.5) - 0.5);
	float y = exp(-d * d / 0.012);
	return hsv2rgb(vec3(fract(hue), s, mix(v, 1.0, 0.65 * y)));
}

vec2 hs_vanish()
{
	float t = iTime;
	return wander * vec2(0.22 * sin(t * 0.23) + 0.08 * sin(t * 0.61), 0.14 * cos(t * 0.17) + 0.05 * sin(t * 0.47));
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0) - hs_vanish();
	float r = length(p);
	float a = atan(p.y, p.x);
	float h = hyperPalette;
	float spd = 0.08 + 0.9 * warpSpeed;
	// nebula: clouds streaming outward along the rays, in deep saturated colour
	float lr = log(r + 0.02);
	// noise in angle has a seam at +-pi: blend a second copy whose seam sits at 0 instead
	float a2 = a < 0.0 ? a + 6.28318 : a;
	float ws = smoothstep(2.2, 3.0, abs(a));
	float ny = lr * 3.0 - iTime * spd * 2.5;
	float n1 = mix(noise(vec2(a * 2.5 + 7.0, ny)), noise(vec2(a2 * 2.5 + 7.0, ny)), ws);
	float n2 = mix(noise(vec2(a * 5.0 + 1.3, ny * 2.0)), noise(vec2(a2 * 5.0 + 1.3, ny * 2.0)), ws);
	float neb = n1 * 0.65 + n2 * 0.35;
	vec3 deep = hs_deep(h + 0.18, 0.95, 0.42);
	vec3 cloud = hsv2rgb(vec3(fract(h + 0.02 + 0.12 * n2), 0.9, 0.95));
	vec3 col = mix(deep, cloud, nebula * smoothstep(0.3, 0.85, neb));
	// bloom where the stars are born
	float bloom = exp(-r * 5.0) * coreBloom;
	col += hsv2rgb(vec3(fract(h + 0.42), 0.55, 1.0)) * bloom * 1.3;
	col += vec3(1.0) * exp(-r * 22.0) * coreBloom;
	// stars: per layer, one star per angular cell flying out along its ray
	float cells = floor(mix(70.0, 260.0, starDensity));
	float tailFrac = 0.04 + 0.85 * streak * (0.35 + 0.65 * warpSpeed);
	for (int L = 0; L < 3; L++) {
		float fl = float(L);
		float n = floor(cells * (1.0 + fl * 0.55));
		float ca = (a / 6.28318 + 0.5) * n;
		float id = floor(ca);
		float fa = fract(ca) - 0.5;
		float h1 = rc_hash(vec2(id, fl * 17.3 + 1.0));
		float h2 = rc_hash(vec2(id * 1.7 + 3.0, fl + 5.0));
		float h3 = rc_hash(vec2(id * 0.3 + 9.0, fl * 3.1));
		float z = fract(h1 - iTime * spd * (0.55 + 0.25 * fl + 0.3 * h3));
		z = max(z, 0.015);
		float rs = 0.045 / z;
		float tail = rs * tailFrac;
		float along = smoothstep(rs - tail, rs, r) * step(r, rs + 0.004);
		float headGlow = exp(-abs(r - rs) * 60.0 / (0.5 + rs));
		float perp = abs(fa) / n * 6.28318 * r;
		float w = (0.0012 + 0.0045 * rs) * starSize;
		float core = exp(-(perp * perp) / (w * w));
		float fadeIn = smoothstep(1.0, 0.7, z);
		float lit = core * max(along, headGlow) * fadeIn;
		vec3 sc = hsv2rgb(vec3(fract(h + 0.5 + (h2 - 0.5) * starHueSpread), 0.85 - 0.75 * core * along, 1.0));
		col += sc * lit * (1.4 + 0.8 * rs);
	}
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 vp = hs_vanish() / vec2(asp, 1.0) + 0.5;
	vec2 d = (uv - vp) * vec2(asp, 1.0);
	vec2 sp = rot(d, rotate) / (zoom * rushOut) / vec2(asp, 1.0) + vp;
	vec3 c = prev(sp).rgb * (decay * trailKeep);
	c = hue_rotate(c, hueShift);
	// stars and nebula stay crisp; the wakes only show where they outshine them
	vec3 g = gen(uv).rgb;
	c = max(c, g);
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}
