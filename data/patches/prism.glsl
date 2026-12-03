// Prism: the picture split through a turning glass prism into chromatic ghosts. A big
// triangular prism hangs in the middle of the frame and slowly turns; everything is split into
// the spectrum along the prism's axis, so every edge fans out into red-to-violet copies of
// itself, and through the prism the picture is bent aside and spread far wider, its faces
// shaded and its edges catching bright glints. The ghosts keep coming: every frame splits the
// last one again and pulls it outward, so bright shapes leave long rainbow echoes that spread
// wider with every step and swing round as the prism turns.
// With an input selected the input is what gets split: Input Feed (1 by default) puts it in
// fully, by its own alpha. An input is split hard across the whole frame, not only through the
// glass, and throws wide spectral ghosts of its light to either side of the axis (warm one way,
// violet the other). Input Mix lays the clean, unsplit input back over the result on a
// square-law curve, so halfway still reads as split light. With no input, bold white rings,
// bars and a star drifting over a saturated colour ground are split instead.
// Core controls: Zoom / Rotate pull and turn the ghost echoes (Zoom outward = echoes stream
// toward you), Decay (with Ghosts) sets how long an echo lasts, Hue Shift turns the echoes'
// colour.
// Macros: 1 dispersion, 2 turn speed, 3 ghosts, 4 prism size, 5 refraction (how far the prism
// bends the picture), 6 echo spread, 7 palette (colour ground), 8 spectrum (pure > pastel).

// @group Prism
uniform float dispersion = 0.5; // @range 0 1 @macro 1 @label "Dispersion"
uniform float turnSpeed = 0.5; // @range 0 1 @macro 2 @label "Turn Speed"
uniform float ghosts = 0.5; // @range 0 1 @macro 3 @label "Ghosts"
uniform float prismSize = 0.5; // @range 0 1 @macro 4 @label "Prism Size"
uniform float refraction = 0.5; // @range 0 1 @macro 5 @label "Refraction"
uniform float echoSpread = 0.5; // @range 0 1 @macro 6 @label "Echo Spread"
uniform float prismPalette = 0.5; // @range 0 1 @macro 7 @label "Palette"
uniform float spectrum = 0.5; // @range 0 1 @macro 8 @label "Spectrum (Pure > Pastel)"
// @group Glass
uniform float showPrism = 1.0; // @range 0 1 @step 0.05 @label "Prism Visible"
uniform float edgeGlint = 0.6; // @range 0 1 @step 0.05 @label "Edge Glints"
uniform float outsideSplit = 0.5; // @range 0 1 @step 0.05 @label "Split Outside the Prism"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float shapeSpeed = 0.5; // @range 0 1 @step 0.05 @label "Shape Speed (no input)"

// no input: bold white rings, bars and a star drifting over a saturated colour ground
vec4 generate(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float t = iTime * (0.2 + 1.6 * shapeSpeed);
	vec3 c = mix(hsv2rgb(vec3(fract(prismPalette - 0.02), 0.9, 0.55)), hsv2rgb(vec3(fract(prismPalette + 0.1), 0.85, 0.72)), smoothstep(-0.7, 0.7, p.x + p.y * 0.5));
	float w = 0.0;
	// rings
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec2 ctr = vec2(sin(t * (0.31 + 0.1 * fi) + fi * 2.1) * 0.62, sin(t * (0.43 + 0.07 * fi) + fi * 1.3) * 0.3);
		float r = 0.08 + 0.05 * fi;
		w = max(w, smoothstep(0.02, 0.012, abs(length(p - ctr) - r)));
	}
	// bars sweeping across
	vec2 q = rot(p, 0.4 + 0.2 * sin(t * 0.2));
	w = max(w, smoothstep(0.012, 0.004, abs(fract(q.x * 1.6 + t * 0.06) - 0.5) - 0.012) * step(abs(q.y), 0.42));
	// a five-point star spinning
	vec2 s = rot(p - vec2(sin(t * 0.23) * 0.3, cos(t * 0.29) * 0.15), t * 0.5);
	float a = atan(s.y, s.x);
	float star = length(s) - 0.09 * (0.6 + 0.4 * cos(a * 5.0));
	w = max(w, smoothstep(0.004, -0.004, star));
	c = mix(c, vec3(1.0), w);
	return vec4(c, 1.0);
}

vec3 pr_source(vec2 uv)
{
	vec4 inp = input(uv);
	return mix(gen(uv).rgb, inp.rgb, inp.a * inputFeed);
}

// one band of the spectrum, k in 0..1 from red to violet
vec3 pr_band(float k)
{
	return hsv2rgb(vec3(k * 0.78, mix(1.0, 0.7, spectrum), 1.0));
}

// signed distance to an equilateral triangle of half-side r (negative inside)
float pr_tri(vec2 p, float r)
{
	float k = 1.7320508;
	p.x = abs(p.x) - r;
	p.y = p.y + r / k;
	if (p.x + k * p.y > 0.0)
		p = vec2(p.x - k * p.y, -k * p.x - p.y) * 0.5;
	p.x -= clamp(p.x, -2.0 * r, 0.0);
	return -length(p) * sign(p.y);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	float asp = iResolution.x / iResolution.y;
	vec2 pa = (uv - 0.5) * vec2(asp, 1.0);
	// the prism turns; it splits light along its axis
	float ang = iTime * mix(0.0, 0.6, turnSpeed) + 0.3;
	vec2 axis = vec2(-sin(ang), cos(ang));
	vec2 axisUV = axis / vec2(asp, 1.0);
	float R = mix(0.18, 0.46, prismSize);
	float sd = pr_tri(rot(pa, -ang), R);
	float inside = smoothstep(0.003, -0.003, sd);
	// through the prism the picture is bent aside along the axis and spread much wider
	// (an input is split hard everywhere, not only through the glass)
	float feedA = input(uv).a * inputFeed;
	float spread = mix(0.02, 0.16, dispersion) * mix(mix(outsideSplit, outsideSplit + 0.7, feedA), 1.8, inside);
	vec2 bent = uv + axisUV * inside * mix(0.0, 0.18, refraction);
	vec3 fresh = vec3(0.0);
	vec3 ghost = vec3(0.0);
	vec3 norm = vec3(0.0);
	vec2 zp = rot(uv - 0.5, rotate) / zoom + 0.5;
	float gstep = mix(0.003, 0.016, echoSpread);
	for (int i = 0; i < 7; i++) {
		float k = float(i) / 6.0;
		vec3 band = pr_band(k);
		float o = k - 0.5;
		fresh += band * pr_source(bent + axisUV * o * spread);
		ghost += band * prev(zp + axisUV * (o * 2.0 + 0.8) * gstep).rgb;
		norm += band;
	}
	fresh /= norm;
	ghost /= norm;
	// an input also throws spectral ghosts: wide copies of its light split off to either side of the
	// axis, warm one way and violet the other, laid over the picture like light through glass
	if (feedA > 0.0) {
		vec2 gd = axisUV * spread * 1.1 + vec2(axisUV.y, -axisUV.x) * spread * 0.3;
		float l1 = luma(pr_source(bent + gd));
		float l2 = luma(pr_source(bent - gd));
		vec3 sg = pr_band(0.02) * l1 * l1 + pr_band(0.7) * l2 * l2;
		vec3 base = fresh * mix(1.0, 0.8, feedA);
		fresh = mix(fresh, vec3(1.0) - (vec3(1.0) - base) * (vec3(1.0) - sg * 0.8), feedA);
	}
	// a little glass colour and facet shading inside the prism
	vec2 lp = rot(pa, -ang);
	float facet = 0.9 + 0.25 * smoothstep(-R, R, lp.x + lp.y * 0.6) + 0.2 * smoothstep(0.03, 0.0, abs(lp.x * 0.8 - lp.y * 0.5 - R * 0.1));
	fresh = mix(fresh, fresh * facet * vec3(1.1, 1.15, 1.3) + vec3(0.06, 0.08, 0.12), inside * showPrism);
	// glints along the prism's edges, rainbow-fringed
	float rim = exp(-abs(sd) * iResolution.y * 0.18) * showPrism * edgeGlint;
	fresh += mix(vec3(1.0), pr_band(fract(dot(pa, axis) * 2.0 + iTime * 0.1)), 0.5) * rim * 0.9;
	ghost = hue_rotate(ghost, hueShift);
	float keep = pow(decay, f60) * mix(0.5, 0.97, ghosts);
	vec3 c = max(fresh, ghost * keep);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// Input Mix: the clean input comes back on a square-law curve (halfway is a quarter), so the
	// split holds until the control is well up
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inputMix * inp.a);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(min(c, vec3(1.5)), 1.0);
}
