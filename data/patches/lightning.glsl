// Lightning: a night thunderstorm. A heavy deck of billowing storm cloud hangs over a glowing
// horizon, its undersides lit by the glow; sheet lightning flickers inside it all the time, lighting
// one part of the deck then another, and slanting rain curtains hang beneath it. Jagged, branching
// bolts crack down from the deck to the hills, flicker through two or three return strokes and
// vanish, flooding the cloud around them with light; each leaves a glowing afterimage that slowly
// blooms outward and cools from white through the afterglow colour (violet by default) as it fades.
// The far ridge and the near hills catch every flash along their rims.
// The feedback buffer holds only the bolts' light: each frame keeps a softly widened copy of the
// last, with the channels outside the afterglow colour fading faster, which is what tints the
// ghosts. The storm sky and hills are drawn under it in the output.
// Core controls: Zoom / Rotate pull and turn the afterimages, Decay sets how long they last,
// Hue Shift turns them as they fade, Input Mix shows the input as the storm sky, lit by the
// flashes.
// Macros: 1 strike rate (bolts and sheet flashes), 2 branching, 3 jaggedness, 4 bolt colour, 5 afterglow colour,
// 6 afterglow length, 7 bolt width, 8 cloud glow.

// @group Storm
uniform float strikeRate = 0.5; // @range 0 1 @macro 1 @label "Strike Rate"
uniform float branching = 0.5; // @range 0 1 @macro 2 @label "Branching"
uniform float jagged = 0.5; // @range 0 1 @macro 3 @label "Jaggedness"
uniform float boltHue = 0.58; // @range 0.33 0.83 @macro 4 @label "Bolt Colour"
uniform float afterHue = 0.8; // @range 0.55 1.05 @macro 5 @label "Afterglow Colour"
uniform float afterglow = 0.5; // @range 0 1 @macro 6 @label "Afterglow Length"
uniform float boltWidth = 0.5; // @range 0 1 @macro 7 @label "Bolt Width"
uniform float cloudGlow = 0.5; // @range 0 1 @macro 8 @label "Cloud Glow"
// @group Sky
uniform float skyHue = 0.74; // @range 0 1 @step 0.01 @label "Sky Hue"
uniform float cloudSpeed = 0.3; // @range 0 1 @step 0.05 @label "Cloud Speed"
uniform float bloom = 0.5; // @range 0 1 @step 0.05 @label "Afterimage Bloom"
uniform float hills = 1.0; // @range 0 1 @step 1 @toggle @label "Hills"

float lt_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// piecewise-linear 1D noise in -0.5..0.5: straight segments with sharp kinks, like a bolt
float lt_kink(float x, float seed)
{
	float i = floor(x);
	float f = x - i;
	return mix(lt_hash(vec2(i, seed)), lt_hash(vec2(i + 1.0, seed)), f) - 0.5;
}

float lt_jag(float s, float seed)
{
	float j = 0.5 + jagged;
	return (lt_kink(s * 5.0, seed) * 0.2 + lt_kink(s * 13.0, seed + 1.3) * 0.08 * j + lt_kink(s * 34.0, seed + 2.7) * 0.03 * j) * j;
}

// the strike clock of slot i: x = seconds since this strike began, y = the strike's seed
vec2 lt_clock(float fi)
{
	float period = mix(2.0, 0.45, strikeRate) * (1.0 + 0.37 * fi);
	float tt = iTime / period + fi * 0.43 + 0.82;
	float cyc = floor(tt);
	return vec2(fract(tt) * period, cyc * 1.73 + fi * 9.1 + 0.5);
}

// the flash brightness of a strike at this age: a first stroke and two return strokes
float lt_flash(float age)
{
	float a = exp(-age * 14.0);
	a += 0.8 * exp(-max(age - 0.09, 0.0) * 18.0) * step(0.09, age);
	a += 0.6 * exp(-max(age - 0.21, 0.0) * 16.0) * step(0.21, age);
	return a * step(age, 0.55);
}

// the bolt's top x, foot x and foot y (aspect-scaled)
vec3 lt_ends(float seed, float asp)
{
	float x0 = (0.12 + 0.76 * lt_hash(vec2(seed, 1.0))) * asp;
	float x1 = x0 + (lt_hash(vec2(seed, 2.0)) - 0.5) * 0.6;
	float y1 = 0.82 + 0.1 * lt_hash(vec2(seed, 3.0));
	return vec3(x0, x1, y1);
}

// distance from p to the bolt of this seed and its branches, as glow
float lt_bolt(vec2 p, float seed, float asp)
{
	vec3 e = lt_ends(seed, asp);
	float y0 = -0.05;
	float span = e.z - y0;
	float s = clamp((p.y - y0) / span, 0.0, 1.0);
	float ds = 0.004;
	float x = mix(e.x, e.y, s) + lt_jag(s, seed);
	float xn = mix(e.x, e.y, s + ds) + lt_jag(s + ds, seed);
	float slope = (xn - x) / (ds * span);
	float d = abs(p.x - x) / sqrt(1.0 + slope * slope);
	d = max(d, max(y0 - p.y, p.y - e.z));
	float w = 0.0015 + 0.004 * boltWidth;
	float g = smoothstep(w * 1.5, 0.0, d) * 1.6 + exp(-d / (w * 3.0)) * 0.7 + exp(-d * 18.0) * 0.18;
	// branches fork off the main channel and wander down to the side, thinning as they go
	for (int b = 0; b < 4; b++) {
		float fb = float(b);
		float hb = lt_hash(vec2(seed + fb * 3.1, 7.0));
		if (fb >= 1.0 + 3.0 * branching)
			break;
		float sb = 0.12 + 0.55 * hb;
		float by0 = y0 + sb * span;
		float bx0 = mix(e.x, e.y, sb) + lt_jag(sb, seed);
		float blen = (0.15 + 0.3 * lt_hash(vec2(seed + fb, 8.0))) * (0.6 + 0.6 * branching);
		float side = lt_hash(vec2(seed + fb, 9.0)) > 0.5 ? 1.0 : -1.0;
		float u = (p.y - by0) / blen;
		if (u < -0.02 || u > 1.02)
			continue;
		float bseed = seed + fb * 17.0 + 4.0;
		float bx = bx0 + side * u * blen * (0.6 + 0.8 * hb) + lt_jag(u * 0.7, bseed) * 0.6 * u;
		float bxn = bx0 + side * (u + 0.01) * blen * (0.6 + 0.8 * hb) + lt_jag((u + 0.01) * 0.7, bseed) * 0.6 * (u + 0.01);
		float bsl = (bxn - bx) / (0.01 * blen);
		float bd = abs(p.x - bx) / sqrt(1.0 + bsl * bsl);
		bd = max(bd, max(-u, u - 1.0) * blen);
		float fade = 1.0 - u * 0.8;
		float bw = w * (0.8 - 0.5 * u);
		g += (smoothstep(bw * 1.5, 0.0, bd) * 1.2 + exp(-bd / (bw * 3.0)) * 0.5) * fade * 0.8;
	}
	return g;
}

// sheet lightning slot i, hidden inside the cloud deck: x = flicker brightness, yz = where it glows
vec3 lt_sheet(float fi, float asp)
{
	float period = mix(1.9, 0.55, strikeRate) * (1.0 + 0.23 * fi);
	float tt = iTime / period + fi * 0.61 + 0.17;
	float cyc = floor(tt);
	float age = fract(tt) * period;
	float sd = cyc * 2.37 + fi * 5.3;
	// two or three ragged pulses, the way a cloud flickers when lightning crawls through it
	float a = exp(-age * 9.0) + 0.7 * exp(-max(age - 0.12, 0.0) * 12.0) * step(0.12, age)
		+ 0.5 * lt_hash(vec2(sd, 4.0)) * exp(-max(age - 0.3, 0.0) * 10.0) * step(0.3, age);
	a *= 0.45 + 0.55 * lt_hash(vec2(sd, 5.0));
	float x = (0.05 + 0.9 * lt_hash(vec2(sd, 6.0))) * asp;
	float y = 0.12 + 0.3 * lt_hash(vec2(sd, 7.0));
	return vec3(a * step(age, 0.8), x, y);
}

// the deck's slow warp and its scalloped base line at this x (shared by both cloud samples)
vec3 lt_deck(vec2 p, float t)
{
	vec2 q = p * vec2(2.6, 4.4) + vec2(t * 2.0, 0.0);
	vec2 w = vec2(noise(q * 0.6 + vec2(0.0, t)), noise(q * 0.6 + vec2(5.2, -t))) - 0.5;
	float base = 0.5 + 0.08 * noise(vec2(p.x * 3.0 + t * 2.0, 2.0)) + 0.05 * noise(vec2(p.x * 8.0 - t, 8.0));
	return vec3(w * 0.9, base);
}

// the storm deck's density: rolling billows that hang lumpy undersides down to the base line;
// fine = 0 drops the small octaves (for the cheap second sample that finds the lit faces)
float lt_cloud(vec2 p, float t, vec3 dk, float fine)
{
	vec2 q = p * vec2(2.6, 4.4) + vec2(t * 2.0, 0.0) + dk.xy;
	// billows: folded noise makes round puffs with creases between them
	float n = abs(noise(q) * 2.0 - 1.0) * 0.55;
	if (fine > 0.5)
		n += abs(noise(q * 2.07 + vec2(-t * 3.0, 1.7)) * 2.0 - 1.0) * 0.28 + abs(noise(q * 4.3 + vec2(t * 4.0, 3.1)) * 2.0 - 1.0) * 0.17;
	else
		n += 0.2;
	n = 1.0 - n;
	float cover = smoothstep(dk.z + 0.05, dk.z - 0.25, p.y);
	return cover * (0.3 + 0.7 * n);
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = vec2(uv.x * asp, uv.y);
	vec3 col = vec3(0.0);
	for (int i = 0; i < 2; i++) {
		float fi = float(i);
		vec2 ck = lt_clock(fi);
		float fl = lt_flash(ck.x);
		if (fl < 0.02)
			continue;
		float g = lt_bolt(p, ck.y, asp);
		vec3 bc = hsv2rgb(vec3(fract(boltHue + 0.06 * fi), 0.55, 1.0));
		// white-hot core, coloured halo
		col += (bc * g + vec3(1.0) * max(g - 1.0, 0.0)) * fl;
	}
	return vec4(min(col, vec3(4.0)), 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	// the afterimage blooms outward a little every frame
	vec2 o = px * (0.6 + 2.0 * bloom);
	vec3 c0 = prev(p).rgb;
	vec3 avg = (prev(p + vec2(o.x, 0.0)).rgb + prev(p - vec2(o.x, 0.0)).rgb + prev(p + vec2(0.0, o.y)).rgb + prev(p - vec2(0.0, o.y)).rgb) * 0.25;
	vec3 c = mix(c0, avg, 0.35 + 0.4 * bloom);
	// cooling: the channels outside the afterglow colour fade faster
	vec3 ac = hsv2rgb(vec3(fract(afterHue), 0.9, 1.0));
	float base = decay * mix(0.95, 0.998, afterglow);
	vec3 keep = vec3(base) * mix(vec3(0.94), vec3(1.0), ac);
	c *= vec3(pow(keep.x, f60), pow(keep.y, f60), pow(keep.z, f60));
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	c = max(c, gen(uv).rgb);
	return vec4(c, 1.0);
}

vec4 output(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = vec2(uv.x * asp, uv.y);
	float t = iTime * (0.02 + 0.12 * cloudSpeed);
	// the bolts' flashes, and where along the deck they light it
	float flash = 0.0;
	vec3 lit = vec3(0.0);
	vec3 flashCol = vec3(0.0);
	for (int i = 0; i < 2; i++) {
		float fi = float(i);
		vec2 ck = lt_clock(fi);
		float fl = lt_flash(ck.x);
		vec3 e = lt_ends(ck.y, asp);
		vec3 bc = hsv2rgb(vec3(fract(boltHue + 0.06 * fi), 0.45, 1.0));
		float near = exp(-abs(p.x - e.x) * 2.2);
		flash += fl * (0.35 + 0.65 * near);
		flashCol += bc * fl * (0.35 + 0.65 * near);
		float dx = p.x - mix(e.x, e.y, clamp(p.y, 0.0, 1.0));
		lit += bc * fl * 2.2 * exp(-dx * dx * 9.0);
	}
	// sheet lightning flickering inside the deck: the storm is never still between strikes
	vec3 sheetCol = hsv2rgb(vec3(fract(mix(boltHue, afterHue, 0.35)), 0.5, 1.0));
	for (int i = 0; i < 4; i++) {
		vec3 sh = lt_sheet(float(i), asp);
		vec2 d = (p - sh.yz) * vec2(0.8, 1.6);
		float g = sh.x * exp(-dot(d, d) * 3.5);
		lit += sheetCol * g * 2.6;
		flash += g * 0.25;
	}
	lit *= 0.6 + 0.8 * cloudGlow;
	// the sky behind: a deep gradient that glows toward the horizon
	vec3 skyTop = hsv2rgb(vec3(fract(skyHue + 0.0), 0.85, 0.16 + 0.06 * cloudGlow));
	vec3 skyLow = hsv2rgb(vec3(fract(skyHue + 0.17), 0.75, 0.75 + 0.2 * cloudGlow));
	vec3 c = mix(skyTop, skyLow, smoothstep(0.25, 0.85, uv.y));
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	c += lit * 0.25 * smoothstep(0.3, 0.9, uv.y);
	// rain curtains slanting down from the deck, brightest where something lights them
	float slant = p.x + p.y * 0.18;
	float band = smoothstep(0.3, 0.8, noise(vec2(slant * 2.2 + t * 1.5, 0.5)));
	float streak = noise(vec2(slant * 170.0, p.y * 2.5 - iTime * 9.0));
	streak = smoothstep(0.45, 0.95, streak);
	float rain = band * smoothstep(0.4, 0.6, uv.y) * smoothstep(0.95, 0.7, uv.y);
	vec3 rainCol = skyLow * (0.3 + 0.3 * cloudGlow) + lit * 0.5;
	c += rainCol * rain * (0.2 + 0.8 * streak) * 0.6;
	// the cloud deck: dark billows, underlit by the horizon glow, lit through by every flash
	vec3 dk = lt_deck(p, t);
	float dn = lt_cloud(p, t, dk, 1.0);
	float dDown = lt_cloud(p + vec2(0.012, 0.03), t, dk, 0.0);
	float under = clamp((dn - dDown) * 5.0 + 0.1, 0.0, 1.0); // faces turned down toward the glow
	float alpha = smoothstep(0.12, 0.42, dn);
	// a slow ambient glow wandering through the deck, so it is never one flat dark mass
	float amb = noise(p * vec2(1.3, 2.2) + vec2(-t * 1.7, t * 0.9));
	vec3 body = hsv2rgb(vec3(fract(skyHue - 0.04 + 0.08 * dn), 0.8, 0.14 + 0.2 * amb * amb + 0.14 * (1.0 - dn) * smoothstep(0.0, 0.6, uv.y)));
	vec3 rim = hsv2rgb(vec3(fract(skyHue + 0.13), 0.75, 1.0)) * (0.5 + 0.6 * cloudGlow);
	// thin wisps at the deck's base glow through with the light behind them (no dark seam)
	float wisp = 1.0 - smoothstep(0.15, 0.5, dn);
	vec3 cl = body + rim * (under + wisp * 0.7) * (0.25 + 0.75 * smoothstep(0.1, 0.55, uv.y));
	// light scattered through the cloud: thin edges glow hard, thick cores softer
	cl += lit * (0.4 + 0.8 * (1.0 - dn)) * (0.6 + 0.9 * under);
	c = mix(c, cl, alpha);
	// the bolts and their afterimages
	vec3 l = prev(uv).rgb;
	c += l * (1.0 - 0.5 * alpha * dn);
	// the land: a far ridge in the haze and near hills, rims lit by the glow and the flashes
	if (hills > 0.5) {
		float fy = 0.81 + 0.03 * noise(vec2(p.x * 4.0, 1.0)) + 0.012 * noise(vec2(p.x * 16.0, 2.0));
		float hy = 0.88 + 0.045 * noise(vec2(p.x * 2.5, 3.0)) + 0.02 * noise(vec2(p.x * 9.0, 5.0));
		float fm = smoothstep(fy - 0.002, fy + 0.002, uv.y);
		vec3 far = mix(skyLow * 0.55, hsv2rgb(vec3(fract(skyHue + 0.03), 0.8, 0.16)), smoothstep(fy, fy + 0.06, uv.y));
		far += flashCol * 0.25 + skyLow * 0.5 * exp(-max(uv.y - fy, 0.0) * 160.0);
		c = mix(c, far, fm);
		float m = smoothstep(hy - 0.003, hy + 0.003, uv.y);
		vec3 hillCol = hsv2rgb(vec3(fract(skyHue + 0.01), 0.85, 0.07)) + flashCol * 0.1 * smoothstep(hy + 0.1, hy, uv.y);
		hillCol += (skyLow * 0.45 + flashCol * 0.7) * exp(-max(uv.y - hy, 0.0) * 120.0);
		c = mix(c, hillCol, m);
	}
	c += vec3(0.07, 0.05, 0.09) * flash;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	c = c / (1.0 + c * 0.2) * 1.15;
	return vec4(c, 1.0);
}
