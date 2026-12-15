// Neon Sign: a glass neon sign mounted on an old brick wall at night, as a photograph sees it. A
// rounded border tube frames a looping, script-like flourish (cursive strokes that loop and run
// on, no real letters) underlined by an arrow. Each tube has a white-hot core fading to its colour
// at the glass edge and a soft coloured glow; the light spills over the bricks around it, catching
// each brick's worn face and leaving the mortar in shadow, and the colours mix where the tubes'
// light overlaps. The glass stands off the wall on little clear holders, the tube ends are
// painted black where they turn into the wall, and cables hang down from the sign. The gas buzzes:
// the glow trembles, now and then a tube flickers, and every so often the arrow drops out and
// stutters back on.
// The feedback buffer holds a faint afterglow of the tubes, so a flicker leaves a soft trace.
// Core controls: Zoom / Rotate pull and turn the afterglow, Decay sets how long it lingers, Hue
// Shift turns the tubes' colours, Input Mix pastes the input onto the wall as a poster lit by the sign.
// Macros: 1 glow, 2 flicker, 3 tube palette, 4 light spill, 5 tube thickness, 6 stutter rate (how
// often the arrow drops out), 7 wall light (street light on the bricks), 8 brick colour.

// @group Sign
uniform float nsGlow = 0.5; // @range 0 1 @macro 1 @label "Glow"
uniform float nsFlicker = 0.5; // @range 0 1 @macro 2 @label "Flicker"
uniform float nsPalette = 0.5; // @range 0 1 @macro 3 @label "Tube Palette"
uniform float nsSpill = 0.5; // @range 0 1 @macro 4 @label "Light Spill"
uniform float nsThick = 0.5; // @range 0 1 @macro 5 @label "Tube Thickness"
uniform float nsStutter = 0.5; // @range 0 1 @macro 6 @label "Stutter Rate"
uniform float nsWall = 0.5; // @range 0 1 @macro 7 @label "Wall Light"
uniform float nsBrick = 0.5; // @range 0 1 @macro 8 @label "Brick Colour"
// @group Look
uniform float nsSize = 1.0; // @range 0.6 1.3 @step 0.01 @label "Sign Size"
uniform float nsAfter = 0.5; // @range 0 1 @step 0.05 @label "Afterglow"
uniform float nsCables = 1.0; // @range 0 1 @step 1 @toggle @label "Cables"

float ns_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float ns_seg(vec2 p, vec2 a, vec2 b)
{
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * h);
}

// the script flourish at t (0..1): a cursive run of even loops, like a coiled flourish, entering
// and leaving as flat strokes that swing up at the ends. scu/sca/scb/scc carry (cos, sin) of its
// four angles (5.5 turns, 9t, 6t + 1, 2 pi t), so the loops below can step them by rotation
// instead of calling sin and cos at every chord
vec2 ns_scriptCS(float t, vec2 scu, vec2 sca, vec2 scb, vec2 scc)
{
	float e0 = smoothstep(0.0, 0.12, t);
	float e1 = smoothstep(1.0, 0.86, t);
	float env = e0 * e1;
	float ax = 0.07 * (0.9 + 0.12 * sca.y) * env;
	float ay = 0.088 * (0.92 + 0.1 * scb.y) * env;
	vec2 c = vec2(-0.5 + 0.98 * t - ax * scu.y, -0.06 - ay * scu.x + 0.02 * scc.y);
	c.y += 0.05 * (1.0 - e0) - 0.05 * (1.0 - e1);
	return c;
}

vec2 ns_script(float t)
{
	float u = t * 6.2832 * 5.5;
	return ns_scriptCS(t, vec2(cos(u), sin(u)), vec2(cos(t * 9.0), sin(t * 9.0)),
			   vec2(cos(t * 6.0 + 1.0), sin(t * 6.0 + 1.0)), vec2(cos(t * 6.2832), sin(t * 6.2832)));
}

// rotate a (cos, sin) pair on by the angle whose (cos, sin) is r
vec2 ns_step(vec2 a, vec2 r)
{
	return vec2(a.x * r.x - a.y * r.y, a.y * r.x + a.x * r.y);
}

// the script's nearest point over 3 coarse chords from t0, refined to 16 short ones: (dist, t)
vec2 ns_refine(vec2 p, float t0)
{
	float dt = 1.0 / 160.0;
	float u0 = t0 * 6.2832 * 5.5;
	vec2 su = vec2(cos(u0), sin(u0));
	vec2 sa = vec2(cos(t0 * 9.0), sin(t0 * 9.0));
	vec2 sb = vec2(cos(t0 * 6.0 + 1.0), sin(t0 * 6.0 + 1.0));
	vec2 sc = vec2(cos(t0 * 6.2832), sin(t0 * 6.2832));
	vec2 ru = vec2(cos(6.2832 * 5.5 * dt), sin(6.2832 * 5.5 * dt));
	vec2 ra = vec2(cos(9.0 * dt), sin(9.0 * dt));
	vec2 rb = vec2(cos(6.0 * dt), sin(6.0 * dt));
	vec2 rc2 = vec2(cos(6.2832 * dt), sin(6.2832 * dt));
	vec2 a = ns_scriptCS(t0, su, sa, sb, sc);
	float best = 1e5;
	float bt = t0;
	for (int i = 1; i <= 16; i++) {
		su = ns_step(su, ru);
		sa = ns_step(sa, ra);
		sb = ns_step(sb, rb);
		sc = ns_step(sc, rc2);
		float t = t0 + float(i) * dt;
		vec2 b = ns_scriptCS(t, su, sa, sb, sc);
		vec2 pa = p - a;
		vec2 ba = b - a;
		float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
		float d = length(pa - ba * h);
		if (d < best) {
			best = d;
			bt = t - (1.0 - h) * dt;
		}
		a = b;
	}
	return vec2(best, bt);
}

// distance to the script, and its parameter there (.y): a coarse pass over 40 chords finds the
// nearest stretch and the nearest stretch of another strand (where the loops cross), and only
// near the tube are those refined
vec2 ns_scriptDist(vec2 p)
{
	// well away from the script's band the rough distance to the band itself is close enough for
	// the glow and spill (blended in over the last stretch, so there is no seam)
	vec2 bq = abs(p - vec2(-0.03, -0.06)) - vec2(0.54, 0.11);
	float boxd = length(max(bq, vec2(0.0))) + min(max(bq.x, bq.y), 0.0);
	if (boxd > 0.14)
		return vec2(boxd, 0.5);
	float dt = 1.0 / 40.0;
	vec2 ru = vec2(cos(6.2832 * 5.5 * dt), sin(6.2832 * 5.5 * dt));
	vec2 ra = vec2(cos(9.0 * dt), sin(9.0 * dt));
	vec2 rb = vec2(cos(6.0 * dt), sin(6.0 * dt));
	vec2 rc2 = vec2(cos(6.2832 * dt), sin(6.2832 * dt));
	vec2 su = vec2(1.0, 0.0);
	vec2 sa = vec2(1.0, 0.0);
	vec2 sb = vec2(cos(1.0), sin(1.0));
	vec2 sc = vec2(1.0, 0.0);
	vec2 a = ns_scriptCS(0.0, su, sa, sb, sc);
	float d1 = 1e5;
	float i1 = 0.0;
	float d2 = 1e5;
	float i2 = 0.0;
	for (int i = 1; i <= 40; i++) {
		su = ns_step(su, ru);
		sa = ns_step(sa, ra);
		sb = ns_step(sb, rb);
		sc = ns_step(sc, rc2);
		vec2 b = ns_scriptCS(float(i) * dt, su, sa, sb, sc);
		float d = ns_seg(p, a, b);
		float fi = float(i - 1);
		if (d < d1) {
			if (abs(fi - i1) > 2.5) {
				d2 = d1;
				i2 = i1;
			}
			d1 = d;
			i1 = fi;
		} else if (d < d2 && abs(fi - i1) > 2.5) {
			d2 = d;
			i2 = fi;
		}
		a = b;
	}
	d1 = mix(d1, boxd, smoothstep(0.1, 0.14, boxd));
	if (d1 > 0.07)
		return vec2(d1, 0.5);
	vec2 r1 = ns_refine(p, clamp(i1 - 1.5, 0.0, 36.0) * dt);
	if (d2 < 0.03) {
		vec2 r2 = ns_refine(p, clamp(i2 - 1.5, 0.0, 36.0) * dt);
		if (r2.x < r1.x)
			r1 = r2;
	}
	// blend into the coarse distance before the switch, so the glow has no seam
	return vec2(mix(r1.x, d1, smoothstep(0.04, 0.07, d1)), r1.y);
}

// the arrow under the script: shaft (and its position along it, .y), head
vec2 ns_arrowDist(vec2 p)
{
	vec2 s0 = vec2(-0.36, 0.17);
	vec2 s1 = vec2(0.34, 0.17);
	float d = ns_seg(p, s0, s1);
	d = min(d, ns_seg(p, s1, vec2(0.27, 0.115)));
	d = min(d, ns_seg(p, s1, vec2(0.27, 0.225)));
	return vec2(d, (p.x - s0.x) / (s1.x - s0.x));
}

// the border: a rounded rectangle
float ns_borderDist(vec2 p)
{
	vec2 hb = vec2(0.64, 0.32);
	float rr = 0.09;
	vec2 dq = abs(p) - hb + rr;
	float sd = length(max(dq, vec2(0.0))) + min(max(dq.x, dq.y), 0.0) - rr;
	return abs(sd);
}

vec3 ns_tubeCol(float k)
{
	float h = fract(nsPalette + iHuePhase + k);
	return hsv2rgb(vec3(h, 0.95, 1.0));
}

// the gas: a steady buzz, a flicker now and then, and for the arrow a dropout that stutters back
float ns_power(float k, float t)
{
	float buzz = 1.0 - 0.06 * nsFlicker * (0.5 + 0.5 * sin(t * 120.0 + k * 3.0)) * noise(vec2(t * 9.0, k * 7.0));
	float fl = noise(vec2(t * 1.3 + k * 11.0, k * 3.0));
	float flick = smoothstep(0.74 - 0.14 * nsFlicker, 0.84, fl) * step(0.5, noise(vec2(t * 30.0, k * 5.0)));
	buzz *= 1.0 - flick * 0.55 * nsFlicker;
	return buzz;
}

float ns_arrowPower(float t)
{
	// a cycle every few seconds: off, then stutters on
	float per = mix(14.0, 3.5, nsStutter);
	float c = t / per;
	float ph = fract(c) * per;
	float cyc = floor(c);
	if (ns_hash(vec2(cyc, 2.0)) > 0.4 + 0.5 * nsStutter)
		return 1.0;
	float off = step(ph, 0.5);
	float stut = step(0.5, ph) * step(ph, 1.4) * step(0.45, noise(vec2(t * 22.0, cyc)));
	float on = step(1.4, ph);
	return max(stut, on) * (1.0 - off) + 0.04 * off;
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float t = iTime;
	// a hand-held camera: the frame drifts and breathes a little
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	q = rot(q, 0.006 * sin(t * 0.23)) * (1.0 + 0.012 * sin(t * 0.17));
	q += vec2(sin(t * 0.31) + 0.4 * sin(t * 0.83), sin(t * 0.27 + 1.0) + 0.4 * sin(t * 0.71)) * 0.006;
	vec2 p = q / nsSize;
	float px = 1.0 / (iResolution.y * nsSize);
	float R = 0.0065 + 0.007 * nsThick;

	// --- the wall: bricks in running bond
	vec2 bsz = vec2(0.135, 0.052);
	vec2 bp = q / bsz;
	float row = floor(bp.y);
	bp.x += rc_mod(row, 2.0) * 0.5;
	vec2 cell = floor(bp);
	vec2 f = fract(bp);
	float bh = ns_hash(cell + 3.0);
	vec2 eg = min(f, 1.0 - f) * bsz; // distance to the brick's edges
	float mortar = 0.004 + 0.002 * noise(q * 60.0);
	float face = smoothstep(mortar, mortar + 0.004, min(eg.x, eg.y));
	float rough = noise(q * 90.0 + bh * 10.0) * 0.6 + noise(q * 230.0) * 0.4;
	vec3 brickA = hsv2rgb(vec3(fract(0.02 + (nsBrick - 0.5) * 0.12), mix(0.35, 0.75, nsBrick), 1.0));
	vec3 alb = brickA * (0.55 + 0.35 * bh) * (0.75 + 0.4 * rough);
	alb = mix(vec3(0.42, 0.4, 0.38) * (0.6 + 0.3 * rough), alb, face);
	if (inputMix > 0.0) {
		// the poster, pasted over the bricks (the mortar still shows through its paper)
		vec4 inp = input(uv);
		alb = mix(alb, inp.rgb * (0.85 + 0.15 * face), inputMix * inp.a);
	}
	// the bevel: brick edges turn away, so the light rakes them
	vec2 bev = vec2(f.x < 0.5 ? -1.0 : 1.0, f.y < 0.5 ? -1.0 : 1.0) * smoothstep(0.02, 0.0, eg - mortar);

	// --- the tubes
	vec2 sd = ns_scriptDist(p);
	vec2 ad = ns_arrowDist(p);
	float bd = ns_borderDist(p);
	vec3 cS = ns_tubeCol(0.0);
	vec3 cA = ns_tubeCol(0.17);
	vec3 cB = ns_tubeCol(0.55);
	float pS = ns_power(0.0, t);
	float pA = ns_power(1.0, t) * ns_arrowPower(t);
	float pB = ns_power(2.0, t);
	// the gas: faint striations drifting along each tube
	pS *= 1.0 + 0.07 * sin(sd.y * 90.0 - t * 2.3) * smoothstep(0.03, 0.0, sd.x);
	pA *= 1.0 + 0.07 * sin(ad.y * 40.0 - t * 1.9) * smoothstep(0.03, 0.0, ad.x);
	// black-painted ends where each tube turns into the wall
	float paintS = 1.0 - smoothstep(0.035, 0.05, sd.y) * smoothstep(0.965, 0.95, sd.y);
	float paintA = 1.0 - smoothstep(0.0, 0.04, ad.y);
	// the glow and the light on the wall
	float gw = 0.01 + 0.018 * nsGlow;
	vec3 glow = cS * pS * (exp(-sd.x / gw) + 0.35 * exp(-sd.x / (gw * 3.5))) * (1.0 - paintS * 0.9 * exp(-sd.x / 0.012))
		  + cA * pA * (exp(-ad.x / gw) + 0.35 * exp(-ad.x / (gw * 3.5))) * (1.0 - paintA * 0.9 * exp(-ad.x / 0.012))
		  + cB * pB * (exp(-bd / gw) + 0.35 * exp(-bd / (gw * 3.5)));
	float sw = 0.07 + 0.12 * nsSpill;
	vec3 spill = cS * pS * exp(-sd.x / sw) * 0.9 + cA * pA * exp(-ad.x / sw) * 0.6 + cB * pB * exp(-bd / sw) * 1.1;
	spill *= 0.3 + 0.9 * nsSpill;
	// a street light from the upper left
	vec3 street = vec3(1.0, 0.75, 0.5) * (0.01 + 0.07 * nsWall) * (0.6 + 0.6 * smoothstep(0.9, -0.6, q.x + q.y));
	float rake = 1.0 + 0.5 * dot(bev, normalize(-q + 0.001)) * face;
	vec3 wall = alb * (street * (1.0 + 0.4 * dot(bev, vec2(-0.7, -0.7))) + spill * rake) * (0.55 + 0.45 * face);
	vec3 col = wall;

	// the holders: little clear standoffs where the glass is clipped to the wall
	float hold = 1e5;
	hold = min(hold, length(p - vec2(-0.3458, -0.1122)));
	hold = min(hold, length(p - vec2(0.0517, -0.1095)));
	hold = min(hold, length(p - vec2(0.3415, -0.0056)));
	hold = min(hold, length(p - vec2(-0.25, 0.17)));
	hold = min(hold, length(p - vec2(0.2, 0.17)));
	hold = min(hold, length(abs(p) - vec2(0.36, 0.32)));
	hold = min(hold, length(abs(p) - vec2(0.64, 0.0)));
	float hr = R * 2.2;
	// their shadow on the bricks from the street light
	col *= 1.0 - 0.55 * smoothstep(hr * 1.8, hr * 0.8, hold) * (0.3 + nsWall);
	float hm = smoothstep(hr, hr - px * 1.5, hold);
	vec3 holderCol = (vec3(0.14) + glow * 0.7) * (0.6 + 1.0 * smoothstep(0.45, 0.85, hold / hr));
	col = mix(col, holderCol, hm);

	// a tube: white-hot core, coloured at the glass, and a glint on its upper side
	float dmin = min(min(sd.x, ad.x), bd);
	vec3 tc = cB * pB;
	float paint = 0.0;
	if (sd.x <= dmin + 0.00001) {
		tc = cS * pS;
		paint = paintS;
	} else if (ad.x <= dmin + 0.00001) {
		tc = cA * pA;
		paint = paintA;
	}
	float across = clamp(dmin / R, 0.0, 1.0);
	float pw = max(max(tc.r, tc.g), tc.b);
	vec3 core = mix(mix(vec3(1.0), tc, 0.25) * pw * 1.5, tc * 1.1, smoothstep(0.05, 0.55, across));
	core *= 1.0 - 0.35 * smoothstep(0.7, 1.0, across);
	vec3 painted = vec3(0.03) + glow * 0.15 + vec3(0.25) * smoothstep(0.6, 0.0, abs(across - 0.45)) * (0.2 + nsWall);
	vec3 glass = mix(core, painted, paint);
	float tm = smoothstep(R, R - px * 1.5, dmin);
	col = col + glow * (1.0 - tm) * (0.4 + 0.6 * nsGlow);
	col = mix(col, glass, tm);

	// the cables, hanging from the bottom of the border down out of frame
	if (nsCables > 0.5 && p.y > 0.31) {
		for (int i = 0; i < 2; i++) {
			float fi = float(i);
			float x0 = (fi < 0.5 ? -0.5 : 0.47);
			float x = x0 + 0.035 * sin((p.y - 0.32) * 5.0 + fi) * (p.y - 0.32) * 3.0 + 0.01 * fi;
			float cd = abs(p.x - x);
			float cr = 0.0035;
			float cm = smoothstep(cr, cr - px * 1.5, cd);
			vec3 cc = vec3(0.02) + spill * 0.08 + vec3(0.3) * smoothstep(cr, 0.0, abs(p.x - x + cr * 0.4)) * (0.1 + 0.3 * nsWall);
			col *= 1.0 - 0.4 * smoothstep(cr * 4.0, cr, abs(p.x - x - 0.006)) * (1.0 - cm);
			col = mix(col, cc, cm);
		}
	}
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec3 c = gen(uv).rgb;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 ghost = prev(p).rgb;
	if (hueShift != 0.0)
		ghost = hue_rotate(ghost, hueShift);
	float keep = pow(decay, f60) * nsAfter * 0.75 * step(0.001, dot(prev(uv).rgb, vec3(1.0)));
	vec3 trail = max(ghost - c, vec3(0.0)) * keep;
	return vec4(c + trail, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// a photographic shoulder: the cores burn out to white, the glow stays coloured
	c = 1.0 - exp(-c * 1.15);
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.45 * dot(q, q);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
