// Fractal Flame: an Electric-Sheep style fractal flame. Silky glowing filaments and translucent veils
// fold through each other, spiralling into curled petals and swallowtail sheets, tone-mapped by log
// density so the thickest threads burn white-hot and the thinnest veils glow softly in deep colour.
// The flame is the attractor of an iterated function system of six maps, each an affine transform
// followed by a nonlinear variation (spherical, swirl, julia, linear), plus a rotational
// symmetry; every map drifts slowly so the flame morphs continuously, sheet into sheet.
// Simulation: instead of the chaos game (a fragment shader cannot scatter points across the frame),
// the density itself is iterated: each pass, every texel of the density buffer gathers from its
// pre-images under the maps (the Frobenius-Perron transfer operator) weighted by each map's
// probability and Jacobian, so the buffer converges to the same invariant measure the chaos game
// histograms, with each map's colour index blended in as flames do. A 13x1 buffer holds the maps'
// parameters for the tick (so the per-texel pass does no trigonometry), a 1x1 buffer tracks the
// mean density for the log tone map, and a quarter-size buffer gathers the bloom.
// Core controls: Zoom / Rotate drift the glowing afterimage behind the flame, Decay sets how long
// that afterimage lasts, Hue Shift turns the palette over time, Saturation / Brightness grade it,
// Input Mix lets the input's bright areas glow through as a backdrop.
// Macros: 1 morph speed, 2 swirl, 3 symmetry, 4 palette, 5 exposure, 6 glow, 7 veils (how much soft
// haze surrounds the filaments), 8 shape (moves every map to another family of forms).

// @state ffDens 1
// @state ffStat 1x1 full
// @state ffMaps 13x1 full
// @state ffGlow 0.25
// @step ffParams -> ffMaps
// @step ffIterate -> ffDens
// @step ffMeasure -> ffStat
// @step ffBloom -> ffGlow

// @group Flame
uniform float morph = 0.5; // @range 0 1 @macro 1 @label "Morph Speed"
uniform float swirlAmt = 0.5; // @range 0 1 @macro 2 @label "Swirl"
uniform float symmetry = 0.5; // @range 0 1 @macro 3 @label "Symmetry"
uniform float ffPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float exposure = 0.5; // @range 0 1 @macro 5 @label "Exposure"
uniform float glowAmt = 0.5; // @range 0 1 @macro 6 @label "Glow"
uniform float veils = 0.5; // @range 0 1 @macro 7 @label "Veils"
uniform float shape = 0.5; // @range 0 1 @macro 8 @label "Shape"
// @group Look
uniform float folds = 2.0; // @range 1 6 @step 1 @int @label "Symmetry Folds"
uniform float flameScale = 1.2; // @range 0.6 1.6 @step 0.01 @label "Scale"
uniform float vibrance = 0.6; // @range 0 1 @step 0.05 @label "Vibrance"
uniform float afterDrift = 0.4; // @range 0 1 @step 0.05 @label "Afterglow Drift (Zoom / Rotate Strength)"

float ff_aspect() { return ffDensSize.x / ffDensSize.y; }

// world coordinates: y spans -1.25..1.25 at Scale 1
// the density buffer covers more than the frame (FF_SPAN), so no shape is cut at the frame edge
vec2 ff_toWorld(vec2 uv) { return (uv - 0.5) * vec2(ff_aspect(), 1.0) * 3.0; }
vec2 ff_toUv(vec2 w) { return w / 3.0 / vec2(ff_aspect(), 1.0) + 0.5; }
// the frame shows the middle of the buffer
vec2 ff_view(vec2 uv) { return (uv - 0.5) * (2.5 / 3.0) / flameScale + 0.5; }

float ff_time() { return iTime * mix(0.04, 0.32, morph) + shape * 7.3 + iSeed * 3.0; }

// density at world point w (zero beyond the frame, so nothing smears in from the edges)
vec4 ff_dens(vec2 w)
{
	// the buffer fades to zero over its outer 8% as it is written (ffIterate), so a sample beyond it
	// (clamped to the edge) reads nothing
	return ffDens(ff_toUv(w));
}

// one map's pull: x is the destination; var picks the variation's inverse; a = (angle, angle2, s1, s2),
// o the offset, p the map's probability, c its colour index (2 palette axes)
// one map's pull: y is the destination already carried back through the map's variation (whose
// Jacobian is J); mi, ow are the affine inverse and (offset, probability / det) from ffMaps, c the
// map's colour index (2 palette axes)
vec4 ff_pull(vec2 y, float J, vec4 mi, vec4 ow, vec2 c)
{
	// affine inverse (precomputed once per tick in ffMaps): z = Minv (y - o)
	vec2 v = y - ow.xy;
	vec4 d = ff_dens(mi.xy * v.x + mi.zw * v.y);
	return ow.z * J * vec4(0.5 * d.rg + 0.5 * c * d.a, 0.0, d.a);
}

// each map's share swells and fades on its own slow cycle, so the flame's character keeps shifting
float ff_share(float t, float k) { return 0.25 + 0.75 * smoothstep(-0.6, 0.9, sin(t * (0.21 + 0.05 * k) + k * 2.1)); }

// map i's affine part: (angle, angle2, scale1, scale2) and offset, drifting with t
vec4 ff_affine(float i, float t)
{
	if (i < 0.5)
		return vec4(0.3 + 0.9 * sin(t * 0.71), 1.1 * sin(t * 0.43 + 1.0), 0.9 + 0.06 * sin(t * 0.9), 0.32 + 0.1 * cos(t * 0.6));
	if (i < 1.5)
		return vec4(1.9 + 0.7 * sin(t * 0.52 + 2.0), 0.5 * cos(t * 0.31), 0.86 + 0.08 * cos(t * 0.77), 0.3 + 0.1 * sin(t * 0.41));
	if (i < 2.5)
		return vec4(-0.8 + 0.6 * cos(t * 0.47), 0.6 * sin(t * 0.39 + 1.0), 0.8 + 0.1 * sin(t * 0.83), 0.78 + 0.08 * cos(t * 0.57));
	if (i < 3.5)
		return vec4(2.6 + 0.5 * sin(t * 0.27), 0.8 * cos(t * 0.49), 0.55 + 0.1 * cos(t * 0.69), 0.92 + 0.05 * sin(t * 0.73));
	if (i < 4.5)
		return vec4(0.5 + 0.4 * sin(t * 0.23), 0.3 * cos(t * 0.37), 0.9 + 0.04 * sin(t * 0.51), 0.86 + 0.05 * cos(t * 0.44));
	return vec4(-2.2 + 0.5 * cos(t * 0.34), -0.7 * sin(t * 0.29), 0.28 + 0.08 * sin(t * 0.62), 0.8 + 0.1 * cos(t * 0.53));
}

vec2 ff_offset(float i, float t)
{
	if (i < 0.5)
		return vec2(0.55 * sin(t * 0.37), 0.4 * cos(t * 0.53));
	if (i < 1.5)
		return vec2(0.7 + 0.2 * sin(t * 0.29), -0.15 + 0.3 * sin(t * 0.61));
	if (i < 2.5)
		return vec2(-0.5 + 0.2 * cos(t * 0.33), 0.35 * sin(t * 0.45 + 2.0));
	if (i < 3.5)
		return vec2(-0.2 + 0.3 * sin(t * 0.58 + 1.0), -0.6 + 0.25 * cos(t * 0.36));
	if (i < 4.5)
		return vec2(0.35 * cos(t * 0.31 + 1.0), 0.3 * sin(t * 0.26));
	return vec2(-0.75 + 0.2 * sin(t * 0.41), 0.55 + 0.2 * cos(t * 0.35));
}

// once per tick, the six maps' parameters, so the per-texel iteration does no trigonometry:
// texel 2i = map i's inverse linear part (columns), texel 2i+1 = (offset, probability / det, 0);
// texel 12 = the symmetry rotation (cos, sin), its share and the per-pass keep
vec4 ffParams(vec2 uv)
{
	float k = floor(uv.x * 13.0);
	float t = ff_time();
	float ps = mix(0.08, 0.5, symmetry);
	if (k > 11.5) {
		float ang = -6.2832 / max(folds, 1.0);
		return vec4(cos(ang), sin(ang), ps, mix(0.995, 0.975, veils));
	}
	float i = floor(k * 0.5);
	vec4 a = ff_affine(i, t);
	if (k - 2.0 * i < 0.5) {
		// forward is rot(a.x) * diag(s) * rot(a.y); the inverse applied to the basis vectors
		vec2 c0 = rot(rot(vec2(1.0, 0.0), -a.x) / a.zw, -a.y);
		vec2 c1 = rot(rot(vec2(0.0, 1.0), -a.x) / a.zw, -a.y);
		return vec4(c0, c1);
	}
	float tot = 0.0;
	for (int j = 0; j < 6; j++)
		tot += ff_share(t, float(j));
	float p = (1.0 - ps) * ff_share(t, i) / tot;
	return vec4(ff_offset(i, t), p / (a.z * a.w), 0.0);
}

vec4 ffIterate(vec2 uv)
{
	vec2 x = ff_toWorld(uv);
	// the variations' inverses, each computed once and shared by the maps that use it
	float r2 = dot(x, x);
	float rs = max(r2, 0.0004);
	vec2 ySph = x / rs; // spherical: the inversion is its own inverse
	float jSph = 1.0 / (rs * rs);
	vec2 ySw = rot(x, -r2 * mix(0.3, 1.6, swirlAmt) * (1.0 + 0.35 * clamp(iMid, 0.0, 1.0))); // swirl keeps |x|
	vec2 yJu = vec2(x.x * x.x - x.y * x.y, 2.0 * x.x * x.y); // julia: a square root with a random sign
	float jJu = 2.0 * r2;
	vec4 acc = vec4(0.0, 0.0, 0.0, 0.0);
	acc += ff_pull(ySph, jSph, ffMapsAt(vec2(0.0, 0.0)), ffMapsAt(vec2(1.0, 0.0)), vec2(0.0, 0.2));
	acc += ff_pull(ySw, 1.0, ffMapsAt(vec2(2.0, 0.0)), ffMapsAt(vec2(3.0, 0.0)), vec2(0.35, 1.0));
	acc += ff_pull(yJu, jJu, ffMapsAt(vec2(4.0, 0.0)), ffMapsAt(vec2(5.0, 0.0)), vec2(0.7, 0.55));
	acc += ff_pull(yJu, jJu, ffMapsAt(vec2(6.0, 0.0)), ffMapsAt(vec2(7.0, 0.0)), vec2(1.0, 0.0));
	// a plain affine map: sharp shrinking copies that turn the sheets into feathered spirals
	acc += ff_pull(x, 1.0, ffMapsAt(vec2(8.0, 0.0)), ffMapsAt(vec2(9.0, 0.0)), vec2(0.85, 0.85));
	acc += ff_pull(ySw, 1.0, ffMapsAt(vec2(10.0, 0.0)), ffMapsAt(vec2(11.0, 0.0)), vec2(0.2, 0.7));
	// rotational symmetry: carries density and colour unchanged
	vec4 sy = ffMapsAt(vec2(12.0, 0.0));
	acc += sy.z * ff_dens(vec2(sy.x * x.x - sy.y * x.y, sy.y * x.x + sy.x * x.y));
	float seed = 0.01 * exp(-r2 * 1.5);
	vec2 e = smoothstep(vec2(0.0, 0.0), vec2(0.08, 0.08), uv) * smoothstep(vec2(1.0, 1.0), vec2(0.92, 0.92), uv);
	return (acc * sy.w + vec4(0.5 * seed, 0.5 * seed, 0.0, seed)) * (e.x * e.y);
}

// the mean density over the frame, smoothed (x), and its mean square root (y)
vec4 ffMeasure(vec2 uv)
{
	float m = 0.0;
	float n = 0.0;
	for (int j = 0; j < 12; j++) {
		for (int i = 0; i < 20; i++) {
			float a = ffDens((vec2(float(i), float(j)) + 0.5) / vec2(20.0, 12.0)).a;
			m += a;
			n += step(0.02, a);
		}
	}
	m /= max(n, 1.0);
	vec4 o = ffStatAt(vec2(0.0, 0.0));
	float k = o.x > 0.0 ? 0.05 : 1.0;
	return vec4(mix(o.x, m, k), n / 240.0, 0.0, 1.0);
}

// the bloom footprint, once per tick at quarter size: eight taps of the density 5 and 14 texels out
vec4 ffBloom(vec2 uv)
{
	vec2 h = ffDensTexel * 5.0;
	vec4 b = ffDens(uv + vec2(h.x, h.y)) + ffDens(uv + vec2(-h.x, h.y)) + ffDens(uv + vec2(h.x, -h.y)) + ffDens(uv - h);
	vec2 h2 = ffDensTexel * 14.0;
	b += ffDens(uv + vec2(h2.x, 0.0)) + ffDens(uv - vec2(h2.x, 0.0)) + ffDens(uv + vec2(0.0, h2.y)) + ffDens(uv - vec2(0.0, h2.y));
	return b * 0.125;
}

vec3 ff_palette(vec2 c)
{
	float h = ffPalette + iHuePhase;
	vec3 p1 = 0.5 + 0.5 * cos(6.2832 * (c.x * 0.8 + h + vec3(0.0, 0.18, 0.42)));
	vec3 p2 = 0.5 + 0.5 * cos(6.2832 * (c.y * 0.6 + h + 0.5 + vec3(0.55, 0.3, 0.05)));
	vec3 col = mix(p1, p2, 0.4);
	float l = luma(col);
	return max(mix(vec3(l, l, l), col, 1.0 + vibrance), vec3(0.0, 0.0, 0.0));
}

// the flame lit: log density, colour from the blended indices, a soft glow around the filaments
float ff_tone(float a, float mean)
{
	float g = mix(0.5, 2.5, exposure) * (1.0 + 0.6 * clamp(iKick, 0.0, 1.0));
	return log(1.0 + g * a / mean) / log(1.0 + g * 5.0);
}

vec3 ff_compose(vec2 uv0)
{
	vec2 uv = ff_view(uv0);
	vec4 d = ffDens(uv);
	float mean = max(ffStatAt(vec2(0.0, 0.0)).x, 1e-4);
	float v = ff_tone(d.a, mean);
	vec2 ci = d.rg / max(d.a, 1e-5);
	vec3 pc = ff_palette(ci);
	// gamma on the log density: veils stay dim and translucent, filaments stand out
	vec3 col = pc * pow(clamp(v, 0.0, 1.6), 1.15) * 1.5;
	// the bloom: the density over a wider footprint (gathered at quarter size in ffGlow)
	vec4 b = ffGlow(uv);
	float bv = ff_tone(b.a, mean);
	vec3 bc = ff_palette(b.rg / max(b.a, 1e-5));
	col += bc * pow(clamp(bv, 0.0, 1.6), 1.6) * mix(0.25, 1.1, glowAmt);
	// white-hot cores where the density piles up
	col += mix(pc, vec3(1.0, 0.97, 0.9), 0.6) * smoothstep(0.8, 1.35, v) * 0.8;
	return col;
}

vec4 generate(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }

vec4 feedback(vec2 uv)
{
	float h = ffPalette + iHuePhase;
	// a deep coloured ground, so the frame is never black between the veils
	vec2 q = (uv - 0.5) * vec2(ff_aspect(), 1.0);
	float gh = 0.7 + 0.1 * sin(6.2832 * h);
	vec3 ground = mix(hsv2rgb(vec3(gh, 0.9, 0.2)), hsv2rgb(vec3(gh + 0.1, 0.9, 0.06)), clamp(length(q) * 1.3, 0.0, 1.0));
	vec4 inp = input(uv);
	ground = mix(ground, inp.rgb * 0.6, inputMix * inp.a);
	vec3 c = ground + ff_compose(uv);
	vec2 p = rot(uv - 0.5, rotate * afterDrift) / pow(zoom, afterDrift) + 0.5;
	vec3 ghost = prev(p).rgb * (decay - 0.3);
	if (hueShift != 0.0)
		ghost = hue_rotate(ghost, hueShift * 0.5);
	return vec4(max(c, ghost), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l, l, l), c, saturation) * brightness;
	c = c / (1.0 + 0.2 * c);
	return vec4(c * 1.15, 1.0);
}
