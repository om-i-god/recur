// Chrome: a pool of liquid metal, like mercury or the T-1000. Heavy blobs well up and slide
// through the surface while ripples run across it, and every curve mirrors a vivid studio
// around it: a hot coloured horizon, a saturated sky and floor, bright softbox bands that slide
// over the bulges and white glints on the crests. The metal is always reflecting colour, never
// grey. The feedback leaves a liquid ghost of the last frames behind the moving metal.
// Core controls: Zoom / Rotate pull and turn the liquid ghost, Decay sets how long it lasts,
// Hue Shift turns its colour, Input Mix shows the input over the metal.
// Macros: 1 flow speed, 2 blobs (flat pool > heavy droplets), 3 ripples, 4 environment colour,
// 5 metal tint (mercury > gold), 6 liquid smear.

// @group Metal
uniform float flow = 0.5; // @range 0 1 @macro 1 @label "Flow Speed"
uniform float blobs = 0.55; // @range 0 1 @macro 2 @label "Blobs (Pool > Droplets)"
uniform float ripple = 0.3; // @range 0 1 @macro 3 @label "Ripples"
uniform float envHue = 0.5; // @range 0 1 @macro 4 @label "Environment Colour"
uniform float metalTint = 0.0; // @range 0 1 @macro 5 @label "Metal Tint (Mercury > Gold)"
uniform float smear = 0.15; // @range 0 1 @macro 6 @label "Liquid Smear"
// @group Environment
uniform float bands = 0.6; // @range 0 1 @step 0.05 @label "Softbox Bands"
uniform float glint = 0.8; // @range 0 2 @step 0.05 @label "Glints"
uniform float relief = 1.0; // @range 0.3 2 @step 0.05 @label "Relief"
uniform float envSpread = 0.35; // @range 0 0.6 @step 0.01 @label "Ground Hue Offset"

// the surface's slope (dh/dx, dh/dy), worked out analytically so it costs one pass
vec2 cr_slope(vec2 p, float t)
{
	// a slow warp keeps the swell from looking like regular waves
	vec2 w = p + 0.28 * vec2(sin(p.y * 2.3 + t * 0.4), sin(p.x * 1.9 - t * 0.35));
	vec2 g = vec2(0.0);
	// the swell: travelling waves in several directions
	for (int i = 0; i < 4; i++) {
		float fi = float(i);
		float an = fi * 2.4 + 0.3 + 0.2 * sin(t * 0.1 + fi);
		float kf = 4.5 + 2.6 * fi;
		vec2 k = vec2(cos(an), sin(an)) * kf;
		float amp = 0.3 / kf / (1.0 + fi * 0.35);
		g += k * amp * cos(dot(k, w) + t * (0.8 + 0.3 * fi) + fi * 1.7);
	}
	g *= 1.1 - 0.6 * blobs;
	// heavy drops: metaballs, h = field / (field + 0.5): flat-topped, steep-rimmed beads
	float f = 0.0;
	vec2 gf = vec2(0.0);
	for (int j = 0; j < 6; j++) {
		float fj = float(j);
		vec2 c = vec2(0.62 * sin(t * (0.31 + 0.07 * fj) + fj * 1.9), 0.36 * cos(t * (0.27 + 0.05 * fj) + fj * 2.7));
		vec2 q = p - c;
		float s = 0.014 + 0.008 * sin(fj * 3.1 + t * 0.4);
		float den = dot(q, q) + 0.012;
		f += s / den;
		gf -= 2.0 * s * q / (den * den);
	}
	g += gf * (0.5 / ((f + 0.5) * (f + 0.5))) * (0.03 + 0.12 * blobs);
	// ripples running out from two drifting sources
	vec2 s1 = p - vec2(0.45 * sin(t * 0.21), 0.25 * cos(t * 0.33));
	vec2 s2 = p - vec2(-0.5 * cos(t * 0.17), 0.3 * sin(t * 0.29));
	float l1 = length(s1) + 0.001;
	float l2 = length(s2) + 0.001;
	g += (s1 / l1 * cos(l1 * 34.0 - t * 5.0) * 34.0 / (1.0 + l1 * 6.0) + s2 / l2 * cos(l2 * 29.0 - t * 4.3) * 29.0 / (1.0 + l2 * 6.0)) * 0.004 * ripple * smoothstep(0.0, 0.08, min(l1, l2));
	return g;
}

// dark yellows read as olive: lift the value of a deep colour as its hue nears yellow
vec3 cr_deep(float hue, float s, float v)
{
	float d = abs(fract(hue - 0.16 + 0.5) - 0.5);
	float y = exp(-d * d / 0.012);
	return hsv2rgb(vec3(fract(hue), s, mix(v, 1.0, 0.65 * y)));
}

vec3 cr_env(vec3 r, float h)
{
	// the classic chrome studio, in saturated colour: a hot ground that brightens toward a hard
	// horizon, a dark ridge line just above it, then a sky running from pale hot colour at the
	// horizon to deep colour overhead; the hues turn slowly around the room
	float el = r.y;
	float az = atan(r.x, r.z + 0.6);
	float hz = h + 0.06 * sin(az * 2.0);
	vec3 zenith = cr_deep(hz + 0.2, 0.95, 0.8);
	vec3 skyMid = hsv2rgb(vec3(fract(hz + 0.08), 0.9, 1.0));
	vec3 skyLow = hsv2rgb(vec3(fract(hz - 0.02), 0.55, 1.0));
	vec3 groundFar = hsv2rgb(vec3(fract(hz + envSpread + 0.2), 0.85, 1.0));
	vec3 groundNear = cr_deep(hz + envSpread + 0.05, 1.0, 0.32);
	vec3 c = mix(skyLow, skyMid, smoothstep(0.02, 0.3, el));
	c = mix(c, zenith, smoothstep(0.3, 0.9, el));
	// dark ridge above the horizon
	float ridge = smoothstep(0.0, 0.01, el) * smoothstep(0.04 + 0.02 * sin(az * 9.0), 0.028, el);
	c = mix(c, cr_deep(hz + 0.14, 1.0, 0.4), ridge * 0.9);
	vec3 g = mix(groundFar, groundNear, smoothstep(-0.02, -0.35, el));
	c = mix(g, c, smoothstep(-0.006, 0.006, el));
	c += vec3(1.0, 0.97, 0.9) * exp(-abs(el + 0.004) * 140.0) * 0.7;
	// softbox bands sliding around the room
	float sb = smoothstep(0.6, 0.92, sin(az * 5.0 + iTime * 0.3)) * smoothstep(0.35, 0.5, el);
	c = mix(c, hsv2rgb(vec3(fract(hz + 0.04), 0.3, 1.0)), sb * bands * 0.9);
	return c;
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	float t = iTime * (0.15 + 1.2 * flow);
	vec2 g = cr_slope(p, t) * relief;
	vec3 n = normalize(vec3(-g.x, -g.y, 1.0));
	// a tilted view of the pool: flat metal mirrors the low sky, slopes swing through the horizon
	vec3 v = normalize(vec3(0.0, 0.16, -1.0));
	vec3 r = v - 2.0 * dot(v, n) * n;
	vec3 c = cr_env(r, envHue + 0.1 * sin(iTime * 0.05));
	// metal tint: mercury reflects as-is, gold warms everything
	vec3 gold = vec3(1.0, 0.78, 0.32);
	c = mix(c, c * gold * 1.25, metalTint);
	// grazing slopes catch less light: the darker rims model each swell's shape
	c *= 0.6 + 0.4 * n.z * n.z * n.z;
	// crest glints
	vec3 sun = normalize(vec3(-0.35, 0.55, 0.75));
	float sp = pow(max(dot(r, sun), 0.0), 120.0) + pow(max(dot(r, normalize(vec3(0.5, 0.3, 0.8))), 0.0), 300.0);
	c += vec3(1.0) * sp * glint * 1.5;
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	vec2 d = uv - 0.5;
	vec2 sp = rot(d, rotate) / zoom + 0.5;
	vec3 c = prev(sp).rgb * decay;
	c = hue_rotate(c, hueShift);
	vec3 g = gen(uv).rgb;
	c = mix(g, c, smear * 0.75);
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}
