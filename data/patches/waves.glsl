// Waves: a ripple tank. The feedback buffer is a real wave simulation (the water's height and its
// height a moment ago): drops fall in at random and ring outward as circular wave trains, two
// vibrating dippers send out steady ripples that cross into interference fringes, and every
// wave reflects off the tank walls. The water is lit from above: crests catch a bright specular
// glint, the floor of the tank shows through refracted by the slopes, caustic light gathers
// under the crests, and crests and troughs take two contrasting colours.
// Core controls: Zoom / Rotate move the camera over the tank, Decay sets how long waves ring
// before the water calms, Hue Shift turns the water's colours, Input Mix shows the input as the
// floor of the tank, wobbling through the refraction.
// Macros: 1 drop rate, 2 drop size, 3 wave speed, 4 palette, 5 dippers (off > strong),
// 6 dipper frequency, 7 refraction, 8 glint.

// @group Tank
uniform float dropRate = 0.5; // @range 0 1 @macro 1 @label "Drop Rate"
uniform float dropSize = 0.5; // @range 0 1 @macro 2 @label "Drop Size"
uniform float waveSpeed = 0.5; // @range 0 1 @macro 3 @label "Wave Speed"
uniform float wavePalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float dippers = 0.5; // @range 0 1 @macro 5 @label "Dippers"
uniform float dipFreq = 0.5; // @range 0 1 @macro 6 @label "Dipper Frequency"
uniform float refraction = 0.5; // @range 0 1 @macro 7 @label "Refraction"
uniform float glint = 0.5; // @range 0 1 @macro 8 @label "Glint"
// @group Water
uniform float calm = 0.5; // @range 0 1 @step 0.05 @label "Calming (Decay Strength)"
uniform float dipperSpread = 0.2; // @range 0.05 0.45 @step 0.01 @label "Dipper Spacing"
uniform float floorGrid = 0.3; // @range 0 1 @step 0.05 @label "Floor Grid"
uniform float caustics = 0.6; // @range 0 1 @step 0.05 @label "Caustics"
uniform float depthTint = 0.85; // @range 0 1 @step 0.05 @label "Crest / Trough Colour"

float wv_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// the impulse added to the water this frame: drops landing (each exactly once) and the dippers
float wv_force(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = uv * vec2(asp, 1.0);
	float f = 0.0;
	float period = mix(2.5, 0.35, dropRate);
	float rad = mix(0.01, 0.04, dropSize);
	for (int i = 0; i < 4; i++) {
		float fi = float(i);
		float ph = fi * 0.25 + 0.05;
		float now = iTime / period + ph;
		float was = (iTime - iDelta) / period + ph;
		// a drop lands in the frame its cycle rolls over
		if (floor(now) != floor(was)) {
			float cyc = floor(now) + fi * 17.0;
			vec2 c = vec2(0.05 + 0.9 * wv_hash(vec2(cyc, 3.7)), 0.08 + 0.84 * wv_hash(vec2(cyc, 9.1))) * vec2(asp, 1.0);
			vec2 d = p - c;
			float dd = dot(d, d) / (rad * rad);
			// a dimple with a raised lip: no net water added, so the tank never fills or drains
			f -= 2.2 * (exp(-dd) - 0.25 * exp(-dd * 0.25));
		}
	}
	// two dippers vibrating in step: their rings interfere into fringes
	float w = mix(1.5, 6.0, dipFreq) * 6.2832;
	vec2 dc = vec2(0.5 * asp, 0.5);
	vec2 da = p - dc - vec2(dipperSpread * asp * 0.5, 0.0);
	vec2 db = p - dc + vec2(dipperSpread * asp * 0.5, 0.0);
	float dr = 0.01;
	f += dippers * 1.5 * sin(iTime * w) * (exp(-dot(da, da) / (dr * dr)) + exp(-dot(db, db) / (dr * dr)));
	return f;
}

// the water's height now (x) and a frame ago (y); an empty buffer reads as still water
vec2 wv_read(vec2 uv)
{
	return prev(uv).rg;
}

vec4 feedback(vec2 uv)
{
	float f60 = min(iDelta * 60.0, 2.0);
	vec2 px = 1.0 / iResolution;
	// the wave equation on a lattice a few pixels apart: the stride sets how fast waves travel
	vec2 o = px * mix(1.4, 3.4, waveSpeed);
	vec2 hc = wv_read(uv);
	float n = wv_read(uv + vec2(0.0, o.y)).x;
	float s = wv_read(uv - vec2(0.0, o.y)).x;
	float e = wv_read(uv + vec2(o.x, 0.0)).x;
	float w = wv_read(uv - vec2(o.x, 0.0)).x;
	float h = (n + s + e + w) * 0.5 - hc.g;
	// viscosity: the finest ripples (a few pixels across) are smoothed away, so the lattice
	// never rings at its own grain
	vec2 nb = (wv_read(uv + vec2(px.x, 0.0)) + wv_read(uv - vec2(px.x, 0.0)) + wv_read(uv + vec2(0.0, px.y)) + wv_read(uv - vec2(0.0, px.y))) * 0.25;
	h += 0.1 * ((nb.r - nb.g) - (hc.r - hc.g));
	float damp = pow(mix(1.0, decay, mix(0.05, 0.35, calm)), f60);
	h *= damp;
	// forces move the water without giving it a push: added to both heights
	float fo = wv_force(uv);
	h = clamp(h + fo, -4.0, 4.0);
	return vec4(h, clamp(hc.r * damp + fo, -4.0, 4.0), 0.0, 1.0);
}

vec4 output(vec2 uv)
{
	vec2 q = rot(uv - 0.5, rotate * 4.0) / zoom + 0.5;
	vec2 px = 1.5 / iResolution;
	float h = wv_read(q).x;
	float hx = wv_read(q + vec2(px.x, 0.0)).x - wv_read(q - vec2(px.x, 0.0)).x;
	float hy = wv_read(q + vec2(0.0, px.y)).x - wv_read(q - vec2(0.0, px.y)).x;
	vec2 grad = vec2(hx, hy);
	float lap = wv_read(q + vec2(px.x, 0.0)).x + wv_read(q - vec2(px.x, 0.0)).x + wv_read(q + vec2(0.0, px.y)).x + wv_read(q - vec2(0.0, px.y)).x - 4.0 * h;
	float hb = wavePalette - 0.5 + iHuePhase;
	// the tank floor, seen through the water and shifted by its slope
	vec2 fp = q - grad * mix(0.0, 0.3, refraction);
	vec2 g = abs(fract(fp * vec2(iResolution.x / iResolution.y, 1.0) * 8.0) - 0.5);
	float grid = smoothstep(0.46, 0.49, max(g.x, g.y)) * floorGrid;
	vec3 floorCol = mix(hsv2rgb(vec3(fract(0.52 + hb), 0.9, 0.8)), hsv2rgb(vec3(fract(0.72 + hb), 0.85, 0.7)), fp.y);
	vec4 inp = input(fp);
	floorCol = mix(floorCol, inp.rgb, inp.a * inputMix);
	floorCol += vec3(0.35, 0.6, 0.7) * grid;
	// crests and troughs in two colours
	float k = clamp(h * 6.0, -1.0, 1.0);
	vec3 crest = hsv2rgb(vec3(fract(0.45 + hb), 0.55, 1.0));
	vec3 trough = hsv2rgb(vec3(fract(0.86 + hb), 0.95, 0.85));
	vec3 c = mix(floorCol, k > 0.0 ? crest : trough, abs(k) * depthTint);
	// caustics: light gathers where the surface curves like a lens
	c += hsv2rgb(vec3(fract(0.5 + hb), 0.35, 1.0)) * clamp(-lap * 60.0, 0.0, 1.5) * caustics;
	// glint: a specular sparkle from a light up and to the left
	vec3 n = normalize(vec3(-grad * 12.0, 1.0));
	float sp = pow(clamp(dot(n, normalize(vec3(-0.35, -0.45, 0.82))), 0.0, 1.0), 60.0);
	c += vec3(1.0) * sp * glint * 2.0;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
