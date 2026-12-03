// Life: a cellular automaton run live in the feedback buffer. A grid of glowing cells is born,
// survives and dies by Life-like rules (Conway's Life by default; Maze, Coral, HighLife and Day &
// Night on the Rule macro), and every cell's colour tells its age: newborns flash white-hot,
// then burn yellow, orange, magenta and on round the wheel the longer they hold. Wherever cells
// have lived they leave a coloured smoke trail that drifts out of the grid and fades, so gliders
// paint comet tails and oscillators glow in rings. Fresh soups of random cells keep landing at
// wandering spots, so the colony never dies out or freezes.
// The feedback buffer holds each cell's state and age (r), and the trail's strength and hue
// (g, b); its corner texel keeps the generation clock.
// Core controls: Zoom / Rotate drift the smoke trails (scaled by Trail Drift; the grid itself
// never moves), Decay (with Trail Length) sets how long a trail lingers, Hue Shift turns the age
// colours over time, Saturation / Brightness grade the result, Input Mix brings cells to life
// wherever the input is bright.
// Macros: 1 cell size, 2 generations per second, 3 rule (Maze > Coral > Life > HighLife > Day &
// Night), 4 reseeding, 5 palette, 6 trail length, 7 glow.

// @group Life
uniform float cellSize = 9.0; // @range 4 14 @macro 1 @label "Cell Size (px)"
uniform float stepRate = 11.0; // @range 2 20 @macro 2 @label "Generations / s"
uniform float rule = 0.5; // @range 0 1 @macro 3 @label "Rule (Maze > Coral > Life > HighLife > Day&Night)"
uniform float reseed = 0.5; // @range 0 1 @macro 4 @label "Reseeding"
uniform float lifePalette = 0.5; // @range 0 1 @macro 5 @label "Palette"
uniform float trailLength = 0.5; // @range 0 1 @macro 6 @label "Trail Length"
uniform float glow = 0.5; // @range 0 1 @macro 7 @label "Glow"
// @group Look
uniform float ageSpan = 14.0; // @range 5 120 @step 1 @label "Generations to Full Age"
uniform float hueRange = 0.75; // @range 0.1 1 @step 0.05 @label "Age Hue Range"
uniform float roundness = 0.5; // @range 0 1 @step 0.05 @label "Cell Roundness"
uniform float ground = 0.42; // @range 0.1 0.8 @step 0.01 @label "Ground Brightness"
uniform float trailDrift = 0.25; // @range 0 1 @step 0.05 @label "Trail Drift (Zoom / Rotate Strength)"
uniform float density = 0.35; // @range 0.1 0.6 @step 0.01 @label "Soup Density"

float lf_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// birth / survival bitmasks (bit n set = n neighbours): x = born, y = survives
vec2 lf_rule()
{
	float k = floor(clamp(rule, 0.0, 1.0) * 4.999);
	vec2 m = vec2(8.0, 12.0); // Life B3/S23
	if (k < 0.5)
		m = vec2(8.0, 62.0); // Maze B3/S12345
	else if (k < 1.5)
		m = vec2(8.0, 496.0); // Coral B3/S45678
	else if (k > 3.5)
		m = vec2(456.0, 472.0); // Day & Night B3678/S34678
	else if (k > 2.5)
		m = vec2(72.0, 12.0); // HighLife B36/S23
	return m;
}

float lf_bit(float mask, float n)
{
	return step(0.5, rc_mod(floor(mask / exp2(n)), 2.0));
}

vec2 lf_grid()
{
	return max(floor(iResolution / max(cellSize, 2.0)), vec2(4.0, 4.0));
}

// a cell's stored state (0 dead, 1 + age when alive); cells wrap round the edges
float lf_cell(vec2 c, vec2 grid)
{
	return prev((rc_mod(c, grid) + 0.5) / grid).r;
}

// the colour of a given age (0 newborn .. 1 old)
vec3 lf_agecol(float a)
{
	float h = lifePalette + 0.62 + iHuePhase - a * hueRange;
	return hsv2rgb(vec3(fract(h), 0.85 + 0.15 * smoothstep(0.0, 0.25, a), 1.0));
}

vec4 generate(vec2 uv)
{
	return vec4(0.0, 0.0, 0.0, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	// the corner texel is the generation clock: step phase, seconds since seeding, tag 0.25
	vec3 clk = prev(px * 0.5).rgb;
	bool valid = abs(clk.b - 0.25) < 0.01 && clk.r >= 0.0 && clk.r <= 1.01 && clk.g >= 0.0 && clk.g <= 4.01;
	float ph = (valid ? clk.r : 0.0) + iDelta * stepRate;
	bool stepNow = ph >= 1.0;
	if (uv.x < px.x && uv.y < px.y)
		return vec4(ph - floor(ph), min((valid ? clk.g : 0.0) + iDelta, 4.0), 0.25, 1.0);

	vec2 grid = lf_grid();
	vec2 cell = floor(uv * grid);
	float s = lf_cell(cell, grid);
	float gn = floor(iTime * stepRate);
	if (!valid) {
		// a fresh buffer: a full soup with scattered ages, so the first frame is already colourful
		float h = lf_hash(cell + fract(iTime * 0.37) * 97.0);
		s = h < density ? 1.0 + floor(lf_hash(cell * 1.7 + 3.1) * ageSpan) : 0.0;
	} else if (stepNow) {
		float n = 0.0;
		n += step(0.5, lf_cell(cell + vec2(-1.0, -1.0), grid));
		n += step(0.5, lf_cell(cell + vec2(0.0, -1.0), grid));
		n += step(0.5, lf_cell(cell + vec2(1.0, -1.0), grid));
		n += step(0.5, lf_cell(cell + vec2(-1.0, 0.0), grid));
		n += step(0.5, lf_cell(cell + vec2(1.0, 0.0), grid));
		n += step(0.5, lf_cell(cell + vec2(-1.0, 1.0), grid));
		n += step(0.5, lf_cell(cell + vec2(0.0, 1.0), grid));
		n += step(0.5, lf_cell(cell + vec2(1.0, 1.0), grid));
		vec2 m = lf_rule();
		bool alive = s > 0.5;
		if (alive)
			s = lf_bit(m.y, n) > 0.5 ? min(s + 1.0, 1000.0) : 0.0;
		else
			s = lf_bit(m.x, n) > 0.5 ? 1.0 : 0.0;
		// reseeding: soups of random cells land at wandering spots, a few per second
		float period = mix(4.0, 0.6, reseed);
		for (int i = 0; i < 3; i++) {
			float fi = float(i);
			float o = fi / 3.0;
			float k1 = floor(iTime / period + o);
			float k0 = floor((iTime - 1.0 / stepRate) / period + o);
			if (k1 > k0 && reseed > 0.0) {
				vec2 sd = vec2(k1 * 1.37 + fi * 9.1, fi * 4.3 + 2.0);
				vec2 c = floor(vec2(lf_hash(sd), lf_hash(sd + 5.7)) * grid);
				vec2 dc = abs(cell - c);
				dc = min(dc, grid - dc);
				float r = mix(4.0, 9.0, lf_hash(sd + 1.9));
				if (length(dc) < r && lf_hash(cell * 1.13 + gn * 0.731) < 0.45)
					s = max(s, 1.0);
			}
		}
		// Input Mix: the input's bright parts come alive
		vec4 inp = input((cell + 0.5) / grid);
		if (inputMix > 0.0 && luma(inp.rgb) * inp.a > 0.5 && lf_hash(cell + gn * 0.37) < inputMix * 0.6)
			s = max(s, 1.0);
	}

	// the smoke trail: per pixel, drifted by Zoom / Rotate, fading with Decay
	vec2 tp = rot(uv - 0.5, rotate * trailDrift) / mix(1.0, zoom, trailDrift) + 0.5;
	tp = clamp(tp, px * 1.5, vec2(1.0, 1.0) - px * 0.5);
	vec2 tr = prev(tp).gb;
	tr.x *= pow(decay, mix(3.0, 0.35, trailLength));
	if (s > 0.5) {
		float a = clamp((s - 1.0) / ageSpan, 0.0, 1.0);
		tr = vec2(1.0, a);
	}
	return vec4(s, tr, 1.0);
}

vec4 output(vec2 uv)
{
	vec2 grid = lf_grid();
	vec2 su = max(uv, 2.0 / iResolution);
	vec2 cell = floor(su * grid);
	vec2 f = fract(su * grid) - 0.5;
	float s = lf_cell(cell, grid);
	vec3 t = prev(su).rgb;
	// a deep coloured ground with a faint lattice
	float h0 = lifePalette + iHuePhase;
	float lat = smoothstep(0.42, 0.5, max(abs(f.x), abs(f.y)));
	vec3 c = hsv2rgb(vec3(fract(h0 + 0.18 + 0.05 * sin(uv.x * 3.0 + uv.y * 2.0 + iTime * 0.1)), 0.9, ground * (1.0 - 0.25 * lat)));
	// smoke: the trail in the colour of the age the cell had
	float tg = t.g * t.g;
	c = mix(c, lf_agecol(t.b) * 0.95, clamp(tg * 0.85, 0.0, 1.0));
	// glow: a soft halo of the trail around each living patch
	vec2 o = 1.2 / grid;
	float halo = (prev(su + vec2(o.x, 0.0)).g + prev(su - vec2(o.x, 0.0)).g + prev(su + vec2(0.0, o.y)).g + prev(su - vec2(0.0, o.y)).g) * 0.25;
	c += lf_agecol(t.b) * halo * glow * 0.6;
	// living cells: rounded tiles lit from the centre, white-hot when newborn
	if (s > 0.5) {
		float a = clamp((s - 1.0) / ageSpan, 0.0, 1.0);
		vec2 q = abs(f);
		float rr = 0.32 * roundness;
		float d = length(max(q - (0.4 - rr), vec2(0.0, 0.0))) - rr;
		float body = smoothstep(0.03, -0.03, d);
		vec3 cc = lf_agecol(a) * (1.0 + 0.4 * glow);
		cc = mix(cc, vec3(1.0, 0.98, 0.92), step(s, 1.5) * 0.6);
		cc *= 0.85 + 0.35 * smoothstep(0.5, 0.0, length(f));
		c = mix(c, cc, body);
	}
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
