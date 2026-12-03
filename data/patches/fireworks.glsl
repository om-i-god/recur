// Fireworks: a night-sky display. Rockets climb from below on a sparkling fuse, then burst into
// shells of glowing sparks: round peonies, perfect rings and two-colour shells, each in its own
// vivid colour with white-hot cores. The sparks fly out, slow in the air and fall under gravity,
// twinkling as they burn out, and every one draws a glowing trail behind it that sinks slowly
// like smoke. The sky is a rich twilight gradient, violet overhead to a hot magenta glow low down,
// and the trails of the last few shells hang in it as coloured haze.
// The feedback buffer holds the burning trails (sparks only; the sky is added in the output).
// Core controls: Zoom / Rotate drift the trails (scaled by Trail Drift), Decay (with Trail
// Length) sets how long a trail glows, Hue Shift turns the trails' colour as they fade,
// Saturation / Brightness grade the result, Input Mix puts the input in the sky behind the show.
// Macros: 1 burst rate, 2 burst size, 3 gravity, 4 sparks per shell, 5 palette, 6 trail length,
// 7 twinkle, 8 sky glow.

// @group Show
uniform float burstRate = 0.5; // @range 0 1 @macro 1 @label "Burst Rate"
uniform float burstSize = 0.5; // @range 0 1 @macro 2 @label "Burst Size"
uniform float gravity = 0.5; // @range 0 1 @macro 3 @label "Gravity"
uniform float sparks = 26.0; // @range 12 40 @macro 4 @label "Sparks per Shell"
uniform float fwPalette = 0.5; // @range 0 1 @macro 5 @label "Palette"
uniform float trailLength = 0.5; // @range 0 1 @macro 6 @label "Trail Length"
uniform float twinkle = 0.5; // @range 0 1 @macro 7 @label "Twinkle"
uniform float skyGlow = 0.5; // @range 0 1 @macro 8 @label "Sky Glow"
// @group Shells
uniform float sparkSize = 1.25; // @range 0.5 2 @step 0.05 @label "Spark Size"
uniform float ringShells = 0.3; // @range 0 1 @step 0.05 @label "Ring Shells"
uniform float twoTone = 0.35; // @range 0 1 @step 0.05 @label "Two-Colour Shells"
uniform float hueSpread = 1.0; // @range 0 1 @step 0.05 @label "Shell Hue Spread"
uniform float rockets = 1.0; // @range 0 1 @step 0.05 @label "Rocket Fuses"
// @group Trails
uniform float sink = 0.5; // @range 0 1 @step 0.05 @label "Smoke Sink"
uniform float trailDrift = 0.3; // @range 0 1 @step 0.05 @label "Trail Drift (Zoom / Rotate Strength)"
uniform float skyHue = 0.75; // @range 0 1 @step 0.01 @label "Sky Hue"

float fw_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// distance from p to the segment a-b
float fw_seg(vec2 p, vec2 a, vec2 b)
{
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0);
	return length(pa - ba * h);
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = uv * vec2(asp, 1.0);
	float px = 1.0 / iResolution.y;
	float g = mix(0.05, 0.7, gravity);
	float life = 2.1;
	float rise = 0.8;
	float period = mix(5.0, 1.4, burstRate) * 7.0 / 6.0;
	vec3 col = vec3(0.0);
	float n = floor(sparks + 0.5);
	for (int i = 0; i < 7; i++) {
		float fi = float(i);
		float tt = iTime / period + fi / 7.0 + 0.61;
		float cyc = floor(tt);
		float t = fract(tt) * period;
		vec2 sd = vec2(cyc * 3.17 + fi * 11.3, fi * 5.9 + 1.7);
		// burst point in the upper two thirds, launch point below it
		vec2 o = vec2((0.12 + 0.76 * fw_hash(sd)) * asp, 0.16 + 0.38 * fw_hash(sd + 1.3));
		float hue = fwPalette + hueSpread * fw_hash(sd + 4.4) + 0.1;
		if (t < rise) {
			// the rocket: a hot point climbing on a sparkling fuse
			vec2 launch = vec2(o.x + (fw_hash(sd + 2.9) - 0.5) * 0.3, 1.05);
			float u = t / rise;
			float e = 1.0 - (1.0 - u) * (1.0 - u);
			float e0 = 1.0 - (1.0 - max(u - 0.12, 0.0)) * (1.0 - max(u - 0.12, 0.0));
			vec2 rp = mix(launch, o, e);
			vec2 rq = mix(launch, o, e0);
			float d = fw_seg(p, rp, rq);
			float fl = 0.6 + 0.4 * fw_hash(vec2(floor(iTime * 30.0), fi));
			col += vec3(1.0, 0.75, 0.4) * exp(-d * d / (4.0 * px * px)) * rockets * fl * 1.2;
			continue;
		}
		float a = t - rise;
		if (a > life)
			continue;
		float fade = 1.0 - smoothstep(life * 0.45, life, a);
		float flash = exp(-a * 14.0);
		// the burst flash: only where it still shows (exp(-40 d) * flash * 1.2 above ~1/600)
		float dO = length(p - o);
		if (dO * 40.0 < log(flash * 720.0))
			col += mix(hsv2rgb(vec3(fract(hue), 0.85, 1.0)), vec3(1.0, 1.0, 1.0), 0.6) * exp(-dO * 40.0) * flash * 1.2;
		float w = px * 1.6 * sparkSize * (1.0 + 0.5 * exp(-a * 3.0));
		// every spark of a shell shares the same drag and fall, so work them out once per shell
		float kd = 1.1;
		// each spark draws the stretch it covered since the last frame, so trails never break up
		float a0 = max(a - max(iDelta * 1.2, 0.02), 0.0);
		float e1 = (1.0 - exp(-kd * a)) / kd;
		float e0 = (1.0 - exp(-kd * a0)) / kd;
		vec2 f1 = o + vec2(0.0, g * (a - e1) / kd);
		vec2 f0 = o + vec2(0.0, g * (a0 - e0) / kd);
		float late = twinkle * smoothstep(0.6, 1.4, a);
		float hot = 0.8 * exp(-a * 1.5);
		float reach2 = w * 6.0;
		float spd = mix(0.18, 0.5, burstSize) * (0.75 + 0.5 * fw_hash(sd + 6.1));
		// every spark sits within spd * e1 of the shell's falling centre: skip shells far away
		if (length(p - f1) > spd * e1 + length(f1 - f0) + spd * (e1 - e0) + reach2 + 0.02)
			continue;
		// the shell's colours and kind, only for pixels it can reach
		vec3 c1 = hsv2rgb(vec3(fract(hue), 0.85, 1.0));
		vec3 c2 = hsv2rgb(vec3(fract(hue + 0.45), 0.85, 1.0));
		bool two = fw_hash(sd + 7.7) < twoTone;
		bool ring = fw_hash(sd + 8.8) < ringShells;
		// the sparks fan out evenly: step a unit vector round the shell instead of a sin / cos each
		float stepA = 6.28318 / n;
		float ca = cos(stepA);
		float sa = sin(stepA);
		float a0r = fw_hash(sd + 9.9) * 6.28318;
		// spark j flies along the ray at angle a0r + (j + 1) * stepA from the falling centre f1, and its
		// trail strays from that ray by at most |f1 - f0|: a pixel more than `marg` off a ray can't see
		// that spark, so only the few sparks whose rays pass within marg of this pixel are visited
		vec2 rp = p - f1;
		float rr = length(rp);
		float marg = reach2 + length(f1 - f0) + 0.002;
		float jfirst = 0.0;
		float cnt = n;
		if (rr > marg * 1.05) {
			float win = asin(marg / rr) / stepA;
			float jc = (atan(rp.y, rp.x) - a0r) / stepA - 1.0;
			float lo = ceil(jc - win);
			float c2 = floor(jc + win) - lo + 1.0;
			if (c2 < n) {
				jfirst = lo;
				cnt = c2;
			}
		}
		// dirv starts one step before the first visited spark (the loop steps it before use)
		float as = a0r + jfirst * stepA;
		vec2 dirv = vec2(cos(as), sin(as));
		for (int m = 0; m < 40; m++) {
			float fm = float(m);
			if (fm >= cnt)
				break;
			float fj = rc_mod(jfirst + fm, n);
			dirv = vec2(ca * dirv.x - sa * dirv.y, sa * dirv.x + ca * dirv.y);
			float h1 = fw_hash(sd + vec2(fj * 1.31, fj * 0.77));
			float sp = ring ? spd : spd * (0.45 + 0.55 * sqrt(h1));
			vec2 v = dirv * sp;
			vec2 q1 = f1 + v * e1;
			vec2 q0 = f0 + v * e0;
			vec2 pa = p - q1;
			vec2 ba = q0 - q1;
			float hh = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0);
			vec2 dv = pa - ba * hh;
			float d2 = dot(dv, dv);
			if (d2 > reach2 * reach2)
				continue;
			float d = sqrt(d2);
			// twinkle: late in life the sparks flicker on and off
			float tw = late > 0.0 ? mix(1.0, step(0.45, fw_hash(vec2(floor(iTime * 24.0) + fj, fi + cyc))), late) : 1.0;
			vec3 sc = (two && rc_mod(fj, 2.0) > 0.5) ? c2 : c1;
			float core = exp(-d2 / (w * w));
			float halo = exp(-d / (w * 2.5)) * 0.35;
			col += (sc * (core * 1.6 + halo) + vec3(1.0, 0.95, 0.85) * core * hot) * fade * tw;
		}
	}
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	// trails sink slowly and drift with Zoom / Rotate
	vec2 p = rot(uv - 0.5, rotate * trailDrift) / mix(1.0, zoom, trailDrift) + 0.5;
	p -= vec2(0.0, sink * 0.35) * px * f60;
	vec3 c = prev(p).rgb;
	// soften so trails turn to haze as they age
	vec2 o = px * 1.2;
	vec3 bl = (prev(p + vec2(o.x, 0.0)).rgb + prev(p - vec2(o.x, 0.0)).rgb + prev(p + vec2(0.0, o.y)).rgb + prev(p - vec2(0.0, o.y)).rgb) * 0.25;
	c = mix(c, bl, 0.25);
	c *= pow(decay, mix(2.2, 0.45, trailLength));
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	c += gen(uv).rgb;
	return vec4(min(c, vec3(8.0, 8.0, 8.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// twilight sky: deep violet overhead to a hot glow low down
	float hz = uv.y;
	vec3 top = hsv2rgb(vec3(fract(skyHue + iHuePhase * 0.3), 0.8, 0.36 + 0.16 * skyGlow));
	vec3 low = hsv2rgb(vec3(fract(skyHue + 0.15 + iHuePhase * 0.3), 0.8, 0.48 + 0.4 * skyGlow));
	vec3 sky = mix(top, low, smoothstep(0.1, 1.0, hz));
	// faint stars overhead
	vec2 sp = floor(uv * iResolution / 3.0);
	float st = step(0.997, fw_hash(sp)) * (0.5 + 0.5 * sin(iTime * 3.0 + fw_hash(sp + 1.0) * 30.0)) * (1.0 - hz);
	sky += vec3(0.8, 0.85, 1.0) * st * 0.6;
	vec4 inp = input(uv);
	sky = mix(sky, inp.rgb, inputMix * inp.a);
	// the sparks light the sky around them
	c = sky * (1.0 + 0.6 * luma(c)) + c * 1.2;
	c = c / (1.0 + c * 0.18);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
