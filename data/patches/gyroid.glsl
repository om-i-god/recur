// Gyroid: a gyroid sculpture, shown the way designers show it: the gyroid, the triply periodic
// minimal surface that builds the photonic crystals in butterfly wings, cut into a ball like a
// 3D-printed gyroid sphere, its thin walls interlocking into two labyrinths of smooth channels
// that open as round, saddle-shaped windows all over the ball. It turns slowly on a studio
// backdrop, cast in iridescent thin-film metal that shifts (gold, rose, violet, blue, green) as
// each wall turns toward or away from the eye, mirroring the studio's softboxes in crisp
// highlights, darkening into soft occlusion deep in the channels, and laying a soft shadow on the
// floor. The walls breathe slowly thinner and thicker, and the surface can be morphed from
// Schwarz's P (round, cubic channels) through the gyroid to Schwarz's D (diamond lattice).
// Generate shows the sculpture, ray-marched inside its bounding sphere into a buffer half a frame
// at a time, and the floor under it; the
// feedback buffer keeps a bloom of the brightest highlights that trails as the ball turns; Output
// lays the bloom over the picture.
// Core controls: Zoom / Rotate push and twist the bloom, Decay sets how long it trails, Hue Shift
// turns the film's colours, Input Mix shows the input on the backdrop and mirrored in the metal.
// Macros: 1 turn speed, 2 wall thickness, 3 cell size, 4 palette (film thickness), 5 surface
// (Schwarz P > gyroid > Schwarz D), 6 breathing, 7 bloom, 8 camera distance.

// @group Sculpture
uniform float gySpeed = 0.5; // @range 0 1 @macro 1 @label "Turn Speed"
uniform float gyWall = 0.5; // @range 0 1 @macro 2 @label "Wall Thickness"
uniform float gyCell = 0.5; // @range 0 1 @macro 3 @label "Cell Size"
uniform float gyPalette = 0.5; // @range 0 1 @macro 4 @label "Palette (Film Thickness)"
uniform float gySurface = 0.5; // @range 0 1 @macro 5 @label "Surface (Schwarz P > Gyroid > Schwarz D)"
uniform float gyBreath = 0.5; // @range 0 1 @macro 6 @label "Breathing"
uniform float gyBloom = 0.5; // @range 0 1 @macro 7 @label "Bloom"
uniform float gyDist = 0.5; // @range 0 1 @macro 8 @label "Camera Distance"
// @group Studio
uniform float gyBgHue = 0.72; // @range 0 1 @step 0.01 @label "Backdrop Colour"
uniform float gyMetal = 0.6; // @range 0 1 @step 0.05 @label "Mirror Shine"
uniform float gyShadow = 0.7; // @range 0 1 @step 0.05 @label "Shadow"
uniform float gyTilt = 0.35; // @range 0 1 @step 0.05 @label "Camera Height"
uniform float gyShape = 0.0; // @range 0 1 @step 0.05 @label "Shape (Ball > Rounded Cube)"

// the triply periodic field (w) and its gradient (xyz): Schwarz P at 0, the gyroid at 0.5,
// Schwarz D at 1
vec4 gy_field(vec3 p)
{
	vec3 s = sin(p);
	vec3 c = cos(p);
	vec4 g = vec4(c.x * c.y - s.z * s.x, c.y * c.z - s.x * s.y, c.z * c.x - s.y * s.z, dot(s, c.yzx));
	float u = gySurface * 2.0;
	if (u <= 1.0) {
		vec4 pp = vec4(-s, c.x + c.y + c.z) * 0.62;
		return mix(pp, g, smoothstep(0.0, 1.0, u));
	}
	vec4 d = vec4(c.x * s.y * s.z + c.x * c.y * c.z - s.x * s.y * c.z - s.x * c.y * s.z,
		s.x * c.y * s.z - s.x * s.y * c.z + c.x * c.y * c.z - c.x * s.y * s.z,
		s.x * s.y * c.z - s.x * c.y * s.z - c.x * s.y * s.z + c.x * c.y * c.z,
		s.x * s.y * s.z + s.x * c.y * c.z + c.x * s.y * c.z + c.x * c.y * s.z) * 0.85;
	return mix(g, d, smoothstep(0.0, 1.0, u - 1.0));
}

float gy_k()
{
	return mix(9.0, 5.6, gyCell);
}

float gy_th()
{
	float b = sin(iTime * 0.4) * 0.5 + 0.5 * sin(iTime * 0.23 + 1.0);
	return (0.14 + 0.3 * gyWall) * (1.0 + 0.35 * gyBreath * b);
}

// the outline it is cut to: a ball, rounding toward a cube
float gy_outline(vec3 p)
{
	float r = 1.0;
	float ball = length(p) - r;
	vec3 q = abs(p) - vec3(0.78);
	float cube = length(max(q, vec3(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0) - 0.12;
	return mix(ball, cube, gyShape);
}

// the turning sculpture's frame
vec3 gy_turn(vec3 p)
{
	float a = iTime * (0.03 + 0.3 * gySpeed);
	p.xz = rot(p.xz, a);
	p.xy = rot(p.xy, 0.35 * sin(a * 0.7));
	return p;
}

// distance to the sculpture: the surface's wall (field / gradient, a true distance bound) cut by
// the outline with a slightly rounded edge
float gy_map(vec3 p)
{
	vec3 q = gy_turn(p);
	float k = gy_k();
	vec4 f = gy_field(q * k);
	float dw = (abs(f.w) / max(length(f.xyz), 0.35) - gy_th()) / k;
	float dc = gy_outline(q);
	float sk = 0.02;
	float h = clamp(0.5 + 0.5 * (dc - dw) / sk, 0.0, 1.0);
	return mix(dw, dc, h) + sk * h * (1.0 - h);
}

vec3 gy_film(float thick, float ct)
{
	vec3 ph = 2.0 * thick * ct * vec3(500.0 / 650.0, 500.0 / 540.0, 500.0 / 450.0);
	vec3 c = 0.5 - 0.5 * cos(6.2832 * ph);
	return smoothstep(vec3(0.05), vec3(0.95), c);
}

// the studio: a seamless cyclorama in the backdrop colour, softboxes overhead and to the side
vec3 gy_studio(vec3 d)
{
	float h = gyBgHue + iHuePhase * 0.5;
	vec3 lo = hsv2rgb(vec3(fract(h), 0.85, 0.35));
	vec3 hi = hsv2rgb(vec3(fract(h + 0.08), 0.7, 0.95));
	vec3 c = mix(lo, hi, smoothstep(-0.3, 0.6, d.y));
	c += vec3(1.0, 0.97, 0.92) * smoothstep(0.82, 0.9, dot(d, normalize(vec3(-0.5, 0.8, 0.3)))) * 2.5;
	c += hsv2rgb(vec3(fract(h + 0.45), 0.6, 1.0)) * smoothstep(0.8, 0.9, dot(d, normalize(vec3(0.9, 0.1, -0.4)))) * 1.4;
	return c;
}

float gy_softShadow(vec3 ro, vec3 rd, float steps)
{
	float res = 1.0;
	float t = 0.02;
	for (int i = 0; i < 18; i++) {
		if (float(i) >= steps)
			break;
		float h = gy_map(ro + rd * t);
		res = min(res, 10.0 * h / t);
		t += clamp(h, 0.04, 0.25);
		if (res < 0.02 || t > 3.0)
			break;
	}
	return clamp(res, 0.0, 1.0);
}

vec3 gy_shade(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, -1.0);
	float ca = 0.15 + 0.6 * gyTilt;
	float cd = mix(4.9, 3.3, gyDist);
	vec3 ro = vec3(0.0, cd * sin(ca), -cd * cos(ca));
	vec3 ta = vec3(0.0, -0.08, 0.0);
	vec3 fw = normalize(ta - ro);
	vec3 rt = normalize(cross(fw, vec3(0.0, 1.0, 0.0)));
	vec3 up = cross(rt, fw);
	vec3 rd = normalize(fw * 1.55 + q.x * rt + q.y * up);
	vec3 ld = normalize(vec3(-0.5, 0.8, 0.3));
	float floorY = -1.12;
	float h = gyBgHue + iHuePhase * 0.5;
	vec4 inp = input(uv);

	// the backdrop and the floor
	vec3 col = gy_studio(rd);
	col = mix(col, inp.rgb, inputMix * inp.a * 0.7);
	float tf = rd.y < 0.0 ? (floorY - ro.y) / rd.y : 1e5;
	// the sculpture's bounding sphere
	float b = dot(ro, rd);
	float rb = mix(1.03, 1.5, gyShape);
	float disc = b * b - (dot(ro, ro) - rb * rb);
	float hit = 0.0;
	float t = 0.0;
	if (disc > 0.0) {
		float sq = sqrt(disc);
		t = max(-b - sq, 0.0);
		float tEnd = -b + sq;
		float stepCap = gy_th() / gy_k() * 1.3;
		for (int i = 0; i < 110; i++) {
			float d = gy_map(ro + rd * t);
			if (d < 0.0004 * t) {
				hit = 1.0;
				break;
			}
			// capped below the wall's thickness, so a grazing ray never jumps clean over a wall
			t += min(d * 0.85, stepCap);
			if (t > tEnd)
				break;
		}
	}
	if (hit < 0.5 && tf < 1e4) {
		// the floor: the backdrop's colour, with the sculpture's soft shadow and a contact shade
		vec3 p = ro + rd * tf;
		vec3 fc = hsv2rgb(vec3(fract(h + 0.02), 0.8, 0.55)) * (0.85 + 0.15 * smoothstep(4.0, 0.0, length(p.xz)));
		float sh = 1.0;
		// the ball's soft shadow (worked out for the outline, not marched through the walls)
		// how close the ray toward the light passes the ball's centre, widening with distance
		float bb = dot(p, ld);
		float miss = sqrt(max(dot(p, p) - bb * bb, 0.0));
		if (bb < 0.0)
			sh = smoothstep(0.5, 1.0 + 0.25 * -bb, miss);
		float contact = smoothstep(0.0, 1.3, length(p.xz));
		fc *= mix(1.0, (0.35 + 0.65 * sh) * (0.55 + 0.45 * contact), gyShadow);
		col = mix(fc, col, smoothstep(4.0, 9.0, tf));
	}
	if (hit > 0.5) {
		vec3 p = ro + rd * t;
		float e = 0.0005 + 0.0003 * t;
		vec3 n = normalize(vec3(1.0, -1.0, -1.0) * gy_map(p + vec3(e, -e, -e))
			+ vec3(-1.0, -1.0, 1.0) * gy_map(p + vec3(-e, -e, e))
			+ vec3(-1.0, 1.0, -1.0) * gy_map(p + vec3(-e, e, -e))
			+ vec3(1.0, 1.0, 1.0) * gy_map(p + vec3(e, e, e)));
		float ct = clamp(-dot(n, rd), 0.0, 1.0);
		// occlusion: a few steps out along the normal; the channels' depths go dark
		float ao = 0.0;
		for (int j = 1; j <= 2; j++) {
			float hh = 0.03 * float(j);
			ao += (hh - gy_map(p + n * hh)) / hh;
		}
		ao = clamp(1.0 - ao * 0.4, 0.0, 1.0);
		ao *= 0.35 + 0.65 * smoothstep(0.2, 0.95, length(gy_turn(p)));
		float sh = gy_softShadow(p + n * 0.003, ld, 8.0);
		vec3 qp = gy_turn(p);
		float thick = 0.32 + 0.45 * gyPalette + 0.12 * sin(qp.x * 2.3 + qp.y * 1.7 + iTime * 0.2) + iHuePhase;
		vec3 film = gy_film(thick, 0.35 + 0.65 * ct);
		vec3 refl = reflect(rd, n);
		vec3 env = gy_studio(refl);
		env = mix(env, inp.rgb * 1.2, inputMix * inp.a * 0.5);
		float dif = max(dot(n, ld), 0.0) * (0.25 + 0.75 * sh);
		float fres = 0.3 + 0.7 * pow(1.0 - ct, 4.0);
		vec3 c = film * (0.22 + 0.9 * dif) * ao;
		c += env * film * (0.4 + 0.9 * gyMetal) * fres * ao;
		float sp = pow(max(dot(refl, ld), 0.0), 80.0) * sh;
		c += vec3(1.0, 0.97, 0.93) * sp * 1.6 * ao;
		col = c;
	}
	return col;
}

// The picture is kept in a full-size buffer and half its 16-texel tiles (a checkerboard) are
// redrawn each frame, the other half the next, each at most once per frame (w holds the frame it
// was drawn in): the ball turns far less than a texel in a frame, so the tiles never show.
// @state gyScene 1 full
// @step gy_render -> gyScene
vec4 gy_render(vec2 uv)
{
	vec4 old = gyScene(uv);
	if (abs(old.w - (iFrame + 1.0)) < 0.5)
		return old;
	vec2 tile = floor(uv * gySceneSize / 16.0);
	if (old.w > 0.5 && fract((tile.x + tile.y + iFrame) * 0.5) > 0.25)
		return old;
	return vec4(gy_shade(uv), iFrame + 1.0);
}

vec4 generate(vec2 uv)
{
	return vec4(gyScene(uv).rgb, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 c = prev(p).rgb * pow(decay * mix(0.8, 0.94, gyBloom), f60);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	vec3 bright = max(gen(uv).rgb - vec3(0.95), vec3(0.0));
	return vec4(min(max(c, bright), vec3(3.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	vec3 c = gen(uv).rgb;
	vec3 b = (prev(uv + vec2(px.x * 2.5, px.y)).rgb + prev(uv - vec2(px.x * 2.5, px.y)).rgb
		+ prev(uv + vec2(-px.x, px.y * 2.5)).rgb + prev(uv - vec2(-px.x, px.y * 2.5)).rgb) * 0.25;
	c += b * (0.1 + 0.7 * gyBloom);
	c = c / (1.0 + 0.2 * max(c - vec3(0.85), vec3(0.0)));
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
