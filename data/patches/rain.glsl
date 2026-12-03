// Rain: the picture seen through a rainy window. The glass is fogged, so the picture behind it
// is soft, blurred and misted, and beaded with small condensation drops. Big raindrops run down
// it in jerky stick-and-slip runs, each one a little lens that shows the picture sharp, flipped
// and shrunk, with a bright glint and a dark rim; behind every run the drop wipes a clear trail
// through the fog where the picture shows sharp, sown with a few left-behind beads, and the fog
// slowly creeps back over the trail. Fresh drops keep landing on the glass.
// The feedback buffer holds the glass itself: how clear each point has been wiped (the fog
// returns over time), so trails build up and fade.
// With an input selected the input is what is seen through the glass: Input Feed (1 by default)
// puts it in fully, by its own alpha. An input gets a downpour: nearly every column runs a drop,
// each drop bends the picture further, the glass mists over harder, and fine rain streaks race
// down the whole pane, each a thin lens that bends the picture aside with a glint down its core.
// Input Mix brings the clean input up behind the glass (on a square-law curve, so halfway still
// reads as rain); the drops, beads and streaks always stay on top. With no input, a neon city at
// dusk is seen instead: lit windows, glowing signs and passing cars under a hot sky.
// Core controls: Decay (with Fog Return) sets how fast the fog creeps back over the trails,
// Zoom / Rotate slide and turn the wiped trails (softened by Glass Drift), Hue Shift turns the
// colours of the scene.
// Macros: 1 rain (how many drops run), 2 drop size, 3 run speed, 4 fog (blur + mist), 5 fog
// return, 6 refraction, 7 condensation, 8 palette (city colours).

// @group Rain
uniform float rainAmt = 0.5; // @range 0 1 @macro 1 @label "Rain"
uniform float dropSize = 0.5; // @range 0 1 @macro 2 @label "Drop Size"
uniform float runSpeed = 0.5; // @range 0 1 @macro 3 @label "Run Speed"
uniform float fog = 0.5; // @range 0 1 @macro 4 @label "Fog (Blur + Mist)"
uniform float fogReturn = 0.5; // @range 0 1 @macro 5 @label "Fog Return"
uniform float refraction = 0.5; // @range 0 1 @macro 6 @label "Refraction"
uniform float condensation = 0.5; // @range 0 1 @macro 7 @label "Condensation"
uniform float cityPalette = 0.5; // @range 0 1 @macro 8 @label "Palette"
// @group Glass
uniform float glassDrift = 0.0; // @range 0 1 @step 0.05 @label "Glass Drift (Zoom / Rotate Strength)"
uniform float mistTint = 0.55; // @range 0 1 @step 0.01 @label "Mist Hue"
uniform float glint = 0.6; // @range 0 1 @step 0.05 @label "Drop Glints"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float shapeSpeed = 0.5; // @range 0 1 @step 0.05 @label "Scene Speed (no input)"

float rn_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// no input: a neon city at dusk
vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = vec2(uv.x * asp, 1.0 - uv.y);
	float t = iTime * (0.2 + 1.6 * shapeSpeed);
	// a hot sky: violet overhead to pink and orange at the horizon, with a low sun
	vec3 c = mix(hsv2rgb(vec3(fract(cityPalette + 0.04), 0.9, 1.0)), hsv2rgb(vec3(fract(cityPalette + 0.25), 0.85, 0.75)), smoothstep(0.25, 1.0, p.y));
	c += hsv2rgb(vec3(fract(cityPalette + 0.62), 0.5, 1.0)) * exp(-length((p - vec2(asp * 0.62, 0.42)) * vec2(1.0, 1.4)) * 7.0);
	// two rows of towers, the near row taller, with lit windows; a near tower covers the far row
	// completely, so the near row is tried first and the far one only where it misses
	for (int r = 1; r >= 0; r--) {
		float fr = float(r);
		float bw = 0.09 - 0.03 * fr;
		float bx = floor(p.x / bw + fr * 0.5);
		float hb = rn_hash(vec2(bx, fr * 7.0));
		float top = mix(0.28, 0.62, hb) - fr * 0.12;
		if (p.y < top) {
			vec3 wall = hsv2rgb(vec3(fract(cityPalette + 0.2 + 0.08 * hb), 0.75, 0.32 + 0.18 * fr));
			vec2 wcell = floor(vec2(p.x / (bw * 0.34), p.y / 0.055));
			vec2 wf = fract(vec2(p.x / (bw * 0.34), p.y / 0.055));
			float win = step(0.25, wf.x) * step(wf.x, 0.75) * step(0.3, wf.y) * step(wf.y, 0.8);
			c = wall;
			// (only the window panes need their light worked out)
			if (win > 0.0) {
				float lit = step(0.4, rn_hash(wcell + floor(t * 0.15 + rn_hash(wcell) * 5.0) * 0.37));
				vec3 wcol = hsv2rgb(vec3(fract(cityPalette + 0.62 + 0.35 * step(0.7, rn_hash(wcell * 1.3))), 0.85, 1.0));
				c += wcol * lit * 1.1;
			}
			// a neon sign on some towers (a ring that never reaches more than 0.04 from its centre line)
			vec2 sp = vec2(fract(p.x / bw) - 0.5, p.y - top + 0.08);
			if (hb >= 0.55 && abs(sp.y) < 0.04) {
				float sign = smoothstep(0.012, 0.0, abs(length(sp * vec2(1.0, 1.6)) - 0.22 * bw / 0.09 * 0.12));
				c += hsv2rgb(vec3(fract(cityPalette + 0.45 + hb), 0.8, 1.0)) * sign * (0.7 + 0.3 * sin(t * 3.0 + bx));
			}
			break;
		}
	}
	// the street: passing car lights, red one way and white-gold the other
	// (the street and its car lights sit below y = 0.1; the lights' glow is gone by 0.14)
	if (p.y < 0.14) {
		float street = smoothstep(0.1, 0.08, p.y);
		c = mix(c, hsv2rgb(vec3(fract(cityPalette + 0.15), 0.6, 0.3)), street);
		for (int k = 0; k < 6; k++) {
			float fk = float(k);
			float dir = fk < 3.0 ? 1.0 : -1.0;
			float x = fract(rn_hash(vec2(fk, 2.0)) + dir * t * (0.05 + 0.04 * rn_hash(vec2(fk, 5.0)))) * (asp + 0.4) - 0.2;
			vec2 d = (p - vec2(x, 0.05 + 0.03 * step(0.0, dir))) * vec2(1.0, 3.0);
			vec3 lc = dir > 0.0 ? vec3(1.0, 0.15, 0.2) : vec3(1.0, 0.9, 0.6);
			c += lc * exp(-dot(d, d) * 2500.0) * 2.0;
		}
	}
	return vec4(c, 1.0);
}

vec3 rn_source(vec2 uv)
{
	vec4 inp = input(uv);
	return mix(gen(uv).rgb, inp.rgb, inp.a * inputFeed);
}

// the running drops (three layers of columns, at most one drop per column): xy = offset from
// the drop's centre in units of its radius, z = how much the pixel is inside a drop, w = radius
vec4 rn_drops(vec2 uv, float fa)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = vec2(uv.x * asp, uv.y);
	vec4 best = vec4(0.0, 0.0, 0.0, 1.0);
	for (int l = 0; l < 3; l++) {
		float fl = float(l);
		float cw = (fl < 0.5 ? 0.11 : (fl < 1.5 ? 0.075 : 0.15)) * mix(0.7, 1.3, dropSize);
		float col = floor(p.x / cw);
		vec2 id = vec2(col, fl * 17.0);
		float h1 = rn_hash(id);
		float h2 = rn_hash(id + 3.1);
		float h3 = rn_hash(id + 7.7);
		// (an input gets a heavier shower: nearly every column runs)
		if (h3 > mix(0.25, 1.0, min(rainAmt + 0.4 * fa, 1.0)))
			continue;
		// stick and slip: slow, then a quick run
		float sp = mix(0.04, 0.22, runSpeed) * (0.6 + 0.8 * h2);
		float tt = iTime * sp + h1 * 7.0;
		float f = 1.5;
		float s = tt - 0.85 * sin(tt * 6.28318 * f) / (6.28318 * f);
		float y = fract(s * 0.8) * 1.3 - 0.15;
		float r = cw * (0.17 + 0.09 * h2);
		float x = (col + 0.5 + (h1 - 0.5) * 0.35) * cw + sin(y * 23.0 + h1 * 6.0) * cw * 0.06;
		vec2 d = (p - vec2(x, y)) / r;
		// a teardrop: narrower toward its tail (up the glass)
		d.x *= 1.0 + 0.45 * smoothstep(0.0, -1.2, d.y);
		d.y *= 0.85;
		float m = smoothstep(1.0, 0.85, length(d));
		if (m > best.z)
			best = vec4(d, m, r);
	}
	return best;
}

// small drops: condensation beads all over the fogged glass, fresh drops landing and a few beads
// left behind in the trails. xy = offset in radius units, z = inside
vec3 rn_beads(vec2 uv, float clear)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = vec2(uv.x * asp, uv.y) * 34.0;
	vec2 cell = floor(p);
	vec2 f = fract(p) - 0.5;
	float fogged = 1.0 - clear;
	float show = step(rn_hash(cell + 9.1), mix(0.1, 0.8, condensation) * mix(0.2, 1.0, fogged));
	// most cells hold no bead: stop before working one out
	if (show <= 0.0)
		return vec3(0.0);
	float h1 = rn_hash(cell);
	float h2 = rn_hash(cell + 5.3);
	vec2 o = (vec2(h1, h2) - 0.5) * 0.5;
	// each bead lands, swells and is gone again at its own moment
	float life = fract(iTime * 0.06 + h1 * 3.0 + h2);
	float big = step(0.93, h2);
	float r = mix(0.08, 0.22, h1 * h1) * (1.0 + 1.2 * big) * smoothstep(0.0, 0.03, life) * step(life, 0.97);
	vec2 d = (f - o) / max(r, 1e-3);
	float m = smoothstep(1.0, 0.7, length(d)) * show * step(0.001, r);
	return vec3(d, m);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	// the glass: x = how clear it has been wiped, y = a tag (0.5) so an empty buffer reads as fresh
	vec2 p = rot(uv - 0.5, rotate * glassDrift) / mix(1.0, zoom, glassDrift) + 0.5;
	vec4 st = prev(p);
	bool valid = abs(prev(uv).g - 0.5) < 0.01;
	float clear = valid ? st.r : 0.0;
	// a fresh pane already carries the trails of a few earlier runs
	if (!valid) {
		float asp = iResolution.x / iResolution.y;
		float cx = uv.x * asp / 0.09;
		float hc = rn_hash(vec2(floor(cx), 4.0));
		float line = smoothstep(0.2, 0.05, abs(fract(cx) - 0.5 - (hc - 0.5) * 0.3)) * step(0.45, hc) * smoothstep(hc * 0.8, hc * 0.8 + 0.3, uv.y);
		clear = line * 0.9;
	}
	clear *= pow(mix(1.0, decay, mix(0.15, 1.0, fogReturn)), f60);
	vec4 d = rn_drops(uv, input(uv).a * inputFeed);
	clear = max(clear, smoothstep(0.0, 0.6, d.z) * 0.95);
	// b = this frame's drop mask, so the output works the drops out only where there is one
	return vec4(clear, 0.5, d.z, 1.0);
}

vec4 output(vec2 uv)
{
	vec2 res = iResolution;
	vec4 glass = prev(uv);
	float clear = glass.r;
	float asp = res.x / res.y;
	// the scene through fogged glass: blurred (a golden-angle disc) and misted
	float rad = mix(4.0, 26.0, fog) * res.y / 720.0;
	vec3 blur = vec3(0.0);
	// each pixel turns the disc by its own random angle: a smooth, frosted blur, never stepped
	float spin = rn_hash(uv * res) * 6.28318;
	float feedA = input(uv).a * inputFeed;
	// one sin / cos per pixel: the taps step round by the golden angle (cos, sin of 2.39996)
	vec2 dir = vec2(cos(spin), sin(spin));
	for (int i = 0; i < 7; i++) {
		float fi = float(i);
		float rr = sqrt((fi + 0.5) / 7.0) * rad;
		vec2 bu = uv + dir * rr / res;
		dir = vec2(-0.737367 * dir.x - 0.675493 * dir.y, 0.675493 * dir.x - 0.737367 * dir.y);
		// one texture per tap where the source is plainly the input or plainly the built-in scene
		if (feedA < 0.01)
			blur += gen(bu).rgb;
		else if (feedA > 0.99)
			blur += input(bu).rgb;
		else
			blur += rn_source(bu);
	}
	blur /= 7.0;
	vec3 mist = hsv2rgb(vec3(fract(mistTint + cityPalette - 0.5), 0.35, 1.0));
	// (an input's glass mists over harder, so the wiped trails stand out from the fog)
	vec3 fogged = mix(blur, mist * (0.6 + 0.4 * luma(blur)), mix(mix(0.05, 0.4, fog), mix(0.3, 0.65, fog), feedA));
	vec3 sharp = rn_source(uv);
	vec3 c = mix(fogged, sharp, smoothstep(0.1, 0.8, clear));
	// Input Mix: the clean input comes up behind the glass (square law: halfway is a quarter);
	// the drops, beads and streaks always stay on top
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inputMix * inp.a);
	// with an input, fine rain streaks race down the whole pane, each a thin bright lens
	if (feedA > 0.0) {
		vec2 sp = vec2(uv.x * asp + uv.y * 0.1, uv.y);
		float sw = 0.008 * mix(0.7, 1.3, dropSize);
		float scol = floor(sp.x / sw);
		float sh1 = rn_hash(vec2(scol, 31.0));
		float sh2 = rn_hash(vec2(scol, 57.0));
		// two streaks per column in view at once, each falling at its column's own speed (along runs
		// from a streak's faint tail, 0, to its bright head, 1)
		float per = 0.55;
		float len = (0.1 + 0.14 * sh2);
		float along = fract((uv.y - iTime * mix(0.6, 1.6, runSpeed) * (0.7 + 0.6 * sh1)) / per + sh2) * per / len;
		float across = abs(fract(sp.x / sw) - 0.5) * 2.0;
		float streak = smoothstep(0.0, 0.8, along) * smoothstep(1.0, 0.94, along) * smoothstep(0.75, 0.3, across) * step(sh1, mix(0.15, 0.75, rainAmt));
		// a thin lens: the picture bent aside and darkened at its sides, a bright glint down its core
		if (streak > 0.0) {
			vec3 sc = rn_source(uv + vec2(0.012 * (1.0 + refraction), -0.02)) * mix(0.45, 1.3, smoothstep(0.7, 0.2, across));
			sc += vec3(0.6) * glint * smoothstep(0.35, 0.0, across) * smoothstep(0.3, 1.0, along);
			c = mix(c, sc, streak * feedA);
		}
	}
	// small beads: tiny lenses, each showing a nudged bit of the scene
	vec3 b = rn_beads(uv, clear);
	if (b.z > 0.0) {
		vec3 bc = rn_source(uv - b.xy * 0.012 * (0.5 + refraction));
		bc *= 0.8 + 0.35 * smoothstep(0.3, -0.6, b.y);
		bc += vec3(1.0) * glint * smoothstep(0.25, 0.0, length(b.xy + vec2(0.3, 0.35))) * 0.8;
		c = mix(c, bc, b.z);
	}
	// the running drops: lenses that show the scene sharp, flipped and shrunk
	vec4 d = glass.b > 0.0 ? rn_drops(uv, feedA) : vec4(0.0);
	if (d.z > 0.0) {
		vec2 off = d.xy * d.w * vec2(1.0 / asp, 1.0);
		vec3 dc = rn_source(uv - off * mix(1.0, 4.0, refraction) * mix(1.0, 2.5, feedA));
		// a dark rim, a bright glint near the top and a soft caustic at the bottom
		float l = length(d.xy);
		dc *= 1.0 - mix(0.4, 0.75, feedA) * smoothstep(0.6, 1.0, l);
		dc = dc * 1.2 + 0.06;
		dc += vec3(1.0) * glint * smoothstep(0.22, 0.0, length(d.xy + vec2(0.3, 0.45))) * 1.2;
		dc += sharp * 0.4 * smoothstep(0.5, 0.0, length(d.xy - vec2(0.0, 0.55)));
		c = mix(c, dc, d.z);
	}
	// Hue Shift turns the whole scene (once here, not per sample)
	if (iHuePhase != 0.0)
		c = hue_rotate(c, iHuePhase);
	float lc = luma(c);
	c = mix(vec3(lc), c, saturation) * brightness;
	return vec4(c, 1.0);
}
