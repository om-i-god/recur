// Stained Glass: a great cathedral window of three pointed lancets set in dark stone, glazed
// with hand-cut jewel glass: deep cobalt fields scattered with ruby, emerald and amber, a ring
// of medallions down every lancet, and a border of small ruby and pearl panes running up each
// side and round the arch. Every pane sits in a bevelled lead came that catches a sheen, and
// iron saddle bars cross the lights. The sun moves slowly behind the glass: the panes nearest it
// blaze, clouds drift across and dim them, and broad shafts of light sweep through, so the window
// is always glowing and breathing. Each pane is real glass: its thickness mottles the colour,
// faint streaks run through it and tiny seed bubbles catch the light. Light shafts stream out
// from the window into the room.
// The feedback buffer holds the light shafts: each frame the glass's glow is carried outward from
// the sun and fades, so rays pour from the bright panes.
// Core controls: Zoom lengthens the light shafts (Zoom above 1 pushes them outward), Rotate twists
// them, Decay sets how far they reach, Hue Shift turns the glass's colours round the wheel,
// Input Mix shows the input as the world behind the window, coloured by every pane.
// Macros: 1 sun speed, 2 shaft strength, 3 pane size, 4 palette (cool cobalt-violet to warm
// ruby-gold, re-glazing pane by pane), 5 cloud, 6 lead width,
// 7 glass texture, 8 glow.

// @group Window
uniform float sunSpeed = 0.5; // @range 0 1 @macro 1 @label "Sun Speed"
uniform float shafts = 0.5; // @range 0 1 @macro 2 @label "Light Shafts"
uniform float paneSize = 0.5; // @range 0 1 @macro 3 @label "Pane Size"
uniform float sgPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float clouds = 0.5; // @range 0 1 @macro 5 @label "Clouds"
uniform float leadWidth = 0.5; // @range 0 1 @macro 6 @label "Lead Width"
uniform float glassTex = 0.5; // @range 0 1 @macro 7 @label "Glass Texture"
uniform float glow = 0.5; // @range 0 1 @macro 8 @label "Glow"
// @group Look
uniform float medallions = 1.0; // @range 0 1 @step 1 @toggle @label "Medallions"
uniform float saddleBars = 1.0; // @range 0 1 @step 1 @toggle @label "Saddle Bars"
uniform float stoneLight = 0.5; // @range 0 1 @step 0.05 @label "Stone Light"

float sg_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 sg_hash2(vec2 p)
{
	return vec2(sg_hash(p), sg_hash(p + vec2(17.3, 41.9)));
}

// the frame in window space: x across (aspect units), y up, centre 0
vec2 sg_space(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	return vec2((uv.x - 0.5) * asp, 0.5 - uv.y);
}

// where the sun sits behind the glass (window space)
vec2 sg_sun()
{
	float t = iTime * (0.02 + 0.16 * sunSpeed);
	return vec2(0.62 * sin(t), 0.12 + 0.14 * cos(t * 0.7 + 1.0));
}

// voronoi cells with distance to the nearest border: x = border distance, yz = cell id
vec3 sg_voronoi(vec2 x)
{
	vec2 n = floor(x);
	vec2 f = fract(x);
	vec2 mg = vec2(0.0);
	vec2 mr = vec2(0.0);
	float md = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = 0.15 + 0.7 * sg_hash2(n + g);
			vec2 r = g + o - f;
			float d = dot(r, r);
			if (d < md) {
				md = d;
				mr = r;
				mg = g;
			}
		}
	}
	md = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = mg + vec2(float(i), float(j));
			vec2 o = 0.15 + 0.7 * sg_hash2(n + g);
			vec2 r = g + o - f;
			vec2 dd = r - mr;
			if (dot(dd, dd) > 0.00001)
				md = min(md, dot(0.5 * (mr + r), normalize(dd)));
		}
	}
	return vec3(md, n + mg);
}

// pointed (equilateral) arch: signed distance, negative inside
float sg_arch(vec2 p, float w)
{
	if (p.y < 0.0)
		return abs(p.x) - w;
	return length(vec2(abs(p.x) + w, p.y)) - 2.0 * w;
}

vec3 sg_glasscol(float k)
{
	// the glazier's colours: cobalt, ruby, emerald, amber, violet, pearl
	if (k < 1.0) return vec3(0.06, 0.2, 1.0);
	if (k < 2.0) return vec3(1.0, 0.04, 0.09);
	if (k < 3.0) return vec3(0.02, 0.78, 0.34);
	if (k < 4.0) return vec3(1.0, 0.62, 0.04);
	if (k < 5.0) return vec3(0.55, 0.1, 0.95);
	return vec3(1.0, 0.86, 0.55);
}

// light behind the glass
float sg_backlight(vec2 q)
{
	float t = iTime;
	vec2 s = sg_sun();
	float ds = length(q - s);
	float l = 0.32 + 1.9 * exp(-ds * 3.5) + 0.5 * exp(-ds * 1.2);
	// clouds drifting across the sun
	float cl = noise(q * 2.2 + vec2(t * 0.06, t * 0.015)) * 0.65 + noise(q * 5.1 - vec2(t * 0.09, 0.0)) * 0.35;
	l *= mix(1.0, 0.55 + 0.75 * cl, clouds);
	// broad shafts sweeping slowly across
	float sw = dot(q, vec2(0.8, 0.6)) * 3.4 - t * 0.22 + noise(q * 1.5 + t * 0.05) * 1.2;
	float band = pow(0.5 + 0.5 * sin(sw), 3.0);
	l *= 0.8 + (0.25 + 0.6 * shafts) * band;
	return l;
}

// the window: rgb = light, a = 1 on glass, 0 on stone
vec4 sg_window(vec2 q)
{
	float asp = iResolution.x / iResolution.y;
	float px = 1.0 / iResolution.y;
	float lx = clamp(floor(q.x / 0.58 + 0.5), -1.0, 1.0);
	float centre = 1.0 - abs(lx);
	float w = 0.25;
	float ys = mix(-0.03, 0.04, centre);
	vec2 p = q - vec2(lx * 0.58, ys);
	float d = sg_arch(p, w);
	float lw = (0.003 + 0.005 * leadWidth);
	float pal = iHuePhase;

	// stone: dark ashlar with a lit splay round each light
	if (d > 0.0) {
		// ashlar courses: each block's face catches a little light from above
		float cy = q.y * 8.0;
		float course = floor(cy);
		float cx = q.x * 3.6 + sg_hash(vec2(course, 3.0));
		vec2 bc = vec2(floor(cx), course);
		float jy = abs(fract(cy) - 0.5) / 8.0;
		float jx = abs(fract(cx) - 0.5) / 3.6;
		float mortar = smoothstep(0.5 / 8.0 - px * 1.5, 0.5 / 8.0, jy) + smoothstep(0.5 / 3.6 - px * 1.5, 0.5 / 3.6, jx);
		float face = 0.85 + 0.3 * sg_hash(bc) + 0.18 * noise(q * 30.0) + 0.1 * noise(q * 120.0);
		face *= 0.9 + 0.2 * (fract(cy));
		vec3 st = vec3(0.13, 0.075, 0.075) * face;
		st = mix(st, st * 0.45, clamp(mortar, 0.0, 1.0));
		// the splay: stone catching the window's light right at its edge
		float splay = exp(-d * 55.0);
		vec3 warm = hsv2rgb(vec3(fract(0.07 + pal * 0.3), 0.55, 1.0));
		st += warm * splay * (0.25 + 0.5 * stoneLight) * sg_backlight(q) * 0.6;
		st *= 0.6 + 0.8 * stoneLight;
		return vec4(st, 0.0);
	}

	float bw = 0.03;
	vec3 col;
	float cd;
	float tone = 1.0;
	vec2 cid;
	if (d > -bw) {
		// border: a run of small panes up the sides and round the arch
		float s = p.y < 0.0 ? p.y : atan(p.y, abs(p.x) + w) * 2.0 * w;
		float seg = s / 0.042;
		float sid = floor(seg);
		cid = vec2(sid, sign(p.x) + 7.0);
		cd = min(abs(d + bw), abs(fract(seg) - 0.5) * 0.042);
		cd = min(cd, abs(d) * 1.8);
		bool pearl = fract(sid * 0.5) > 0.25;
		col = pearl ? sg_glasscol(5.5) : sg_glasscol(1.5);
		tone = 0.85 + 0.25 * sg_hash(cid);
	} else {
		float sc = mix(22.0, 9.0, paneSize);
		vec3 v = sg_voronoi(p * sc + vec2(lx * 13.0, 0.0));
		cid = v.yz;
		cd = v.x / sc;
		float h = sg_hash(cid + vec2(lx * 31.0, 5.0));
		float h2 = sg_hash(cid + vec2(9.1, lx * 7.0));
		// medallions down the lancet: a ring of ruby round a rosette of petals
		float my = p.y + 0.22;
		float mstep = 0.37;
		float mi = clamp(floor(my / mstep + 0.5), -1.0, 1.0);
		vec2 mc = vec2(0.0, mi * mstep - 0.22);
		float R = 0.16;
		float Ri = R - 0.024;
		vec2 mp = p - mc;
		float rr = length(mp);
		float alt = fract((mi + lx) * 0.5) > 0.25 ? 1.0 : 0.0;
		float k = h < 0.6 ? 0.5 : (h < 0.8 ? 1.5 : (h < 0.88 ? 2.5 : (h < 0.95 ? 3.5 : 4.5)));
		col = sg_glasscol(k);
		if (medallions > 0.5 && rr < R + 0.01) {
			cd = min(cd, abs(rr - R));
			cd = min(cd, abs(rr - Ri));
			float a = atan(mp.y, mp.x);
			if (rr > Ri && rr < R) {
				col = sg_glasscol(1.5);
				float sa = a / 6.2832 * 16.0;
				cd = min(abs(rr - R), abs(rr - Ri));
				cd = min(cd, abs(fract(sa) - 0.5) * 6.2832 * rr / 16.0);
				cid = vec2(floor(sa), mi + 40.0);
			} else if (rr <= Ri) {
				// the rosette: a centre roundel and eight pointed petals on a gold ground
				float rc = 0.04;
				float fa = fract(a / 6.2832 * 8.0 + 0.25) - 0.5;
				float u = clamp((rr - rc) / (Ri - rc - 0.012), 0.0, 1.0);
				float pw = 0.46 * pow(sin(3.1416 * u), 0.8);
				float petal = step(abs(fa), pw) * step(rc, rr);
				col = sg_glasscol(h < 0.5 ? 3.5 : (h < 0.8 ? 5.5 : 3.5));
				tone = 0.0;
				if (petal > 0.5) {
					col = sg_glasscol(alt > 0.5 ? 1.5 : 2.5);
					cid = vec2(floor(a / 6.2832 * 8.0 + 0.25) + step(0.0, fa) * 0.5, mi + 60.0);
					cd = min(abs(pw - abs(fa)) * rr * 0.785, abs(fa) * rr * 0.785);
					cd = min(cd, abs(rr - rc));
				} else {
					cd = min(cd, abs(pw - abs(fa)) * rr * 0.785 + step(rr, rc) * 1.0);
				}
				if (rr < rc) {
					col = sg_glasscol(alt > 0.5 ? 4.5 : 0.5);
					cd = abs(rr - rc);
					cid = vec2(mi, 80.0 + lx);
				}
			}
		}
		tone = 0.62 + 0.55 * sg_hash(cid + 0.37);
	}
	// palette: panes are re-glazed one by one, toward a warm ruby-and-gold window or a cool
	// cobalt-violet-emerald one
	float pu = sg_hash(cid + vec2(19.0, lx * 3.0));
	float warmAmt = clamp((sgPalette - 0.5) * 2.0, 0.0, 1.0);
	float coolAmt = clamp((0.5 - sgPalette) * 2.0, 0.0, 1.0);
	if (pu < warmAmt)
		col = col.b > 0.8 ? sg_glasscol(1.5) : (col.g > 0.7 && col.r < 0.1 ? sg_glasscol(3.5) : (col.r > 0.9 && col.g < 0.1 ? sg_glasscol(3.5) : col));
	if (pu < coolAmt)
		col = col.r > 0.9 && col.g < 0.1 ? sg_glasscol(4.5) : (col.r > 0.9 && col.g > 0.5 && col.g < 0.7 ? sg_glasscol(2.5) : col);
	if (pal != 0.0)
		col = hue_rotate(col, pal);

	// the glass itself: thickness mottling, streaks, seeds
	float ang = sg_hash(cid + 2.7) * 3.1416;
	vec2 sp = rot(q, ang);
	float mott = noise(q * 22.0 + cid * 3.1) * 0.6 + noise(q * 61.0 - cid) * 0.4;
	float streak = noise(sp * vec2(9.0, 150.0) + cid * 5.0);
	float tex = (0.66 + 0.6 * mott) * (0.86 + 0.28 * streak);
	tex = mix(1.0, tex, 0.3 + 0.7 * glassTex);
	vec2 bq = q * 110.0;
	vec2 bi = floor(bq);
	vec2 bo = 0.2 + 0.6 * sg_hash2(bi + 3.0);
	float bd = length(fract(bq) - bo);
	float seeds = step(0.95 - 0.06 * glassTex, sg_hash(bi + 11.0)) * smoothstep(0.2, 0.1, bd) * (0.5 + 0.5 * smoothstep(0.04, 0.12, bd)) * (0.5 + glassTex);

	float L = sg_backlight(q + 0.015 * vec2(mott, streak));
	vec3 back = vec3(L);
	vec4 inp = input(vec2(q.x / asp + 0.5, 0.5 - q.y));
	back = mix(back, inp.rgb * 1.8 * (0.6 + 0.4 * L), inputMix * inp.a);
	vec3 g = col * back * tone * tex;
	// hot glass near the sun goes toward white-gold
	g += col * col * max(L - 1.2, 0.0) * 0.5;
	g += mix(col, vec3(1.0), 0.6) * seeds * L * 0.35;
	// glass darkens into the came where the putty sits
	g *= 0.62 + 0.38 * smoothstep(lw, lw * 2.6, cd);

	// saddle bars: flat iron straps across each light
	float bar = 1.0;
	float barHi = 0.0;
	if (saddleBars > 0.5) {
		float by = fract((p.y + 0.07) / 0.19) - 0.5;
		float bdist = abs(by) * 0.19;
		bar = 1.0 - smoothstep(0.0062, 0.0062 - px * 1.2, bdist);
		barHi = smoothstep(px * 1.5, 0.0, abs(by * 0.19 + 0.0042)) * 0.6;
	}

	// the came: a rounded lead bar with a sheen along its crown
	float t = clamp(cd / lw, 0.0, 1.0);
	float cm = 1.0 - smoothstep(lw - px * 1.2, lw + px * 0.4, cd);
	vec2 gr = vec2(dFdx(cd), dFdy(cd));
	gr = gr / max(length(gr), 1e-5);
	vec3 n = normalize(vec3(gr * t * 1.4, sqrt(max(1.0 - t * t, 0.0)) + 0.15));
	vec3 lightDir = normalize(vec3(-0.5, 0.6, 0.65));
	float dif = max(dot(n, lightDir), 0.0);
	float spec = pow(max(dot(reflect(-lightDir, n), vec3(0.0, 0.0, 1.0)), 0.0), 30.0);
	vec3 lead = vec3(0.03, 0.032, 0.04) * (0.3 + 0.9 * dif) + vec3(0.6, 0.57, 0.52) * spec * 0.45;
	// a little coloured light wraps the lead from the panes either side
	lead += col * L * 0.07 * (1.0 - t);
	vec3 c = mix(g, lead, cm);
	vec3 iron = vec3(0.04, 0.04, 0.05) + vec3(0.45, 0.42, 0.4) * barHi;
	c = mix(iron, c, bar);
	return vec4(c, 1.0);
}

vec4 generate(vec2 uv)
{
	// the generate buffer is 8-bit: store the light at half scale so the hot panes keep their glow
	vec4 w = sg_window(sg_space(uv));
	return vec4(min(w.rgb * 0.5, vec3(1.0)), w.a);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 s = sg_sun();
	float asp = iResolution.x / iResolution.y;
	vec2 suv = vec2(s.x / asp + 0.5, 0.5 - s.y);
	// shafts stream out from the sun through the glass
	vec2 d = uv - suv;
	d.x *= asp;
	float push = zoom * (1.0 + 0.006 + 0.012 * shafts);
	d = rot(d, rotate) / push;
	d.x /= asp;
	vec3 r = prev(suv + d).rgb;
	vec4 g = gen(uv);
	g.rgb *= 2.0;
	// only the bright glass feeds the shafts
	vec3 src = max(g.rgb - 0.25, vec3(0.0)) * g.a;
	float keep = pow(clamp(decay * (0.92 + 0.07 * shafts), 0.0, 0.995), f60);
	vec3 c = mix(src, r, keep);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift * 0.2);
	return vec4(min(c, vec3(2.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec4 g = gen(uv);
	g.rgb *= 2.0;
	vec3 rays = prev(uv).rgb;
	vec3 c = g.rgb;
	// shafts glow over the stone and haze the glass a little
	c += rays * (0.5 + 1.5 * shafts) * mix(1.0, 0.2, g.a) * (0.5 + glow);
	// soft tonemap keeps the glass saturated while the hottest panes bloom
	c = vec3(1.0) - exp(-c * (1.1 + 0.6 * glow));
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
