// Supernova: a supernova remnant hanging in space. A great glowing shell of gas, brightest along
// its limb where you look through the most of it, is laced with a fine web of wispy filaments:
// blue-green oxygen glow inside, warming through gold to red hydrogen filaments at the rim, with
// ragged fingers reaching out into a faint red outer halo. At the centre a white-hot core pulses.
// Every few seconds the core flares and a shock wave rolls outward through the shell: a faint
// rippling front that bends the light behind it and sets every filament it passes blazing, the
// glow cooling slowly behind it. The filaments drift and evolve, the shell breathes.
// Core controls: Zoom pulls a soft glow outward from the core above its resting 1.01 (an expanding
// bloom behind each shock), Rotate turns the remnant slowly, Decay sets how long that glow lasts,
// Hue Shift turns the palette over time, Input Mix shows the input in the space behind the remnant.
// The shock clock, evolution and turn are integrated in a 1x1 state, so moving their knobs never jumps;
// the soft broad fields (warps, clumps, halo, background, ragged outlines) come from low-res states.
// Macros: 1 shock rate, 2 shock strength, 3 filament detail, 4 palette, 5 shell size,
// 6 core pulse, 7 outer halo, 8 evolution (how fast the filaments churn).

// @state snClock 1x1 full
// @state snSoft 0.5
// @state snBack 0.25
// @step snTick -> snClock
// @step snSoftStep -> snSoft
// @step snBackStep -> snBack

// @group Remnant
uniform float shockRate = 0.5; // @range 0 1 @macro 1 @label "Shock Rate"
uniform float shockStrength = 0.5; // @range 0 1 @macro 2 @label "Shock Strength"
uniform float filaments = 0.5; // @range 0 1 @macro 3 @label "Filament Detail"
uniform float snPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float shellSize = 0.5; // @range 0 1 @macro 5 @label "Shell Size"
uniform float corePulse = 0.5; // @range 0 1 @macro 6 @label "Core Pulse"
uniform float halo = 0.5; // @range 0 1 @macro 7 @label "Outer Halo"
uniform float evolve = 0.5; // @range 0 1 @macro 8 @label "Evolution"
// @group Space
uniform float stars = 0.5; // @range 0 1 @step 0.05 @label "Stars"
uniform float exposure = 1.0; // @range 0.4 2 @step 0.05 @label "Exposure"
uniform float afterglow = 0.35; // @range 0 1 @step 0.05 @label "Afterglow"

float sn_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// ridged fbm: bright thin ridges where the noise crosses its middle (the filament web)
float sn_ridge(vec2 p)
{
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		float n = 1.0 - abs(2.0 * noise(p) - 1.0);
		s += a * n * n;
		p = vec2(1.7 * p.x - 1.1 * p.y, 1.1 * p.x + 1.7 * p.y) + vec2(2.3, 7.1);
		a *= 0.5;
	}
	return s / 0.875;
}

float sn_fbm(vec2 p)
{
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		s += a * noise(p);
		p = vec2(1.6 * p.x - 1.2 * p.y, 1.2 * p.x + 1.6 * p.y) + vec2(3.1, 1.7);
		a *= 0.5;
	}
	return s / 0.875;
}

vec3 sn_hue(float h, float sat, float val)
{
	return hsv2rgb(vec3(fract(h + (snPalette - 0.5) * 0.6 + iHuePhase), sat, val));
}

// the clock, integrated so changing a rate never jumps: x = shock cycles, y = evolution time,
// z = turn angle
vec4 snTick(vec2 uv)
{
	vec4 v = snClock(uv);
	float period = mix(7.0, 2.2, shockRate);
	return vec4(v.x + iDelta / period, v.y + iDelta * (0.01 + 0.06 * evolve), fract((v.z + iDelta * rotate * 2.0) / 6.2832) * 6.2832, 1.0);
}

// the remnant's screen position (turned by Rotate)
vec2 sn_p(vec2 uv)
{
	return rot((uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0), snClock(vec2(0.5, 0.5)).z);
}

// soft, broad fields at half resolution: the web's warp (xy), the shell's clumps, the halo's wisps
vec4 snSoftStep(vec2 uv)
{
	vec2 q = sn_p(uv);
	float te = snClock(vec2(0.5, 0.5)).y;
	return vec4(sn_fbm(q * 3.0 + te), sn_fbm(q * 3.0 - te + 9.0), sn_fbm(q * 4.5 + te * 1.5), sn_fbm(q * 2.2 + 20.0 + te * 0.5));
}

// softer still, at quarter resolution: the background's nebulosity and dust, and the shell's and
// the shocks' ragged outlines (they vary only with direction)
vec4 snBackStep(vec2 uv)
{
	vec2 p = sn_p(uv);
	float te = snClock(vec2(0.5, 0.5)).y;
	vec2 dir = p / max(length(p), 0.0001);
	vec4 soft = snSoft(uv);
	vec4 back = snBack(uv);
	float wob = back.z;
	float rr = 0.2 * (noise(dir * 2.5 + te * 3.0) - 0.5) + 0.08 * (noise(dir * 7.0 - te * 5.0) - 0.5);
	return vec4(sn_fbm(p * 1.4 + 3.0 + te * 0.2), noise(p * 2.3 - 7.0), wob, rr);
}

vec4 generate(vec2 uv)
{
	float t = iTime;
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	vec4 clk = snClock(vec2(0.5, 0.5));
	p = rot(p, clk.z);
	float te = clk.y;
	float R0 = 0.33 + 0.16 * shellSize;
	R0 *= 1.0 + 0.015 * sin(t * 0.4);
	// the shocks: two in flight, half a period apart, each launched by a flare of the core
	float r = length(p);
	vec2 dir = p / max(r, 0.0001);
	vec4 soft = snSoft(uv);
	vec4 back = snBack(uv);
	float wob = back.z;
	float light = 0.0;
	float front = 0.0;
	float bend = 0.0;
	float flare = 0.0;
	for (int k = 0; k < 2; k++) {
		float w = fract(clk.x + float(k) * 0.5);
		float fid = floor(clk.x + float(k) * 0.5);
		float rf = R0 * 1.7 * (1.0 - (1.0 - w) * (1.0 - w)) * (1.0 + 0.16 * wob);
		float d = rf - r;
		float life = smoothstep(1.0, 0.55, w) * (0.75 + 0.5 * sn_hash(vec2(fid, float(k))));
		light += life * (d > 0.0 ? exp(-d * 16.0) + 0.15 * exp(-d * 4.0) : exp(d * 70.0));
		front += life * (d > 0.0 ? exp(-d * 28.0) : exp(d * 160.0));
		bend += life * d * exp(-d * d * 2500.0);
		flare += exp(-w * 14.0) * life;
	}
	float ss = 0.3 + 1.4 * shockStrength;
	light *= ss;
	front *= ss;
	// the front bends the light behind it: everything below is sampled through the ripple
	vec2 q = p - dir * bend * 0.35 * ss;
	r = length(q);
	dir = q / max(r, 0.0001);
	// the shell's radius wanders with direction, so it is ragged, not a circle
	float Rr = R0 * (1.0 + back.w);
	float r1 = Rr * 0.62;
	// limb brightening: the length of the line of sight through a thick spherical shell
	float col = sqrt(max(Rr * Rr - r * r, 0.0)) - sqrt(max(r1 * r1 - r * r, 0.0));
	col /= sqrt(Rr * Rr - r1 * r1);
	float x = r / Rr;
	// the filament web: near the limb the shell is seen edge-on, so its threads run around it;
	// the radius is squeezed there before the noise is laid down
	float squeeze = 2.2 * smoothstep(0.35, 0.95, x);
	vec2 v = dir * (r + squeeze * (r - Rr * 0.9));
	vec2 wq = v * 8.0 + (soft.xy - 0.5) * 3.0;
	float detail = 0.6 + 0.8 * filaments;
	float web = 0.5;
	float fil = 0.0;
	// the web is only seen in and just round the shell, or where a shock front lights the halo
	if ((x > 0.25 && x < 1.4) || (front > 0.02 && x < 2.0)) {
		web = sn_ridge(wq * detail + te * 2.0);
		float fine = 1.0 - abs(2.0 * noise(wq * detail * 2.3 - te * 3.0 + 17.0) - 1.0);
		float sharp = mix(7.0, 16.0, filaments);
		// threads come and go along their length
		float brk = smoothstep(0.25, 0.7, noise(wq * 0.9 + 31.0));
		fil = (pow(web, sharp) * 1.8 + pow(fine, sharp * 1.3) * (0.3 + web) * 1.3) * (0.25 + 0.75 * brk);
		fil += pow(web, 3.0) * 0.12;
	}
	// fingers: ragged filaments reaching past the rim
	float fing = smoothstep(1.3, 0.98, x - 0.25 * (web - 0.5)) * smoothstep(0.85, 1.0, x);
	// colour by radius: oxygen blue-green inside, gold, then red hydrogen at the rim
	vec3 inner = sn_hue(0.47, 0.8, 1.0);
	vec3 midc = sn_hue(0.12, 0.85, 1.0);
	vec3 outer = sn_hue(0.98, 0.9, 1.0);
	float xc = x + 0.35 * (noise(q * 3.5 - te) - 0.5);
	vec3 gasc = mix(inner, midc, smoothstep(0.4, 0.8, xc));
	gasc = mix(gasc, outer, smoothstep(0.7, 0.95, xc + 0.2 * (web - 0.5)));
	float clump = 0.25 + 1.3 * pow(soft.z, 1.5);
	vec3 c = vec3(0.0);
	// the diffuse shell glow and the bright filaments in it
	c += gasc * col * clump * 0.45;
	c += mix(gasc, outer, 0.6) * fil * (col * 0.8 + fing * 0.7) * smoothstep(0.3, 0.75, x);
	// the shock lights what it passes
	c += mix(gasc, vec3(1.0, 0.95, 0.85), 0.4) * light * (fil * (col + fing) * 2.4 + col * clump * 0.35) * smoothstep(0.3, 0.75, x);
	// a faint blue-white rippling front
	// the shocked gas just behind the front: a textured blue-white sheet, seen where there is gas
	float gasAmt = col * smoothstep(0.25, 0.7, x) + fing + 0.35 * smoothstep(2.0, 1.0, x) * halo;
	c += sn_hue(0.58, 0.35, 1.0) * front * 0.5 * gasAmt * (0.35 + 0.9 * web);
	// interior: a soft bluish synchrotron haze
	c += sn_hue(0.6, 0.7, 1.0) * smoothstep(0.75, 0.0, x) * (0.12 + 0.12 * noise(q * 7.0 - te * 2.0));
	// outer halo: faint red wisps far beyond the shell
	float hr = soft.w;
	c += outer * halo * 0.55 * smoothstep(2.6, 1.0, x) * smoothstep(0.7, 1.2, x) * hr * hr * hr * (0.8 + 1.6 * light);
	// the core: a white-hot point that pulses, flaring as each shock is launched
	float pulse = 0.55 + 0.45 * pow(0.5 + 0.5 * sin(t * 6.2832 * 1.3), 6.0);
	float rc = length(p);
	float coreB = (0.6 + 0.8 * corePulse * pulse + flare * 2.0 * ss);
	vec3 coreC = vec3(0.85, 0.93, 1.0);
	c += coreC * coreB * (exp(-rc * 90.0) * 1.6 + exp(-rc * 22.0) * 0.35);
	vec2 ad = abs(p);
	c += coreC * coreB * (exp(-ad.x * 900.0 - ad.y * 16.0) + exp(-ad.y * 900.0 - ad.x * 16.0)) * 0.25;
	// space behind: drifting coloured nebulosity with dark dust, faint and bright stars
	float bgn = back.x;
	float bgd = back.y;
	vec3 bg = mix(sn_hue(0.7, 0.85, 1.0), sn_hue(0.88, 0.8, 1.0), smoothstep(0.35, 0.65, noise(p * 0.9 + 11.0)));
	bg *= (0.05 + 0.32 * bgn * bgn) * (1.0 - 0.7 * smoothstep(0.45, 0.7, bgd));
	vec4 inp = input(uv);
	bg = mix(bg, inp.rgb * 0.7, inputMix * inp.a);
	vec2 sc = floor((q + 0.5) * iResolution.y / 2.0);
	float sh = sn_hash(sc);
	bg += vec3(0.9, 0.93, 1.0) * step(1.0 - 0.005 * stars, sh) * (0.25 + 0.25 * sin(t * 2.0 + sh * 300.0)) * (0.3 + 1.5 * fract(sh * 77.0));
	vec2 bq = (q + 3.0) * 11.0;
	vec2 bc = floor(bq);
	float bh = sn_hash(bc + 5.0);
	vec2 bd = (bq - bc - 0.3 - 0.4 * vec2(bh, sn_hash(bc + 9.0))) / 11.0;
	float bon = step(1.0 - 0.25 * stars, sn_hash(bc + 2.0));
	vec2 bad = abs(bd);
	vec3 bcol = mix(vec3(0.7, 0.82, 1.0), vec3(1.0, 0.85, 0.7), bh);
	bg += bcol * bon * (exp(-dot(bd, bd) * 300000.0) * 1.5 + exp(-dot(bd, bd) * 15000.0) * 0.15 + (exp(-bad.x * 2500.0 - bad.y * 160.0) + exp(-bad.y * 2500.0 - bad.x * 160.0)) * 0.6 * step(0.6, bh));
	c += bg;
	c = vec3(1.0) - exp(-c * exposure * 1.5);
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = (uv - 0.5) / pow(zoom, 1.5) + 0.5;
	vec3 tr = prev(p).rgb;
	if (hueShift != 0.0)
		tr = hue_rotate(tr, hueShift * 0.2);
	vec3 g = gen(uv).rgb;
	float keep = pow(afterglow * 0.8 * clamp((decay - 0.8) / 0.2, 0.0, 1.0), f60);
	return vec4(mix(g, max(g, tr), keep), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	vec2 d = uv - 0.5;
	c *= 1.0 - 0.3 * dot(d, d);
	float l = luma(c);
	c = mix(vec3(l), c, saturation * 1.1) * brightness;
	return vec4(c, 1.0);
}
