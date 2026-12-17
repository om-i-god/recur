// Menger: an endless descent inside a Menger sponge. You sink down one of its great square
// shafts, looking down past your feet: the four walls recede below you in steep perspective,
// pierced by square side tunnels, whose walls are pierced by smaller tunnels, and smaller still,
// so the holes stack into the depth at every scale; every so often the shaft opens into a vast
// cross-shaped hall where the biggest tunnels meet it, then closes again. A lamp travelling
// just ahead of you rakes across the faces, so every hole edge throws its relief; corners sink into
// occlusion, each level of holes has its own colour, the edges catch a crisp highlight, and the
// shaft falls away into a glowing haze far below. The descent loops exactly on the sponge's own
// repeat, so it never ends, and the view turns slowly as you fall.
// The sponge is raymarched from a distance field of square cross-shaped holes at seven levels
// (holes under a few pixels close smoothly): a coarse march into a half-resolution state buffer
// finds where each ray's cone first touches a wall, then every full-resolution pixel finishes from
// its neighbours' nearest touch, with exact axis normals and a crisp edge test. The descent and the
// turn are integrated in a 1x1 state, so changing speed never jumps.
// Core controls: Zoom / Rotate push and turn a fading afterimage of the light, Decay sets how long
// it lasts (with Afterglow), Hue Shift turns the level colours over time, Input Mix shows the
// input in the haze.
// Macros: 1 descent speed, 2 turn speed, 3 viewing angle (how steeply you look down), 4 palette,
// 5 lamp, 6 edge light, 7 haze, 8 afterglow.

// @state mgDive 1x1 full
// @state mgHit 0.5 full
// @step mg_advance -> mgDive
// @step mg_coarse -> mgHit

// @group Descent
uniform float dive = 0.5; // @range 0 1 @macro 1 @label "Descent Speed"
uniform float turn = 0.5; // @range 0 1 @macro 2 @label "Turn Speed"
uniform float angle = 0.5; // @range 0 1 @macro 3 @label "Viewing Angle"
uniform float mgPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float lamp = 0.5; // @range 0 1 @macro 5 @label "Lamp"
uniform float edgeLight = 0.5; // @range 0 1 @macro 6 @label "Edge Light"
uniform float haze = 0.5; // @range 0 1 @macro 7 @label "Haze"
uniform float afterglow = 0.5; // @range 0 1 @macro 8 @label "Afterglow"
// @group Look
uniform float exposure = 1.0; // @range 0.4 2 @step 0.05 @label "Exposure"
uniform float levelSpread = 0.14; // @range 0 0.34 @step 0.01 @label "Level Colour Spread"
uniform float occlusion = 0.7; // @range 0 1 @step 0.05 @label "Ambient Occlusion"
uniform float depthGlow = 0.5; // @range 0 1 @step 0.05 @label "Depth Glow"

// x = descent phase (0..1: one repeat of the sponge, two units down), y = turn angle
vec4 mg_advance(vec2 uv)
{
	vec4 v = mgDive(uv);
	float ph = fract(v.x + iDelta * (0.012 + 0.1 * dive));
	float an = fract((v.y + iDelta * (0.01 + 0.1 * turn)) / 6.2832) * 6.2832;
	return vec4(ph, an, 0.0, 1.0);
}

// distance to the sponge (solid everywhere but its holes, at seven levels). Holes narrower than a
// few pixels (foot = one pixel's width here) close smoothly, so the finest levels never speckle,
// and the finer levels are not evaluated at all.
float mg_de(vec3 p, float foot)
{
	float d = -1e5;
	float sc = 1.0;
	for (int k = 0; k < 7; k++) {
		float fade = smoothstep(6.0 * foot, 16.0 * foot, 0.6667 / sc);
		if (fade <= 0.0)
			break;
		vec3 r = abs(fract(p * sc * 0.5) * 2.0 - 1.0);
		float c = min(max(r.x, r.y), min(max(r.y, r.z), max(r.z, r.x)));
		d = max(d, (fade / 3.0 - c) / sc);
		sc *= 3.0;
	}
	return d;
}

// at a wall: which level's hole made it (lvl) and its normal
void mg_wall(vec3 p, float foot, out float lvl, out vec3 nrm)
{
	float d = -1e5;
	lvl = 0.0;
	nrm = vec3(0.0, 1.0, 0.0);
	float sc = 1.0;
	for (int k = 0; k < 7; k++) {
		float fade = smoothstep(6.0 * foot, 16.0 * foot, 0.6667 / sc);
		if (fade <= 0.0)
			break;
		vec3 a = fract(p * sc * 0.5) * 2.0 - 1.0;
		vec3 r = abs(a);
		float mxy = max(r.x, r.y);
		float myz = max(r.y, r.z);
		float mzx = max(r.z, r.x);
		float dk = (fade / 3.0 - min(mxy, min(myz, mzx))) / sc;
		if (dk > d) {
			d = dk;
			lvl = float(k);
			// the wall of the nearest arm faces into the hole along the arm's wider coordinate
			vec3 ax = mxy <= myz && mxy <= mzx ? (r.x > r.y ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0))
				  : (myz <= mzx ? (r.y > r.z ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0))
						: (r.z > r.x ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
			nrm = -ax * sign(dot(a, ax));
		}
		sc *= 3.0;
	}
}

// the camera hangs in the great shaft around x = z = 1 and sinks two units per loop
vec3 mg_ray(vec2 uv, out vec3 eye, out vec3 fw, out vec3 rt, out vec3 up)
{
	vec4 dv = mgDive(vec2(0.5, 0.5));
	float an = dv.y + 0.6;
	eye = vec3(1.0 + 0.11 * cos(an + 1.3), 0.6 - 2.0 * dv.x, 1.0 + 0.11 * sin(an + 1.3));
	float pitch = mix(0.55, 1.4, angle);
	fw = vec3(cos(pitch) * sin(an), -sin(pitch), cos(pitch) * cos(an));
	rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
	up = cross(fw, rt);
	vec2 sv = (uv - 0.5) * vec2(iResolution.x / iResolution.y, -1.0);
	return normalize(fw * 0.85 + rt * sv.x + up * sv.y);
}

float mg_far()
{
	return mix(6.0, 2.2, haze);
}

// coarse march: .x where the ray's cone first touches a wall (a safe restart for every pixel it
// covers), .y the wall it then reaches (-1 = lost in the haze)
vec4 mg_coarse(vec2 uv)
{
	// half the texels (a checkerboard, alternating) are refreshed each frame, and only once per
	// frame (.z keeps the frame it was refreshed in): the camera moves slowly and every pixel
	// restarts a little short of the surface anyway
	vec4 old = mgHit(uv);
	vec2 cell = floor(uv * mgHitSize);
	if (iFrame > 2.0 && (old.z == iFrame || mod(cell.x + cell.y + iFrame, 2.0) > 0.5))
		return old;
	vec3 eye;
	vec3 fw;
	vec3 rt;
	vec3 up;
	vec3 rd = mg_ray(uv, eye, fw, rt, up);
	float far = mg_far();
	float cone = 2.4 / mgHitSize.y;
	float t = 0.0;
	float tc = -1.0;
	float th = -1.0;
	for (int i = 0; i < 48; i++) {
		float d = mg_de(eye + rd * t, cone * t * 0.5);
		if (tc < 0.0 && d < cone * t)
			tc = t;
		if (d < cone * t * 0.25) {
			th = t;
			break;
		}
		t += d;
		if (t > far)
			break;
	}
	if (th < 0.0 && t < far)
		th = t;
	if (tc < 0.0)
		tc = th;
	return vec4(tc, th, iFrame, 1.0);
}

vec3 mg_haze(vec3 rd)
{
	float h = mgPalette - 0.5 + iHuePhase;
	// the depths glow warm below you, the shaft above fades to deep blue
	vec3 lo = hsv2rgb(vec3(fract(h + 0.96), 0.75, 0.55 + 0.6 * depthGlow));
	vec3 hi = hsv2rgb(vec3(fract(h + 0.68), 0.85, 0.3));
	return mix(lo, hi, smoothstep(-0.95, 0.2, rd.y));
}

vec3 mg_level(float k)
{
	float h = mgPalette - 0.5 + iHuePhase;
	return hsv2rgb(vec3(fract(h + 0.6 + levelSpread * k), 0.9, 1.0));
}

vec4 generate(vec2 uv)
{
	vec3 eye;
	vec3 fw;
	vec3 rt;
	vec3 up;
	vec3 rd = mg_ray(uv, eye, fw, rt, up);
	float far = mg_far();
	vec3 hz = mg_haze(rd);
	float pxs = 1.0 / iResolution.y;
	// restart from the nearest of the four coarse touches around this pixel; inside a face (all
	// four reached walls at nearly one distance) restart right at the wall
	vec2 base = (floor(uv * mgHitSize - 0.5) + 0.5) * mgHitTexel;
	vec4 h00 = mgHit(base);
	vec4 h10 = mgHit(base + vec2(mgHitTexel.x, 0.0));
	vec4 h01 = mgHit(base + vec2(0.0, mgHitTexel.y));
	vec4 h11 = mgHit(base + mgHitTexel);
	float big = 1e5;
	float t0 = min(min(h00.x < 0.0 ? big : h00.x, h10.x < 0.0 ? big : h10.x),
		       min(h01.x < 0.0 ? big : h01.x, h11.x < 0.0 ? big : h11.x));
	float thMin = min(min(h00.y, h10.y), min(h01.y, h11.y));
	float thMax = max(max(h00.y, h10.y), max(h01.y, h11.y));
	bool onFace = thMin > 0.0 && thMax < thMin * 1.03;
	float hit = -1.0;
	float t = 0.0;
	float lvl = 0.0;
	vec3 nf = vec3(0.0, 1.0, 0.0);
	float dHit = 0.0;
	if (t0 < big * 0.5) {
		t = onFace ? thMin * 0.995 : t0 * 0.99;
		float best = 1e5;
		float tBest = t;
		bool jumped = false;
		for (int i = 0; i < 22; i++) {
			float d = mg_de(eye + rd * t, pxs * t);
			dHit = d;
			// the tolerance widens with each step, so a ray grazing a face still settles on it
			if (d < pxs * t * (0.4 + 0.08 * float(i))) {
				hit = t;
				break;
			}
			if (d / t < best) {
				best = d / t;
				tBest = t;
			}
			t += d;
			// slipped past a near edge and pulling away: skip to the next wall a neighbour reached
			if (!jumped && d > pxs * t * 6.0 && t > t0 * 1.03) {
				float tn = big;
				tn = h00.y > t ? min(tn, h00.y) : tn;
				tn = h10.y > t ? min(tn, h10.y) : tn;
				tn = h01.y > t ? min(tn, h01.y) : tn;
				tn = h11.y > t ? min(tn, h11.y) : tn;
				if (tn < big * 0.5) {
					t = max(t, tn * 0.97);
					jumped = true;
				}
			}
			if (t > far)
				break;
		}
		if (hit < 0.0 && best < pxs * 1.5)
			hit = tBest;
		else if (hit < 0.0 && t < far)
			hit = t;
		t = hit;
	}
	vec3 col = hz;
	if (hit > 0.0) {
		vec3 p = eye + rd * t;
		float ft = pxs * t;
		mg_wall(p, ft, lvl, nf);
		float d0 = dHit;
		// an edge: a probe a few pixels along the face, either way along its diagonal, leaves the
		// solid (the two probes between them cross an edge on any side)
		vec3 ta = vec3(nf.y, nf.z, nf.x) + vec3(nf.z, nf.x, nf.y);
		float eb = ft * 2.0;
		float edge = smoothstep(0.35 * eb, 0.8 * eb, mg_de(p + ta * eb, ft) - d0);
		edge = max(edge, smoothstep(0.35 * eb, 0.8 * eb, mg_de(p - ta * eb, ft) - d0));
		// occlusion: how much room there is off the face
		float o2 = clamp(mg_de(p + nf * 0.05, ft * 2.0) / 0.05, 0.0, 1.0);
		float ao = mix(1.0, 0.25 + 0.75 * o2, occlusion);
		vec3 base = mg_level(lvl);
		// the lamp hangs just ahead and to the side of you, so its light rakes across the walls
		vec3 lp = eye + fw * 0.22 + rt * 0.16 + up * 0.08;
		vec3 lv = lp - p;
		float ld = length(lv);
		vec3 L = lv / ld;
		float dif = clamp(dot(nf, L), 0.0, 1.0);
		float att = 1.0 / (1.0 + ld * ld * 2.5);
		float h = mgPalette - 0.5 + iHuePhase;
		vec3 lampCol = hsv2rgb(vec3(fract(h + 0.1), 0.35, 1.0));
		// a cool sky light falls down the shaft from above, a warm one rises from the depths
		vec3 skyCol = hsv2rgb(vec3(fract(h + 0.66), 0.7, 0.55));
		vec3 deepCol = hsv2rgb(vec3(fract(h + 0.96), 0.75, 0.6));
		vec3 amb = skyCol * max(nf.y, 0.0) * 0.5 + deepCol * max(-nf.y, 0.0) * (0.3 + 0.9 * depthGlow) + skyCol * 0.12;
		// sunlight pours down the shaft at a slant, raking across the walls and blazing on ledges
		vec3 S = normalize(vec3(0.45, 1.0, 0.25));
		float sun = clamp(dot(nf, S), 0.0, 1.0);
		vec3 sunCol = hsv2rgb(vec3(fract(h + 0.12), 0.3, 1.0));
		col = base * (sunCol * sun * 0.95 + lampCol * dif * att * (0.3 + 2.2 * lamp) + amb) * ao;
		vec3 hv = normalize(L - rd);
		col += lampCol * pow(clamp(dot(nf, hv), 0.0, 1.0), 24.0) * dif * att * lamp * 1.2 * ao;
		col += mix(vec3(1.0), base, 0.35) * edge * (0.15 + 1.1 * edgeLight) * (0.3 + 0.7 * att * 2.0) * ao;
		// distance fog into the glowing depths
		col = mix(col, hz, 1.0 - exp(-t * 2.2 / far));
	}
	col *= exposure;
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 old = prev(p).rgb;
	vec3 g = gen(uv).rgb;
	vec3 glow = max(old - vec3(1.0), vec3(0.0)) * pow(decay * 0.9, f60) * afterglow;
	vec3 c = g + glow * 0.5;
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a * 0.6);
	return vec4(min(c, vec3(4.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	c = c / (1.0 + 0.25 * c) * 1.2;
	vec2 d = uv - 0.5;
	c *= 1.0 - 0.35 * dot(d, d);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
