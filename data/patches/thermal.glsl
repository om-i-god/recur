// Thermal: the picture seen through a thermal camera. Brightness becomes heat and heat becomes
// the camera's false colour (an ironbow ramp by default: indigo through magenta, red and orange
// to yellow-white), with a little sensor shimmer and the camera's overlay: a spot-meter crosshair,
// corner brackets and a colour scale down the right edge. Heat behaves like heat: hot areas
// bloom outward in a soft halo, warm air rises off them, and anything that moves leaves a warm
// residue behind that slowly cools, held in the feedback buffer.
// With an input selected the input is what the camera sees: Input Feed (1 by default) puts it
// in fully, by its own alpha. Input Mix lays the clean input back over the thermal image on a
// square-law curve, so halfway still reads as thermal. Hot air shimmers: the scene is seen
// bent through the warm air rising off it, so even a still picture wavers. With no
// input the camera watches its own scene: warm figures walking past a cold window, a glowing
// radiator and a steaming mug.
// Core controls: Zoom / Rotate pull and turn the rising heat, Decay sets how long a residue
// stays warm, Hue Shift turns the false-colour ramp, Saturation and Brightness grade it.
// Macros: 1 gain (contrast), 2 level (what counts as hot), 3 heat bloom, 4 palette
// (arctic > ironbow > rainbow), 5 residue (how slowly heat cools), 6 rising heat, 7 overlay,
// 8 sensor noise.

// @group Camera
uniform float gain = 1.6; // @range 0.7 2.5 @macro 1 @label "Gain (Contrast)"
uniform float level = 0.5; // @range 0.2 0.8 @macro 2 @label "Level"
uniform float bloom = 0.5; // @range 0 1 @macro 3 @label "Heat Bloom"
uniform float thermalPalette = 0.5; // @range 0 1 @macro 4 @label "Palette (Arctic > Ironbow > Rainbow)"
uniform float residue = 0.5; // @range 0 1 @macro 5 @label "Residue"
uniform float rise = 0.5; // @range 0 1 @macro 6 @label "Rising Heat"
uniform float overlay = 0.5; // @range 0 1 @macro 7 @label "Overlay"
uniform float sensorNoise = 0.5; // @range 0 1 @macro 8 @label "Sensor Noise"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float sceneSpeed = 0.5; // @range 0 1 @step 0.05 @label "Scene Speed (no input)"
uniform float invert = 0.0; // @range 0 1 @step 1 @toggle @label "Dark Is Hot"
// @group Display
uniform float bloomRadius = 0.5; // @range 0 1 @step 0.05 @label "Bloom Radius"
uniform float bands = 0.0; // @range 0 24 @step 1 @int @label "Isotherm Bands (0 = smooth)"

float th_cap(vec2 p, vec2 a, vec2 b, float r)
{
	vec2 pa = p - a;
	vec2 ba = b - a;
	float k = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * k) - r;
}

// no input: a room in heat. Brightness here is temperature.
vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 p = vec2((uv.x - 0.5) * asp, 1.0 - uv.y);
	float t = iTime * (0.2 + 1.2 * sceneSpeed);
	// the room: walls warmer near the floor, a cold window, a hot radiator below it
	float h = 0.32 + 0.08 * (1.0 - p.y) + 0.05 * noise(p * 4.0);
	vec2 wq = abs(p - vec2(-0.35 * asp, 0.62)) - vec2(0.22, 0.2);
	float win = step(max(wq.x, wq.y), 0.0);
	h = mix(h, 0.08 + 0.05 * noise(p * 9.0 + t * 0.1), win);
	float frame = step(max(wq.x, wq.y), 0.015) * (1.0 - win);
	h = mix(h, 0.2, frame);
	vec2 rq = abs(p - vec2(-0.35 * asp, 0.2)) - vec2(0.24, 0.07);
	float rad = step(max(rq.x, rq.y), 0.0) * (0.75 + 0.15 * step(0.5, fract((p.x + 0.35 * asp) * 18.0)));
	h = max(h, rad);
	// a steaming mug on a table at the right
	vec2 mq = abs(p - vec2(0.38 * asp, 0.3)) - vec2(0.045, 0.055);
	float mug = step(max(mq.x, mq.y), 0.0);
	h = mix(h, 0.95, mug);
	h = mix(h, 0.38, step(abs(p.y - 0.235), 0.012) * step(abs(p.x - 0.38 * asp), 0.25));
	vec2 sq = p - vec2(0.38 * asp, 0.36);
	// steam: wisps curling up off the mug, cooling as they rise
	float sx = sq.x + 0.04 * sin(sq.y * 14.0 - t * 2.3) * sq.y * 4.0;
	float steam = noise(vec2(sx * 26.0, sq.y * 9.0 - t * 1.8)) * 0.6 + noise(vec2(sx * 60.0, sq.y * 20.0 - t * 3.0)) * 0.4;
	float plume = smoothstep(0.45, 0.8, steam) * exp(-abs(sx) * 14.0 / (0.25 + sq.y * 4.0)) * smoothstep(0.0, 0.02, sq.y) * smoothstep(0.45, 0.0, sq.y);
	h = mix(h, 0.7 - 0.25 * sq.y, clamp(plume * 1.6, 0.0, 1.0));
	// people walking across: warm bodies, hottest at the face and chest
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		float spd = (0.07 + 0.03 * fi) * (fi == 1.0 ? -1.0 : 1.0);
		float x = (fract(t * spd + fi * 0.31 + 0.35) - 0.5) * (asp + 0.5);
		float sc = 0.8 + 0.25 * fi;
		vec2 b = vec2(x, 0.0);
		float bob = 0.01 * abs(sin(t * 4.0 + fi));
		vec2 q = (p - b) / sc;
		float head = length(q - vec2(0.0, 0.62 + bob)) - 0.065;
		float torso = th_cap(q, vec2(0.0, 0.3 + bob), vec2(0.0, 0.5 + bob), 0.085);
		float sw = sin(t * 4.0 + fi * 2.0) * 0.06;
		float legs = min(th_cap(q, vec2(0.0, 0.3), vec2(sw, 0.02), 0.035), th_cap(q, vec2(0.0, 0.3), vec2(-sw, 0.02), 0.035));
		float armsd = min(th_cap(q, vec2(0.0, 0.5 + bob), vec2(-sw * 1.2, 0.3), 0.03), th_cap(q, vec2(0.0, 0.5 + bob), vec2(sw * 1.2, 0.3), 0.03));
		float body = min(min(head, torso), min(legs, armsd));
		float core = 0.62 + 0.22 * smoothstep(0.02, -0.05, head) + 0.12 * smoothstep(0.02, -0.08, torso) - 0.1 * smoothstep(-0.03, 0.0, body);
		core -= 0.18 * smoothstep(0.25, 0.05, q.y);
		h = mix(h, core, smoothstep(0.006, -0.004, body));
	}
	return vec4(vec3(h), 1.0);
}

// temperature (0..1) of what the camera sees
float th_source(vec2 uv)
{
	vec4 inp = input(uv);
	float s = mix(gen(uv).r, luma(inp.rgb), inp.a * inputFeed);
	s = mix(s, 1.0 - s, invert);
	return clamp((s - level) * gain + 0.5, 0.0, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	// warm air rises and wavers; the core zoom / rotate pull it
	float wav = noise(vec2(uv.x * 14.0, uv.y * 8.0 + iTime * 1.2)) - 0.5;
	// the hot air shimmers: the camera sees the scene through it, bent where the air is warm
	float air = prev(uv).g;
	vec2 shim = vec2(noise(vec2(uv.x * 40.0, uv.y * 18.0 + iTime * 4.0)), noise(vec2(uv.x * 22.0 + 7.0, uv.y * 30.0 + iTime * 5.0))) - 0.5;
	float src = th_source(uv + shim * px * 14.0 * rise * air);
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5 + vec2(wav * 1.5 * rise, (0.3 + 2.2 * rise)) * px * f60;
	vec2 o = px * mix(1.0, 4.0, bloomRadius);
	vec4 c0 = prev(p);
	vec4 a = (prev(p + vec2(o.x, 0.0)) + prev(p - vec2(o.x, 0.0)) + prev(p + vec2(0.0, o.y)) + prev(p - vec2(0.0, o.y))) * 0.25;
	// the residue: heat left behind cools slowly (Decay, Residue); fresh heat always shows at once
	float keep = pow(mix(0.75, 0.985, residue) * mix(0.9, 1.0, (decay - 0.8) / 0.2), f60);
	float spread = mix(c0.r, a.r, 0.5);
	// the risen heat billows: it thins and thickens in rolling lumps as it climbs
	float roll = noise(vec2(uv.x * 9.0 - iTime * 0.4, uv.y * 6.0 + iTime * 1.6));
	float h = max(src, spread * keep * mix(1.0, 0.86 + 0.2 * roll, rise));
	// the bloom: a wide, soft halo that follows the heat
	vec2 ob = o * 3.0;
	float wb = (prev(p + vec2(ob.x, ob.y)).g + prev(p - vec2(ob.x, ob.y)).g + prev(p + vec2(ob.x, -ob.y)).g + prev(p - vec2(ob.x, -ob.y)).g) * 0.25;
	float g = mix(wb, h, 0.18);
	return vec4(h, g, 0.0, 1.0);
}

// the false-colour ramps; x is 0 (cold) to 1 (hot)
vec3 th_ramp(float x, float hb)
{
	x = clamp(x, 0.0, 1.0);
	vec3 iron = hsv2rgb(vec3(fract(mix(0.72, 1.16, x) + hb), 1.0 - 0.85 * smoothstep(0.82, 1.0, x), mix(0.3, 1.0, smoothstep(0.0, 0.45, x))));
	vec3 rain = hsv2rgb(vec3(fract(mix(0.7, -0.02, x) + hb), 1.0 - 0.8 * smoothstep(0.9, 1.0, x), 0.55 + 0.45 * smoothstep(0.0, 0.3, x)));
	vec3 arct = hsv2rgb(vec3(fract(mix(0.66, 0.45, smoothstep(0.0, 0.7, x)) + mix(0.0, -0.33, smoothstep(0.7, 1.0, x)) + hb), 1.0 - 0.7 * smoothstep(0.55, 0.75, x) + 0.7 * smoothstep(0.8, 1.0, x), 0.45 + 0.55 * smoothstep(0.0, 0.6, x)));
	if (thermalPalette < 0.5)
		return mix(arct, iron, thermalPalette * 2.0);
	return mix(iron, rain, thermalPalette * 2.0 - 1.0);
}

vec4 output(vec2 uv)
{
	vec4 s = prev(uv);
	float x = s.r + max(s.g - s.r, 0.0) * bloom * 2.0;
	float nz = (rc_hash(uv * iResolution + vec2(fract(iTime * 7.0) * 91.0, 0.0)) - 0.5) * 0.06 * sensorNoise;
	nz += (noise(vec2(uv.y * 360.0, iTime * 30.0)) - 0.5) * 0.02 * sensorNoise;
	x += nz;
	float nb = floor(bands + 0.5);
	if (nb > 0.5)
		x = floor(x * nb) / nb + 0.5 / nb;
	vec3 c = th_ramp(x, iHuePhase);
	// the camera overlay: spot crosshair, corner brackets, a colour scale on the right
	float asp = iResolution.x / iResolution.y;
	vec2 p = (uv - 0.5) * vec2(asp, 1.0);
	float lw = 1.5 / iResolution.y;
	vec2 ap = abs(p);
	float hair = step(ap.x, lw) * step(0.015, ap.y) * step(ap.y, 0.05) + step(ap.y, lw) * step(0.015, ap.x) * step(ap.x, 0.05);
	vec2 br = abs(ap - vec2(0.5 * asp - 0.06, 0.44));
	float brk = (step(br.x, lw) * step(ap.y, 0.44) * step(0.38, ap.y) + step(br.y, lw) * step(ap.x, 0.5 * asp - 0.06) * step(0.5 * asp - 0.12, ap.x));
	float bar = step(abs(uv.x - 0.965), 0.008) * step(abs(uv.y - 0.5), 0.3);
	float barEdge = step(abs(abs(uv.x - 0.965) - 0.009), lw * 0.6) * step(abs(uv.y - 0.5), 0.3) + step(abs(abs(uv.y - 0.5) - 0.3), lw) * step(abs(uv.x - 0.965), 0.009);
	float show = clamp(overlay * 2.0, 0.0, 1.0);
	c = mix(c, th_ramp((0.8 - uv.y) / 0.6, iHuePhase), bar * step(0.25, overlay));
	c = mix(c, vec3(1.0), clamp((hair + brk + barEdge) * show, 0.0, 1.0) * 0.9);
	// Input Mix: the clean input comes back on a square-law curve (halfway is a quarter), so the
	// thermal image holds until the control is well up
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inputMix * inp.a);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
