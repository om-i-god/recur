// Physarum: a slime mould of tens of thousands of agents in three species, run as a real simulation
// (Jones 2010: sense, rotate, move, deposit). Each agent sniffs the trail ahead of it through three
// sensors, turns toward the strongest scent and steps forward, laying its own species' trail as it
// goes; the trails spread and fade. Agents follow their own kind and shy away from the other two, so
// the colony grows into glowing veined networks in three bold colours that braid, compete for
// territory and constantly rewire. Drifting food spots pull every species, so highways form between
// them like a mould spanning oat flakes.
// Simulation: an agent table (480x270, one agent per texel: position, heading, species) moves twice
// per tick; the trail (0.375 of the render size, wrapping: one channel per species plus the shared food
// scent in alpha) takes the agents' deposits, then blurs and decays; a quarter-size glow buffer blooms
// it. A move into a taken texel is refused (Jones), arrivals that collide are settled at random, and
// empty texels beside agents hatch copies of them, holding the colony near its Population share.
// Audio: flow (overall energy) speeds the agents up, kicks make them branch and turn off their veins,
// snares flash the glow, hats sharpen the fine veins.
// Core controls: Zoom / Rotate drift the glowing afterimage of the network (scaled by Afterglow
// Drift; the colony itself never moves), Decay sets how long that afterimage lasts, Hue Shift turns
// the palette over time, Saturation / Brightness grade the result, Input Mix makes the input's bright
// areas food.
// Macros: 1 network (fine lace > thick highways), 2 speed, 3 rivalry between species, 4 palette,
// 5 food, 6 trail persistence, 7 glow.

// @state agents 480x270 full wrap
// @state trail 0.375 wrap
// @state glow 0.25 wrap
// @state clock 1x1 full
// @step tick -> clock
// @step move -> agents
// @step rebin -> agents
// @step move -> agents
// @step rebin -> agents
// @scatter deposit agents -> trail accumulate
// @step diffuse -> trail
// @step bloom -> glow

// @group Physarum
uniform float network = 0.5; // @range 0 1 @macro 1 @label "Network (Lace > Highways)"
uniform float speed = 0.7; // @range 0.45 0.95 @macro 2 @label "Speed"
uniform float rivalry = 0.5; // @range 0 1 @macro 3 @label "Rivalry (Interlaced > Territories)"
uniform float physPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float food = 0.5; // @range 0 1 @macro 5 @label "Food"
uniform float persistence = 0.5; // @range 0 1 @macro 6 @label "Trail Persistence"
uniform float glowAmount = 0.75; // @range 0 1.5 @macro 7 @label "Glow"
// @group Colony
uniform float population = 0.12; // @range 0.04 0.3 @step 0.01 @label "Population (Share of the Table)"
uniform float sensorSpread = 1.0; // @range 0.5 2 @step 0.05 @label "Sensor Spread"
uniform float wander = 0.3; // @range 0 1 @step 0.05 @label "Wander"
uniform float kickBranch = 0.7; // @range 0 1 @step 0.05 @label "Kick Branching"
uniform float flowSpeed = 0.6; // @range 0 1 @step 0.05 @label "Flow Speed-up"
// @group Look
uniform float veinGain = 1.0; // @range 0.3 2.5 @step 0.05 @label "Vein Brightness"
uniform float ground = 0.5; // @range 0 1 @step 0.05 @label "Ground"
uniform float afterDrift = 0.3; // @range 0 1 @step 0.05 @label "Afterglow Drift (Zoom / Rotate Strength)"

// hash: 3 values in 0..1 from a 3D seed (no trig, stable on half-precision-free paths)
vec3 ph_hash3(vec3 p)
{
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

// the drifting food spots (shared attractant), 0..1 strength at uv
float ph_food(vec2 uv)
{
	vec2 asp = vec2(agentsSize.x / agentsSize.y, 1.0);
	float f = 0.0;
	for (int i = 0; i < 6; i++) {
		float fi = float(i);
		float t = iTime * (0.013 + 0.004 * fi) + fi * 2.39 + iSeed * 6.2832;
		vec2 c = vec2(0.5 + 0.42 * sin(t * 1.7 + fi * 0.9), 0.5 + 0.40 * sin(t * 1.1 + fi * 2.1));
		vec2 d = uv - c;
		d -= floor(d + 0.5); // nearest copy on the torus
		f += smoothstep(0.035, 0.0, length(d * asp));
	}
	return min(f, 1.0);
}

// sensor geometry along the Network macro: sensor angle (rad), sensor distance and turn (rad)
vec3 ph_geometry()
{
	float n = clamp(network, 0.0, 1.0);
	float sa = mix(0.45, 0.65, n);
	float so = mix(7.5, 23.25, n); // table texels (10..31 on the 640-wide table it was tuned on)
	float ra = mix(0.65, 0.83, n);
	return vec3(sa * sensorSpread, so, ra);
}

// the clock: x = ticks since the start, y = the share of table texels holding an agent (sampled)
vec4 tick(vec2 uv)
{
	vec4 c = clockAt(vec2(0.0, 0.0));
	vec2 stp = agentsSize / vec2(32.0, 18.0);
	float n = 0.0;
	for (int j = 0; j < 18; j++) {
		for (int i = 0; i < 32; i++)
			n += step(0.5, agentsAt(floor((vec2(float(i), float(j)) + 0.37) * stp)).w);
	}
	return vec4(c.x + 1.0, n / 576.0, 0.0, 1.0);
}

float ph_sense(vec2 p, vec3 w)
{
	vec4 t = trail(p);
	return dot(t.rgb, w) + food * 2.5 * t.a;
}

// an agent: .xy position (0..1, wrapping), .z heading (rad), .w species + 1 (0 = empty texel)
vec4 move(vec2 uv)
{
	vec2 bin = floor(uv * agentsSize);
	vec4 a = agentsAt(bin);
	vec3 rnd = ph_hash3(vec3(bin, rc_mod(iTime * 60.0, 4096.0) + 17.0 * iStep + 91.0 * iSeed));
	if (a.w <= 0.0) {
		// empty texels fill toward the Population share: at the start at random, afterwards mostly by
		// division (a copy of a neighbouring agent, same species, nearly the same heading) so newborns
		// join the network instead of dusting the voids; a rarer random hatch keeps an empty world alive
		vec3 r2 = ph_hash3(rnd * 413.7 + bin.yxx);
		vec4 ck = clockAt(vec2(0.0, 0.0));
		if (ck.x < 2.5) {
			if (rnd.x >= population)
				return vec4(0.0, 0.0, 0.0, 0.0);
			return vec4((bin + 0.2 + 0.6 * r2.yz) * agentsTexel, r2.z * 6.2832 + r2.y * 31.0, floor(r2.x * 2.999) + 1.0);
		}
		float deficit = clamp(population - ck.y, 0.0, 1.0);
		float k = floor(r2.x * 7.999);
		float kk = k + step(3.5, k); // 0..8 without the centre (4)
		vec4 par = agentsAt(bin + vec2(rc_mod(kk, 3.0), floor(kk / 3.0)) - 1.0);
		if (par.w > 0.0 && rnd.x < deficit * 2.0)
			return vec4((bin + 0.2 + 0.6 * r2.yz) * agentsTexel, par.z + (rnd.y - 0.5) * 0.6, par.w);
		if (rnd.x > 1.0 - deficit * 0.01 - 0.00002)
			return vec4((bin + 0.5) * agentsTexel, r2.z * 6.2832, floor(r2.y * 2.999) + 1.0);
		return vec4(0.0, 0.0, 0.0, 0.0);
	}
	float s = a.w - 1.0;
	vec3 own = vec3(step(s, 0.5), step(0.5, s) * step(s, 1.5), step(1.5, s));
	float rv = 0.12 * rivalry * rivalry; // the networks turn into rival lanes quickly past this
	vec3 w = own * (1.0 + rv) - rv;
	vec3 g = ph_geometry();
	float hd = a.z;
	// sensors: g.y table texels ahead, at -g.x, 0, +g.x
	vec2 st = agentsTexel * g.y;
	float fc = ph_sense(a.xy + vec2(cos(hd), sin(hd)) * st, w);
	float fl = ph_sense(a.xy + vec2(cos(hd + g.x), sin(hd + g.x)) * st, w);
	float fr = ph_sense(a.xy + vec2(cos(hd - g.x), sin(hd - g.x)) * st, w);
	if (fc >= fl && fc >= fr) {
		// on the scent: keep going
	} else if (fc < fl && fc < fr) {
		hd += (rnd.y < 0.5 ? -1.0 : 1.0) * g.z;
	} else if (fl > fr) {
		hd += g.z;
	} else {
		hd -= g.z;
	}
	// a little wander, and kicks throw agents off their veins so new branches sprout
	hd += (rnd.z - 0.5) * 0.3 * wander;
	float kick = clamp(iKick, 0.0, 1.0) * kickBranch;
	if (rnd.x < kick * 0.35)
		hd += (rnd.y - 0.5) * 3.2;
	hd = rc_mod(hd, 6.2832);
	float v = speed * 0.75 * (1.0 + flowSpeed * clamp(iFlow, 0.0, 1.0)); // tuned on a 640-wide table
	v = min(v, 0.7125); // the old 0.95-texel cap in uv (never more than a table texel per move)
	vec2 np = fract(a.xy + vec2(cos(hd), sin(hd)) * v * agentsTexel);
	// Jones's rule: a move into a texel that already holds an agent is refused, and the agent turns to
	// a random heading instead (so crowds jostle rather than merge)
	vec2 nb = floor(np * agentsSize);
	if (abs(nb.x - bin.x) + abs(nb.y - bin.y) > 0.5 && agentsAt(nb).w > 0.0)
		return vec4(a.xy, rnd.y * 6.2832, a.w);
	return vec4(np, hd, a.w);
}

// hands agents on to the texel they moved into, like agentsRebin, but when several arrive at once the
// winner is drawn at random each tick: a fixed neighbour order would favour one direction of travel
// and slowly comb the whole colony into parallel lanes
vec4 rebin(vec2 uv)
{
	vec2 bin = floor(uv * agentsSize);
	vec4 own = agentsAt(bin);
	vec2 d0 = floor(fract(own.xy) * agentsSize) - bin;
	if (own.w > 0.0 && abs(d0.x) + abs(d0.y) < 0.5)
		return own; // an agent that stays keeps its texel
	vec4 best = vec4(0.0, 0.0, 0.0, 0.0);
	float bestKey = 2.0;
	float salt = rc_mod(iTime * 60.0, 4096.0) + 7.0 * iStep;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 nb = bin + vec2(float(i), float(j));
			vec4 a = agentsAt(nb);
			vec2 d = floor(fract(a.xy) * agentsSize) - bin;
			if (a.w > 0.0 && abs(d.x) + abs(d.y) < 0.5) {
				float key = ph_hash3(vec3(rc_mod(nb, agentsSize), salt)).x;
				if (key < bestKey) {
					best = a;
					bestKey = key;
				}
			}
		}
	}
	return best;
}

Splat deposit(vec2 uv)
{
	vec4 a = agentsAt(floor(uv * agentsSize));
	float s = a.w - 1.0;
	vec3 own = vec3(step(s, 0.5), step(0.5, s) * step(s, 1.5), step(1.5, s));
	Splat o;
	o.pos = a.xy;
	o.color = vec4(own * (4.0 * step(0.5, a.w)), 0.0);
	return o;
}

// trails spread (a [1 2 1] blur) and fade; the food scent is refreshed from the spots and the input
vec4 diffuse(vec2 uv)
{
	vec2 h = trailTexel * 0.28; // the [1 2 1] spread of a 640-wide trail
	vec4 c = trail(uv);
	vec4 b = 0.25 * (trail(uv + vec2(h.x, h.y)) + trail(uv + vec2(-h.x, h.y)) + trail(uv + vec2(h.x, -h.y)) +
			 trail(uv - h));
	vec4 t = mix(c, b, 0.9);
	float keep = mix(0.75, 0.93, clamp(persistence, 0.0, 1.0)); // once per tick, after both moves
	t.rgb *= keep;
	t.rgb = min(t.rgb, vec3(40.0, 40.0, 40.0));
	vec4 inp = input(uv);
	float src = max(ph_food(uv), inputMix * inp.a * smoothstep(0.35, 0.9, luma(inp.rgb)));
	t.a = max(t.a * 0.96, src);
	return t;
}

// the glow: a 4x4 box of the trail, smoothed over time
vec4 bloom(vec2 uv)
{
	vec2 h = trailTexel * 0.75;
	vec4 b = 0.25 * (trail(uv + vec2(h.x, h.y)) + trail(uv + vec2(-h.x, h.y)) + trail(uv + vec2(h.x, -h.y)) +
			 trail(uv - h));
	return mix(glow(uv), b, 0.5);
}

vec3 ph_colour(float i, float h)
{
	return hsv2rgb(vec3(fract(h + i * 0.31 + 0.04 * sin(i * 2.0 + iTime * 0.07)), 0.88, 1.0));
}

// the network lit: tone-mapped veins per species in their own colour, a bloom around them, food nodes
vec3 ph_compose(vec2 uv)
{
	float h = physPalette + iHuePhase;
	vec3 c0 = ph_colour(0.0, h);
	vec3 c1 = ph_colour(1.0, h);
	vec3 c2 = ph_colour(2.0, h);
	vec4 t = trail(uv);
	float gain = 0.3 * veinGain * (1.0 + 0.4 * clamp(iHat, 0.0, 1.0));
	// a soft floor hides the faint wake of lone strays so the veins read clean
	vec3 v = vec3(1.0, 1.0, 1.0) - exp(-max(t.rgb - 1.5, vec3(0.0, 0.0, 0.0)) * gain);
	vec2 gh = glowTexel * 1.5;
	vec4 g = 0.4 * glow(uv) + 0.15 * (glow(uv + vec2(gh.x, 0.0)) + glow(uv - vec2(gh.x, 0.0)) +
					  glow(uv + vec2(0.0, gh.y)) + glow(uv - vec2(0.0, gh.y)));
	vec3 gv = vec3(1.0, 1.0, 1.0) - exp(-max(g.rgb, vec3(0.0, 0.0, 0.0)) * 0.12);
	float flash = 1.0 + 1.2 * clamp(iSnare, 0.0, 1.0);
	vec3 groundCol = hsv2rgb(vec3(fract(h + 0.68), 0.75, 0.07 + 0.08 * ground));
	float vig = 1.0 - 0.35 * dot(uv - 0.5, uv - 0.5) * 2.0;
	vec3 col = groundCol * vig;
	col += (c0 * gv.r + c1 * gv.g + c2 * gv.b) * glowAmount * 0.55 * flash;
	col += (c0 * v.r + c1 * v.g + c2 * v.b) * 0.8;
	// vein cores: where the trail stands above its own blurred surroundings, a hotter, lighter line
	vec3 ridge = vec3(1.0, 1.0, 1.0) - exp(-max(t.rgb - g.rgb * 1.25, vec3(0.0, 0.0, 0.0)) * gain * 1.5);
	col += (mix(c0, vec3(1.0, 1.0, 1.0), 0.35) * ridge.r + mix(c1, vec3(1.0, 1.0, 1.0), 0.35) * ridge.g +
		mix(c2, vec3(1.0, 1.0, 1.0), 0.35) * ridge.b) * 0.45;
	// where veins pile up they burn toward white
	float hot = v.r * v.g + v.g * v.b + v.b * v.r;
	col += vec3(1.0, 0.95, 0.9) * hot * 0.35;
	col += vec3(1.0, 0.95, 0.85) * smoothstep(0.4, 1.0, t.a) * 0.18 * food;
	return col;
}

vec4 generate(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }

vec4 feedback(vec2 uv)
{
	vec3 c = ph_compose(uv);
	// the afterimage drifts with Zoom / Rotate behind the living network
	vec2 p = rot(uv - 0.5, rotate * afterDrift) / pow(zoom, afterDrift) + 0.5;
	vec3 ghost = prev(p).rgb * (decay - 0.25);
	ghost = hue_rotate(ghost, hueShift * 0.5);
	return vec4(max(c, ghost), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l, l, l), c, saturation) * brightness;
	c = c / (1.0 + 0.15 * c);
	return vec4(c * 1.1, 1.0);
}
