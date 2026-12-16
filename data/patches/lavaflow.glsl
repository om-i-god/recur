// Lava Flow: a field of pahoehoe lava at night, seen from a little above as it creeps toward you.
// A dark, glassy crust has cooled over the flow and broken into plates; between them glowing
// seams of molten rock burn orange to yellow, wider and hotter where the plates pull apart, and
// fresh hairline cracks open and heal across the plates as they ride along. Here and there the
// crust gives way to a breakout of fresh lava, white-hot at its heart, its skin wrinkling into
// ropes that bow forward as it oozes on. The crust's edges are lit red by the seams, its glassy
// tops catch a cold silver sheen, the far field fades into glowing fume, the air above shimmers
// with heat, and embers spark off the hottest lava and drift up into the dark.
// The feedback buffer holds the embers: each frame they rise and drift on the hot air, flicker
// and fade, while new ones spit from the breakouts and seams. The lava is drawn in Generate and
// seen through the heat shimmer in Output.
// Core controls: Zoom / Rotate pull and swirl the embers, Decay sets how long they live, Hue Shift
// turns the lava's colour, Input Mix shows the input glowing in the molten rock.
// Macros: 1 flow speed, 2 heat, 3 plate size, 4 palette (temperature), 5 breakouts, 6 embers,
// 7 heat shimmer, 8 cracking.

// @group Lava
uniform float flowSpeed = 0.5; // @range 0 1 @macro 1 @label "Flow Speed"
uniform float heat = 0.5; // @range 0 1 @macro 2 @label "Heat"
uniform float plateSize = 0.5; // @range 0 1 @macro 3 @label "Plate Size"
uniform float lavaPalette = 0.5; // @range 0 1 @macro 4 @label "Palette (Temperature)"
uniform float breakouts = 0.5; // @range 0 1 @macro 5 @label "Breakouts"
uniform float embers = 0.5; // @range 0 1 @macro 6 @label "Embers"
uniform float shimmer = 0.5; // @range 0 1 @macro 7 @label "Heat Shimmer"
uniform float cracking = 0.5; // @range 0 1 @macro 8 @label "Cracking"
// @group Night
uniform float camHeight = 0.5; // @range 0 1 @step 0.01 @label "Camera Height"
uniform float sheenAmt = 0.5; // @range 0 1 @step 0.05 @label "Crust Sheen"
uniform float fume = 0.5; // @range 0 1 @step 0.05 @label "Fume Glow"
uniform float ropes = 0.6; // @range 0 1 @step 0.05 @label "Ropes"

float lv_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 lv_hash2(vec2 p)
{
	return vec2(lv_hash(p), lv_hash(p + 19.19));
}

// value noise on an arithmetic hash (cheaper than the prelude's)
float lv_noise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = lv_hash(i);
	float b = lv_hash(i + vec2(1.0, 0.0));
	float c = lv_hash(i + vec2(0.0, 1.0));
	float d = lv_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float lv_fbm(vec2 p)
{
	return lv_noise(p) * 0.55 + lv_noise(p * 2.1 + 3.7) * 0.3 + lv_noise(p * 4.3 + 7.1) * 0.15;
}

// cell noise: x = F2 - F1 (small near an edge), yz = the cell's id
vec3 lv_vor(vec2 p)
{
	vec2 n = floor(p);
	vec2 f = p - n;
	float d1 = 9.0;
	float d2 = 9.0;
	vec2 id = vec2(0.0);
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 r = g + lv_hash2(n + g) * 0.9 + 0.05 - f;
			float d = length(r);
			if (d < d1) {
				d2 = d1;
				d1 = d;
				id = n + g;
			} else if (d < d2) {
				d2 = d;
			}
		}
	}
	return vec3(d2 - d1, id);
}

// molten rock's colour at temperature t (0 dull red .. 1 white-hot), HDR
vec3 lv_hot(float t)
{
	float ph = lavaPalette - 0.5;
	float h = fract(0.0 + 0.03 * ph + 0.11 * clamp(t, 0.0, 1.0) + iHuePhase);
	float s = 1.0 - 0.75 * smoothstep(0.7, 1.05, t + 0.15 * ph);
	float v = (0.25 + 2.6 * t * t) * (0.7 + 0.6 * heat);
	return hsv2rgb(vec3(h, s, 1.0)) * v;
}

float lv_time() { return iTime * (0.03 + 0.17 * flowSpeed); }

// the lava field at ground point q (metres), seen from dist: rgb, and w = how hot
vec4 lv_field(vec2 q, float dist, vec3 skyCol, vec2 uvq)
{
	float t = lv_time();
	float foot = dist * 0.0012;
	// the flow comes toward the camera, slowly warping as it goes (the slow warp and the
	// breakout field are smooth, so they come from the quarter-size lvSmooth buffer)
	vec4 sm = lvSmooth(uvq);
	vec2 qf = q + vec2(0.0, t * 2.0) + sm.xy;
	// jagged edges: the plates are torn, not cut
	vec2 jq = qf + (vec2(lv_noise(qf * 3.1), lv_noise(qf * 3.1 + 4.4)) - 0.5) * 0.35;
	jq += (lv_noise(qf * 11.0 + 1.0) - 0.5) * 0.07;
	float ps = mix(1.4, 0.5, plateSize);
	// big plates and their seams, some pulled wide apart
	vec3 v1 = lv_vor(jq * ps);
	float e1 = v1.x / ps;
	float wv = lv_noise(jq * 0.9 + 3.0);
	float w1 = (0.02 + 0.14 * wv * wv) * (0.6 + 0.8 * heat) * (0.75 + 0.25 * sin(t * 5.0 + v1.y * 1.7 + v1.z));
	w1 = max(w1, foot * 1.5);
	// the small cracks that open and heal across the plates (none past 25 m)
	float e2 = 1.0;
	float open = 0.0;
	if (dist < 25.0) {
		vec3 v2 = lv_vor(jq * ps * 2.7 + 11.0);
		e2 = v2.x / (ps * 2.7);
		open = smoothstep(0.35, 0.85, lv_noise(v2.yz * 0.23 + vec2(t * 0.8, -t * 0.5))) * (0.2 + 1.2 * cracking);
		open *= 1.0 - smoothstep(8.0, 25.0, dist);
	}
	float w2 = max(0.012 * (0.6 + 0.8 * heat), foot) * open;
	// the breakouts: fresh lava where the crust gives way
	float bo = sm.z;
	float th = 0.72 - 0.2 * breakouts;
	float molten = smoothstep(th, th + 0.02, bo);
	float core = smoothstep(th + 0.02, th + 0.16, bo);
	// the ropes: wrinkles of skin lying along the breakout's front, bowing out as it oozes (only
	// on the breakouts, and too fine to see past 22 m)
	float skin = 0.0;
	if (molten > 0.0 && dist < 22.0) {
		float rph = qf.y * 5.0 + (bo - th) * 14.0 + 0.6 * lv_noise(qf * 2.5) + 0.15 * lv_noise(qf * 12.0);
		float wr = abs(fract(rph) - 0.5) * 2.0;
		skin = smoothstep(0.7, 0.15, wr) * (0.3 + 0.7 * ropes) * (1.0 - 0.7 * core);
		// the skin is torn in places, showing the bright lava through
		skin *= smoothstep(0.25, 0.55, lv_noise(qf * vec2(2.0, 5.0) + 30.0));
		skin *= 1.0 - smoothstep(10.0, 22.0, dist);
	}
	// how hot each part burns
	float seam = smoothstep(w1, w1 * 0.3, e1);
	float seamHot = smoothstep(w1 * 0.9, 0.0, e1);
	float crack = smoothstep(w2, w2 * 0.2, e2) * open;
	float tSeam = seam * (0.45 + 0.4 * seamHot * smoothstep(0.02, 0.1, w1)) * (1.0 - 0.35 * smoothstep(10.0, 40.0, dist));
	float tMol = molten * (0.55 + 0.18 * core + 0.07 * core * core) * (1.0 - skin * 0.55);
	float T = max(max(tSeam, crack * 0.5), tMol);
	vec3 hot3 = lv_hot(0.3);
	vec3 c = lv_hot(T);
	// the crust (hidden where the rock glows hot enough): near-black glassy basalt, lumpy
	if (T < 0.2) {
		float bump = lv_noise(qf * 4.0) * 0.7 + lv_noise(qf * 11.0) * 0.3;
		vec3 crust = vec3(0.018, 0.017, 0.024) * (0.5 + bump);
		// dull red heat glowing through where the crust is thin
		float thin = smoothstep(0.55, 0.85, lv_noise(qf * 1.4 + 20.0));
		crust += lv_hot(0.2) * thin * 0.2 * (0.4 + heat);
		// its glassy top mirrors the glowing fume and a little cold sky, broken by the lumps
		float gl = pow(clamp(lv_noise(qf * 2.5 + 9.0) * 1.3 - 0.2 + 0.3 * bump, 0.0, 1.0), 2.5);
		crust += (skyCol * 0.5 + vec3(0.1, 0.12, 0.22)) * gl * sheenAmt * 0.7;
		// the plate edges lifted and lit by the seam below them
		float halo = exp(-max(e1 - w1, 0.0) / (0.025 + 0.06 * w1 / 0.1));
		crust += lv_hot(0.45) * halo * 0.45 * (0.5 + heat);
		crust += hot3 * exp(-max(e2 - w2, 0.0) / 0.03) * open * 0.2;
		// a dark rim round each breakout, then warm crust beyond it
		crust += hot3 * smoothstep(th - 0.12, th - 0.01, bo) * 0.25;
		c = mix(crust, c, smoothstep(0.0, 0.2, T));
	}
	// skin on the breakout: darkened, still glowing red underneath
	c = mix(c, lv_hot(0.25) * 0.6, molten * skin * 0.5);
	return vec4(c, T);
}

void lv_cam(vec2 uv, out vec3 ro, out vec3 rd)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	p.y = -p.y;
	ro = vec3(0.0, 1.8 + 2.4 * camHeight, 0.0);
	vec3 ta = vec3(0.0, 0.0, ro.y / 0.27);
	vec3 fw = normalize(ta - ro);
	vec3 rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
	vec3 up = cross(fw, rt);
	rd = normalize(fw * 1.4 + rt * p.x + up * p.y);
}

vec3 lv_dec(vec3 c)
{
	c = min(c, vec3(0.996));
	return c / (1.0 - c);
}

// the smooth parts of the field, a quarter size: xy = the slow warp of the flow, z = the
// breakout field (sampled smoothly, then cut sharp per pixel)
// @state lvSmooth 0.25
// @step lv_smoothStep -> lvSmooth
vec4 lv_smoothStep(vec2 uv)
{
	vec3 ro = vec3(0.0, 0.0, 0.0);
	vec3 rd = vec3(0.0, 0.0, 0.0);
	lv_cam(uv, ro, rd);
	// at and above the horizon, hold the horizon's values
	float d = -ro.y / min(rd.y, -0.004);
	vec2 q = (ro + rd * d).xz;
	float t = lv_time();
	vec2 qf = q + vec2(0.0, t * 2.0);
	vec2 wq = qf * 0.3;
	vec2 wo = vec2(lv_noise(wq + vec2(t * 0.3, 0.0)), lv_noise(wq + vec2(5.2, -t * 0.3))) * 1.2 - 0.6;
	qf += wo;
	vec2 bq = qf * 0.3 + vec2(3.0, t * 0.2);
	float bo = lv_noise(bq) * 0.62 + lv_noise(bq * 2.3 + 3.7) * 0.3 + 0.08 * lv_noise(qf * 2.0);
	// and the heat shimmer's sideways wobble (screen space)
	vec2 sp = uv * vec2(18.0, 10.0) + vec2(0.0, iTime * 2.5);
	return vec4(wo, bo, lv_noise(sp) - 0.5);
}

// the glow of the hot lava, a quarter size, gathered from last frame's picture
// @state lvBloom 0.25
// @step lv_bloomStep -> lvBloom
vec4 lv_bloomStep(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	vec3 bl = vec3(0.0, 0.0, 0.0);
	for (int i = 0; i < 8; i++) {
		float an = float(i) * 0.785 + 0.4;
		vec2 o = vec2(cos(an), sin(an)) * px * (10.0 + 8.0 * (float(i) - 2.0 * floor(float(i) * 0.5)));
		bl += max(lv_dec(gen(uv + o).rgb) - vec3(0.6), vec3(0.0));
	}
	// and the heat shimmer's upward wobble
	vec2 sp = uv * vec2(18.0, 10.0) + vec2(0.0, iTime * 2.5);
	return vec4(bl * 0.06, lv_noise(sp + 7.7) - 0.5);
}

// the night above: glowing fume low over the field, deep blue night higher up, a few stars
vec3 lv_sky(vec3 rd)
{
	vec3 glow = lv_hot(0.45) * 0.5 * (0.4 + 1.2 * fume);
	vec3 night = hsv2rgb(vec3(fract(0.68 + (lavaPalette - 0.5) * 0.1), 0.8, 0.12));
	float y = max(rd.y, 0.0);
	vec3 mid = hsv2rgb(vec3(fract(0.95 + (lavaPalette - 0.5) * 0.1 + iHuePhase), 0.85, 0.35)) * (0.5 + fume);
	vec3 c = mix(glow, mid, smoothstep(0.0, 0.04, y));
	c = mix(c, night, smoothstep(0.03, 0.11, y));
	// smoke drifting through the glow
	float sm = lv_noise(vec2(rd.x * 6.0 - iTime * 0.05, y * 14.0));
	c *= 0.75 + 0.5 * sm;
	vec2 sc = floor(vec2(rd.x, rd.y) * 260.0);
	float st = step(0.996, lv_hash(sc)) * smoothstep(0.08, 0.2, y);
	return c + vec3(0.8, 0.85, 1.0) * st * 0.7;
}

vec4 generate(vec2 uv)
{
	vec3 ro = vec3(0.0, 0.0, 0.0);
	vec3 rd = vec3(0.0, 0.0, 0.0);
	lv_cam(uv, ro, rd);
	vec3 c = vec3(0.0, 0.0, 0.0);
	vec3 haze = lv_hot(0.45) * 0.5 * (0.4 + 1.2 * fume);
	if (rd.y < -0.004) {
		float d = -ro.y / rd.y;
		vec3 P = ro + rd * d;
		vec4 f = lv_field(P.xz, d, haze * 0.5, uv);
		c = f.rgb;
		vec4 inp = input(uv);
		c = mix(c, inp.rgb * lv_hot(0.8) * 1.5, inputMix * inp.a * smoothstep(0.3, 0.7, f.w));
		// far off the field melts into glowing fume
		float fz = 1.0 - exp(-max(d - 9.0, 0.0) * 0.03 * (0.4 + fume));
		c = mix(c, haze, fz);
	} else {
		c = lv_sky(rd);
	}
	// stored compressed (8-bit), decoded in Output
	c = c / (1.0 + c);
	return vec4(c, 1.0);
}

// the embers: rising on the hot air, flickering out; new ones spit from the hottest lava
vec4 feedback(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	float t = iTime;
	float a = lv_noise(uv * vec2(6.0, 4.0) + vec2(0.0, t * 0.6)) * 6.283;
	vec2 mv = vec2(cos(a) * 0.6, 1.6) * px * f60;
	vec3 c = prev(p + mv).rgb * pow(decay * 0.985, f60);
	// new sparks: a few pixels over bright lava light up for a moment
	vec2 cell = floor(uv * iResolution / 2.0);
	float h = lv_hash(cell + fract(float(iFrame) * 0.618) * 731.0);
	vec3 g = lv_dec(gen(uv).rgb);
	float hot = smoothstep(0.45, 1.0, luma(g));
	float spawn = step(1.0 - 0.0012 * (0.2 + 1.6 * embers) * f60, h) * hot;
	c += spawn * vec3(1.0, 0.6, 0.2) * 3.0;
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift * 0.1);
	return vec4(min(c, vec3(4.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	float t = iTime;
	// heat shimmer: the air wobbles, more over the hot ground near the camera
	vec2 sh = vec2(lvSmooth(uv).w, lvBloom(uv).a);
	uv += sh * px * (1.0 + 6.0 * shimmer) * smoothstep(0.1, 0.9, uv.y);
	vec3 c = lv_dec(gen(uv).rgb);
	// glow: the hot lava blooms into the air around it
	c += lvBloom(uv).rgb;
	c += prev(uv).rgb;
	c = c * (2.51 * c + 0.03) / (c * (2.43 * c + 0.59) + 0.14);
	vec2 q = uv - 0.5;
	c *= 1.0 - 0.45 * dot(q, q);
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(clamp(c, 0.0, 1.0), 1.0);
}
