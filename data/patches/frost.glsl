// Frost: ice crystals growing across a window pane. Seeds of ice land on the glass and the frost
// creeps in from the frame, then grows in six-armed dendrites: each crystal pushes straight arms
// out at sixty degrees to each other and feathers them with side branches and twigs, so the
// glass fills with star-shaped crystals that knit together where they meet. The growing tips
// burn white-hot and leave a glittering mist; each of the three arm axes catches its own
// iridescent colour, the ice bends the view through the glass and the glass fogs around it.
// Each crystal grows to its full size, holds, then sublimes away in a glittering dissolve, and
// now and then a warm breath clears a patch of the pane, so the window never freezes solid.
// Behind the glass is a vivid sunset (or the input, with Input Mix).
// The feedback buffer holds the ice on a hexagonal lattice: each cell's frozen age, its arm's
// direction, branch level and distance from its nucleus, plus a per-pixel glitter mist; its
// corner texel keeps the pane's clock.
// Core controls: Zoom / Rotate drift the glitter mist off the growing tips (scaled by Mist
// Drift), Decay sets how long the mist sparkles, Hue Shift turns the ice's sheen over time,
// Saturation / Brightness grade the result, Input Mix shows the input behind the glass.
// Macros: 1 growth speed, 2 crystal scale, 3 branching, 4 seeding, 5 palette, 6 thaw (breath
// rate), 7 sheen, 8 refraction.

// @group Frost
uniform float growth = 0.5; // @range 0 1 @macro 1 @label "Growth Speed"
uniform float crystalScale = 4.0; // @range 3 5 @macro 2 @label "Crystal Scale (px)"
uniform float branching = 0.5; // @range 0 1 @macro 3 @label "Branching"
uniform float seeding = 0.5; // @range 0 1 @macro 4 @label "Seeding"
uniform float frostPalette = 0.5; // @range 0 1 @macro 5 @label "Palette"
uniform float thaw = 0.5; // @range 0 1 @macro 6 @label "Thaw (Breath Rate)"
uniform float sheen = 0.5; // @range 0 1 @macro 7 @label "Iridescent Sheen"
uniform float refraction = 0.5; // @range 0 1 @macro 8 @label "Refraction"
// @group Glass
uniform float edgeFrost = 0.5; // @range 0 1 @step 0.05 @label "Frost From the Frame"
uniform float armWander = 0.3; // @range 0 1 @step 0.05 @label "Arm Wander"
uniform float crystalSize = 40.0; // @range 10 90 @step 1 @label "Crystal Size (cells)"
uniform float crystalLife = 12.0; // @range 4 30 @step 0.5 @label "Crystal Life (s)"
uniform float tipGlow = 0.8; // @range 0 1.5 @step 0.05 @label "Tip Glow"
uniform float sceneHue = 0.0; // @range 0 1 @step 0.01 @label "Sunset Hue"
uniform float mistDrift = 0.6; // @range 0 1 @step 0.05 @label "Mist Drift (Zoom / Rotate Strength)"

float fr_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// The ice grows on a hexagonal lattice of cells (centres one Crystal Scale apart), so every arm
// runs at an exact multiple of sixty degrees, as in a real ice crystal.
// buffer: r = seconds frozen (0 = clear glass), g = the arm's direction in sixths of a turn
// (0..5) plus 7 for a branch or 14 for a twig, or 6 for a nucleus (it sends main arms out in
// all six directions), plus 21 x the cell's distance from its nucleus (arms stop at Crystal
// Size, so each crystal grows to a star of bounded size); b = glitter mist

// the hex cell holding pixel-space point p (in cells): its centre, in cells
vec2 fr_hex(vec2 p)
{
	vec2 s = vec2(1.0, 1.7320508);
	vec4 hc = floor(vec4(p, p - vec2(0.5, 1.0)) / s.xyxy) + 0.5;
	vec4 h = vec4(p - hc.xy * s, p - (hc.zw + 0.5) * s);
	if (dot(h.xy, h.xy) < dot(h.zw, h.zw))
		return hc.xy * s;
	return (hc.zw + 0.5) * s;
}

float fr_cs()
{
	return max(crystalScale, 3.0);
}

// the cell whose centre is at c (in cells): (seconds frozen, direction); off the pane = clear
vec2 fr_cell(vec2 c)
{
	vec2 u = c * fr_cs() / iResolution;
	vec2 v = prev(max(u, 1.5 / iResolution)).rg;
	float inside = step(0.0, u.x) * step(0.0, u.y) * step(u.x, 1.0) * step(u.y, 1.0);
	return v * inside;
}

vec3 fr_scene(vec2 uv)
{
	// a vivid sunset behind the glass: hot gold low, magenta, then deep blue up top
	float y = 1.0 - uv.y;
	float n = noise(uv * vec2(3.0, 6.0) + vec2(iTime * 0.02, 0.0));
	vec3 low = hsv2rgb(vec3(fract(sceneHue + 0.08), 0.9, 1.0));
	vec3 mid = hsv2rgb(vec3(fract(sceneHue + 0.93), 0.85, 0.85));
	vec3 top = hsv2rgb(vec3(fract(sceneHue + 0.68), 0.9, 0.6));
	vec3 c = mix(low, mid, smoothstep(0.1, 0.5, y + 0.1 * n));
	c = mix(c, top, smoothstep(0.45, 0.95, y + 0.1 * n));
	vec4 inp = input(uv);
	return mix(c, inp.rgb, inputMix * inp.a);
}

vec4 generate(vec2 uv)
{
	return vec4(fr_scene(uv), 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	vec3 clk = prev(px * 0.5).rgb;
	bool valid = abs(clk.b - 0.25) < 0.01 && clk.r >= 0.0 && clk.r <= 3.01 && clk.g >= 0.05 && clk.g <= 1.05;
	float age = valid ? clk.r : 0.0;
	float seed = valid ? clk.g : fract(iTime * 0.37) + 0.05;
	if (uv.x < px.x && uv.y < px.y)
		return vec4(min(age + iDelta, 3.0), seed, 0.25, 1.0);

	vec2 cell = fr_hex(uv * iResolution / fr_cs());
	vec2 s = fr_cell(cell);
	float rnd = fr_hash(cell * 1.7 + fract(iTime * 7.31) * 113.0);
	if (!valid) {
		// a fresh pane: scattered seeds of ice
		s = vec2(0.0, 0.0);
		if (fr_hash(cell + seed * 71.0) < mix(0.00004, 0.00025, seeding))
			s = vec2(0.01, 6.0);
	} else if (s.x > 0.0) {
		s.x = min(s.x + iDelta, 60.0);
		// a crystal lives its life, then sublimes away (its oldest ice first, in a glittering
		// dissolve) and leaves the glass clear for new growth. age + distance / growth speed is
		// about the whole crystal's age.
		float len = floor(s.y / 21.0 + 0.01);
		float cps = mix(0.08, 0.5, growth) * 60.0 * 0.6;
		float life = s.x + len / cps;
		if (life > crystalLife * (0.85 + 0.3 * fr_hash(cell * 0.37)))
			s = vec2(0.0, 0.0);
	} else {
		// dendrites: each arm tip pushes straight on along its own direction, and side branches
		// sprout at sixty degrees near the tips. Cells already touching ice on several sides stay
		// clear, so the arms stay thin and feathery.
		float pull = 0.0;
		float best = -1.0;
		float dir = 0.0;
		float cnt = 0.0;
		float sidePull = 0.0;
		for (int k = 0; k < 6; k++) {
			float fk = float(k);
			// the neighbour lying in direction k from this cell; this cell lies in direction k + 3
			// from it
			float ang = fk * 1.0471976;
			vec2 n = fr_cell(cell + vec2(cos(ang), sin(ang)));
			if (n.x <= 0.0)
				continue;
			cnt += 1.0;
			float from = rc_mod(fk + 3.0, 6.0);
			float w = 0.0;
			float nd = from;
			float nlen = floor(n.y / 21.0 + 0.01);
			float ng = n.y - nlen * 21.0;
			if (nlen >= crystalSize) {
				w = 0.0; // the crystal has reached its full size
			} else if (ng > 5.5 && ng < 6.5) {
				w = 1.0; // a nucleus grows all six main arms
			} else {
				float gn = floor(ng / 7.0 + 0.01);
				float nd0 = ng - gn * 7.0;
				float dl = rc_mod(from - floor(nd0 + 0.5) + 3.0, 6.0) - 3.0; // -3 .. 2 sixths
				// main arms grow fastest, branches slower, twigs slowest: a feathered fern
				float fwd = step(abs(dl), 0.5) * (gn < 0.5 ? 1.0 : (gn < 1.5 ? 0.45 : 0.2));
				// side shoots at sixty degrees, only from the newest ice right behind a tip
				float sideW = step(abs(abs(dl) - 1.0), 0.5) * step(gn, 1.5) * exp(-n.x * 4.0) * (branching * (gn < 0.5 ? 0.22 : 0.08) + armWander * 0.03);
				w = fwd + sideW;
				sidePull += sideW;
				nd = from + 7.0 * (sideW > fwd ? min(gn + 1.0, 2.0) : gn);
			}
			nd += 21.0 * min(nlen + 1.0, 95.0);
			pull += w;
			if (w + rnd * 0.05 > best) {
				best = w + rnd * 0.05;
				dir = nd;
			}
		}
		// a cell touching two crystals only grows straight on; three or more, never
		if (cnt > 1.5)
			pull = best >= 0.15 && sidePull < 0.001 ? pull * 0.5 : 0.0;
		if (cnt > 2.5)
			pull = 0.0;
		// growth runs fast while the pane is new, so it opens already frosted
		float boost = mix(1.6, 1.0, smoothstep(0.5, 2.5, age));
		float pgrow = pull * mix(0.08, 0.5, growth) * boost * f60;
		if (rnd < pgrow)
			s = vec2(0.01, dir);
		// new seeds land on the glass now and then, and frost creeps in from the frame: each
		// tick picks one spot for each
		float rate = mix(0.0, 2.0, seeding);
		float tk = floor(iTime * rate);
		float tk0 = floor((iTime - iDelta) * rate);
		if (tk > tk0) {
			vec2 sp = vec2(fr_hash(vec2(tk, 1.7)), fr_hash(vec2(tk, 8.3))) * iResolution / fr_cs();
			if (length(fr_hex(sp) - cell) < 0.1)
				s = vec2(0.01, 6.0);
			// a frame seed: the same kind of spot pushed out to the nearest edge
			vec2 ep = vec2(fr_hash(vec2(tk, 3.1)), fr_hash(vec2(tk, 5.9)));
			vec2 ed = min(ep, vec2(1.0, 1.0) - ep);
			ep = ed.x < ed.y ? vec2(step(0.5, ep.x) * 0.98 + 0.01, ep.y) : vec2(ep.x, step(0.5, ep.y) * 0.98 + 0.01);
			if (edgeFrost > fr_hash(vec2(tk, 6.6)) && length(fr_hex(ep * iResolution / fr_cs()) - cell) < 0.1)
				s = vec2(0.01, 6.0);
		}
	}
	// a warm breath clears a patch of the pane now and then
	float period = mix(14.0, 3.0, thaw);
	float bt = iTime / period + 0.37;
	float bk = floor(bt);
	float bf = fract(bt) * period;
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 bc = vec2(0.15 + 0.7 * fr_hash(vec2(bk, 3.1)), 0.2 + 0.6 * fr_hash(vec2(bk, 7.9)));
	float br = mix(0.12, 0.3, fr_hash(vec2(bk, 1.7))) * smoothstep(0.0, 1.5, bf) * (1.0 - smoothstep(1.5, 2.2, bf));
	vec2 cuv = cell * fr_cs() / iResolution;
	float bd = length((cuv - bc) * asp);
	if (thaw > 0.0 && valid && bd < br * (0.75 + 0.35 * noise(cuv * 12.0)))
		s = vec2(0.0, 0.0);

	// glitter mist: lifted off the newest ice, drifting with Zoom / Rotate
	vec2 tp = rot(uv - 0.5, rotate * mistDrift) / mix(1.0, zoom, mistDrift) + 0.5;
	tp = clamp(tp, px * 1.5, vec2(1.0, 1.0) - px * 0.5);
	float mist = prev(tp).b * decay;
	if (s.x > 0.0)
		mist = max(mist, exp(-s.x * 6.0));
	return vec4(s, mist, 1.0);
}

vec4 output(vec2 uv)
{
	vec2 su = max(uv, 2.0 / iResolution);
	vec2 cs = fr_cs() / iResolution;
	vec3 st = prev(su).rgb;
	// soft ice: this cell plus a ring of taps one cell out, and a wider ring for the halo
	float c0 = step(0.0001, st.r);
	float cover = c0 * 0.4;
	float halo = 0.0;
	vec2 slope = vec2(0.0, 0.0);
	for (int k = 0; k < 6; k++) {
		float ang = float(k) * 1.0471976 + 0.5236;
		vec2 dv = vec2(cos(ang), sin(ang));
		float a = step(0.0001, prev(su + dv * cs * 1.0).r);
		float b = step(0.0001, prev(su + dv * cs * 2.2).r);
		cover += a * 0.1;
		halo += b / 6.0;
		slope += dv * (a + b);
	}
	float body = smoothstep(0.15, 0.5, cover);
	float iceAge = st.r;
	// through the ice the view bends, and the glass fogs around it
	vec2 ruv = uv + slope * refraction * 0.006 * (cover + halo);
	vec3 scene = gen(ruv).rgb;
	scene = mix(scene, vec3(1.0, 1.0, 1.0), (halo * 0.3 + cover * 0.2) * 0.6);
	float h = frostPalette + iHuePhase;
	// iridescent ice: each of the three arm axes catches its own colour, shifting with age
	float axis = rc_mod(floor(rc_mod(st.g, 7.0) + 0.5), 3.0);
	float film = axis / 3.0 + iceAge * 0.04 + 0.15 * (uv.x - uv.y);
	vec3 sheenCol = hsv2rgb(vec3(fract(h + 0.0 + film), 0.85, 1.0));
	vec3 iceCol = mix(vec3(0.8, 0.96, 1.0), sheenCol, sheen * 0.7);
	vec3 c = mix(scene, iceCol * 1.1, body);
	c += iceCol * halo * 0.45 * (1.0 - body);
	// the growing tips burn white-hot, the mist glitters
	float tip = exp(-iceAge * 3.0) * c0;
	c += vec3(1.0, 1.0, 1.0) * tip * tipGlow * 0.8;
	float glint = step(0.9, fr_hash(floor(uv * iResolution / 2.0) + floor(iTime * 12.0)));
	c += mix(vec3(1.0, 1.0, 1.0), sheenCol, 0.5) * st.b * (0.2 + 0.8 * glint) * tipGlow * 0.5;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
