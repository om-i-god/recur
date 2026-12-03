// Horizon: a retro neon landscape. A glowing grid floor scrolls toward a huge banded sun that
// sits on the horizon, yellow at its crown fading through orange to hot magenta, its lower half
// cut into stripes that slide slowly down. A ridge of mountains stands in front of it with neon
// rims, the sky runs from deep violet overhead to a pink haze at the horizon with twinkling
// stars, and the sun's light streaks down the floor as a shimmering reflection. The grid can
// bend like a road through hills.
// The feedback buffer streaks the scene out from the vanishing point, so the grid lines rush past
// with speed blur and the sun's rim and the stars leave short glowing tails.
// Core controls: Zoom pulls the speed streaks out of the vanishing point and Rotate rolls them
// (both scaled by Streak Strength), Decay (with Trails) sets how long a streak lasts, Hue Shift
// turns the whole palette over time, Saturation / Brightness grade the result, Input Mix shows
// the input in the sky behind the sun.
// Macros: 1 speed, 2 grid density, 3 horizon height, 4 sun size, 5 palette, 6 sun bands,
// 7 mountain height, 8 trails.

// @group Landscape
uniform float speed = 0.5; // @range 0 1 @macro 1 @label "Speed"
uniform float gridDensity = 0.5; // @range 0 1 @macro 2 @label "Grid Density"
uniform float horizonY = 0.5; // @range 0.35 0.65 @macro 3 @label "Horizon Height"
uniform float sunSize = 0.5; // @range 0 1 @macro 4 @label "Sun Size"
uniform float hzPalette = 0.5; // @range 0 1 @macro 5 @label "Palette"
uniform float sunBands = 0.5; // @range 0 1 @macro 6 @label "Sun Bands"
uniform float mountains = 0.5; // @range 0 1 @macro 7 @label "Mountain Height"
uniform float trails = 0.5; // @range 0 1 @macro 8 @label "Trails"
// @group Look
uniform float roadBend = 0.4; // @range 0 1 @step 0.05 @label "Road Bend"
uniform float lineWidth = 1.0; // @range 0.4 2.5 @step 0.05 @label "Line Width"
uniform float lineGlow = 0.6; // @range 0 1.5 @step 0.05 @label "Line Glow"
uniform float stars = 0.5; // @range 0 1 @step 0.05 @label "Stars"
uniform float reflection = 0.6; // @range 0 1 @step 0.05 @label "Sun Reflection"
uniform float streakStrength = 0.6; // @range 0 1 @step 0.05 @label "Streak Strength (Zoom / Rotate)"

float hz_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec3 hz_col(float h, float s, float v)
{
	return hsv2rgb(vec3(fract(h + hzPalette - 0.5 + iHuePhase), s, v));
}

// the ridge's height above the horizon at screen x (aspect units from the centre)
float hz_ridge(float x)
{
	float n = noise(vec2(x * 3.0 + 11.0, 0.5)) * 0.6 + noise(vec2(x * 7.0 + 3.0, 1.5)) * 0.3 + noise(vec2(x * 17.0, 2.5)) * 0.1;
	// a valley in the middle so the sun shows
	float side = smoothstep(0.05, 0.6, abs(x));
	return mountains * 0.22 * n * (0.35 + 0.65 * side);
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float x = (uv.x - 0.5) * asp;
	float y = uv.y - horizonY; // + below the horizon
	float t = iTime;
	vec3 c;
	if (y > 0.0) {
		// the floor: perspective grid
		float z = 0.18 / y;
		float travel = t * mix(0.3, 4.5, speed);
		float wz = z + travel;
		float dens = mix(2.0, 7.0, gridDensity);
		float bend = roadBend * 0.6 * (sin(wz * 0.35) + 0.5 * sin(wz * 0.13 + 1.0)) - roadBend * 0.6 * (sin(travel * 0.35) + 0.5 * sin(travel * 0.13 + 1.0));
		float wx = x * z * 2.0 + bend;
		vec2 g = vec2(wx, wz) * dens * 0.5;
		vec2 fw = abs(dFdx(g)) + abs(dFdy(g)) + 1e-4;
		vec2 dl = abs(fract(g) - 0.5) / fw;
		float lw = lineWidth;
		float ln = max(smoothstep(lw + 1.0, lw * 0.5, (0.5 / fw.x - dl.x)), smoothstep(lw + 1.0, lw * 0.5, (0.5 / fw.y - dl.y)));
		// lines thin out into a haze toward the horizon
		float far = smoothstep(0.0, 0.25, y);
		float glowL = exp(-(min(0.5 / fw.x - dl.x, 0.5 / fw.y - dl.y)) * 0.25) * lineGlow;
		vec3 base = hz_col(0.72, 0.9, 0.22 + 0.1 * far);
		vec3 lc = mix(hz_col(0.9, 0.85, 1.0), hz_col(0.55, 0.8, 1.0), 0.5 + 0.5 * sin(wz * 0.2));
		c = base + lc * (ln * far + glowL * 0.5 * far);
		c = mix(c, hz_col(0.92, 0.6, 1.0), exp(-y * 28.0) * 0.8);
		// the sun's reflection: a shimmering column under the sun
		float sx = x / (mix(0.12, 0.3, sunSize) * (1.0 + y * 2.0));
		float shimmer = 0.5 + 0.5 * sin(z * 30.0 - t * 4.0 + noise(vec2(x * 20.0, z * 4.0)) * 4.0);
		c += hz_col(0.08, 0.75, 1.0) * exp(-sx * sx * 3.0) * exp(-y * 4.0) * shimmer * reflection * 0.8;
	} else {
		float h = -y;
		// sky: violet overhead to a pink haze at the horizon
		vec3 top = hz_col(0.7, 0.9, 0.3);
		vec3 mid = hz_col(0.85, 0.85, 0.55);
		vec3 low = hz_col(0.95, 0.7, 0.95);
		c = mix(low, mid, smoothstep(0.0, 0.18, h));
		c = mix(c, top, smoothstep(0.15, 0.55, h));
		vec2 sp = floor(uv * iResolution / 2.0);
		float st = step(1.0 - 0.006 * stars, hz_hash(sp)) * (0.4 + 0.6 * sin(t * 2.0 + hz_hash(sp + 3.0) * 40.0)) * smoothstep(0.05, 0.3, h);
		c += vec3(1.0, 0.95, 1.0) * max(st, 0.0);
		vec4 inp = input(uv);
		c = mix(c, inp.rgb, inputMix * inp.a);
		// the banded sun
		float sr = mix(0.14, 0.36, sunSize);
		vec2 sc = vec2(x, h - sr * 0.55);
		float sd = length(sc);
		float v = clamp(sc.y / sr * 0.5 + 0.5, 0.0, 1.0); // 0 bottom .. 1 top
		vec3 sunc = mix(hz_col(0.93, 0.85, 1.0), hz_col(0.14, 0.75, 1.0), smoothstep(0.1, 0.9, v));
		float bandC = (1.0 - v) * 9.0 * (0.5 + sunBands) + t * 0.35;
		float gap = smoothstep(0.62, 0.55, v) * step(fract(bandC), mix(0.0, 0.55, sunBands) * (1.0 - v) * 1.6);
		float disc = smoothstep(sr, sr - 0.004, sd) * (1.0 - gap);
		c += hz_col(0.95, 0.7, 1.0) * exp(-max(sd - sr, 0.0) * 9.0) * 0.35;
		c = mix(c, sunc * 1.2, disc);
		// mountains in front, with neon rims
		float rh = hz_ridge(x);
		float m = smoothstep(rh + 0.002, rh - 0.002, h);
		vec3 mc = hz_col(0.75, 0.85, 0.28 + 0.2 * smoothstep(rh, 0.0, h));
		float rim = exp(-abs(h - rh) * 250.0);
		c = mix(c, mc, m);
		c += hz_col(0.52, 0.7, 1.0) * rim * step(0.001, rh) * 0.9;
	}
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 vp = vec2(0.5, horizonY);
	vec2 d = uv - vp;
	vec2 p = rot(d, rotate * streakStrength) / mix(1.0, zoom * 1.004, streakStrength) + vp;
	vec3 c = prev(p).rgb;
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	vec3 g = gen(uv).rgb;
	float keep = pow(decay, mix(3.0, 0.6, trails)) * mix(0.55, 0.9, trails);
	// the brighter wins, so streaks trail the lines without fogging the scene
	c = max(g, c * keep);
	c = mix(c, g, 0.35);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// soft scanlines
	c *= 0.93 + 0.07 * sin(uv.y * iResolution.y * 3.14159);
	c = c / (1.0 + c * 0.15) * 1.12;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
