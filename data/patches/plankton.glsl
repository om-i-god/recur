// Plankton: a night sea seen from above, full of bioluminescent plankton that light up wherever the
// water is disturbed. Breaking wave edges roll up the frame and flare blue-white along the sections
// where they break, leaving glowing foam behind; unseen swimmers cut through the water trailing
// bright wakes that the current curls into eddies; now and then something breaks the surface and a
// ring of light ripples out. Every disturbance glows hot cyan-white, cools to green and deep blue
// and fades, and the glow is speckled with sparkling points as single cells flash. Under the glow
// the water is a deep teal and indigo, its surface rippling with moving wavelets that catch a
// faint sky sheen.
// The feedback buffer is the glow itself (.r how much light, .g how fresh): each frame it is
// carried along by the current (a slow curling flow plus the swirl behind each swimmer and the
// surge behind each wave), cools and fades, and fresh light is added where the water is stirred.
// The surface, the colours and the sparkles are drawn in the output.
// Core controls: Zoom spreads the glow out from the centre above its resting 1.01 and gathers it
// below, Rotate swirls it round the centre, Decay (with Glow Life) sets how long it lingers, Hue
// Shift turns the glow's colour, Input Mix lets the input's bright parts stir the water.
// Macros: 1 stir (swimmers' speed and wake), 2 surf (breaking waves), 3 ripples, 4 palette,
// 5 glow life, 6 sparkle, 7 current (how much the flow curls the glow), 8 water (surface detail).

// @group Sea
uniform float plStir = 0.5; // @range 0 1 @macro 1 @label "Stir (Swimmers)"
uniform float plSurf = 0.5; // @range 0 1 @macro 2 @label "Surf"
uniform float plRipples = 0.5; // @range 0 1 @macro 3 @label "Ripples"
uniform float plPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float plLife = 0.5; // @range 0 1 @macro 5 @label "Glow Life"
uniform float plSparkle = 0.5; // @range 0 1 @macro 6 @label "Sparkle"
uniform float plCurrent = 0.5; // @range 0 1 @macro 7 @label "Current"
uniform float plWater = 0.5; // @range 0 1 @macro 8 @label "Water"
// @group Look
uniform float plSwimmers = 3.0; // @range 0 3 @step 1 @int @label "Swimmers"
uniform float plGlow = 1.0; // @range 0.3 2 @step 0.05 @label "Glow Brightness"
uniform float plDepth = 0.5; // @range 0 1 @step 0.05 @label "Water Colour"

float pl_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float pl_clock()
{
	return iTime * (0.7 + 2.2 * plStir) + 40.0;
}

// swimmer i's position at time t (aspect space, centred): a long looping path with a weave
vec2 pl_swimPos(float fi, float t)
{
	float a = 0.11 + 0.03 * fi;
	float b = 0.08 + 0.025 * fi;
	float s = fi * 2.1 + 0.7;
	return vec2(0.72 * sin(t * a + s) + 0.12 * sin(t * a * 2.7 + s * 3.0) + 0.03 * sin(t * 1.3 + s),
		    0.36 * sin(t * b + s * 1.9) + 0.07 * sin(t * b * 3.1 + s) + 0.03 * cos(t * 1.1 + s * 2.0));
}

// swimmer i: .xy position, .zw heading (unit)
vec4 pl_swimmer(float fi, float t)
{
	vec2 p0 = pl_swimPos(fi, t);
	vec2 d = pl_swimPos(fi, t + 0.05) - p0;
	return vec4(p0, d / (length(d) + 0.000001));
}

// the surf: wave front k's distance across the frame (along its travel), and how far through
// its run it is (0..1)
vec2 pl_front(float k, float t)
{
	float per = 11.0;
	float ph = fract(t / per + k * 0.25);
	return vec2(-0.85 + ph * 1.7, ph);
}

vec2 pl_surfDir()
{
	return normalize(vec2(0.3, -1.0));
}

// fresh light this frame: .r amount, .g freshness
vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	float t = iTime;
	float e = 0.0;
	float crisp = 0.0;
	// swimmers: a bright bow and a trail, with turbulent V arms
	float ts = pl_clock();
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		if (fi > plSwimmers - 0.5)
			break;
		vec4 sw = pl_swimmer(fi, ts);
		vec2 d = q - sw.xy;
		if (dot(d, d) > 0.09)
			continue;
		float along = -dot(d, sw.zw); // behind the swimmer is positive
		float across = dot(d, vec2(-sw.w, sw.z));
		// the water churns round its body; the flow carries that off and curls it into a trail
		float churn = noise(q * 70.0 + fi * 9.0) * noise(q * 31.0 - fi * 4.0) * 2.5;
		vec2 db = d + sw.zw * 0.012;
		float along2 = dot(db, sw.zw);
		float across2 = dot(db, vec2(-sw.w, sw.z));
		float arm = exp(-along2 * along2 / 0.0004 - across2 * across2 / 0.00006) * churn;
		e += arm * (0.1 + 0.2 * plStir);
	}
	// the surf: breaking sections flare along each front, foam behind it
	vec2 D = pl_surfDir();
	vec2 Dp = vec2(-D.y, D.x);
	float s = dot(q, D);
	float lat = dot(q, Dp);
	for (int k = 0; k < 4; k++) {
		float fk = float(k);
		vec2 fr = pl_front(fk, t);
		float rel0 = fr.x - s;
		if (rel0 < -0.1 || rel0 > 0.2)
			continue;
		float wob = 0.05 * noise(vec2(lat * 2.5 + fk * 7.0, t * 0.1)) + 0.015 * sin(lat * 9.0 + t * 0.7 + fk);
		float fp = fr.x + wob;
		float rel = fp - s; // > 0 behind the front
		if (rel < -0.02 || rel > 0.12)
			continue;
		float life = smoothstep(0.0, 0.12, fr.y) * smoothstep(1.0, 0.85, fr.y);
		float brk = smoothstep(0.42, 0.7, noise(vec2(lat * 3.5 + fk * 13.0, t * 0.35 + fk * 5.0)));
		brk = max(brk, 0.15);
		float edge = exp(-rel * rel / 0.00012);
		crisp += exp(-rel * rel / 0.000012) * brk * life * (0.3 + 0.9 * plSurf);
		// lacy foam, fixed in the water, lit up as the broken water churns through it
		vec2 fq = q * 16.0 + fk * 20.0;
		float l1 = 1.0 - abs(noise(fq) * 2.0 - 1.0);
		float l2 = 1.0 - abs(noise(rot(fq, 0.7) * 2.1 + 5.0) * 2.0 - 1.0);
		float lace = pow(l1, 6.0) + 0.6 * pow(l2, 8.0);
		float foam = smoothstep(0.0, 0.008, rel) * exp(-rel / 0.03) * lace;
		e += (edge * 0.45 + foam * 0.9) * brk * life * (0.15 + 0.9 * plSurf);
	}
	// ripples: something breaks the surface, and a ring of light runs out
	for (int j = 0; j < 4; j++) {
		float fj = float(j);
		float per = mix(7.0, 2.2, plRipples) * (1.0 + 0.3 * fj);
		float cyc = floor(t / per + fj * 0.37);
		float age = (fract(t / per + fj * 0.37)) * per;
		if (pl_hash(vec2(cyc, fj + 3.0)) > 0.3 + 0.6 * plRipples)
			continue;
		vec2 c = (vec2(pl_hash(vec2(cyc, fj)), pl_hash(vec2(fj, cyc + 9.0))) - 0.5) * vec2(asp * 0.85, 0.8);
		vec2 dc = q - c;
		float r = length(dc);
		if (abs(r - 0.6 * (0.012 + 0.09 * sqrt(age))) > 0.6 * (0.012 + 0.09 * sqrt(age)) + 0.05)
			continue;
		// the ring is uneven: it wobbles and breaks where the water was calmer
		vec2 dir = dc / (r + 0.0001);
		float wob = noise(dir * 1.2 + cyc * 7.1 + fj * 3.0);
		float rad = (0.012 + 0.09 * sqrt(age)) * (0.96 + 0.08 * wob);
		float rw = 0.004 + 0.004 * age;
		float r1 = (r - rad) / rw;
		float r2 = (r - rad * 0.72) / rw;
		float r3 = (r - rad * 0.47) / rw;
		float ring = exp(-r1 * r1) + 0.55 * exp(-r2 * r2) + 0.3 * exp(-r3 * r3);
		ring *= smoothstep(0.1, 0.5, noise(dir * 1.6 + cyc * 3.3 + fj));
		// the ring itself is drawn crisp (it would fill into a disc if it were carried); only a
		// little light is left behind in the water as it passes
		crisp += ring * exp(-age * 1.1) * (0.25 + 0.5 * plRipples);
		e += ring * exp(-age * 1.3) * 0.04;
	}
	if (inputMix > 0.0) {
		vec4 inp = input(uv);
		e += smoothstep(0.55, 0.95, luma(inp.rgb)) * inputMix * inp.a * 0.15;
	}
	return vec4(e, e, crisp, 1.0);
}

// the current (aspect units per tick): a slow curling flow, the swirl behind each swimmer and the
// surge behind each wave
vec2 pl_flow(vec2 q, float t)
{
	float e = 0.03;
	vec2 cq = q * 2.2 + vec2(t * 0.02, -t * 0.015);
	float n0 = noise(cq);
	float nx = noise(cq + vec2(e, 0.0));
	float ny = noise(cq + vec2(0.0, e));
	vec2 v = vec2(ny - n0, -(nx - n0)) / e * 0.0007 * (0.3 + 1.4 * plCurrent);
	v += vec2(0.00012, -0.00018);
	float ts = pl_clock();
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		if (fi > plSwimmers - 0.5)
			break;
		vec4 sw = pl_swimmer(fi, ts);
		vec2 d = q - sw.xy;
		float d2 = dot(d, d);
		if (d2 > 0.05)
			continue;
		float along = -dot(d, sw.zw);
		float across = dot(d, vec2(-sw.w, sw.z));
		// dragged along behind, and spun out into eddies either side
		float drag = exp(-across * across / 0.0015) * exp(-max(along, 0.0) / 0.08) * step(-0.02, along);
		v += sw.zw * drag * 0.0012 * (0.4 + 0.9 * plStir);
		float side = across > 0.0 ? 1.0 : -1.0;
		vec2 tang = vec2(-d.y, d.x) / (sqrt(d2) + 0.01);
		v += tang * side * exp(-d2 / 0.01) * step(0.0, along) * 0.0011 * (0.3 + 1.2 * plCurrent);
	}
	vec2 D = pl_surfDir();
	float s = dot(q, D);
	for (int k = 0; k < 4; k++) {
		vec2 fr = pl_front(float(k), iTime);
		float rel = fr.x - s;
		v += D * smoothstep(-0.01, 0.02, rel) * exp(-max(rel, 0.0) / 0.05) * 0.00025 * (0.3 + plSurf);
	}
	return v;
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	float asp = iResolution.x / iResolution.y;
	// the sticks: Zoom rests at its default 1.01, spreads above it, gathers below; Rotate swirls
	float z = zoom - 1.01;
	vec2 rel = uv - 0.5;
	vec2 p = rot(rel, rotate * 0.4) / (1.0 + z * 0.25) + 0.5;
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	vec2 v = pl_flow(q, iTime);
	p -= v * f60 / vec2(asp, 1.0);
	vec4 o = prev(p);
	// nothing flows in from beyond the edges
	vec2 inside = smoothstep(vec2(-0.002), vec2(0.01), p) * smoothstep(vec2(1.002), vec2(0.99), p);
	o *= inside.x * inside.y;
	float life = mix(0.978, 0.997, plLife) * pow(decay / 0.97, 0.35);
	float keep = pow(min(life, 0.999), f60);
	float r = o.r * keep;
	float g = o.g * pow(keep * 0.975, f60);
	vec4 fresh = gen(uv);
	r = min(r + fresh.r * 0.35 * f60, 3.0);
	g = min(g + fresh.g * 0.35 * f60, 3.0);
	return vec4(r, g, 0.0, 1.0);
}

vec4 output(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	float t = iTime;
	// the surface: wavelets moving across in a few directions
	vec2 g = vec2(0.0);
	float w1 = dot(q, vec2(0.8, 0.6)) * 38.0 - t * 1.3;
	float w2 = dot(q, vec2(-0.5, 0.86)) * 55.0 - t * 1.7;
	float w3 = dot(q, vec2(0.95, -0.3)) * 24.0 - t * 0.9;
	g += vec2(0.8, 0.6) * cos(w1) * 0.5 + vec2(-0.5, 0.86) * cos(w2) * 0.3 + vec2(0.95, -0.3) * cos(w3) * 0.6;
	float nn = noise(q * 14.0 + vec2(t * 0.25, t * 0.18));
	float nm = noise(q * 31.0 - vec2(t * 0.3, -t * 0.2));
	g += vec2(nn - 0.5, nm - 0.5) * 1.6;
	g *= 0.3 + 0.9 * plWater;
	vec3 n = normalize(vec3(-g * 0.08, 1.0));
	// the water: deep indigo to teal, a soft sky sheen catching the wavelet faces
	float h0 = plPalette + iHuePhase;
	float big = noise(q * 1.6 + vec2(t * 0.02, 0.0));
	vec3 deep = hsv2rgb(vec3(fract(h0 + 0.17), 0.85, 0.13 + 0.1 * plDepth));
	vec3 teal = hsv2rgb(vec3(fract(h0 + 0.0), 0.9, 0.19 + 0.14 * plDepth));
	vec3 col = mix(deep, teal, smoothstep(0.25, 0.8, big));
	// a faint sky over the upper left, mirrored by the wavelet faces turned toward it
	float skyl = smoothstep(1.3, -0.6, q.x * 0.6 + q.y);
	float sheen = pow(clamp(dot(n, normalize(vec3(-0.35, -0.5, 0.8))), 0.0, 1.0), 24.0);
	vec3 skyc = hsv2rgb(vec3(fract(h0 + 0.06), 0.55, 1.0));
	col += skyc * sheen * (0.05 + 0.25 * plWater) * (0.4 + 0.8 * skyl);
	col *= 0.75 + 0.5 * clamp(0.5 + dot(n.xy, vec2(-0.6, -0.8)) * 6.0, 0.0, 1.0) * (0.4 + 0.6 * plWater);
	col += teal * 0.25 * skyl;
	// the glow, seen through the moving surface
	vec4 gl = prev(uv + n.xy * 0.006);
	float amt = 1.0 - exp(-gl.r * 1.1 * plGlow);
	float fresh = clamp(gl.g / max(gl.r, 0.001), 0.0, 1.0);
	vec3 cOld = hsv2rgb(vec3(fract(h0 + 0.12), 0.95, 1.0));
	vec3 cMid = hsv2rgb(vec3(fract(h0 + 0.0), 0.85, 1.0));
	vec3 cHot = hsv2rgb(vec3(fract(h0 - 0.06), 0.35, 1.0));
	vec3 gc = mix(cOld, cMid, smoothstep(0.1, 0.5, fresh));
	gc = mix(gc, cHot, smoothstep(0.55, 1.0, fresh) * smoothstep(0.4, 1.2, gl.r));
	col += gc * amt * 1.25;
	// this frame's fresh light, crisp and hot on top (the carried glow softens as it drifts)
	vec4 now = gen(uv + n.xy * 0.004);
	col += mix(cMid, cHot, 0.6) * (1.0 - exp(-now.b * 1.6 * plGlow)) * 0.8;
	// sparkles: single cells flashing inside the glow
	vec2 sp = uv * iResolution / 3.0;
	vec2 cell = floor(sp);
	float slot = floor(t * 7.0 + pl_hash(cell) * 7.0);
	float hs = pl_hash(cell + slot * 0.37);
	vec2 off = vec2(pl_hash(cell + 11.0), pl_hash(cell + 23.0));
	float dot2 = length(fract(sp) - off);
	float spark = step(1.0 - 0.045 * (0.2 + plSparkle), hs) * smoothstep(0.55, 0.0, dot2) * (0.4 + 1.2 * pl_hash(cell + slot));
	col += mix(cMid, vec3(1.0), 0.6) * spark * smoothstep(0.03, 0.4, gl.r) * (0.4 + 1.6 * plSparkle);
	vec2 vq = uv - 0.5;
	col *= 1.0 - 0.4 * dot(vq, vq);
	float l = luma(col);
	col = mix(vec3(l), col, saturation) * brightness;
	return vec4(col, 1.0);
}
