// Quasicrystal: the interference of N plane waves crossing at equal angles, the pattern of a
// quasicrystal: perfectly ordered, N-fold symmetric about the centre, and never repeating anywhere.
// The sum of the waves is folded into bands, which draws it as a glowing lace: every band is a
// lit, raised filament of hot colour with a glassy sheen, laid over deep indigo enamel, and the
// colour walks from the centre outward through blue, magenta and amber. All the waves travel
// outward together, so star rosettes bloom from the centre and flow out through endless star and
// flower figures; a slow drift between the waves slides the figures, and the view breathes in and
// out and turns very slowly, so it never passes the same figure twice.
// The feedback buffer holds a soft bloom of the brightest filaments, carried by Zoom / Rotate.
// Core controls: Zoom / Rotate push and twist the bloom, Decay sets how long it lingers, Hue
// Shift turns the palette, Input Mix lays the input into the dark enamel between the bands.
// Macros: 1 flow (how fast the waves travel), 2 symmetry (number of waves, 5 to 9), 3 scale,
// 4 palette, 5 relief (how raised and glossy the bands are), 6 drift (how fast the figures
// slide), 7 glow, 8 crest filaments.

// @group Crystal
uniform float qcFlow = 0.5; // @range 0 1 @macro 1 @label "Flow"
uniform float symmetry = 7.0; // @range 5 9 @macro 2 @label "Symmetry (Waves)"
uniform float qcScale = 0.5; // @range 0 1 @macro 3 @label "Scale"
uniform float qcPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float relief = 0.5; // @range 0 1 @macro 5 @label "Relief"
uniform float drift = 0.5; // @range 0 1 @macro 6 @label "Drift"
uniform float glow = 0.5; // @range 0 1 @macro 7 @label "Glow"
uniform float contours = 0.5; // @range 0 1 @macro 8 @label "Crest Filaments"
// @group Look
uniform float breathe = 0.5; // @range 0 1 @step 0.05 @label "Breathe (Zoom Drift)"
uniform float turnSpeed = 0.3; // @range 0 1 @step 0.05 @label "Turn"
uniform float bands = 0.4; // @range 0.2 1 @step 0.05 @label "Colour Bands"
uniform float vignette = 0.5; // @range 0 1 @step 0.05 @label "Vignette"

// the field at p: x = the sum of the waves (-n..n), yz = its gradient
vec3 qc_field(vec2 p)
{
	float t = iTime;
	float n = symmetry;
	float k = mix(100.0, 36.0, qcScale);
	float h = 0.0;
	vec2 g = vec2(0.0);
	// every wave travels outward at the same pace, so the figure stays symmetric about the centre
	float ph = -t * (0.15 + 1.2 * qcFlow);
	for (int j = 0; j < 9; j++) {
		float fj = float(j);
		float wgt = clamp(n - fj, 0.0, 1.0);
		if (wgt <= 0.0)
			break;
		float a = 6.2831853 * fj / n;
		vec2 dir = vec2(cos(a), sin(a));
		// drift: a slow wander between the waves, which slides the figures without losing them
		float arg = k * dot(p, dir) + ph + drift * 0.3 * sin(t * 0.045 * (1.0 + fj * 0.29) + fj * 2.1);
		h += cos(arg) * wgt;
		g -= sin(arg) * k * dir * wgt;
	}
	return vec3(h, g);
}

// a jewel ramp: deep blue through magenta to amber and back (never the muddy greens); Palette and
// Hue Shift turn the whole ramp round the wheel
vec3 qc_pal(float x)
{
	float pal = (qcPalette - 0.5) * 0.6 + iHuePhase;
	float c = 0.5 - 0.5 * cos(6.2831853 * x);
	float h = 0.6 + 0.48 * c + pal;
	return hsv2rgb(vec3(fract(h), 0.88 - 0.12 * c, 1.0));
}

vec4 generate(vec2 uv)
{
	float t = iTime;
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float r = length(p);
	// the view breathes in and out and turns very slowly round the centre of symmetry: the scale
	// change carries it through figures it never repeats
	float zs = exp(0.35 * breathe * sin(t * 0.031) + 0.2 * breathe * sin(t * 0.017 + 1.0));
	p = rot(p, t * 0.015 * turnSpeed) * zs;
	vec3 f = qc_field(p);
	// fold the sum into bands: a triangle wave makes the crisp lace of the quasicrystal
	float u = f.x * 0.5 * bands;
	float tri = abs(fract(u) * 2.0 - 1.0);
	float band = floor(u + 0.5);
	vec2 gu = f.yz * 0.5 * bands * zs;
	// anti-aliasing: where a band is narrower than a pixel, settle toward its average
	float fw = length(gu) / iResolution.y * 2.0;
	float aa = smoothstep(0.35, 1.1, fw);
	// relief: each band is a ridge lit from the upper left
	float slope = (fract(u) < 0.5 ? 1.0 : -1.0);
	vec3 n = normalize(vec3(-gu * slope * (0.0015 + 0.006 * relief), 1.0));
	vec3 L = normalize(vec3(-0.45, 0.55, 0.7));
	float dif = clamp(dot(n, L), 0.0, 1.0);
	float spec = pow(clamp(dot(n, normalize(L + vec3(0.0, 0.0, 1.0))), 0.0, 1.0), 30.0);
	// colour: each band its own hue stepping round the wheel, glowing toward the band's crest
	float x = band * 0.07 + r * 0.35 + 0.015 * t;
	vec3 base = qc_pal(x + tri * 0.14);
	float lum = mix(pow(tri, 1.6), 0.4, aa);
	// the hollows between bands fall to deep indigo enamel, never to a muddy dark of the band colour
	vec3 deep = hsv2rgb(vec3(fract((qcPalette - 0.5) * 0.6 + iHuePhase + 0.7 + 0.05 * sin(x * 6.2831853)), 0.9, 0.3));
	vec3 col = mix(deep, base * 1.1, smoothstep(0.0, 0.75, lum)) * (0.6 + 0.55 * dif);
	col += mix(base, vec3(1.0), 0.6) * spec * (0.25 + 0.7 * relief) * (1.0 - aa);
	// the crest line of every band: a fine hot filament
	float wire = smoothstep(0.86, 1.0, tri) * (1.0 - aa) * contours;
	col += mix(qc_pal(x + 0.08), vec3(1.0), 0.45) * wire * 0.8;
	// the input, laid into the dark troughs between bands
	vec4 inp = input(uv);
	col = mix(col, inp.rgb, inputMix * inp.a * (1.0 - lum));
	// vignette toward the frame edge, so the centre rosette leads
	col *= 1.0 - vignette * 0.45 * smoothstep(0.35, 1.0, r);
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 2.5 / iResolution;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 c = prev(p).rgb * pow(decay * 0.9, f60);
	vec3 g = gen(uv + vec2(px.x, px.y)).rgb + gen(uv + vec2(-px.x, px.y)).rgb + gen(uv + vec2(px.x, -px.y)).rgb
		 + gen(uv - px).rgb;
	g = max(g * 0.25 - 0.7, 0.0);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	c += g * 0.15 * (0.3 + glow);
	return vec4(min(c, vec3(2.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = gen(uv).rgb + prev(uv).rgb * (0.4 + glow);
	c = c / (1.0 + max(luma(c) - 1.0, 0.0) * 0.5);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
