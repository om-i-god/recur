// Lasers: a laser show in a smoky hall. Projectors along the stage, just behind the crowd, fire
// razor-sharp beams of saturated laser light up through the haze: fans that open and close and
// sweep from side to side, crossing fans from the wings, a spinning tunnel of beams radiating
// from centre stage, and blades of beams packed into sheets of light. Each beam is a crisp
// hairline core burning toward white, wrapped in a soft glow where it lights the smoke, and the
// smoke rolls slowly through the beams so they shimmer. Along the bottom, the silhouetted edge of
// the crowd: heads, shoulders and raised hands, rimmed by the light.
// The scene is drawn in Generate (each fan finds its nearest two beams by angle, so a fan of any
// size costs the same); a one-texel clock keeps the show's time so Speed glides; the feedback
// buffer keeps a short afterglow, so fast sweeps leave the light sheets a camera sees.
// Core controls: Zoom / Rotate drift the afterglow, Decay sets how long it lingers, Hue Shift
// turns the laser colours, Input Mix shows the input on the stage screen behind the haze.
// Macros: 1 power, 2 speed, 3 haze, 4 palette, 5 beams per fan, 6 tunnel, 7 light sheets,
// 8 sweep (how wide the fans swing).

// @state clock 1x1 full
// @step tick -> clock

// @group Show
uniform float power = 0.5; // @range 0 1 @macro 1 @label "Power"
uniform float showSpeed = 0.5; // @range 0 1 @macro 2 @label "Speed"
uniform float haze = 0.5; // @range 0 1 @macro 3 @label "Haze"
uniform float lzPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float beamCount = 0.5; // @range 0 1 @macro 5 @label "Beams per Fan"
uniform float tunnel = 0.5; // @range 0 1 @macro 6 @label "Tunnel"
uniform float sheets = 0.5; // @range 0 1 @macro 7 @label "Light Sheets"
uniform float sweep = 0.5; // @range 0 1 @macro 8 @label "Sweep"
// @group Hall
uniform float crowd = 0.5; // @range 0 1 @step 0.05 @label "Crowd Height"
uniform float hands = 0.5; // @range 0 1 @step 0.05 @label "Hands Up"
uniform float afterglow = 0.35; // @range 0 1 @step 0.05 @label "Afterglow"
uniform float wash = 0.5; // @range 0 1 @step 0.05 @label "Stage Wash"

float lz_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec4 tick(vec2 uv)
{
	vec4 c = clock(uv);
	return vec4(c.x + iDelta * (0.3 + 1.4 * showSpeed), 0.0, 0.0, 1.0);
}

float lz_time()
{
	return clockAt(vec2(0.0, 0.0)).x;
}

vec3 lz_col(float k)
{
	// classic laser colours: the palette walks which ones the projectors carry
	float h = fract(k * 0.29 + lzPalette * 0.9 + 0.3 + iHuePhase);
	return hsv2rgb(vec3(h, 0.92, 1.0));
}

// one beam's light at distance dd from its line, r along it: x = core, y = glow
vec2 lz_beam(float dd, float r, float px)
{
	float w = px * (0.9 + r * 1.2);
	float core = smoothstep(w, w * 0.2, dd);
	float glow = exp(-dd / (px * 5.0)) * 0.55 + exp(-dd / 0.035) * 0.3;
	float along = smoothstep(0.0, 0.015, r) * exp(-r * 0.55);
	return vec2(core, glow) * along;
}

// a fan of n beams from s, centred on angle mid (0 = straight up), spread wide: the nearest two
// beams to p by angle
vec2 lz_fan(vec2 p, vec2 s, float mid, float spread, float n, float px)
{
	vec2 v = p - s;
	float r = length(v);
	float th = atan(v.x, v.y);
	// well outside the fan only its faint glow could reach: nothing worth drawing
	if (abs(th - mid) > spread * 0.5 + 0.06 + 0.12 / max(r * 10.0, 0.5))
		return vec2(0.0);
	float da = spread / max(n - 1.0, 1.0);
	float a0 = mid - spread * 0.5;
	float k = clamp(floor((th - a0) / da + 0.5), 0.0, n - 1.0);
	float k2 = clamp(k + (th > a0 + k * da ? 1.0 : -1.0), 0.0, n - 1.0);
	float d1 = th - (a0 + k * da);
	float d2 = th - (a0 + k2 * da);
	vec2 b = lz_beam(r * abs(sin(d1)), r, px) * step(0.0, cos(d1));
	if (k2 != k)
		b += lz_beam(r * abs(sin(d2)), r, px) * step(0.0, cos(d2)) * vec2(0.0, 1.0);
	// the smoke inside the fan glows faintly with all its beams
	float inside = smoothstep(0.06, 0.0, abs(th - mid) - spread * 0.5);
	b.y += inside * (0.05 + 0.2 / n) * min(n, 12.0) * 0.12 * smoothstep(0.0, 0.05, r) * exp(-r * 1.2);
	return b;
}

// the crowd's edge: 1 inside a silhouette. Two rows of heads and shoulders, some hands raised.
float lz_crowd(vec2 p, float t, float row)
{
	float sc = row < 0.5 ? 1.0 : 0.7;
	float base = -0.5 + (0.07 + 0.08 * crowd) * (row < 0.5 ? 1.0 : 1.5);
	float cw = 0.052 * sc;
	float x = p.x / cw + row * 0.37;
	float cx = floor(x);
	float m = 0.0;
	for (int j = -1; j <= 1; j++) {
		float id = cx + float(j);
		float hsh = lz_hash(vec2(id, row * 7.0 + 1.0));
		float hx = (id + 0.5 + (hsh - 0.5) * 0.45 - row * 0.37) * cw;
		float bob = 0.006 * sc * sin(t * 3.0 + hsh * 6.28) * hands;
		float top = base + (lz_hash(vec2(id, row + 3.0)) - 0.5) * 0.045 * sc + bob;
		// head: a slightly tall oval, tipped a little
		float hr = 0.0165 * sc * (0.9 + 0.2 * lz_hash(vec2(id, row + 17.0)));
		vec2 hd = p - vec2(hx, top);
		hd = rot(hd, (hsh - 0.5) * 0.4);
		m = max(m, smoothstep(1.0 + 0.06, 1.0 - 0.06, length(hd / vec2(hr * 0.86, hr))));
		// neck and shoulders: a soft-cornered mound that widens below the head
		float sy = top - hr * 1.15;
		float sx = p.x - hx;
		float sxn = clamp(abs(sx) / (cw * 0.62), 0.0, 1.0);
		float shoulder = smoothstep(0.0, 0.003 * sc, sy - p.y - 0.006 * sc * sxn * sxn - 0.03 * sc * pow(sxn, 8.0));
		shoulder *= smoothstep(cw * 0.66, cw * 0.6, abs(sx));
		float neck = smoothstep(hr * 0.68, hr * 0.58, abs(sx)) * step(p.y, top);
		m = max(m, max(shoulder, neck));
		// a raised arm now and then, swaying with the music, a hand at the end
		float up = step(1.0 - hands * 0.6, lz_hash(vec2(id, row + 11.0)));
		float side = lz_hash(vec2(id, row + 5.0)) < 0.5 ? -1.0 : 1.0;
		float sway = 0.22 * sin(t * 1.6 + hsh * 9.0);
		vec2 sh = vec2(hx + side * cw * 0.45, sy - 0.006 * sc);
		// upper arm out and up to the elbow, forearm on up to the hand
		float spread = 0.5 + 0.4 * lz_hash(vec2(id, row + 19.0));
		vec2 d1 = vec2(sin(side * spread + sway * 0.6), cos(side * spread + sway * 0.6));
		vec2 d2 = vec2(sin(side * 0.12 + sway), cos(side * 0.12 + sway));
		float len = 0.05 * sc * (0.85 + 0.3 * lz_hash(vec2(id, row + 13.0)));
		vec2 el = sh + d1 * len;
		vec2 a = p - sh;
		float h = clamp(dot(a, d1) / len, 0.0, 1.0);
		float aw = 0.0046 * sc;
		float arm = smoothstep(aw + 0.0012, aw - 0.0012, length(a - d1 * h * len));
		vec2 b = p - el;
		float h2 = clamp(dot(b, d2) / len, 0.0, 1.0);
		float aw2 = mix(0.0042, 0.0034, h2) * sc;
		arm = max(arm, smoothstep(aw2 + 0.0012, aw2 - 0.0012, length(b - d2 * h2 * len)));
		float hand = smoothstep(0.0075 * sc, 0.0058 * sc, length((b - d2 * (len + 0.005 * sc)) * vec2(1.0, 0.75)));
		m = max(m, max(arm, hand) * up);
	}
	// bodies fill in solid below the shoulders
	m = max(m, smoothstep(base - 0.03 * sc, base - 0.05 * sc, p.y));
	return m;
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = vec2((uv.x - 0.5) * asp, 0.5 - uv.y);
	float px = 1.0 / iResolution.y;
	float T = lz_time();
	float t = iTime;
	float pw = 0.45 + 1.1 * power;

	// the smoke: slow rolling haze, thicker low down
	float hz = 0.62 * noise(p * 3.0 + vec2(t * 0.04, -t * 0.06)) + 0.38 * noise(p * 8.0 + vec2(-t * 0.07, -t * 0.1));
	hz = clamp((hz - 0.25) * 1.6, 0.0, 1.0);
	float hzAmt = 0.3 + 1.1 * haze;
	float hzv = (0.35 + 0.65 * hz) * hzAmt;

	// the hall: deep coloured dark, a wash of stage light rising from behind the crowd
	vec3 cA = lz_col(0.0);
	vec3 cB = lz_col(1.0);
	vec3 cC = lz_col(2.0);
	vec3 cD = lz_col(3.0);
	vec3 bg = mix(vec3(0.02, 0.01, 0.06), vec3(0.05, 0.02, 0.1), uv.y);
	float stage = exp(-(p.y + 0.35) * 3.2);
	bg += mix(cD, cA, 0.5 + 0.5 * sin(p.x * 2.0 + t * 0.2)) * stage * (0.06 + 0.3 * wash) * hzv;
	bg += mix(cB, cD, uv.x) * (0.02 + 0.05 * wash) * hzv * (1.0 - uv.y);
	vec4 inp = input(uv);
	bg = mix(bg, inp.rgb * 0.35 * hzv, inputMix * inp.a * smoothstep(0.45, 0.2, abs(p.x)) * smoothstep(-0.32, -0.1, p.y) * smoothstep(0.35, 0.1, p.y));
	vec3 col = bg;

	// the projectors
	float sy = -0.29 - 0.05 * crowd;
	vec2 sC = vec2(0.0, sy);
	vec2 sL = vec2(-0.55, sy - 0.01);
	vec2 sR = vec2(0.55, sy - 0.01);
	vec2 sL2 = vec2(-0.28, sy + 0.005);
	vec2 sR2 = vec2(0.28, sy + 0.005);
	float nb = floor(5.0 + 16.0 * beamCount);
	float sw = 0.3 + 0.9 * sweep;
	// centre fan: opens and closes, swings side to side
	vec2 f = lz_fan(p, sC, sin(T * 0.7) * 0.35 * sw, (0.5 + 0.45 * sin(T * 0.43)) * (0.8 + 0.8 * sweep), nb, px);
	vec3 lit = cA * (f.x * 1.6 + f.y * hzv) + vec3(1.0) * f.x * 0.6;
	// the wing fans cross each other over the crowd
	float wingOn = 0.55 + 0.45 * sin(T * 0.31 + 1.0);
	vec2 fl = lz_fan(p, sL, 0.55 + 0.35 * sin(T * 0.9) * sw, 0.5 + 0.2 * sin(T * 0.5), floor(nb * 0.6), px) * wingOn;
	vec2 fr = lz_fan(p, sR, -0.55 - 0.35 * sin(T * 0.9 + 1.2) * sw, 0.5 + 0.2 * sin(T * 0.5 + 2.0), floor(nb * 0.6), px) * wingOn;
	lit += cB * ((fl.x + fr.x) * 1.6 + (fl.y + fr.y) * hzv) + vec3(1.0) * (fl.x + fr.x) * 0.6;
	// scanners: a few beams each, sweeping fast
	float scanOn = smoothstep(0.0, 0.6, sin(T * 0.37 + 3.0));
	vec2 g1 = lz_fan(p, sL2, sin(T * 2.1) * 0.9 * sw, 0.16, 3.0, px) * scanOn;
	vec2 g2 = lz_fan(p, sR2, -sin(T * 2.1) * 0.9 * sw, 0.16, 3.0, px) * scanOn;
	lit += cC * ((g1.x + g2.x) * 1.6 + (g1.y + g2.y) * hzv) + vec3(1.0) * (g1.x + g2.x) * 0.6;
	// light sheets: two blades of beams packed so close they fuse into planes of light, rising and
	// falling over the crowd
	float shOn = smoothstep(0.1, 0.75, sin(T * 0.17 + 2.2) * 0.5 + 0.5) * sheets * 2.0;
	if (shOn > 0.001) {
		float lift = 1.15 - 0.45 * (0.5 + 0.5 * sin(T * 0.6));
		vec2 s1 = lz_fan(p, sC, lift, 0.13, 40.0, px);
		vec2 s2 = lz_fan(p, sC, -lift, 0.13, 40.0, px);
		vec2 sv = p - sC;
		float th = atan(sv.x, sv.y);
		float r = length(sv);
		// the plane itself: a wedge of lit smoke between the blade's edges, brightest at its edges
		float in1 = smoothstep(0.004, 0.0, abs(th - lift) - 0.065);
		float in2 = smoothstep(0.004, 0.0, abs(th + lift) - 0.065);
		float edge1 = exp(-abs(abs(th - lift) - 0.065) * r / (px * 2.0));
		float edge2 = exp(-abs(abs(th + lift) - 0.065) * r / (px * 2.0));
		float plane = (in1 + in2) * 0.2 * (0.3 + hz) + (edge1 + edge2) * 0.9;
		plane *= smoothstep(0.0, 0.04, r) * exp(-r * 0.7);
		lit += cC * ((s1.x + s2.x) * 0.35 + (s1.y + s2.y) * 0.4 * hzv + plane * hzAmt) * shOn;
	}
	// the tunnel: beams in every direction from centre stage, turning
	float tunOn = smoothstep(0.15, 0.8, sin(T * 0.23 + 0.5) * 0.5 + 0.5) * tunnel * 2.0;
	if (tunOn > 0.001) {
		vec2 tc = vec2(0.0, sy + 0.25);
		vec2 v = p - tc;
		float r = length(v);
		float th = atan(v.x, v.y) + T * 0.4;
		float nt = floor(14.0 + 24.0 * beamCount);
		float da = 6.2831853 / nt;
		float dth = th - (floor(th / da + 0.5) * da);
		vec2 b = lz_beam(r * abs(sin(dth)), r * 0.6, px);
		// the cone of smoke lit between the beams
		float cone = exp(-r * 2.5) * 0.12;
		lit += cD * (b.x * 1.6 + b.y * hzv + cone * hzv) * tunOn + vec3(1.0) * b.x * 0.6 * tunOn;
	}
	// smoke makes the beams shimmer, but the cores stay crisp
	col += lit * pw * (0.75 + 0.25 * hz);

	// the projector apertures, flaring
	float fla = exp(-length(p - sC) / (px * 8.0)) + exp(-length(p - sL) / (px * 6.0)) + exp(-length(p - sR) / (px * 6.0));
	fla += scanOn * (exp(-length(p - sL2) / (px * 5.0)) + exp(-length(p - sR2) / (px * 5.0)));
	col += (vec3(1.0) + cA) * fla * 0.6 * pw;

	// the crowd, silhouetted, with the faint coloured rim the lasers give it
	// (nothing of the crowd reaches above its highest raised hand)
	float crowdTop = -0.5 + (0.07 + 0.08 * crowd) * 1.5 + 0.14;
	float back = p.y < crowdTop ? lz_crowd(p, t, 1.0) : 0.0;
	float front = p.y < crowdTop - 0.04 ? lz_crowd(p, t, 0.0) : 0.0;
	// the back row sits in the haze, a shade lighter than the front
	vec3 backc = mix(col, bg * 0.6 + (cA + cD) * 0.015, back * 0.94);
	col = mix(backc, vec3(0.004, 0.003, 0.008), front);
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	// the afterglow holds still at the resting Zoom (1.01) and drifts as Zoom / Rotate move off it
	vec2 p = rot(uv - 0.5, rotate) / (zoom / 1.01) + 0.5;
	vec3 pr = prev(p).rgb;
	if (hueShift != 0.0)
		pr = hue_rotate(pr, hueShift * 0.2);
	float keep = pow(clamp(afterglow * decay * 1.6, 0.0, 0.93), f60);
	vec3 g = gen(uv).rgb;
	return vec4(max(g, pr * keep), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	c = 1.0 - exp(-c * 1.3);
	vec2 d = uv - 0.5;
	c *= 1.0 - 0.3 * dot(d, d);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
