// Aurora: rippling curtains of the northern lights over a starfield and a dark mountain ridge.
// Three curtains hang across the sky, each a folded ribbon whose lower hem burns green and whose
// tall rays fade up through cyan into magenta; the folds ripple sideways along the curtain and
// bright pulses run along the hem. The feedback buffer holds only the auroral light: every frame
// it drifts upward and sways, so the rays stream up into the sky as soft glowing veils behind
// the sharp hem. The night sky (a rich indigo to violet gradient with twinkling stars) and the
// ridge silhouette, rimmed in the aurora's own light and mirrored in a still lake, are laid
// under and over that light in the output.
// Core controls: Zoom / Rotate pull and turn the streaming veils (Zoom above 1 lifts them
// faster), Decay sets how long the veils linger, Hue Shift turns the veils' colour as they
// rise, Input Mix shows the input as the sky behind the curtains.
// Macros: 1 ripple speed, 2 curtain height, 3 fold (calm > crumpled), 4 palette, 5 brightness
// of the light, 6 veil (how far the light streams upward), 7 ray detail, 8 sky glow.

// @group Aurora
uniform float rippleSpeed = 0.5; // @range 0 1 @macro 1 @label "Ripple Speed"
uniform float curtainHeight = 0.5; // @range 0 1 @macro 2 @label "Curtain Height"
uniform float fold = 0.5; // @range 0 1 @macro 3 @label "Fold (Calm > Crumpled)"
uniform float auroraPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float glow = 1.0; // @range 0.4 1.6 @macro 5 @label "Light"
uniform float veil = 0.5; // @range 0 1 @macro 6 @label "Veil (Streaming Upward)"
uniform float rayDetail = 0.5; // @range 0 1 @macro 7 @label "Ray Detail"
uniform float skyGlow = 0.5; // @range 0 1 @macro 8 @label "Sky Glow"
// @group Night
uniform float curtains = 3.0; // @range 1 3 @step 1 @int @label "Curtains"
uniform float starDensity = 0.5; // @range 0 1 @step 0.05 @label "Stars"
uniform float ridgeHeight = 0.13; // @range 0.05 0.35 @step 0.01 @label "Ridge Height"
uniform float lake = 1.0; // @range 0 1 @step 1 @toggle @label "Lake Reflection"
uniform float skyHue = 0.72; // @range 0 1 @step 0.01 @label "Sky Hue"

float au_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// the horizon line (screen y, 0 = top): the lake starts here
float au_horizon()
{
	return lake > 0.5 ? 0.84 : 1.0;
}

// the ridge's top edge (screen y) at x
// noise() along a whole-number row y: there its two upper corners weigh nothing, so only the
// lower two are hashed (the same value, half the work)
float au_noise_row(float x, float y)
{
	float i = floor(x);
	float f = x - i;
	float u = f * f * (3.0 - 2.0 * f);
	return mix(rc_hash(vec2(i, y)), rc_hash(vec2(i + 1.0, y)), u);
}

// the ridge's shape, 0..1, at scene x
float au_ridge_r(float x)
{
	return 0.55 * noise(vec2(x * 3.0, 1.7)) + 0.3 * noise(vec2(x * 9.0, 4.2)) + 0.15 * noise(vec2(x * 27.0, 8.1));
}

// The ridge line and the veils' sway only change across x, so the generate pass works them out
// once per column in the bottom two rows (always dark: the curtains never come down that far):
// the bottom row holds the ridge (g + b / 255, 16-bit), the row above it the sway noise (g).
vec4 au_row(float u, float row)
{
	return gen(vec2(u, 1.0 - (row + 0.5) / iResolution.y));
}

// the ridge height at texture column u (snapped to the column's centre: the packed value can't blend)
float au_ridge(float u)
{
	float cu = (min(floor(u * iResolution.x), iResolution.x - 1.0) + 0.5) / iResolution.x;
	vec4 t = au_row(max(cu, 0.5 / iResolution.x), 0.0);
	return au_horizon() - ridgeHeight * (0.35 + 0.9 * (t.g + t.b / 255.0));
}

// the curtains' light at screen point p (aspect-scaled x, y 0 = top)
vec3 au_light(vec2 p, float asp)
{
	float t = iTime * (0.15 + 1.1 * rippleSpeed);
	vec3 acc = vec3(0.0);
	float n = floor(curtains + 0.5);
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		if (fi >= n)
			break;
		// the hem: a slow sweeping S-curve with crumpled folds running along it
		float x = p.x + fi * 1.7;
		float base = 0.42 + 0.12 * fi - 0.05 * curtainHeight + 0.07 * sin(x * 1.3 + t * 0.4 + fi * 2.0);
		float folds = (0.02 + 0.07 * fold) * sin(x * (5.0 + 3.0 * fold) - t * 1.6 + fi) +
			      (0.01 + 0.04 * fold) * sin(x * (13.0 + 6.0 * fold) + t * 2.3 + fi * 3.0);
		float height = (0.18 + 0.32 * curtainHeight) * (0.75 + 0.25 * sin(x * 0.9 + fi * 4.0 + t * 0.3));
		// the hem's noise moves it at most 0.02: skip the curtain before working it out when that
		// can't bring this pixel into it
		float above0 = base + folds - p.y;
		if (above0 < -0.06 || above0 > height * 1.6 + 0.02)
			continue;
		float hem = base + folds + 0.04 * (au_noise_row(x * 2.0 - t * 0.5, fi * 7.0) - 0.5);
		float above = hem - p.y;
		if (above < -0.04 || above > height * 1.6)
			continue;
		// a sharp lower hem, light falling off up the rays
		float hemEdge = smoothstep(-0.02, 0.006, above);
		float fall = exp(-max(above, 0.0) / height * 2.2);
		// vertical rays: bright striations that shimmer as the curtain moves
		float rs = 30.0 + 70.0 * rayDetail;
		float rn = noise(vec2(x * rs + folds * 40.0, t * 0.8 + fi * 11.0));
		float rays = 0.15 + 1.1 * rn * rn;
		rays *= 0.6 + 0.4 * au_noise_row(x * rs * 0.27 - t * 0.6, fi * 3.0);
		// pulses running along the hem
		float pw = 0.5 + 0.5 * sin(x * 4.0 - t * 3.0 + fi * 2.0);
		pw *= pw;
		float pulse = 0.75 + 0.5 * pw * pw;
		float k = hemEdge * fall * rays * pulse;
		// colour: green at the hem, cyan then magenta up the rays
		float up = clamp(above / height, 0.0, 1.0);
		float hue = auroraPalette - 0.12 + 0.05 * fi - 0.38 * up;
		vec3 col = hsv2rgb(vec3(fract(hue), 0.85 - 0.1 * up, 1.0));
		// a white-hot lower edge where the light is densest
		col += vec3(0.6, 0.7, 0.6) * smoothstep(0.03, 0.0, abs(above - 0.008)) * 0.5;
		acc += col * k * (1.0 - 0.18 * fi);
	}
	return acc * glow;
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = vec2(uv.x * asp, uv.y);
	float row = (1.0 - uv.y) * iResolution.y;
	if (row < 2.0) {
		if (row < 1.0) {
			float r = au_ridge_r(uv.x * asp);
			return vec4(0.0, floor(r * 255.0) / 255.0, fract(r * 255.0), 1.0);
		}
		return vec4(0.0, noise(vec2(uv.x * 6.0, iTime * 0.4)), 0.0, 1.0);
	}
	if (uv.y > au_horizon())
		return vec4(0.0, 0.0, 0.0, 1.0);
	return vec4(au_light(p, asp), 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	// the veils: last frame's light drifts upward and sways, so the rays stream up into the sky
	float sway = (au_row(uv.x, 1.0).g - 0.5) * 1.5;
	vec2 d = uv - vec2(0.5, 0.75);
	vec2 p = rot(d, rotate) / zoom + vec2(0.5, 0.75);
	p += vec2(sway, 0.6 + 2.2 * veil) * px * f60;
	vec3 c = prev(p).rgb;
	float keep = pow(decay * mix(0.88, 0.995, veil), f60);
	c *= keep;
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	// (the bottom two rows of the generate pass carry the ridge and sway, not light)
	vec3 g = (1.0 - uv.y) * iResolution.y < 2.0 ? vec3(0.0) : gen(uv).rgb;
	c = max(c, g) + g * 0.05;
	// nothing streams below the horizon
	c *= step(uv.y, au_horizon());
	return vec4(min(c, vec3(4.0)), 1.0);
}

// the night sky: indigo overhead, violet and rose toward the horizon, stars
vec3 au_sky(vec2 uv, float asp)
{
	float hz = au_horizon();
	float y = clamp(uv.y / hz, 0.0, 1.0);
	vec3 top = hsv2rgb(vec3(skyHue, 0.9, 0.26 + 0.14 * skyGlow));
	vec3 mid = hsv2rgb(vec3(fract(skyHue + 0.08), 0.85, 0.38 + 0.2 * skyGlow));
	vec3 low = hsv2rgb(vec3(fract(skyHue + 0.2), 0.75, 0.5 + 0.3 * skyGlow));
	vec3 c = mix(top, mid, smoothstep(0.0, 0.6, y));
	c = mix(c, low, smoothstep(0.55, 1.0, y));
	// stars, twinkling
	vec2 sp = uv * vec2(asp, 1.0) * 90.0;
	vec2 cell = floor(sp);
	float h = au_hash(cell);
	vec2 o = vec2(au_hash(cell + 3.1), au_hash(cell + 7.7)) - 0.5;
	float sd = length(fract(sp) - 0.5 - o * 0.6);
	float on = step(1.0 - 0.12 * starDensity, h);
	float tw = 0.6 + 0.4 * sin(iTime * (2.0 + 4.0 * h) + h * 40.0);
	c += vec3(0.9, 0.95, 1.0) * on * smoothstep(0.16, 0.0, sd) * tw * (1.0 - 0.6 * y);
	return c;
}

// the ridge's rock (worked out only where the ridge or its reflection is)
vec3 au_rock(float rx, float y, vec3 wash)
{
	float rockShade = 0.75 + 0.25 * noise(vec2(rx * 14.0, y * 30.0));
	return (hsv2rgb(vec3(fract(skyHue + 0.04), 0.8, 0.24)) + wash * 0.12) * rockShade;
}

vec4 output(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float hz = au_horizon();
	// the lake mirrors the sky and light, rippled
	vec2 su = uv;
	float inLake = step(hz, uv.y);
	if (inLake > 0.5) {
		float depth = uv.y - hz;
		su.y = hz - depth * 1.1;
		su.x += (noise(vec2(uv.x * 40.0, uv.y * 200.0 - iTime * 1.5)) - 0.5) * 0.012 * (1.0 + depth * 20.0);
	}
	vec3 sky = au_sky(su, asp);
	vec4 inp = input(su);
	sky = mix(sky, inp.rgb, inputMix * inp.a);
	vec3 light = prev(su).rgb;
	// the light washes the whole sky with its colour (airglow)
	vec3 wash = prev(vec2(su.x, 0.45)).rgb;
	vec3 c = sky + light + wash * 0.18 * skyGlow;
	// the ridge: deep silhouette with a rim lit by the aurora
	float rx = uv.x * asp;
	if (inLake > 0.5) {
		// the reflection of the ridge, then the lake's own tint
		float refl = step(su.y, hz) * step(au_ridge(su.x), su.y);
		if (refl > 0.0)
			c = mix(c, au_rock(rx, uv.y, wash), refl);
		c *= vec3(0.8, 0.9, 1.0) * 0.9;
	} else {
		float ry = au_ridge(uv.x);
		float m = smoothstep(ry - 0.002, ry + 0.002, uv.y);
		if (m > 0.0) {
			vec3 rim = wash * 0.8 + hsv2rgb(vec3(fract(auroraPalette - 0.12), 0.8, 0.35));
			c = mix(c, au_rock(rx, uv.y, wash), m);
			c += rim * 0.9 * smoothstep(0.012, 0.0, abs(uv.y - ry - 0.003)) * m;
		}
	}
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	c = c / (1.0 + c * 0.2) * 1.2;
	return vec4(c, 1.0);
}
