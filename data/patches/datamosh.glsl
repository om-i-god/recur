// Datamosh: the broken-codec look. The picture is cut into macroblocks and every block keeps
// dragging its old pixels along its own motion vector instead of updating, so whatever moves
// leaves blocky, stair-stepped smears behind it; the red and blue channels slip apart as they
// smear, so every trail tears into rainbow fringes, and a few blocks at a time snap back to
// the clean picture like a late keyframe. Some blocks colour-cycle as they go.
// With an input selected the input is what gets moshed: Input Feed (1 by default) puts it in
// fully, by its own alpha, so a camera is moshed as soon as it is picked. Input Mix lays the
// clean, unmoshed input back over the result. With no input, bold hard-edged stripes in two
// shades of one hue and bouncing discs in its complement are moshed instead.
// Core controls: Zoom (scaled by Zoom Pull) / Rotate pull and turn the smear, Decay sets how
// long a smear holds before the clean picture bleeds back, Hue Shift turns the smeared colour.
// Macros: 1 mosh (smear strength), 2 block size, 3 keyframe rate, 4 glitch (colour split and
// colour-cycling blocks), 5 palette, 6 flow (drifting > swirling vectors).

// @group Mosh
uniform float mosh = 0.6; // @range 0 1.2 @macro 1 @label "Mosh (Smear Strength)"
uniform float blockSize = 48.0; // @range 16 80 @macro 2 @label "Block Size"
uniform float refresh = 0.5; // @range 0 1 @macro 3 @label "Keyframe Rate"
uniform float glitch = 0.5; // @range 0 1 @macro 4 @label "Glitch (Colour Split)"
uniform float moshPalette = 0.5; // @range 0 1 @macro 5 @label "Palette"
uniform float flowSwirl = 0.5; // @range 0 1 @macro 6 @label "Flow (Drift > Swirl)"
// @group Vectors
uniform float smearSpeed = 7.0; // @range 1 16 @step 0.5 @label "Smear Speed (px/frame)"
uniform float vectorRate = 5.0; // @range 0.5 15 @step 0.5 @label "Vector Changes / s"
uniform float melt = 0.35; // @range 0 1 @step 0.05 @label "Melt Downward"
uniform float stillBlocks = 0.2; // @range 0 0.8 @step 0.05 @label "Still Blocks"
uniform float zoomPull = 0.0; // @range 0 1 @step 0.05 @label "Zoom Pull"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float shapeSpeed = 0.5; // @range 0 1 @step 0.05 @label "Shape Speed (no input)"

float dm_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// no input: hard-edged diagonal stripes in one dominant hue, bouncing discs and a spinning bar
vec4 generate(vec2 uv)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 p = (uv - 0.5) * asp;
	float t = iTime * (0.2 + 1.6 * shapeSpeed);
	float band = floor((p.x * 0.8 + p.y * 0.5 + t * 0.12) * 7.0);
	// one dominant hue: the stripes alternate between two close shades of it
	float alt = mod(band, 2.0);
	vec3 c = hsv2rgb(vec3(fract(moshPalette + 0.42 + 0.06 * alt), 0.95, 0.5 + 0.45 * alt));
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		vec2 ctr = vec2(sin(t * (0.53 + 0.17 * fi) + fi * 2.0) * 0.62, sin(t * (0.71 + 0.13 * fi) + fi * 4.1) * 0.33);
		float d = length(p - ctr);
		float r = 0.11 + 0.04 * fi;
		vec3 dc = hsv2rgb(vec3(fract(moshPalette + 0.92 + fi * 0.06), 0.9, 1.0));
		c = mix(c, dc, step(d, r));
		c = mix(c, vec3(1.0, 0.97, 0.9), step(abs(d - r), 0.012));
	}
	vec2 q = rot(p, t * 0.6);
	float bar = step(abs(q.y), 0.035) * step(abs(q.x), 0.45);
	c = mix(c, hsv2rgb(vec3(fract(moshPalette + 0.3), 0.85, 1.0)), bar);
	return vec4(c, 1.0);
}

vec3 dm_source(vec2 uv)
{
	vec4 inp = input(uv);
	return mix(gen(uv).rgb, inp.rgb, inp.a * inputFeed);
}

vec4 feedback(vec2 uv)
{
	vec2 res = iResolution;
	float bs = floor(blockSize + 0.5);
	vec2 blk = floor(uv * res / bs);
	float epoch = floor(iTime * vectorRate);
	float h1 = dm_hash(blk + epoch * vec2(13.1, 7.7));
	float h2 = dm_hash(blk * 1.7 + epoch * vec2(3.3, 11.9) + 5.0);
	float h3 = dm_hash(blk * 0.9 + floor(iTime * vectorRate * 0.25) * vec2(5.9, 2.3) + 9.0);
	// vectors: a slow noise field quantised per block, bent toward a swirl round the centre
	vec2 bc = (blk + 0.5) * bs / res;
	vec2 dc = (bc - 0.5) * vec2(res.x / res.y, 1.0);
	float ang = noise(bc * 3.0 + iTime * 0.12) * 12.566;
	vec2 drift = vec2(cos(ang), sin(ang));
	vec2 swirl = vec2(-dc.y, dc.x) / max(length(dc), 0.05);
	vec2 dir = normalize(mix(drift, swirl, flowSwirl) + vec2(0.0, melt) + 1e-4);
	float sp = smearSpeed * mosh * (0.3 + 1.2 * h2) * step(stillBlocks, h3) * iDelta * 60.0;
	vec2 mv = floor(dir * sp + 0.5) / res;
	// trails also feel the core zoom / rotate about the centre
	vec2 tp = rot(uv - 0.5, rotate) / pow(zoom, zoomPull) + 0.5 - mv;
	// the red and blue channels slip apart along the block's own vector
	vec2 split = floor(vec2(-dir.y, dir.x) * glitch * 3.0 + 0.5) / res;
	vec3 c = vec3(prev(tp + split).r, prev(tp).g, prev(tp - split).b);
	c = hue_rotate(c, hueShift + step(1.0 - glitch * 0.2, h1) * 0.015);
	vec3 s = dm_source(uv);
	// the clean picture bleeds back as the smear decays; keyframe blocks snap back whole
	c = mix(s, c, sqrt(decay));
	// a cleared buffer (first frame, new size) is exact 0 and keys to the source; every stored
	// colour keeps a floor of 0.001 (invisible), so black areas are never mistaken for it and smear
	float key = step(h1, refresh * 0.12) + step(dot(prev(uv).rgb, vec3(1.0)), 0.001);
	c = mix(c, s, min(key, 1.0));
	return vec4(max(c, vec3(0.001)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
