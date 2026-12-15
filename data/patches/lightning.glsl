// Lightning: a night thunderstorm over a flooded valley. A cumulonimbus deck hangs over a glowing
// horizon: dark crowns above, rounded billowing undersides lit by the glow, fraying into wisps at
// its base, with slanting rain curtains beneath. Sheet lightning flickers inside it all the time,
// lighting one part of the deck then another. Jagged, branching bolts crack down from the deck to
// the mountains, flicker through two or three return strokes and vanish, flooding the cloud around
// them with light; each leaves a glowing afterimage that slowly blooms outward and cools from white
// through the afterglow colour (violet by default) as it fades. A peaked mountain ridge catches the
// flashes along its crest above a dark forest edge, and the flooded field in front mirrors the
// glow and every bolt, broken by ripples.
// The feedback buffer holds only the bolts' light: each frame keeps a softly widened copy of the
// last, with the channels outside the afterglow colour fading faster, which is what tints the
// ghosts. The storm sky and hills are drawn under it in the output; the deck's shape and
// lighting come from a third-size state buffer (deck), upsampled, since the cloud is soft.
// Core controls: Zoom / Rotate pull and turn the afterimages, Decay sets how long they last,
// Hue Shift turns them as they fade, Input Mix shows the input as the storm sky, lit by the
// flashes.
// Macros: 1 strike rate (bolts and sheet flashes), 2 branching, 3 jaggedness, 4 bolt colour, 5 afterglow colour,
// 6 afterglow length, 7 bolt width, 8 cloud glow.

// The cloud deck is soft, so its shape and lighting are worked out on a third-size buffer each
// tick (deck below) and smoothly upsampled; the flashes' colour is added at full size.
// @state deck 0.33
// @step deckStep -> deck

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
	float y1 = 0.77 + 0.07 * lt_hash(vec2(seed, 3.0));
	return vec3(x0, x1, y1);
}

// distance from p to the bolt of this seed and its branches, as glow
float lt_bolt(vec2 p, float seed, float asp)
{
	vec3 e = lt_ends(seed, asp);
	float y0 = -0.05;
	float span = e.z - y0;
	float s = clamp((p.y - y0) / span, 0.0, 1.0);
	// nothing of this bolt (its jags, branches or glow) reaches this far: skip the work
	if (p.y > e.z + 0.12 || abs(p.x - mix(e.x, e.y, s)) > 1.05)
		return 0.0;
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
		float blen = (0.15 + 0.3 * lt_hash(vec2(seed + fb, 8.0))) * (0.6 + 0.6 * branching);
		float u = (p.y - by0) / blen;
		if (u < -0.02 || u > 1.02)
			continue;
		float bx0 = mix(e.x, e.y, sb) + lt_jag(sb, seed);
		float side = lt_hash(vec2(seed + fb, 9.0)) > 0.5 ? 1.0 : -1.0;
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
	float period = mix(1.5, 0.45, strikeRate) * (1.0 + 0.23 * fi);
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

// the deck's base line at this x: rounded hanging lobes, drifting with the clouds
float lt_base(float x, float t)
{
	return 0.46 + 0.07 * noise(vec2(x * 2.6 + t * 2.0, 2.0)) + 0.05 * noise(vec2(x * 6.5 - t * 1.4, 8.0));
}

// the storm deck's density: smooth fbm billows that thicken upward from a lobed base line (0 at
// the cloud's edge, rising above 1 in its thick core)
float lt_cloud(vec2 p, float t, float base, float fine)
{
	vec2 q = p * vec2(3.0, 3.9) + vec2(t * 2.0, 0.0);
	float n = noise(q) * 0.5 + noise(q * 2.03 + vec2(-t * 2.5, 1.7)) * 0.27 + noise(q * 4.1 + vec2(t * 3.5, 3.1)) * 0.15;
	return n - 0.5 + (base - p.y) * 2.4;
}

// the deck's shape and how it takes the light, per texel of the deck buffer: r = coverage (soft,
// wispy edges), g = underside (faces turned down to the glow), b = thinness, a = height in the
// deck (0 at its crown, 1 at its base)
vec4 deckStep(vec2 uv)
{
	float asp = deckSize.x / deckSize.y;
	vec2 p = vec2(uv.x * asp, uv.y);
	if (uv.y > 0.76)
		return vec4(0.0, 0.0, 1.0, 1.0);
	float t = iTime * (0.02 + 0.12 * cloudSpeed);
	float base = lt_base(p.x, t);
	float D = lt_cloud(p, t, base, 1.0);
	float Dd = lt_cloud(p + vec2(0.0, 0.025), t, base, 0.0);
	float under = clamp((D - Dd) * 5.0 + 0.05, 0.0, 1.0);
	float alpha = smoothstep(0.0, 0.16, D);
	float low = smoothstep(base - 0.45, base, p.y);
	float thin = 1.0 - smoothstep(0.0, 0.7, D);
	return vec4(alpha, under, thin, low);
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
	for (int i = 0; i < 2; i++) {
		vec3 sh = lt_sheet(float(i), asp);
		vec2 d = (p - sh.yz) * vec2(0.7, 1.5);
		float g = sh.x * exp(-dot(d, d) * 3.0);
		lit += sheetCol * g * 2.4;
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
	if (uv.y > 0.4 && uv.y < 0.95) {
		float slant = p.x + p.y * 0.18;
		float band = smoothstep(0.1, 0.9, 0.5 + 0.3 * sin(slant * 5.1 + t * 3.0) + 0.2 * sin(slant * 11.7 - t * 2.0));
		float streak = noise(vec2(slant * 170.0, p.y * 2.5 - iTime * 9.0));
		streak = smoothstep(0.45, 0.95, streak);
		float rain = band * smoothstep(0.4, 0.6, uv.y) * smoothstep(0.95, 0.7, uv.y);
		vec3 rainCol = skyLow * (0.3 + 0.3 * cloudGlow) + lit * 0.5;
		c += rainCol * rain * (0.2 + 0.8 * streak) * 0.6;
	}
	// the cloud deck: a billowing cumulonimbus volume, dark on top, its rounded undersides lit by
	// the horizon glow, fraying into wisps at its base, lit through by every flash
	float alpha = 0.0;
	float dn = 0.0;
	if (uv.y < 0.76) {
		vec4 dk = deck(uv);
		alpha = dk.r;
		float under = dk.g; // a face whose cloud thins out just below it is a rounded underside
		float thin = dk.b;
		float low = dk.a;
		dn = 1.0 - thin;
		// thick cores and the deck's crown are dark; thinner cloud is lighter, so the billows read in depth
		vec3 body = hsv2rgb(vec3(fract(skyHue - 0.03 + 0.05 * low), 0.75, 0.06 + 0.1 * low + 0.16 * thin));
		vec3 glowCol = hsv2rgb(vec3(fract(skyHue + 0.13), 0.7, 1.0)) * (0.45 + 0.6 * cloudGlow);
		vec3 cl = body + glowCol * (under * (0.12 + 0.88 * low) * 0.85 + thin * thin * low * 0.25);
		// light scattered through the cloud: soft and wide, strongest through thinner cloud
		cl += lit * (0.45 + 0.6 * thin) * (0.6 + 0.7 * under);
		c = mix(c, cl, alpha);
	}
	// the bolts and their afterimages
	vec3 l = prev(uv).rgb;
	c += l * (1.0 - 0.5 * alpha * dn);
	// the land: a far mountain ridge in the haze, a near ridge with a ragged line of pines, and a
	// flooded field in front that mirrors the sky glow and every bolt
	if (hills > 0.5 && uv.y > 0.67) {
		float wl = 0.875; // the waterline
		// far ridge: peaked, catching the glow along its crest
		float fr = 1.0 - abs(noise(vec2(p.x * 3.0, 1.0)) * 2.0 - 1.0);
		float fy = 0.8 - 0.11 * fr * fr * fr - 0.012 * sin(p.x * 23.0 + 2.0 * fr);
		float fm = smoothstep(fy - 0.0015, fy + 0.0015, uv.y);
		vec3 far = mix(skyLow * 0.5, hsv2rgb(vec3(fract(skyHue + 0.03), 0.8, 0.17)), smoothstep(fy, fy + 0.05, uv.y));
		far += flashCol * 0.3 + skyLow * 0.45 * exp(-max(uv.y - fy, 0.0) * 180.0);
		c = mix(c, far, fm);
		// near ridge with pines: each tree a narrow spire of its own height
		float hy = 0.845 + 0.02 * noise(vec2(p.x * 2.2, 3.0)) + 0.004 * sin(p.x * 11.0);
		// a forest edge: clumps of pines of every height, thinning to gaps
		float tx = p.x * 75.0;
		float tc = floor(tx);
		float th = lt_hash(vec2(tc, 21.0));
		float tf = abs(fract(tx) - 0.5) * 2.0;
		float clump = smoothstep(0.3, 0.65, noise(vec2(p.x * 4.0, 7.0)));
		float tree = clump * (0.006 + 0.024 * th * th + 0.01 * clump) * max(1.0 - tf * (1.0 + 0.4 * th), 0.0);
		tree = max(tree, clump * 0.005 * (0.7 + 0.3 * th)); // the canopy between
		float ty = hy - tree;
		float m = smoothstep(ty - 0.0015, ty + 0.0015, uv.y);
		vec3 hillCol = hsv2rgb(vec3(fract(skyHue + 0.01), 0.85, 0.05)) + flashCol * 0.06;
		hillCol += (skyLow * 0.25 + flashCol * 0.5) * exp(-max(uv.y - ty, 0.0) * 200.0);
		c = mix(c, hillCol, m);
		// the flooded field: the sky glow and the bolts mirrored, broken by ripples and rain rings
		if (uv.y > wl) {
			float dw = uv.y - wl;
			float rip = noise(vec2(p.x * 5.0, dw * 140.0 - iTime * 1.2)) - 0.5;
			vec2 mu = vec2(uv.x + rip * 0.02 * (0.3 + dw * 6.0), wl - dw * 1.6);
			// the glow just above the hills, mirrored: brightest at the waterline
			vec3 refl = mix(skyLow * 0.7, skyTop * 0.6, smoothstep(0.0, 0.15, dw)) + lit * 0.15;
			refl += prev(mu).rgb * 0.9;
			float sheen = 0.75 + 0.5 * smoothstep(0.1, 0.4, rip);
			vec3 water = refl * sheen * 0.75 + flashCol * 0.12;
			// the bank's dark edge where it meets the water
			water *= smoothstep(0.0, 0.004, dw);
			c = water;
		}
	}
	c += vec3(0.07, 0.05, 0.09) * flash;
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	c = c / (1.0 + c * 0.2) * 1.15;
	return vec4(c, 1.0);
}
