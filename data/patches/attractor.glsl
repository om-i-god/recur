// Attractor: strange attractors traced in light. Twenty-four points race along a chaotic flow (Lorenz,
// Aizawa, Thomas, Halvorsen in turn), each leaving a hair-thin luminous thread, and the threads pile
// up into the attractor itself: the Lorenz butterfly's two wings, Aizawa's apple-core sphere, Thomas's
// braided knot, Halvorsen's three-armed propeller, all made of thousands of fine glowing ribbons and
// sparks of dust. The whole figure turns slowly in 3D with perspective: near threads are bright and
// warm, far ones fall back into cool haze. Every so often the flow itself morphs into the next
// attractor and the threads stream smoothly from one shape into the other.
// Simulation: each tick every point is integrated (RK4) 32 steps along the blended flow; the new
// polyline is projected with the current rotation and drawn as hair-thin anti-aliased segments into
// a full-size light buffer, which fades slowly, so the figure is the last second or so of all paths.
// The polylines are split into chunks and binned into 40x24 screen tiles, so each pixel only measures
// the few chunks that can reach it; a quarter-size glow buffer gives the soft halo.
// Core controls: Zoom / Rotate drift the glowing afterimage, Decay sets how long that afterimage
// lasts, Hue Shift turns the palette over time, Saturation / Brightness grade it, Input Mix shows
// the input dimly behind the figure.
// Macros: 1 trace speed, 2 turn (3D rotation speed), 3 cycle (how often the attractor changes),
// 4 palette, 5 line glow, 6 trail length, 7 attractor (which one the cycle is on), 8 tilt.

// @state atPts 33x24 full
// @state atProj 40x48 full
// @state atLight 1
// @state atGlow 0.25
// @step atAdvance -> atPts
// @step atProject -> atProj
// @step atTiles -> atProj
// @step atDraw -> atLight
// @step atBloom -> atGlow

// @group Attractor
uniform float traceSpeed = 0.5; // @range 0 1 @macro 1 @label "Trace Speed"
uniform float turn = 0.5; // @range 0 1 @macro 2 @label "Turn"
uniform float cycleRate = 0.5; // @range 0 1 @macro 3 @label "Cycle Rate"
uniform float atPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float lineGlow = 0.5; // @range 0 1 @macro 5 @label "Line Glow"
uniform float trailLen = 0.5; // @range 0 1 @macro 6 @label "Trail Length"
uniform float which = 0.5; // @range 0 1 @macro 7 @label "Attractor"
uniform float tilt = 0.5; // @range 0 1 @macro 8 @label "Tilt"
// @group Look
uniform float figureSize = 1.0; // @range 0.6 1.5 @step 0.01 @label "Size"
uniform float depthFog = 0.5; // @range 0 1 @step 0.05 @label "Depth Fog"
uniform float afterDrift = 0.3; // @range 0 1 @step 0.05 @label "Afterglow Drift (Zoom / Rotate Strength)"

vec3 at_hash3(vec3 p)
{
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

// position in the cycle of four attractors (0..4, wrapping), and the blend weights
float at_phase()
{
	float period = mix(40.0, 10.0, cycleRate);
	return rc_mod(iTime / period + which * 4.0 + 0.35, 4.0);
}

vec4 at_weights()
{
	float ph = at_phase();
	float k = floor(ph);
	float f = smoothstep(0.72, 1.0, fract(ph)); // hold, then morph into the next
	vec4 a = vec4(step(abs(k - 0.0), 0.5), step(abs(k - 1.0), 0.5), step(abs(k - 2.0), 0.5), step(abs(k - 3.0), 0.5));
	vec4 b = vec4(a.w, a.x, a.y, a.z);
	return a * (1.0 - f) + b * f;
}

// the flow one point follows: during a morph the points cross over one by one, in a scattered order,
// each from the old attractor's own flow straight to the new one's (a blended flow can hold a sink
// that swallows every point into one blinding spot)
vec4 at_weightsFor(float r)
{
	float ph = at_phase();
	float k = floor(ph);
	float f = smoothstep(0.72, 1.0, fract(ph));
	float turn = 0.04 + 0.92 * fract(sin(r * 12.9898 + 4.1) * 43758.5453);
	float fr = step(turn, f);
	vec4 a = vec4(step(abs(k - 0.0), 0.5), step(abs(k - 1.0), 0.5), step(abs(k - 2.0), 0.5), step(abs(k - 3.0), 0.5));
	vec4 b = vec4(a.w, a.x, a.y, a.z);
	return a * (1.0 - fr) + b * fr;
}

// the four flows, each in world units (the figure fits about -1..1) with speed normalised so every
// attractor traces at a similar pace; the orbits are the attractors' own, only their timing changes
vec3 at_lorenz(vec3 p)
{
	vec3 q = p * 23.0 + vec3(0.54, 0.54, 23.5);
	vec3 v = vec3(10.0 * (q.y - q.x), q.x * (28.0 - q.z) - q.y, q.x * q.y - 2.6667 * q.z);
	return v / 23.0;
}

vec3 at_aizawa(vec3 p)
{
	vec3 q = p * 1.15 + vec3(0.0, 0.0, 0.7);
	vec3 v = vec3((q.z - 0.7) * q.x - 3.5 * q.y, 3.5 * q.x + (q.z - 0.7) * q.y,
		      0.6 + 0.95 * q.z - q.z * q.z * q.z / 3.0 - (q.x * q.x + q.y * q.y) * (1.0 + 0.25 * q.z) + 0.1 * q.z * q.x * q.x * q.x);
	return v / 1.15;
}

vec3 at_thomas(vec3 p)
{
	vec3 q = p * 3.8;
	vec3 v = vec3(sin(q.y) - 0.19 * q.x, sin(q.z) - 0.19 * q.y, sin(q.x) - 0.19 * q.z);
	return v / 3.8;
}

vec3 at_halvorsen(vec3 p)
{
	vec3 q = p * 11.5 - vec3(2.63, 2.63, 2.63);
	vec3 v = vec3(-1.89 * q.x - 4.0 * q.y - 4.0 * q.z - q.y * q.y, -1.89 * q.y - 4.0 * q.z - 4.0 * q.x - q.z * q.z,
		      -1.89 * q.z - 4.0 * q.x - 4.0 * q.y - q.x * q.x);
	return v / 11.5;
}

vec3 at_unit(vec3 v)
{
	return v / max(length(v), 0.05);
}

vec3 at_flow(vec3 p, vec4 w)
{
	vec3 v = vec3(0.0, 0.0, 0.0);
	// the cycle runs Lorenz > Thomas > Aizawa > Halvorsen (the middle of the Attractor macro is Lorenz)
	if (w.z > 0.001)
		v += w.z * at_unit(at_lorenz(p));
	if (w.w > 0.001)
		v += w.w * at_unit(at_thomas(p));
	if (w.x > 0.001)
		v += w.x * at_unit(at_aizawa(p));
	if (w.y > 0.001)
		v += w.y * at_unit(at_halvorsen(p));
	return v;
}

vec3 at_rk4(vec3 p, vec4 w, float h)
{
	vec3 k1 = at_flow(p, w);
	vec3 k2 = at_flow(p + 0.5 * h * k1, w);
	vec3 k3 = at_flow(p + 0.5 * h * k2, w);
	vec3 k4 = at_flow(p + h * k3, w);
	return p + h / 6.0 * (k1 + 2.0 * k2 + 2.0 * k3 + k4);
}

// a point's polyline for this tick: texel (k, r) is point r after k steps from where it ended last tick
vec4 atAdvance(vec2 uv)
{
	vec2 px = floor(uv * atPtsSize);
	vec4 head = atPtsAt(vec2(32.0, px.y));
	vec3 p = head.xyz;
	float age = head.w;
	if (head.w <= 0.0 || dot(p, p) > 9.0 || p.x != p.x) {
		vec3 r = at_hash3(vec3(px.y * 7.1, iSeed * 91.0, floor(iTime * 3.0)));
		p = (r - 0.5) * 1.6;
		age = 0.0;
	}
	vec4 w = at_weightsFor(px.y);
	float h = mix(0.015, 0.045, traceSpeed) * (1.0 + 0.5 * clamp(iFlow, 0.0, 1.0));
	for (int i = 0; i < 32; i++) {
		if (float(i) < px.x)
			p = at_rk4(p, w, h);
	}
	return vec4(p, age + 1.0);
}

// rotation: a slow turn about the vertical axis, a tilt toward the viewer
vec3 at_view(vec3 p)
{
	float yaw = iTime * mix(0.0, 0.35, turn) - 0.25;
	float pitch = mix(-0.9, 0.9, tilt) + 0.15 * sin(iTime * 0.11);
	vec3 q = vec3(p.x, p.z, p.y); // the flows' z axis stands upright on screen
	q.xz = rot(q.xz, yaw);
	q.yz = rot(q.yz, pitch);
	return q;
}

// a world point on screen (uv) and its view depth
vec3 at_screen(vec3 p)
{
	vec3 q = at_view(p);
	float persp = 2.6 / (3.2 + q.z);
	vec4 w = at_weights();
	// each attractor framed to about three quarters of the frame height
	float fit = dot(w, vec4(0.52, 0.62, 0.52, 0.5));
	vec2 s = q.xy * persp * fit * figureSize;
	float asp = atLightSize.x / atLightSize.y;
	return vec3(0.5 + s.x / asp, 0.5 - s.y, q.z);
}

// projected point: uv on the light buffer, view depth (0 near .. 1 far), and the age gate.
// Columns 33..36 hold the bounding boxes (uv, padded by the line's reach) of the polyline's four
// chunks of eight segments.
vec4 atProject(vec2 uv)
{
	vec2 px = floor(uv * atProjSize);
	if (px.y > 23.5 || px.x > 36.5)
		return vec4(0.0, 0.0, 0.0, 0.0);
	if (px.x > 32.5) {
		float k0 = (px.x - 33.0) * 8.0;
		vec2 mn = vec2(9.0, 9.0);
		vec2 mx = vec2(-9.0, -9.0);
		for (int k = 0; k < 9; k++) {
			vec2 sk = at_screen(atPtsAt(vec2(k0 + float(k), px.y)).xyz).xy;
			mn = min(mn, sk);
			mx = max(mx, sk);
		}
		vec2 pad = atLightTexel * 3.0;
		return vec4(mn - pad, mx + pad);
	}
	vec4 a = atPtsAt(px);
	vec3 sq = at_screen(a.xyz);
	vec3 q = vec3(0.0, 0.0, sq.z);
	vec2 suv = sq.xy;
	// a fresh point is still falling onto the attractor: keep it dark for its first ticks
	float on = step(8.0, a.w);
	// colour coordinate: a gradient through the figure along a slowly turning direction
	vec3 dir = normalize(vec3(sin(iTime * 0.05), 0.8, cos(iTime * 0.05)));
	float cp = clamp(0.5 + 0.42 * dot(a.xyz, dir), 0.0, 1.0);
	return vec4(suv, clamp(q.z * 0.5 + 0.5, 0.0, 1.0), (on > 0.5 ? 1.0 : -1.0) * (0.01 + cp));
}

// rows 24..47 of atProj: for each of 40x24 screen tiles, which of the 96 polyline chunks (24 lines x
// 4 chunks) can reach it, as four 24-bit masks; rows 0..23 keep the projected points and boxes
vec4 atTiles(vec2 uv)
{
	vec2 px = floor(uv * atProjSize);
	if (px.y < 23.5)
		return atProjAt(px);
	vec2 t0 = vec2(px.x, px.y - 24.0) / vec2(40.0, 24.0);
	vec2 t1 = t0 + 1.0 / vec2(40.0, 24.0);
	vec4 m = vec4(0.0, 0.0, 0.0, 0.0);
	for (int comp = 0; comp < 4; comp++) {
		float acc = 0.0;
		float bitv = 1.0;
		for (int bit = 0; bit < 24; bit++) {
			float id = float(comp) * 24.0 + float(bit);
			float r = floor(id / 4.0);
			vec4 bx = atProjAt(vec2(33.0 + id - r * 4.0, r));
			if (bx.x < t1.x && bx.z > t0.x && bx.y < t1.y && bx.w > t0.y)
				acc += bitv;
			bitv *= 2.0;
		}
		if (comp == 0)
			m.x = acc;
		else if (comp == 1)
			m.y = acc;
		else if (comp == 2)
			m.z = acc;
		else
			m.w = acc;
	}
	return m;
}

vec3 at_colour(float depth, float cp)
{
	float h = atPalette + iHuePhase + 0.35;
	vec3 nearC = 0.5 + 0.5 * cos(6.2832 * (h + cp * 0.55 + vec3(0.0, 0.33, 0.67)));
	vec3 farC = 0.5 + 0.5 * cos(6.2832 * (h + 0.5 + cp * 0.2 + vec3(0.0, 0.33, 0.67)));
	vec3 c = mix(nearC, farC, 0.6 * smoothstep(0.3, 0.9, depth));
	float l = luma(c);
	return max(mix(vec3(l, l, l), c, 1.5), vec3(0.0, 0.0, 0.0));
}

vec4 atDraw(vec2 uv)
{
	vec4 acc = atLight(uv);
	float fade = mix(0.97, 0.995, trailLen);
	acc.rgb *= fade;
	// longer trails hold more light: deposit less so the figure keeps its fine threads instead of burning out
	float dep = 0.13 * sqrt((1.0 - fade) / 0.0175);
	float asp = atLightSize.x / atLightSize.y;
	vec2 sc = vec2(asp, 1.0) * atLightSize.y; // uv -> light texels
	float wid = mix(0.6, 1.1, lineGlow) * (1.0 + 0.4 * clamp(iHat, 0.0, 1.0));
	// only the chunks listed for this pixel's tile are searched; per polyline the nearest point wins
	// (one glow per line, so joints never double up into beads)
	vec2 tile = min(floor(uv * vec2(40.0, 24.0)), vec2(39.0, 23.0));
	vec4 mask = atProjAt(vec2(tile.x, 24.0 + tile.y));
	float curRow = -1.0;
	float best = 9.0;
	float bdepth = 0.0;
	float bon = 0.0;
	float bcp = 0.0;
	for (int comp = 0; comp < 4; comp++) {
		float mm = comp == 0 ? mask.x : (comp == 1 ? mask.y : (comp == 2 ? mask.z : mask.w));
		for (int bit = 0; bit < 24; bit++) {
			if (mm < 0.5)
				break;
			float on = rc_mod(mm, 2.0);
			mm = floor(mm * 0.5);
			if (on < 0.5)
				continue;
			float id = float(comp) * 24.0 + float(bit);
			float fr = floor(id / 4.0);
			float k0 = (id - fr * 4.0) * 8.0;
			if (fr != curRow) {
				if (curRow >= 0.0) {
					float br = mix(1.0, mix(1.0, 0.22, depthFog), smoothstep(0.2, 0.9, bdepth)) * bon;
					acc.rgb += at_colour(bdepth, bcp) * exp(-best / (wid * wid)) * dep * br;
				}
				curRow = fr;
				best = 9.0;
			}
			vec4 a = atProjAt(vec2(k0, fr));
			for (int k = 1; k < 9; k++) {
				vec4 b = atProjAt(vec2(k0 + float(k), fr));
				vec2 pa = (uv - a.xy) * sc;
				vec2 ba = (b.xy - a.xy) * sc;
				float t = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
				vec2 d = pa - ba * t;
				float dd = dot(d, d);
				if (dd < best) {
					best = dd;
					bdepth = mix(a.z, b.z, t);
					bon = step(0.0, a.w) * step(0.0, b.w);
					bcp = mix(abs(a.w), abs(b.w), t) - 0.01;
				}
				a = b;
			}
		}
	}
	if (curRow >= 0.0) {
		float br = mix(1.0, mix(1.0, 0.22, depthFog), smoothstep(0.2, 0.9, bdepth)) * bon;
		acc.rgb += at_colour(bdepth, bcp) * exp(-best / (wid * wid)) * dep * br;
	}
	return min(acc, vec4(60.0, 60.0, 60.0, 1.0));
}

// the soft halo, at quarter size: a 4x4 box of the light, smoothed over time
vec4 atBloom(vec2 uv)
{
	vec2 h = atLightTexel * 1.0;
	vec4 b = vec4(0.0, 0.0, 0.0, 0.0);
	for (int j = 0; j < 2; j++) {
		for (int i = 0; i < 2; i++)
			b += atLight(uv + (vec2(float(i), float(j)) * 2.0 - 1.0) * h);
	}
	return mix(atGlow(uv), b * 0.25, 0.6);
}

vec3 at_compose(vec2 uv)
{
	// crisp threads at full resolution: single strands stay fine and coloured, crossings and
	// dense cores climb to white
	vec3 l = atLight(uv).rgb;
	float gain = 1.0 + 0.8 * clamp(iKick, 0.0, 1.0);
	vec3 c = (vec3(1.0, 1.0, 1.0) - exp(-l * 2.6 * gain));
	float dense = luma(l);
	c += vec3(1.0, 0.97, 0.92) * smoothstep(0.6, 2.5, dense) * 0.45;
	// the halo from the quarter-size glow, two radii
	vec2 h = atGlowTexel * 1.5;
	vec3 g = 0.4 * atGlow(uv).rgb + 0.15 * (atGlow(uv + vec2(h.x, 0.0)).rgb + atGlow(uv - vec2(h.x, 0.0)).rgb +
						atGlow(uv + vec2(0.0, h.y)).rgb + atGlow(uv - vec2(0.0, h.y)).rgb);
	vec2 h3 = atGlowTexel * 7.0;
	vec3 halo = atGlow(uv + vec2(h3.x, h3.y)).rgb + atGlow(uv + vec2(-h3.x, h3.y)).rgb + atGlow(uv + vec2(h3.x, -h3.y)).rgb + atGlow(uv - h3).rgb;
	c += (vec3(1.0, 1.0, 1.0) - exp(-g * 2.0 * gain)) * mix(0.2, 0.7, lineGlow);
	c += (vec3(1.0, 1.0, 1.0) - exp(-halo * 0.4 * gain)) * 0.3;
	return c;
}

vec4 generate(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }

vec4 feedback(vec2 uv)
{
	float h = atPalette + iHuePhase;
	vec2 q = (uv - 0.5) * vec2(atLightSize.x / atLightSize.y, 1.0);
	float gh = 0.7 + 0.08 * sin(6.2832 * h);
	vec3 ground = mix(hsv2rgb(vec3(gh, 0.85, 0.2)), hsv2rgb(vec3(gh + 0.1, 0.9, 0.05)), clamp(length(q) * 1.3, 0.0, 1.0));
	vec4 inp = input(uv);
	ground = mix(ground, inp.rgb * 0.5, inputMix * inp.a);
	vec3 c = ground + at_compose(uv);
	vec2 p = rot(uv - 0.5, rotate * afterDrift) / pow(zoom, afterDrift) + 0.5;
	vec3 ghost = prev(p).rgb * (decay - 0.3);
	ghost = hue_rotate(ghost, hueShift * 0.5);
	return vec4(max(c, ghost), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l, l, l), c, saturation) * brightness;
	c = c / (1.0 + 0.15 * c);
	return vec4(c * 1.1, 1.0);
}
