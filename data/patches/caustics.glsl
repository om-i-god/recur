// Caustics: the floor of a swimming pool on a sunny day. A floor of small glossy tiles in bright
// turquoise and aqua, with a deep-blue lane stripe, lies under moving water; the water bends the
// tiles into a slow wobble and focuses the sunlight into a bright, swimming web of caustic
// lines that splits into rainbow fringes at its edges. The feedback buffer holds the caustic
// light alone: each frame's web is laid over a fading copy of the last, so the brightest knots
// leave soft glowing smears as they swim, and the light pools where the web lingers.
// Core controls: Zoom / Rotate pull and turn the glowing smears, Decay sets how long they
// linger, Hue Shift turns the smeared light's colour, Input Mix lays the input on the pool
// floor in place of the tiles (refracted by the water, under the caustics).
// Macros: 1 water speed, 2 web scale, 3 light (caustic brightness), 4 palette (water colour),
// 5 refraction (wobble of the floor), 6 dispersion (rainbow fringes), 7 tile size, 8 shimmer
// trail.

// @group Water
uniform float waterSpeed = 0.5; // @range 0 1 @macro 1 @label "Water Speed"
uniform float webScale = 0.5; // @range 0 1 @macro 2 @label "Web Scale (Fine > Broad)"
uniform float light = 1.0; // @range 0.4 1.6 @macro 3 @label "Light"
uniform float poolPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float refraction = 0.5; // @range 0 1 @macro 5 @label "Refraction"
uniform float dispersion = 0.5; // @range 0 1 @macro 6 @label "Dispersion (Rainbow Fringes)"
uniform float tileSize = 0.5; // @range 0 1 @macro 7 @label "Tile Size"
uniform float shimmer = 0.5; // @range 0 1 @macro 8 @label "Shimmer Trail"
// @group Pool
uniform float sharpness = 6.0; // @range 3 10 @step 0.5 @label "Web Sharpness"
uniform float laneStripe = 1.0; // @range 0 1 @step 1 @toggle @label "Lane Stripe"
uniform float depthShade = 0.35; // @range 0 1 @step 0.05 @label "Deep End Shade"
uniform float tileVariety = 0.5; // @range 0 1 @step 0.05 @label "Tile Variety"

float ca_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// the caustic web (the classic iterated swirl), brightest along the focused lines
float ca_web(vec2 p, float t)
{
	vec2 i = p;
	float c = 1.0;
	float inten = 0.005;
	for (int n = 0; n < 5; n++) {
		float tn = t * (1.0 - 3.5 / float(n + 1));
		i = p + vec2(cos(tn - i.x) + sin(tn + i.y), sin(tn - i.y) + cos(tn + i.x));
		c += 1.0 / length(vec2(p.x / (sin(i.x + tn) / inten), p.y / (cos(i.y + tn) / inten)));
	}
	c /= 5.0;
	c = 1.17 - pow(c, 1.4);
	return pow(abs(c), sharpness);
}

// the water's bend of the floor, in screen units
vec2 ca_bend(vec2 q, float t)
{
	vec2 b = vec2(sin(q.y * 9.0 + t * 1.3) + sin(q.x * 5.0 - t * 0.9 + q.y * 3.0),
		      cos(q.x * 8.0 - t * 1.1) + sin(q.y * 6.0 + t * 0.7 - q.x * 2.0));
	return b * 0.004 * refraction;
}

// generate: this frame's caustic light, one web per channel nudged apart for the fringes
vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	float t = iTime * (0.15 + 0.75 * waterSpeed) + 23.0;
	float sc = mix(9.0, 3.5, webScale);
	vec2 p = q * sc + vec2(-250.0, -250.0);
	// a slow warp so the web never visibly repeats across the floor
	p += vec2(sin(q.y * 2.3 + t * 0.2 + q.x), cos(q.x * 1.7 - t * 0.15)) * 0.9;
	// one web here; the feedback pass reads it back nudged for the red and blue fringes
	float w = min(ca_web(p, t), 3.0) * light;
	return vec4(w, 0.0, 0.0, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 c = prev(p).rgb * pow(decay * mix(0.55, 0.94, shimmer), f60);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	// the rainbow fringes: red is the web a little further along p, blue a little back. p = q * sc +
	// warp(q), so a step dp on the floor is a step dq = (sc + J)^-1 dp, J the warp's slope here
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	float t = iTime * (0.15 + 0.75 * waterSpeed) + 23.0;
	float sc = mix(9.0, 3.5, webScale);
	float ca = 0.9 * cos(q.y * 2.3 + t * 0.2 + q.x);
	float sb = -0.9 * 1.7 * sin(q.x * 1.7 - t * 0.15);
	// dp = [[sc + ca, 2.3 ca], [sb, sc]] dq; its inverse, written out
	float idet = 1.0 / ((sc + ca) * sc - 2.3 * ca * sb);
	float sp = 0.004 + 0.05 * dispersion;
	vec2 dr = vec2(sc * sp, -sb * sp) * idet;
	vec2 db = vec2(sc * -sp - 2.3 * ca * -sp * 0.5, -sb * -sp + (sc + ca) * -sp * 0.5) * idet;
	vec3 g = vec3(gen(uv + dr / vec2(asp, 1.0)).r, gen(uv).r, gen(uv + db / vec2(asp, 1.0)).r);
	c = max(c, g);
	return vec4(c, 1.0);
}

// the tiled floor (with the input laid on it by Input Mix)
vec3 ca_floor(vec2 uv, float asp)
{
	vec2 q = uv * vec2(asp, 1.0);
	float n = mix(42.0, 14.0, tileSize);
	vec2 tp = q * n;
	vec2 cell = floor(tp);
	vec2 f = fract(tp);
	float h = ca_hash(cell);
	float hue = poolPalette - 0.02 + (h - 0.5) * 0.08 * tileVariety;
	float val = 0.82 + 0.18 * h * tileVariety;
	float sat = 0.78 + 0.2 * ca_hash(cell + 3.7) * tileVariety;
	// the lane stripe: a solid band of deep-blue tiles a few tiles wide (its grout dark too, so it
	// reads as one continuous painted-in stripe), ending in a T toward the left wall
	float lane = 0.0;
	if (laneStripe > 0.5) {
		float hw = max(1.0, floor(n * 0.045)); // half-width in tiles beyond the centre row
		float ly = floor(n * 0.56);
		float lx0 = floor(n * asp * 0.14);
		float tw = hw + floor(n * 0.2); // the T bar's half length
		lane = step(abs(cell.y - ly), hw) * step(lx0 - hw, cell.x);
		lane = max(lane, step(abs(cell.x - lx0), hw) * step(abs(cell.y - ly), tw));
	}
	vec3 tile = hsv2rgb(vec3(mix(fract(hue), 0.64, 0.6 * lane), mix(sat, 0.9, lane), mix(val, 0.42 + 0.06 * h, lane)));
	// glossy bevel on every tile, grout between
	float edge = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y));
	float bevel = smoothstep(0.0, 0.18, edge);
	tile *= 0.85 + 0.15 * bevel + 0.12 * (1.0 - f.y) * bevel;
	vec3 grout = hsv2rgb(vec3(fract(poolPalette + 0.02), 0.35, 0.95));
	vec3 laneGrout = hsv2rgb(vec3(mix(fract(poolPalette), 0.64, 0.6), 0.6, 0.55));
		grout = mix(grout, laneGrout, lane);
	vec3 c = mix(grout, tile, smoothstep(0.03, 0.07, edge));
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return c;
}

vec4 output(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float t = iTime * (0.15 + 0.75 * waterSpeed);
	vec2 q = uv * vec2(asp, 1.0);
	vec2 fu = uv + ca_bend(q, t);
	vec3 fl = ca_floor(fu, asp);
	// the water's colour over the floor: deeper toward the far end
	vec3 water = hsv2rgb(vec3(fract(poolPalette + 0.02), 0.85, 1.0));
	float deep = mix(1.0, 1.0 - depthShade, smoothstep(1.0, 0.0, uv.y));
	vec3 c = fl * mix(vec3(1.0), water, 0.3) * deep * 0.8;
	// the caustic light, refracted with the floor, tinted by the water
	vec3 l = prev(fu).rgb;
	vec3 tint = mix(vec3(1.0), hsv2rgb(vec3(fract(poolPalette + 0.04), 0.25, 1.0)), 0.6);
	c += l * tint * 1.1;
	// soft dappling: everywhere a little brighter where the web is dense
	c *= 0.85 + 0.25 * luma(prev(fu * 0.98 + 0.01).rgb);
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	c = c / (1.0 + c * 0.2) * 1.15;
	return vec4(c, 1.0);
}
