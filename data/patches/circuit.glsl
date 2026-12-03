// Circuit: a printed circuit board routing itself. Sixteen router heads crawl across a vivid
// solder-mask board, laying bright copper traces cell by cell; they run straight, bend at 45
// degrees, swerve off the edges, and when a run ends a new one starts from a fresh via. The
// traces they lay stay on the board (the feedback buffer is the board: each pixel remembers
// whether copper is there and where along its run it lies), and neon signal pulses race along
// every trace in the direction it was laid, while each head throws a white-hot spark. Old traces
// slowly tarnish back into the mask so the board keeps being rerouted.
// Core controls: Zoom / Rotate frame the camera over the board, Decay (softened by Tarnish) sets
// how long a trace lasts, Hue Shift turns the mask and signal colours, Input Mix prints the input
// onto the board as silkscreen under the traces.
// Macros: 1 routing speed, 2 grid size, 3 bendiness, 4 palette, 5 pulse speed, 6 pulse spacing,
// 7 trace width, 8 trace life.

// @group Routing
uniform float routeSpeed = 0.5; // @range 0 1 @macro 1 @label "Routing Speed"
uniform float gridCells = 40.0; // @range 24 56 @macro 2 @label "Grid Cells Across"
uniform float bendiness = 0.5; // @range 0 1 @macro 3 @label "Bendiness"
uniform float boardPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float pulseSpeed = 0.5; // @range 0 1 @macro 5 @label "Pulse Speed"
uniform float pulseSpacing = 0.5; // @range 0 1 @macro 6 @label "Pulse Spacing"
uniform float traceWidth = 0.5; // @range 0 1 @macro 7 @label "Trace Width"
uniform float traceLife = 0.5; // @range 0 1 @macro 8 @label "Trace Life"
// @group Board
uniform float runLength = 0.5; // @range 0 1 @step 0.05 @label "Run Length"
uniform float tarnish = 0.3; // @range 0 1 @step 0.05 @label "Tarnish (Decay Strength)"
uniform float maskLevel = 0.6; // @range 0.3 1 @step 0.05 @label "Mask Brightness"
uniform float silkscreen = 0.5; // @range 0 1 @step 0.05 @label "Silkscreen"
uniform float sparks = 0.6; // @range 0 1 @step 0.05 @label "Head Sparks"

// grid size in cells (whole numbers, square cells)
vec2 ci_grid()
{
	float cols = floor(gridCells + 0.5);
	return vec2(cols, floor(cols * iResolution.y / iResolution.x + 0.5));
}

// one of the 8 compass steps, 45 degrees apart
vec2 ci_dir(float d)
{
	float a = d * 0.7853982;
	return floor(vec2(cos(a), sin(a)) + 0.5);
}

vec4 ci_state(float k)
{
	return prev(vec2((k + 0.5) / iResolution.x, 0.5 / iResolution.y));
}

// the board's substrate: solder mask with a faint grid, a few chip footprints and silkscreen marks
vec4 generate(vec2 uv)
{
	vec2 gr = ci_grid();
	vec2 pc = uv * gr;
	float hb = boardPalette - 0.5 + iHuePhase;
	vec3 mask = hsv2rgb(vec3(fract(0.42 + hb), 0.9, maskLevel * (0.85 + 0.15 * noise(uv * 40.0))));
	float dots = smoothstep(0.09, 0.04, length(fract(pc) - 0.5));
	vec3 c = mask * (1.0 + 0.25 * dots);
	// chip footprints: dark package bodies ringed with pads, on a coarse grid
	vec2 bp = uv * vec2(4.0, 3.0);
	vec2 bc = floor(bp);
	float has = step(0.55, rc_hash(bc + 4.2));
	vec2 bq = (fract(bp) - 0.5) * vec2(iResolution.x / iResolution.y * 3.0 / 4.0, 1.0);
	vec2 sz = vec2(0.17, 0.11) * (0.8 + 0.4 * rc_hash(bc + 1.1));
	vec2 dq = abs(bq) - sz;
	float body = step(max(dq.x, dq.y), 0.0);
	float pins = step(max(dq.x, dq.y), 0.035) * (1.0 - body) * step(0.5, fract(bq.x * 40.0)) * step(abs(bq.x), sz.x - 0.01);
	vec3 chip = hsv2rgb(vec3(fract(0.7 + hb), 0.35, 0.22));
	c = mix(c, chip, body * has);
	c = mix(c, vec3(1.0, 0.85, 0.45), pins * has);
	float silk = step(abs(max(dq.x, dq.y) - 0.06), 0.004) * has;
	c = mix(c, vec3(0.95), silk * silkscreen);
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	vec2 gr = ci_grid();
	float speed = mix(3.0, 30.0, routeSpeed * routeSpeed);
	float lambda = mix(2.0, 9.0, pulseSpacing);
	// -- the bottom row's first 32 texels are the 16 router heads: (cell x, cell y, progress)
	// and (direction, run count, pulse phase at the cell)
	if (uv.y < px.y && uv.x < 32.0 * px.x) {
		float k = floor(uv.x * iResolution.x);
		float wi = floor(k * 0.5);
		vec4 A = ci_state(wi * 2.0);
		vec4 B = ci_state(wi * 2.0 + 1.0);
		vec2 cell = floor(A.xy + 0.5);
		float dir = floor(B.x + 0.5);
		float age = floor(B.y + 0.5) - 1.0;
		bool ok = abs(B.x - dir) < 0.01 && dir >= 0.0 && dir <= 7.0 && cell.x >= 0.0 && cell.y >= 0.0 && cell.x < gr.x && cell.y < gr.y && A.z >= 0.0 && A.z <= 1.01 && B.y >= 0.5 && abs(A.x - cell.x) < 0.01;
		float hs = rc_hash(vec2(wi * 7.13 + age * 1.31, fract(iTime * 0.731) * 97.0 + cell.x * 0.37 + cell.y * 1.71));
		float maxRuns = mix(6.0, 40.0, runLength) * (0.5 + rc_hash(vec2(wi, 3.3 + floor(iTime * 0.1))));
		float prog = A.z;
		float sph = B.z;
		bool spawn = !ok || age > maxRuns;
		if (!spawn) {
			vec2 dv = ci_dir(dir);
			float seg = length(dv);
			prog += speed * iDelta / seg;
			if (prog >= 1.0) {
				// arrive in the next cell, then pick the next step: mostly straight, sometimes 45 degrees
				cell += dv;
				sph = fract(sph + seg / lambda);
				prog = 0.0;
				age += 1.0;
				float bend = 0.08 + 0.5 * bendiness;
				if (hs < bend * 0.5)
					dir = rc_mod(dir + 1.0, 8.0);
				else if (hs < bend)
					dir = rc_mod(dir + 7.0, 8.0);
				// swerve off the edges (90 degrees, then back the way it came)
				vec2 nx = cell + ci_dir(dir);
				if (nx.x < 0.0 || nx.y < 1.0 || nx.x >= gr.x || nx.y >= gr.y)
					dir = rc_mod(dir + 2.0, 8.0);
				nx = cell + ci_dir(dir);
				if (nx.x < 0.0 || nx.y < 1.0 || nx.x >= gr.x || nx.y >= gr.y)
					dir = rc_mod(dir + 4.0, 8.0);
				nx = cell + ci_dir(dir);
				if (nx.x < 0.0 || nx.y < 1.0 || nx.x >= gr.x || nx.y >= gr.y)
					spawn = true;
			}
		}
		if (spawn) {
			cell = floor(vec2(rc_hash(vec2(hs * 13.0, wi + 1.7)), rc_hash(vec2(wi * 3.1, hs * 7.0 + 2.9))) * (gr - 4.0)) + 2.0;
			dir = floor(rc_hash(vec2(hs, wi * 5.3)) * 4.0) * 2.0;
			age = 0.0;
			prog = 0.0;
			sph = rc_hash(vec2(wi, hs));
		}
		if (rc_mod(k, 2.0) < 0.5)
			return vec4(cell, prog, 1.0);
		return vec4(dir, age + 1.0, sph, 1.0);
	}
	// -- the board: r = copper (2 = via pad), g = pulse phase along the run, b = head spark
	vec4 s = prev(uv);
	float keep = pow(mix(1.0, decay, mix(0.01, 0.3, tarnish) * mix(2.5, 0.15, traceLife)), f60);
	float r = s.r * keep;
	float g = s.g;
	float b = s.b * pow(0.8, f60);
	vec2 pc = uv * gr - 0.5;
	float w = mix(0.07, 0.24, traceWidth);
	for (int i = 0; i < 16; i++) {
		float fi = float(i);
		vec4 A = ci_state(fi * 2.0);
		vec4 B = ci_state(fi * 2.0 + 1.0);
		vec2 c0 = floor(A.xy + 0.5);
		vec2 dv = ci_dir(floor(B.x + 0.5));
		vec2 head = c0 + dv * A.z;
		vec2 pa = pc - c0;
		vec2 ba = head - c0;
		float tl = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-5), 0.0, 1.0);
		float d = length(pa - ba * tl);
		if (d < w) {
			r = max(r, 1.0);
			g = fract(B.z + tl * A.z * length(dv) / lambda);
		}
		// a via where each run starts
		if (B.y > 0.5 && B.y < 1.5 && length(pa) < w * 2.2)
			r = 2.0;
		float hd = length(pc - head);
		b = max(b, exp(-hd * hd * 18.0));
	}
	return vec4(r, g, b, 1.0);
}

vec4 output(vec2 uv)
{
	vec2 q = rot(uv - 0.5, rotate * 3.0) / zoom + 0.5;
	vec2 px = 1.0 / iResolution;
	q = max(q, px * 2.5);
	vec4 s = prev(q);
	float hb = boardPalette - 0.5 + iHuePhase;
	vec3 c = gen(q).rgb;
	vec4 inp = input(q);
	c = mix(c, mix(c, vec3(1.0), luma(inp.rgb)), inp.a * inputMix);
	// copper: bevelled by the slope of the trace mask, brighter on its top edge
	float cu = clamp(s.r, 0.0, 1.0);
	float up = clamp(prev(q - vec2(0.0, px.y * 1.5)).r, 0.0, 1.0);
	float bev = cu - up;
	vec3 copper = hsv2rgb(vec3(fract(0.1 + hb * 0.3), 0.75, 1.0)) * (0.85 + 0.6 * bev);
	float cover = smoothstep(0.08, 0.5, cu);
	// tarnished traces sink back toward the mask colour, tinted
	copper = mix(c * 1.25, copper, smoothstep(0.1, 0.7, cu));
	c = mix(c, copper, cover);
	// vias: a gold ring with a dark drill hole
	float via = smoothstep(1.2, 1.8, s.r);
	c = mix(c, vec3(1.0, 0.9, 0.55), via);
	// signal pulses race along every trace in the order it was laid
	float ph = fract(s.g * 3.0 - iTime * mix(0.3, 3.0, pulseSpeed));
	float pulse = smoothstep(0.7, 0.97, ph) * smoothstep(1.0, 0.97, ph);
	vec3 sig = hsv2rgb(vec3(fract(0.85 + hb), 0.8, 1.0));
	c += sig * pulse * cover * 1.6 * smoothstep(0.3, 0.9, cu);
	// the heads' sparks
	c += mix(vec3(1.0), hsv2rgb(vec3(fract(0.55 + hb), 0.6, 1.0)), 0.4) * s.b * sparks * 1.8;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
