// Silk: huge slow folds of shot satin filling the frame, rippling as if a gentle wind were moving
// under the cloth. Long rounded folds run across the frame, bending and merging, with sharp soft
// creases between them falling into deep shadow; along every fold runs the satin's long
// anisotropic sheen, a streak of light stretched along the weave that slides over the crests as
// they roll. The cloth is shot silk: woven from two colours, it turns from one to the other as the
// folds tilt toward or away from you, so each fold glows one colour on its face and the other on
// its flanks. Slow ripples travel across the folds, and the sheen swells and thins slowly along
// each fold.
// The feedback buffer keeps a short silky smear of the moving cloth (the sheen leaves a soft trail
// as the folds roll), drawn over the freshly lit cloth each frame.
// Core controls: Zoom / Rotate pull and turn that smear, Decay sets how long it lasts, Hue Shift
// turns both of the shot colours, Input Mix prints the input onto the fabric (it follows the folds).
// Macros: 1 wind (how fast the folds roll), 2 ripples (waves running across the cloth), 3 fold depth,
// 4 palette (the shot colour pair), 5 fold size, 6 sheen, 7 shadow depth, 8 shot (how strongly the
// colour turns with the angle).

// @group Silk
uniform float silkWind = 0.5; // @range 0 1 @macro 1 @label "Wind"
uniform float silkRipple = 0.5; // @range 0 1 @macro 2 @label "Ripples"
uniform float foldDepth = 0.5; // @range 0 1 @macro 3 @label "Fold Depth"
uniform float silkPalette = 0.5; // @range 0 1 @macro 4 @label "Palette (Shot Pair)"
uniform float foldSize = 0.5; // @range 0 1 @macro 5 @label "Fold Size"
uniform float silkSheen = 0.5; // @range 0 1 @macro 6 @label "Sheen"
uniform float silkShadow = 0.5; // @range 0 1 @macro 7 @label "Shadow Depth"
uniform float shot = 0.5; // @range 0 1 @macro 8 @label "Shot (Two-Tone)"
// @group Light
uniform float lightAngle = 0.35; // @range 0 1 @step 0.01 @label "Light Direction"
uniform float weave = 0.5; // @range 0 1 @step 0.05 @label "Sheen Swell"
uniform float smearAmt = 0.5; // @range 0 1 @step 0.05 @label "Smear"

// the cloth's height at q (aspect space): long folds, bent and merged by a slow warp, with
// ripples running across them
float sk_height(vec2 q, float t)
{
	float sc = mix(2.6, 1.1, foldSize);
	vec2 p = q * sc;
	// a slow bend so the folds never run straight
	vec2 w = vec2(sin(p.y * 1.3 + t * 0.21) + 0.5 * sin(p.y * 2.3 - p.x * 0.9 - t * 0.17),
		      sin(p.x * 0.9 - t * 0.15) * 0.6);
	p += w * 0.32;
	float h = 0.0;
	// three families of folds, all roughly along the same lie of the cloth
	float s1 = dot(p, vec2(0.94, 0.34)) * 3.1 + t * 0.35;
	float s2 = dot(p, vec2(0.80, -0.60)) * 2.2 - t * 0.27 + 1.7;
	float s3 = dot(p, vec2(0.99, 0.12)) * 5.3 + t * 0.52 + 0.6 * sin(p.y * 2.0 + t * 0.3);
	// rounded crests, soft creases: |sin| softened at its V
	h += sqrt(sin(s1) * sin(s1) + 0.012) * 1.0;
	h += sqrt(sin(s2) * sin(s2) + 0.025) * 0.75;
	h += sqrt(sin(s3) * sin(s3) + 0.02) * 0.32;
	// ripples: shallow waves crossing the folds, travelling with the wind
	float rp = sin(dot(p, vec2(-0.3, 0.95)) * 7.0 - t * 1.6 + sin(p.x * 3.0) * 0.8);
	h += rp * 0.06 * silkRipple * (0.6 + 0.4 * sin(s1));
	return h * (0.25 + 0.75 * foldDepth);
}

vec3 sk_shot(float k, float ph)
{
	// the shot pair: two vivid hues a good way apart
	float ha = fract(0.92 + (silkPalette - 0.5) * 1.1 + ph);
	vec3 a = hsv2rgb(vec3(ha, 0.9, 1.0));
	vec3 b = hsv2rgb(vec3(fract(ha - 0.30), 1.0, 1.0));
	return mix(a, b, k);
}

vec4 sk_cloth(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	float t = iTime * (0.08 + 0.6 * silkWind) + 20.0;
	float e = 2.0 / iResolution.y;
	float h = sk_height(q, t);
	float hx = sk_height(q + vec2(e, 0.0), t);
	float hy = sk_height(q + vec2(0.0, e), t);
	vec2 g = vec2(hx - h, hy - h) / e;
	float hs = 0.42;
	vec3 n = normalize(vec3(-g * hs, 1.0));
	// the weave runs along the folds' lie
	vec3 lie = vec3(0.94, 0.34, 0.0);
	vec3 tang = normalize(lie - n * dot(lie, n));
	vec3 bit = cross(n, tang);
	float la = (lightAngle - 0.5) * 3.14159 - 0.9;
	vec3 L = normalize(vec3(cos(la) * 0.8, sin(la) * 0.8, 0.6));
	vec3 V = vec3(0.0, 0.0, 1.0);
	vec3 H = normalize(L + V);
	// diffuse with a soft wrap, and creases closing in on themselves
	float nl = dot(n, L);
	float dif = clamp((nl + 0.15) / 1.15, 0.0, 1.0);
	dif = pow(dif, 0.6 + 1.2 * silkShadow);
	float cav = clamp(h / (0.25 + 0.75 * foldDepth) / 2.0, 0.0, 1.0);
	float ao = mix(1.0, smoothstep(0.0, 0.8, cav), 0.3 + 0.5 * silkShadow);
	// satin: an anisotropic (Ward) highlight, long along the weave and tight across it, plus a
	// broad soft lobe
	float hT = dot(H, tang);
	float hB = dot(H, bit);
	float hN = max(dot(H, n), 0.05);
	// a slow, smooth swell of the sheen along the weave (low frequency, so it never shimmers)
	float streak = 1.0 + weave * 0.5 * (noise(vec2(dot(q, lie.xy) * 1.5, dot(q, vec2(-0.34, 0.94)) * 5.0)) - 0.5);
	float spec = exp(-((hT * hT) / 0.35 + (hB * hB) / 0.006) / (hN * hN)) * streak;
	float broad = exp(-((hT * hT) / 0.6 + (hB * hB) / 0.05) / (hN * hN));
	// the shot colour: the tilt of the cloth across the lie turns the hue
	float tilt = length(n.xy);
	float k = smoothstep(0.42 - 0.12 * shot, 0.62 + 0.1 * shot, tilt) * (0.4 + 0.6 * shot);
	vec3 base = sk_shot(k, iHuePhase);
	// the input printed on the cloth, following the folds
	vec2 pu = uv + n.xy * 0.03;
	if (inputMix > 0.0) {
		vec4 inp = input(pu);
		base = mix(base, inp.rgb * 1.2, inputMix * inp.a);
	}
	vec3 col = base * (0.2 + 1.25 * dif + 0.7 * broad * silkSheen) * ao;
	// a little colour bounce from the other thread in the shadows keeps them rich, not grey
	col += sk_shot(1.0 - k, iHuePhase) * 0.06 * (1.0 - dif) * ao;
	vec3 specCol = mix(vec3(1.0), base, 0.45);
	col += specCol * spec * (0.3 + 1.4 * silkSheen) * ao;
	return vec4(col, 1.0);
}

vec4 generate(vec2 uv)
{
	return sk_cloth(uv);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec3 c = gen(uv).rgb;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 ghost = prev(p).rgb;
	if (hueShift != 0.0)
		ghost = hue_rotate(ghost, hueShift);
	// only the bright sheen trails (the cloth itself stays crisp)
	float keep = pow(decay, f60) * smearAmt * 0.7 * step(0.001, dot(prev(uv).rgb, vec3(1.0)));
	vec3 trail = max(ghost - c, vec3(0.0)) * keep;
	return vec4(c + trail, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// a soft filmic shoulder so the sheen blooms instead of clipping
	c = c / (1.0 + c * 0.22) * 1.25;
	// a little extra colour in the lit faces
	c = mix(vec3(luma(c)), c, 1.12);
	c = max(c, vec3(0.0));
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.35 * dot(q, q);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
