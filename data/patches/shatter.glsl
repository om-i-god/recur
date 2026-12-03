// Shatter: the picture breaks like a pane of glass. An impact lands, cracks race out from it in
// jagged spokes crossed by rings, and the picture splits into angular shards that slip apart:
// each shard slides and sinks on its own, tilts so the image inside it is refracted off to one
// side, and splits into red and blue at its edges like a prism. The cracks shine white with
// rainbow fire along them, and the slipping shards drag ghost copies of themselves behind. A
// moment later the next impact lands somewhere else and the glass breaks again.
// With an input selected the input is what shatters: Input Feed (1 by default) puts it in fully,
// by its own alpha. Input Mix lays the clean, unbroken input back over the result on a
// square-law curve, so halfway still reads as broken glass. An input's shards slip further, tilt
// harder and each catches its own light and tint, so even a smooth picture plainly breaks. With
// no input a bold pop-art sunburst of rainbow rays, a striped sun and bouncing discs is
// shattered instead.
// The feedback buffer holds the ghosts: each frame the shattered picture is laid over the last
// one drifted along the shards' slip, so moving shards smear trails of themselves.
// Core controls: Zoom / Rotate pull and turn the ghosts (scaled by Ghost Drift), Decay sets how
// long a ghost lasts, Hue Shift turns the ghosts' colour, Saturation / Brightness grade it.
// Macros: 1 slip (how far shards slide), 2 shard count (spokes), 3 impact rate, 4 refraction,
// 5 prism (colour split), 6 crack glow, 7 palette (no input), 8 ghosts.

// @group Glass
uniform float slip = 0.5; // @range 0 1 @macro 1 @label "Slip"
uniform float spokes = 13.0; // @range 6 20 @macro 2 @label "Shard Count (Spokes)"
uniform float impactRate = 0.5; // @range 0 1 @macro 3 @label "Impact Rate"
uniform float refraction = 0.5; // @range 0 1 @macro 4 @label "Refraction"
uniform float prism = 0.5; // @range 0 1 @macro 5 @label "Prism (Colour Split)"
uniform float crackGlow = 0.5; // @range 0 1 @macro 6 @label "Crack Glow"
uniform float shPalette = 0.5; // @range 0 1 @macro 7 @label "Palette"
uniform float ghosts = 0.5; // @range 0 1 @macro 8 @label "Ghosts"
// @group Cracks
uniform float rings = 5.0; // @range 2 10 @step 0.5 @label "Rings"
uniform float jagged = 0.5; // @range 0 1 @step 0.05 @label "Jagged Cracks"
uniform float sinkAmount = 0.4; // @range 0 1 @step 0.05 @label "Shards Sink"
uniform float crackSpeed = 0.5; // @range 0 1 @step 0.05 @label "Crack Speed"
uniform float ghostDrift = 0.3; // @range 0 1 @step 0.05 @label "Ghost Drift (Zoom / Rotate Strength)"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float shapeSpeed = 0.5; // @range 0 1 @step 0.05 @label "Shape Speed (no input)"

float sh_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// no input: a pop-art sunburst of rainbow rays, a striped sun and bouncing discs
vec4 generate(vec2 uv)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 p = (uv - 0.5) * asp;
	float t = iTime * (0.15 + 1.2 * shapeSpeed);
	vec2 sc = vec2(0.25 * sin(t * 0.4), 0.08 * cos(t * 0.3));
	vec2 d = p - sc;
	float a = atan(d.y, d.x);
	float ray = floor((a / 6.28318 + 0.5) * 16.0 + t * 0.3);
	vec3 c = hsv2rgb(vec3(fract(shPalette + ray / 16.0), 0.9, 0.95));
	float r = length(d);
	// a striped sun in the middle
	float stripe = step(0.5, fract(d.y * 18.0 - t * 0.5));
	vec3 sun = mix(hsv2rgb(vec3(fract(shPalette + 0.12), 0.85, 1.0)), hsv2rgb(vec3(fract(shPalette + 0.95), 0.9, 1.0)), stripe);
	c = mix(c, sun, step(r, 0.2));
	c = mix(c, vec3(1.0, 1.0, 1.0), step(abs(r - 0.21), 0.01));
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec2 ctr = vec2(sin(t * (0.61 + 0.19 * fi) + fi * 2.3) * 0.65, sin(t * (0.83 + 0.11 * fi) + fi * 3.7) * 0.34);
		float dd = length(p - ctr);
		vec3 dc = hsv2rgb(vec3(fract(shPalette + 0.5 + fi * 0.13), 0.85, 1.0));
		c = mix(c, dc, step(dd, 0.07 + 0.02 * fi));
		c = mix(c, vec3(0.05, 0.02, 0.1), step(abs(dd - 0.08 - 0.02 * fi), 0.008));
	}
	return vec4(c, 1.0);
}

vec3 sh_source(vec2 uv)
{
	vec2 q = clamp(uv, vec2(0.0, 0.0), vec2(1.0, 1.0));
	vec4 inp = input(q);
	return mix(gen(q).rgb, inp.rgb, inp.a * inputFeed);
}

vec4 feedback(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 px = 1.0 / iResolution;
	// impacts: one every `period` seconds, somewhere new
	float period = mix(7.0, 1.6, impactRate);
	float it = iTime / period;
	float k = floor(it);
	float age = fract(it) * period;
	vec2 ic = vec2(0.2 + 0.6 * sh_hash(vec2(k, 1.3)), 0.25 + 0.5 * sh_hash(vec2(k, 4.7)));
	vec2 d = (uv - ic) * vec2(asp, 1.0);
	float r = length(d) + 1e-4;
	float a = atan(d.y, d.x) / 6.28318 + 0.5;
	float n = floor(spokes + 0.5);
	// spokes zig-zag as they run out (straight runs between kinks)
	float rk = r * 7.0 + k * 5.3;
	float kink = mix(sh_hash(vec2(floor(rk), k)), sh_hash(vec2(floor(rk) + 1.0, k)), fract(rk)) - 0.5;
	float sa = a * n + kink * 0.8 * jagged + sh_hash(vec2(k, 9.1)) * 3.0;
	float sector = floor(sa);
	float fs = fract(sa);
	// rings run as straight chords across each shard, at their own depth per spoke
	float rr = r * cos((fs - 0.5) * 6.28318 / n);
	float rl = log(rr * 8.0 + 1.0) * rings * 0.45 + sh_hash(vec2(sector, k)) * 0.9 * jagged;
	float ring = floor(rl);
	float fr = fract(rl);
	vec2 id = vec2(rc_mod(sector, n), ring);
	// the cracks race outward from the impact
	float front = age * mix(0.6, 3.0, crackSpeed);
	float broken = smoothstep(front, front - 0.05, r);
	// each shard: its own slip (outward, sideways and sinking) and tilt
	float h1 = sh_hash(id + k * 7.3);
	float h2 = sh_hash(id * 1.7 + k * 3.1 + 2.0);
	float h3 = sh_hash(id * 2.3 + k * 1.9 + 5.0);
	float st = max(age - r / mix(0.6, 3.0, crackSpeed), 0.0);
	float settle = 1.0 - exp(-st * 2.5);
	vec2 outward = d / r;
	// an input's shards slip further and catch the light harder, so even a smooth picture breaks
	float feedA = input(uv).a * inputFeed;
	vec2 mv = mix(1.0, 1.7, feedA) * (outward * (0.3 + 0.7 * h1) + vec2(h2 - 0.5, h3 - 0.5) * 0.8) * 0.09 * slip * settle;
	mv.y += sinkAmount * slip * 0.04 * st * st * (0.3 + h2);
	mv *= broken;
	vec2 tilt = (vec2(h2, h3) - 0.5) * refraction * mix(0.09, 0.16, feedA) * broken;
	vec2 suv = uv - mv / vec2(asp, 1.0) + tilt * (0.5 + 0.5 * fr);
	// prism: red and blue part along the shard's tilt
	vec2 split = normalize(tilt + 1e-4) * prism * 0.012 * broken;
	vec3 c = vec3(sh_source(suv + split).r, sh_source(suv).g, sh_source(suv - split).b);
	// each shard catches the light a little differently
	c *= 1.0 + (h1 - 0.5) * mix(0.35, 0.9, feedA) * broken;
	if (feedA > 0.0)
		c = hue_rotate(c, (h3 - 0.5) * 0.12 * feedA * broken);
	// the cracks: white lines with rainbow fire
	float wS = min(fs, 1.0 - fs) * 6.28318 * r / n;
	float wR = min(fr, 1.0 - fr) / (rings * 0.45) * (rr + 0.125);
	float dc = min(wS, wR * 1.2);
	float lw = 0.0025 * (0.6 + 0.8 * crackGlow);
	float ln = smoothstep(lw, lw * 0.3, dc) * broken;
	float fire = exp(-dc / (lw * 3.0)) * broken;
	vec3 rb = hsv2rgb(vec3(fract(r * 3.0 + a * 2.0 - iTime * 0.3), 0.8, 1.0));
	c += rb * fire * crackGlow * 0.6;
	c = mix(c, vec3(1.0, 1.0, 1.0), ln * (0.4 + 0.6 * crackGlow));
	// the impact flash
	c += vec3(1.0, 0.95, 0.9) * exp(-r * 18.0) * exp(-age * 5.0) * 1.5;
	// ghosts: the last frame, drifted along the slip, under the new one
	vec2 gp = rot(uv - 0.5, rotate * ghostDrift) / mix(1.0, zoom, ghostDrift) + 0.5;
	gp -= mv / vec2(asp, 1.0) * 0.15;
	vec3 g = prev(gp).rgb;
	if (hueShift != 0.0)
		g = hue_rotate(g, hueShift);
	float keep = clamp(decay * mix(0.0, 0.92, ghosts) * broken, 0.0, 0.95);
	// a ghost only shows where it differs from the fresh picture
	c = mix(c, max(c, g), keep);
	c = mix(c, g, keep * 0.35);
	return vec4(max(c, vec3(0.0, 0.0, 0.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// Input Mix: the clean input comes back on a square-law curve (halfway is a quarter), so the
	// broken glass holds until the control is well up
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inputMix * inp.a);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
