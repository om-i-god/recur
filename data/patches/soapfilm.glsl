// Soap Film: big soap bubbles drifting up through the frame in front of a soft, glowing, out-of-focus
// backdrop. A few large bubbles and some small ones overlap and sway as they rise; each is a
// clear sphere that bends the backdrop seen through it, with a crisp bright rim and the
// reflection of a four-paned window curving over its upper side (and a small one low on the
// other side). Their skins are thin film: the reflections and the rim are tinted by the film's
// interference colours, worked out from its thickness at three wavelengths, so they run in
// bands of magenta, gold, green and blue. Gravity drains each film: thin at the top, where it
// turns to clear black film, and thick, banded colour at the bottom, and slow eddies swirl the
// bands as the film flows.
// The feedback buffer keeps a short soft trail of the brightest glints (the rims and window
// reflections leave a faint streak as the bubbles rise), over the freshly drawn bubbles.
// Core controls: Zoom / Rotate pull and turn that trail, Decay sets how long it lasts, Hue Shift
// turns the backdrop's colours, Input Mix shows the input as the backdrop (bent by every bubble).
// Macros: 1 drift (how fast the bubbles rise and sway), 2 swirl (eddies in the film), 3 film
// thickness (thin pastel > thick banded), 4 backdrop palette, 5 bubble size, 6 bubbles (3 to 7),
// 7 reflections (window and rim), 8 refraction.

// @group Bubbles
uniform float sfDrift = 0.5; // @range 0 1 @macro 1 @label "Drift"
uniform float sfSwirl = 0.5; // @range 0 1 @macro 2 @label "Swirl"
uniform float sfThick = 0.5; // @range 0 1 @macro 3 @label "Film Thickness"
uniform float sfPalette = 0.5; // @range 0 1 @macro 4 @label "Backdrop Palette"
uniform float sfSize = 0.5; // @range 0 1 @macro 5 @label "Bubble Size"
uniform float sfCount = 5.0; // @range 3 7 @macro 6 @label "Bubbles"
uniform float sfReflect = 0.5; // @range 0 1 @macro 7 @label "Reflections"
uniform float sfRefract = 0.5; // @range 0 1 @macro 8 @label "Refraction"
// @group Look
uniform float sfIrid = 1.0; // @range 0.3 2 @step 0.05 @label "Film Colour"
uniform float sfBack = 0.5; // @range 0 1 @step 0.05 @label "Backdrop Brightness"
uniform float sfTrail = 0.35; // @range 0 1 @step 0.05 @label "Glint Trail"

float sf_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// bubble i: .xy centre (aspect space, y down), .z radius, .w a seed. Each bubble has a home in the
// composition (the big ones spread across the frame, the small ones between them) and wanders
// round it on a slow looping path, so the frame never empties
vec4 sf_bubble(float fi, float t, float asp)
{
	float big = fi < 2.5 ? 1.0 : 0.0;
	float r = big > 0.5 ? 0.25 + 0.08 * sf_hash(vec2(fi, 3.1)) : 0.06 + 0.07 * sf_hash(vec2(fi, 5.7));
	r *= 0.6 + 0.8 * sfSize;
	// fades in and out with the Bubbles count by growing from nothing
	r *= clamp(sfCount - fi, 0.0, 1.0);
	// homes: bigs at left-high, centre-low, right-high; smalls in the gaps
	vec2 home = big > 0.5 ? vec2(0.2 + 0.32 * fi, 0.36 + 0.26 * fract(fi * 0.5)) :
				 vec2(fract(0.1 + fi * 0.27), fract(0.2 + fi * 0.43));
	home.x = (0.08 + 0.84 * home.x) * asp;
	home.y = 0.15 + 0.7 * home.y;
	float s = sf_hash(vec2(fi, 9.2)) * 6.283;
	float sp = big > 0.5 ? 0.55 : 0.9;
	vec2 wander = vec2(sin(t * 0.13 * sp + s) * 0.2 + sin(t * 0.31 * sp + s * 2.0) * 0.06,
			   sin(t * 0.11 * sp + s * 1.7) * 0.15 + cos(t * 0.27 * sp + s) * 0.05);
	return vec4(home + wander * (big > 0.5 ? 1.0 : 1.6), r, sf_hash(vec2(fi, 4.4)) * 50.0);
}

// the out-of-focus backdrop: big soft drifting washes of colour
vec3 sf_backdrop(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = uv * vec2(asp, 1.0);
	float t = iTime * 0.03;
	float n1 = noise(q * 1.3 + vec2(t, -t * 0.7));
	float n2 = noise(q * 2.4 - vec2(t * 1.3, t * 0.4) + 5.0);
	float h0 = sfPalette + iHuePhase;
	vec3 top = hsv2rgb(vec3(fract(h0 + 0.12), 0.85, 0.55));
	vec3 low = hsv2rgb(vec3(fract(h0 + 0.42), 0.9, 0.7));
	vec3 c = mix(top, low, smoothstep(0.0, 1.0, uv.y + 0.4 * (n1 - 0.5)));
	// soft bright patches (sky through leaves, far lights)
	vec3 glowc = hsv2rgb(vec3(fract(h0 + 0.25 + 0.2 * n2), 0.7, 1.0));
	c = mix(c, glowc, smoothstep(0.5, 0.85, n1 * 0.6 + n2 * 0.5) * 0.7);
	c *= 0.5 + 0.9 * sfBack;
	if (inputMix > 0.0) {
		vec4 inp = input(uv);
		c = mix(c, inp.rgb, inputMix * inp.a);
	}
	return c;
}

// thin-film reflectance at thickness th (nm), with the angle's cosine inside the film
vec3 sf_film(float th, float ct)
{
	float o = 2.0 * 1.33 * th * ct * 3.14159;
	vec3 a = sin(o / vec3(650.0, 540.0, 450.0));
	vec3 b = sin(o / vec3(610.0, 510.0, 470.0));
	vec3 f = (a * a + b * b) * 0.5;
	float m = (f.r + f.g + f.b) / 3.0;
	return max(vec3(m) + (f - vec3(m)) * 1.6 * sfIrid, vec3(0.0));
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = uv * vec2(asp, 1.0);
	float t = iTime * (0.15 + 1.7 * sfDrift) + 30.0;
	float ft = iTime;
	// pass 1: the refraction offsets of every bubble over this pixel
	vec2 off = vec2(0.0);
	for (int i = 0; i < 7; i++) {
		vec4 b = sf_bubble(float(i), t, asp);
		vec2 l = (p - b.xy) / max(b.z, 0.001);
		float d2 = dot(l, l);
		if (d2 < 1.0) {
			float nz = sqrt(1.0 - d2);
			off -= l * (1.0 - nz) * b.z * (0.05 + 0.3 * sfRefract);
		}
	}
	vec3 col = sf_backdrop(uv + off / vec2(asp, 1.0));
	// pass 2: the films, back (small) to front (big)
	for (int i = 6; i >= 0; i--) {
		float fi = float(i);
		vec4 b = sf_bubble(fi, t, asp);
		vec2 l = (p - b.xy) / max(b.z, 0.001);
		// a slow wobble of the outline
		float ll = dot(l, l) + 0.0001;
		float c2 = (l.x * l.x - l.y * l.y) / ll;
		float s2 = 2.0 * l.x * l.y / ll;
		l *= 1.0 + 0.02 * (c2 * sin(ft * 1.3 + b.w) + s2 * cos(ft * 1.1 + b.w));
		float d2 = dot(l, l);
		if (d2 >= 1.0)
			continue;
		float r = length(l);
		float nz = sqrt(1.0 - d2);
		vec3 n = vec3(l, nz);
		// the film's thickness: drained thin at the top, thick at the bottom, swirled by eddies
		vec2 w = l * 1.6 + b.w;
		float sw = 0.3 + 1.2 * sfSwirl;
		w += sw * 0.6 * vec2(noise(w * 1.4 + vec2(ft * 0.11, 0.0)), noise(w * 1.4 + vec2(7.0, -ft * 0.09))) ;
		float eddy = noise(rot(l, ft * 0.07 * sw + b.w) * 2.3 + w * 0.8);
		float g = clamp(0.5 + 0.5 * (l.y + sw * 0.35 * (eddy - 0.5) + 0.08 * sin(l.x * 4.0 + ft * 0.4 + b.w)), 0.0, 1.0);
		float th = mix(5.0, 300.0 + 1100.0 * sfThick, pow(g, 1.8)) * (0.8 + 0.4 * eddy);
		float sinT = r / 1.33;
		float ct = sqrt(1.0 - sinT * sinT);
		vec3 film = sf_film(th, ct);
		// the black film at the top lets the backdrop straight through
		float fres = 0.04 + 0.96 * pow(1.0 - nz, 5.0);
		// the environment: a soft sky glow, a four-paned window up-left, a small one low right
		vec3 R = vec3(2.0 * nz * n.x, 2.0 * nz * n.y, 2.0 * nz * nz - 1.0);
		// a tall six-paned sash window, brighter toward its top (sky)
		vec2 wq = (R.xy - vec2(-0.42, -0.44)) / vec2(0.2, 0.34);
		float win = smoothstep(1.0, 0.88, abs(wq.x)) * smoothstep(1.0, 0.9, abs(wq.y));
		win *= smoothstep(0.04, 0.1, abs(wq.x));
		win *= smoothstep(0.03, 0.08, abs(fract(wq.y * 1.5 + 0.5) - 0.5) * 2.0 / 1.5 + 0.0) + step(0.98, abs(wq.y));
		win *= 0.75 + 0.35 * smoothstep(0.8, -0.8, wq.y);
		// only the near side of the sphere mirrors the room (past 45 degrees it would repeat)
		win *= smoothstep(0.05, 0.3, R.z);
		vec2 wq2 = (R.xy - vec2(0.55, 0.5)) / vec2(0.1, 0.08);
		float win2 = smoothstep(1.0, 0.6, length(wq2)) * 0.5;
		float env = 0.12 + 0.9 * fres + (win * 1.9 + win2 * 1.6) * (0.3 + 1.4 * sfReflect);
		vec3 refl = film * env * 1.5;
		// a crisp rim: the film seen edge-on
		float rim = smoothstep(0.9, 0.985, r) * smoothstep(1.0, 0.985, r);
		refl += (film * 0.6 + 0.4) * rim * (0.4 + 1.2 * sfReflect);
		// the body: a touch of absorption, so the bubble reads against bright backdrop too
		col *= 0.92 - 0.12 * fres;
		col += refl * smoothstep(1.0, 0.99, r);
	}
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec3 c = gen(uv).rgb;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 ghost = prev(p + vec2(0.0, 0.0015)).rgb;
	if (hueShift != 0.0)
		ghost = hue_rotate(ghost, hueShift);
	float keep = pow(decay, f60) * sfTrail * 0.6 * step(0.001, dot(prev(uv).rgb, vec3(1.0)));
	vec3 trail = max(ghost - c, vec3(0.0)) * keep;
	return vec4(c + trail, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	c = c / (1.0 + c * 0.2) * 1.1;
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.3 * dot(q, q);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
