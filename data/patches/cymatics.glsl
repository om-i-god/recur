// Cymatics: a Chladni plate seen from above. A polished, anodised metal plate fills the frame,
// bolted at its centre and lit by a soft studio light whose long reflection lies across the
// brushed surface. Fine bright sand is scattered over it, and the plate is singing: the sand
// bounces off every place that vibrates and settles on the still nodal lines, drawing the plate's
// standing-wave figure in heaped white grains that cast tiny shadows. Every few seconds the tone
// changes to another mode; the old figure is suddenly shaking, and its sand visibly hops and
// streams across the plate to gather into the new one. The reflection shivers with the vibration.
// Simulation: a sand table (480x270, one grain per texel) moves every tick down the slope of the
// plate's vibration energy, hopping in proportion to how hard the plate shakes under it; a move into a
// taken texel is refused, so the grains heap up along the lines. A census keeps the sand topped up
// with a few stray grains. The sim is deterministic (no seed), so a -live preset in silence matches the
// default exactly. The sand table is its own occupancy map (a grain stays inside its texel), gathered
// into a quarter-size heap height (2x2 table texels, slumped by a soft blur) and drawn as thick lit
// ridges with soft piled edges and a soft shadow, single grains glinting on them and strays between,
// each stray drawn round at its own position.
// The feedback buffer keeps a short afterimage of the sand: Zoom / Rotate drift that afterimage
// (motion streaks of the hopping sand), Decay sets how long it lasts, Hue Shift turns the plate's
// colour over time, Input Mix reflects the input in the polished plate.
// Macros: 1 mode complexity, 2 bounce, 3 drive (how fast the sand migrates), 4 plate palette,
// 5 how often the mode changes, 6 sand amount, 7 polish (reflection), 8 shimmer.

// @group Plate
uniform float complexity = 0.5; // @range 0 1 @macro 1 @label "Mode Complexity"
uniform float bounce = 0.5; // @range 0 1 @macro 2 @label "Bounce"
uniform float drive = 0.5; // @range 0 1 @macro 3 @label "Drive"
uniform float platePalette = 0.5; // @range 0 1 @macro 4 @label "Plate Palette"
uniform float changeRate = 0.5; // @range 0 1 @macro 5 @label "Mode Changes"
uniform float sandAmount = 0.5; // @range 0 1 @macro 6 @label "Sand Amount"
uniform float polish = 0.5; // @range 0 1 @macro 7 @label "Polish"
uniform float shimmer = 0.5; // @range 0 1 @macro 8 @label "Shimmer"
// @group Look
uniform float grainSize = 0.5; // @range 0 1 @step 0.05 @label "Grain Size"
uniform float sandWarmth = 0.4; // @range 0 1 @step 0.05 @label "Sand Warmth"
uniform float brushed = 0.5; // @range 0 1 @step 0.05 @label "Brushing"
uniform float bolt = 1.0; // @range 0 1 @step 1 @toggle @label "Centre Bolt"

// sand: .xy where the grain is (0..1), .z its tone (0..1), .w 1 = a grain, 0 = empty
// clock texel 0: x = ticks since the start, y = share of texels holding a grain (sampled); texels 1-5:
// the plate's colours (base, deep, highlight, accent, velvet), worked out once a tick
// @state sand 480x270 full
// @state clock 6x1 full
// @step census -> clock
// @step hop -> sand
// @step rebin -> sand
// the sand table is an agent table (so the engine provides sandRebin): a token scatter onto one texel
// @state tally 1x1
// @scatter mark sand -> tally
// @state heap 240x135
// @step pile -> heap

// arithmetic value noise (cheaper than the prelude's sin hash, which this runs per pixel)
float cy_hash2(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float cy_noise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = cy_hash2(i), b = cy_hash2(i + vec2(1.0, 0.0));
	float c = cy_hash2(i + vec2(0.0, 1.0)), d = cy_hash2(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

vec3 cy_hash3(vec3 p)
{
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

// the mode the plate sings at time t: x, y = the two wave numbers, z = the mix of the second
// figure, w = which mode (its index)
vec4 cy_mode(float t)
{
	float period = mix(16.0, 4.0, changeRate);
	float idx = floor(t / period + 0.37);
	vec3 h = cy_hash3(vec3(idx, 41.0, 3.7));
	// higher modes: nested diamonds, rosettes and grids of cells
	float lo = 2.0 + floor(complexity * 2.99);
	float n = lo + floor(h.x * (2.0 + 2.0 * complexity));
	float m = n + 2.0 + floor(h.y * (2.0 + 2.0 * complexity));
	return vec4(n, m, h.z, idx);
}

// one Chladni pairing: two degenerate modes (n, m) and (m, n) against each other; x = displacement,
// yz = its gradient (per plate unit). The centre is always a node, where the plate is bolted.
vec3 cy_pair(vec2 p, float n, float m)
{
	float k = 3.1415927 * 0.5;
	n *= k;
	m *= k;
	float cnu = cos(n * p.x), snu = sin(n * p.x), cmv = cos(m * p.y), smv = sin(m * p.y);
	float cmu = cos(m * p.x), smu = sin(m * p.x), cnv = cos(n * p.y), snv = sin(n * p.y);
	float a = cnu * cmv - cmu * cnv;
	vec2 g = vec2(-n * snu * cmv + m * smu * cnv, -m * cnu * smv + n * cmu * snv);
	return vec3(a, g);
}

// the plate's displacement (unit amplitude) at uv, and its gradient (per uv)
vec3 cy_field(vec2 uv, vec4 md)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0) * 2.0; // the short side spans -1..1
	vec3 f = cy_pair(p, md.x, md.y);
	// some modes carry an overtone pairing, which bends the lines into loops and lattices
	float w = (md.z - 0.5) * 0.7;
	f += cy_pair(p, md.x + 1.0, md.y + 2.0) * w;
	return vec3(f.x, f.yz * vec2(asp, 1.0) * 2.0) * 0.5;
}

vec4 cy_paint(float k)
{
	float hue = platePalette + iHuePhase;
	vec3 c = hsv2rgb(vec3(fract(hue + 0.45), 0.85, 0.16));
	if (k < 0.5)
		c = hsv2rgb(vec3(fract(hue + 0.12), 0.85, 0.55));
	else if (k < 1.5)
		c = hsv2rgb(vec3(fract(hue + 0.18), 0.95, 0.22));
	else if (k < 2.5)
		c = hsv2rgb(vec3(fract(hue + 0.05), 0.35, 1.0));
	else if (k < 3.5)
		c = hsv2rgb(vec3(fract(hue + 0.3), 0.7, 1.0));
	return vec4(c, 1.0);
}

vec4 census(vec2 uv)
{
	if (uv.x * 6.0 > 1.0)
		return cy_paint(floor(uv.x * 6.0) - 1.0);
	vec4 c = clockAt(vec2(0.0, 0.0));
	float n = 0.0;
	float salt = rc_mod(c.x, 997.0);
	for (int i = 0; i < 64; i++) {
		vec3 r = cy_hash3(vec3(float(i), salt, 5.1));
		n += step(0.5, sandAt(floor(r.xy * sandSize)).w);
	}
	float est = c.x < 1.5 ? n / 64.0 : mix(c.y, n / 64.0, 0.05);
	return vec4(min(c.x + 1.0, 100000.0), est, 0.0, 1.0);
}

float cy_population()
{
	return mix(0.13, 0.45, sandAmount);
}

vec4 hop(vec2 uv)
{
	vec2 bin = floor(uv * sandSize);
	vec4 a = sandAt(bin);
	vec4 ck = clockAt(vec2(0.0, 0.0));
	vec3 rnd = cy_hash3(vec3(bin, rc_mod(ck.x, 4096.0) + 0.5));
	vec4 md = cy_mode(iTime);
	if (a.w < 0.5) {
		vec2 pos = (bin + 0.2 + 0.6 * rnd.yz) * sandTexel;
		if (ck.x < 2.5) {
			// the first tick: sand already lying on the first figure, with some strays
			vec3 f = cy_field(pos, md);
			float near = exp(-abs(f.x) / 0.06);
			float pr = cy_population() * (0.3 + 3.0 * near);
			if (rnd.x < pr)
				return vec4(pos, cy_hash3(rnd * 31.0).x, 1.0);
			return vec4(0.0);
		}
		// a few stray grains fall in when the sand runs low
		float deficit = clamp(cy_population() - ck.y, 0.0, 1.0);
		if (rnd.x < deficit * 0.004)
			return vec4(pos, rnd.y, 1.0);
		return vec4(0.0);
	}
	vec3 f = cy_field(a.xy, md);
	float amp = abs(f.x);
	// down the energy slope (toward the nearest still line), harder where the plate shakes more
	vec2 gt = f.yz * sandTexel; // per table texel
	float gl = length(gt) + 1e-4;
	vec2 dir = -sign(f.x) * gt / gl;
	float pull = (0.25 + 0.75 * drive) * (1.0 + 0.6 * iMid);
	vec2 stepv = dir * min(0.85, amp * 8.0 + 0.05) * pull;
	// hopping: a random kick scaled by the shaking (and by the kick drum)
	float ang = rnd.y * 6.2832;
	float hopAmt = (0.15 + 0.85 * bounce) * (1.0 + 2.0 * iKick) * smoothstep(0.02, 0.35, amp) + 0.03 * bounce;
	stepv += vec2(cos(ang), sin(ang)) * hopAmt * rnd.z;
	stepv = stepv * min(1.0, 0.9 / (length(stepv) + 1e-5));
	vec2 np = a.xy + stepv * sandTexel;
	np = clamp(np, vec2(0.022, 0.038), vec2(0.978, 0.962));
	vec2 nb = floor(np * sandSize);
	// a move into a taken texel is refused: the grains heap up
	if ((nb.x != bin.x || nb.y != bin.y) && sandAt(nb).w > 0.5)
		return a;
	return vec4(np, a.z, 1.0);
}

vec4 rebin(vec2 uv) { return sandRebin(uv); }

Splat mark(vec2 uv)
{
	Splat s;
	s.pos = vec2(0.0, 0.0);
	s.color = vec4(0.0, 0.0, 0.0, 0.0);
	return s;
}

// the sand's depth over 2x2 table texels (4x4 plate pixels at 720p): the table is its own occupancy map,
// since a grain stays inside its own texel
float cy_block(vec2 b)
{
	return (sandAt(b).w + sandAt(b + vec2(1.0, 0.0)).w + sandAt(b + vec2(0.0, 1.0)).w + sandAt(b + vec2(1.0, 1.0)).w) * 0.25;
}

// the heap: r = height (the depth slumped by a soft tent blur), g = the plate's main pairing for the
// output's shiver and sheen (here at low res, not per pixel)
vec4 pile(vec2 uv)
{
	vec2 b = floor(uv * heapSize) * 2.0;
	float h = cy_block(b) * 0.25 + (cy_block(b + vec2(2.0, 0.0)) + cy_block(b - vec2(2.0, 0.0)) + cy_block(b + vec2(0.0, 2.0)) + cy_block(b - vec2(0.0, 2.0))) * 0.1875;
	float asp = iResolution.x / iResolution.y;
	vec4 md = cy_mode(iTime);
	vec3 f = cy_pair((uv - 0.5) * vec2(asp, 1.0) * 2.0, md.x, md.y);
	return vec4(h, f.x * 0.5, 0.0, 1.0);
}

vec4 generate(vec2 uv)
{
	return vec4(0.0, 0.0, 0.0, 1.0);
}

// the ridges: x = how covered (soft piled edges), y = heap height
vec2 cy_ridge(vec2 uv)
{
	float h = heap(uv).r;
	return vec2(smoothstep(0.1, 0.42, h), h);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec2 rg = cy_ridge(uv);
	vec4 old = prev(p);
	// x = the ridges now; z = their fading afterimage
	float keep = pow(clamp((decay - 0.8) * 2.5, 0.0, 0.9), f60);
	return vec4(rg.x, rg.y, max(rg.x, old.z * keep), 1.0);
}

vec4 output(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	vec4 md = cy_mode(iTime);
	// the shiver and sheen: the main pairing, from the heap table
	vec4 hv = heap(uv);
	float fx = hv.g;
	float hue = platePalette + iHuePhase;
	// the plate: a rounded rectangle inset from the frame, on a dark velvet ground
	vec2 hb = vec2(asp * 0.5 - 0.03, 0.47);
	vec2 dq = abs(q) - hb + 0.05;
	float sd = length(max(dq, 0.0)) + min(max(dq.x, dq.y), 0.0) - 0.05;
	vec3 velvet = vec3(0.0);
	if (sd > -0.003) {
		velvet = clockAt(vec2(5.0, 0.0)).rgb * (0.7 + 0.3 * cy_hash2(floor(uv * iResolution * 0.5)));
		velvet *= 0.45 + 0.55 * smoothstep(0.0, 0.03, sd); // the plate's shadow
	}
	// the shiver: the reflection rides on the plate's slope
	float t = iTime;
	vec2 wob = vec2(0.8, -0.6) * fx * 0.012 * (0.3 + 1.7 * shimmer) * sin(t * 23.0) * (1.0 + iHigh);
	vec2 rq = q + wob;
	// anodised colour, deeper toward the edges
	vec3 base = clockAt(vec2(1.0, 0.0)).rgb;
	vec3 deep = clockAt(vec2(2.0, 0.0)).rgb;
	vec3 c = mix(base, deep, smoothstep(0.2, 1.0, length(q * vec2(0.8, 1.2))));
	// brushed: fine streaks along x (a 1D noise down the plate, its phase drifting slowly across)
	float by = q.y * 1400.0 + 3.0 * sin(q.x * 2.0);
	float bi = floor(by);
	float bf = fract(by);
	float br = mix(cy_hash2(vec2(bi, 7.0)), cy_hash2(vec2(bi + 1.0, 7.0)), bf * bf * (3.0 - 2.0 * bf));
	c *= 1.0 + (br - 0.5) * 0.35 * brushed;
	// the softbox: a long soft reflection lying diagonally, its edge catching a hue shift
	float band = dot(rq, normalize(vec2(0.45, 1.0))) + 0.08;
	float sb = exp(-band * band / 0.012) * (0.4 + 0.9 * polish);
	sb *= 0.85 + 0.3 * br * brushed;
	vec3 hl = clockAt(vec2(3.0, 0.0)).rgb;
	c += hl * sb;
	c += clockAt(vec2(4.0, 0.0)).rgb * exp(-(band - 0.2) * (band - 0.2) / 0.004) * 0.25 * polish;
	// the standing wave seen as a faint sheen on the metal
	c *= 1.0 + 0.12 * shimmer * fx * sin(t * 11.0);
	// the input, reflected in the polish
	if (inputMix > 0.0) {
		vec4 inp = input(vec2(1.0 - uv.x, uv.y) + wob);
		c = mix(c, c * 0.5 + inp.rgb * 0.7, inputMix * inp.a * (0.4 + 0.6 * polish));
	}
	// the bevel round the plate's edge
	float rim = smoothstep(-0.012, -0.002, sd) * (1.0 - smoothstep(-0.002, 0.0015, sd));
	c += hl * rim * 0.6 * (0.5 + 0.5 * normalize(q + 1e-4).y * -1.0);
	c = mix(velvet, c, 1.0 - smoothstep(-0.0015, 0.0015, sd));
	// the sand: heaped ridges, lit from the upper left, casting a soft shadow down-right; single
	// grains glint on them, and stray grains lie between
	vec2 ht = heapTexel;
	float hc = hv.r;
	float hxp = heap(uv + vec2(ht.x, 0.0)).r, hxm = heap(uv - vec2(ht.x, 0.0)).r;
	float hyp = heap(uv + vec2(0.0, ht.y)).r, hym = heap(uv - vec2(0.0, ht.y)).r;
	vec3 nrm = normalize(vec3((hxm - hxp) * 2.2, (hym - hyp) * 2.2, 1.0));
	float diff = clamp(dot(nrm, normalize(vec3(-0.55, -0.65, 0.75))), 0.0, 1.0);
	float spec = pow(diff, 12.0);
	float cover = smoothstep(0.1, 0.42, hc);
	cover = max(cover, clamp(prev(uv).z, 0.0, 1.0) * 0.3);
	float shadowH = heap(uv - vec2(2.5, 3.0) / iResolution * 1.0 - ht * 0.8).r;
	float inPlate = 1.0 - smoothstep(-0.01, 0.0, sd);
	c *= 1.0 - 0.6 * smoothstep(0.06, 0.4, shadowH) * (1.0 - cover) * inPlate;
	// the grain in this pixel's table texel, drawn round at its own position
	vec4 sg = sandAt(floor(uv * sandSize));
	float gdot = step(0.5, sg.w) * (1.0 - smoothstep(0.7, 1.7, length((uv - sg.xy) * iResolution)));
	vec4 gr = vec4(0.0, gdot, 0.0, 0.0);
	float tone = sg.w > 0.5 ? 0.55 + 0.45 * sg.z : 0.75;
	vec3 sandc = mix(vec3(1.0, 0.98, 0.94), vec3(1.0, 0.86, 0.62), sandWarmth);
	// grain-scale texture inside the heap: each grain a tiny lit bead
	float grain = 0.8 + 0.3 * clamp(gr.g, 0.0, 1.0) * tone + 0.2 * (cy_hash2(floor(uv * iResolution)) - 0.5);
	vec3 heapc = sandc * (0.62 + 0.6 * diff) * grain + vec3(1.0) * spec * 0.3;
	heapc += vec3(1.0) * iHigh * 0.3 * spec;
	// soft piled edges thin out into loose grains
	float loose = clamp(gr.g, 0.0, 1.0) * (0.55 + 0.45 * tone);
	c = mix(c, sandc * (0.65 + 0.4 * tone), loose * 0.9 * (1.0 - cover) * inPlate);
	c = mix(c, heapc, cover * inPlate);
	// the centre bolt: a domed, knurled cap
	if (bolt > 0.5 && length(q) < 0.045) {
		float r = length(q);
		float cap = 1.0 - smoothstep(0.026, 0.029, r);
		vec2 nq = q / 0.028;
		float dome = sqrt(max(1.0 - dot(nq, nq), 0.0));
		float knurl = 0.85 + 0.15 * sin(atan(q.y, q.x) * 36.0);
		vec3 boltc = vec3(0.75, 0.76, 0.8) * (0.35 + 0.65 * dome) * mix(knurl, 1.0, dome * dome);
		boltc += vec3(1.0) * pow(max(dot(normalize(vec3(nq, dome + 0.001)), normalize(vec3(-0.4, -0.6, 1.0))), 0.0), 30.0);
		c *= 1.0 - 0.6 * (1.0 - smoothstep(0.027, 0.04, length(q - vec2(0.004, 0.006)))) * (1.0 - cap);
		c = mix(c, boltc, cap);
	}
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(max(c, vec3(0.0)), 1.0);
}
