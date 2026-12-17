// Gyroid: a low flight over a crystal of gyroid, the triply periodic minimal surface that builds
// the photonic crystals in butterfly wings, seen as if under a microscope. The crystal's top is
// worn smooth, so its walls show as an endless maze of rounded, glowing lips, and between them
// the smooth saddle walls dive away into interlaced channels, pierced by oval windows onto the
// layers beneath; the maze runs off to a hot horizon under a bold sky. Every surface is a thin
// film of structural colour that shifts (indigo, violet, rose, orange, gold) as it turns toward
// or away from the eye, with white glints where it catches the light; the channels darken with
// depth and the far crystal melts into a glowing haze. The walls can thin to a lace or swell to
// a sponge, and the surface can be eased toward Schwarz's P surface (rounder, cubic channels).
// Generate ray-marches the crystal; the feedback buffer keeps a bloom of the brightest film and
// glints that streams outward with the flight; Output lays the bloom over the picture.
// Core controls: Zoom / Rotate push and twist the bloom (Zoom outward = it streams past like
// speed), Decay sets how long it trails, Hue Shift turns the film's colours, Input Mix shows the
// input in the film.
// Macros: 1 flight speed, 2 wall thickness, 3 cell size (lens), 4 palette (film thickness), 5 film
// shimmer, 6 haze depth, 7 bloom, 8 weave (the flight's sway and roll).

// @group Flight
uniform float gySpeed = 0.5; // @range 0 1 @macro 1 @label "Flight Speed"
uniform float gyWall = 0.5; // @range 0 1 @macro 2 @label "Wall Thickness"
uniform float gyCell = 0.5; // @range 0 1 @macro 3 @label "Cell Size"
uniform float gyPalette = 0.5; // @range 0 1 @macro 4 @label "Palette (Film Thickness)"
uniform float gyShimmer = 0.5; // @range 0 1 @macro 5 @label "Film Shimmer"
uniform float gyFog = 0.5; // @range 0 1 @macro 6 @label "Fog Depth"
uniform float gyBloom = 0.5; // @range 0 1 @macro 7 @label "Bloom"
uniform float gyWeave = 0.5; // @range 0 1 @macro 8 @label "Weave"
// @group Surface
uniform float gyShape = 0.0; // @range 0 1 @step 0.01 @label "Shape (Gyroid > Schwarz P)"
uniform float gyFogHue = 0.72; // @range 0 1 @step 0.01 @label "Fog Colour"
uniform float gyGlint = 0.7; // @range 0 1 @step 0.05 @label "Glints"
uniform float gyHeight = 0.5; // @range 0 1 @step 0.05 @label "Flight Height"

// the surface's field (gyroid eased toward Schwarz P) in w and its gradient in xyz
vec4 gy_field(vec3 p)
{
	vec3 s = sin(p);
	vec3 c = cos(p);
	float g = dot(s, c.yzx);
	vec3 gg = vec3(c.x * c.y - s.z * s.x, c.y * c.z - s.x * s.y, c.z * c.x - s.y * s.z);
	float pp = (c.x + c.y + c.z) * 0.6;
	vec3 pg = -s * 0.6;
	return vec4(mix(gg, pg, gyShape), mix(g, pp, gyShape));
}

float gy_th()
{
	return 0.12 + 0.4 * gyWall;
}

// the crystal: a slab of gyroid walls below y = 0, its top sanded smooth into rounded lips.
// w = distance (in the crystal's units: a cell is 2 pi across), xyz = gradient of the walls; grow
// thickens the walls (far away, so the narrowest gaps close before they shimmer)
vec4 gy_map(vec3 p, float grow)
{
	vec4 f = gy_field(p);
	float ds = (abs(f.w) - gy_th() - grow) / (length(f.xyz) + 0.15);
	float dt = p.y;
	float k = 0.12;
	float h = clamp(0.5 + 0.5 * (dt - ds) / k, 0.0, 1.0);
	return vec4(f.xyz * sign(f.w), mix(ds, dt, h) + k * h * (1.0 - h));
}

vec3 gy_cam(float T)
{
	float w = 0.3 + 1.2 * gyWeave;
	return vec3(T * 0.8 + w * sin(T * 0.13), 1.2 + 2.0 * gyHeight + 0.6 * sin(T * 0.21), T * 0.6 + w * sin(T * 0.11 + 1.0));
}

// thin-film interference: optical thickness in units of 500 nm, cos of the angle inside the film
vec3 gy_film(float thick, float ct)
{
	vec3 ph = 2.0 * thick * ct * vec3(500.0 / 650.0, 500.0 / 540.0, 500.0 / 450.0);
	vec3 c = 0.5 - 0.5 * cos(6.2832 * ph);
	// structural colour is vivid: push the interference colours toward their pure hues
	return smoothstep(vec3(0.1), vec3(0.9), c);
}

vec3 gy_fogCol(vec3 rd, vec3 fw)
{
	float a = dot(rd, fw);
	float h = gyFogHue + iHuePhase * 0.5;
	vec3 top = hsv2rgb(vec3(fract(h), 0.9, 0.35));
	vec3 mid = hsv2rgb(vec3(fract(h + 0.1), 0.8, 0.8));
	vec3 hot = hsv2rgb(vec3(fract(h + 0.2), 0.55, 1.0));
	vec3 c = mix(hot, mid, smoothstep(-0.05, 0.08, rd.y));
	return mix(c, top, smoothstep(0.06, 0.3, rd.y));
}

vec3 gy_shade(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 q = (uv - 0.5) * vec2(asp, -1.0);
	float T = iTime * (0.05 + 0.5 * gySpeed) + 4.0;
	vec3 ro = gy_cam(T);
	vec3 ah = gy_cam(T + 3.0);
	vec3 fw = normalize(vec3(ah.x - ro.x, -1.1, ah.z - ro.z));
	float roll = (0.05 + 0.3 * gyWeave) * sin(T * 0.07);
	vec3 rt = normalize(cross(fw, vec3(sin(roll), cos(roll), 0.0)));
	vec3 up = cross(rt, fw);
	vec3 rd = normalize(fw + (q.x * rt + q.y * up) * mix(1.1, 0.6, gyCell));
	vec3 fogC = gy_fogCol(rd, fw);
	float tmax = 30.0 + 30.0 * gyFog;
	float t = 0.0;
	float hit = 0.0;
	// start at the slab's top
	if (rd.y < 0.0)
		t = max((ro.y - 0.4) / -rd.y, 0.0);
	else
		t = tmax + 1.0;
	vec4 m = vec4(0.0);
	for (int i = 0; i < 110; i++) {
		if (t > tmax)
			break;
		m = gy_map(ro + rd * t, t * 0.012);
		if (m.w < 0.001 * t) {
			hit = 1.0;
			break;
		}
		t += m.w * 0.9;
	}
	vec3 col = fogC;
	if (hit > 0.5 || (t < tmax && m.w < 0.08)) {
		vec3 p = ro + rd * t;
		float e = 0.002 + 0.0008 * t;
		float gw = t * 0.012;
		vec3 n = normalize(vec3(1.0, -1.0, -1.0) * gy_map(p + vec3(e, -e, -e), gw).w
			+ vec3(-1.0, -1.0, 1.0) * gy_map(p + vec3(-e, -e, e), gw).w
			+ vec3(-1.0, 1.0, -1.0) * gy_map(p + vec3(-e, e, -e), gw).w
			+ vec3(1.0, 1.0, 1.0) * gy_map(p + vec3(e, e, e), gw).w);
		float ct = clamp(-dot(n, rd), 0.0, 1.0);
		float sh = 0.3 + 0.7 * gyShimmer;
		float thick = 0.55 + 0.5 * gyPalette + 0.1 * sin(p.x * 0.37 + p.z * 0.23 + iTime * 0.25 * sh)
			+ 0.07 * sh * sin(dot(p, vec3(0.9, -1.1, 0.7)) - iTime * 0.4 * sh) + iHuePhase;
		vec3 film = gy_film(thick, 0.3 + 0.7 * ct);
		// deeper in the slab is darker
		float depth = clamp(-p.y / 2.5, 0.0, 1.0);
		float ao = clamp(gy_map(p + n * 0.3, gw).w / 0.3, 0.0, 1.0);
		ao = (0.3 + 0.7 * ao) * (1.0 - 0.85 * depth);
		vec3 ld = normalize(vec3(0.4, 0.8, 0.3));
		float dif = max(dot(n, ld), 0.0);
		vec3 hv = normalize(ld - rd);
		float glint = pow(max(dot(n, hv), 0.0), 60.0) * (0.3 + 2.0 * gyGlint);
		float fres = pow(1.0 - ct, 3.0);
		vec3 c = film * (0.15 + 0.95 * dif) * ao + film * fres * 0.6 * ao + vec3(1.0, 0.97, 0.93) * glint * ao * (1.0 - depth);
		if (inputMix > 0.0) {
			vec4 inp = input(uv);
			c = mix(c, inp.rgb * (0.5 + film), inputMix * inp.a * 0.5);
		}
		float fd = 1.0 - exp(-t * (0.05 - 0.035 * gyFog));
		col = mix(c, fogC, fd);
	}
	return col;
}

vec4 generate(vec2 uv)
{
	return vec4(gy_shade(uv), 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	// the bloom streams outward from the line of flight
	float push = 1.0 + (0.003 + 0.01 * gySpeed) * f60;
	vec2 p = rot(uv - 0.5, rotate) / (zoom * push) + 0.5;
	vec3 c = prev(p).rgb * pow(decay * mix(0.8, 0.95, gyBloom), f60);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	vec3 bright = max(gen(uv).rgb - vec3(0.85), vec3(0.0));
	return vec4(min(max(c, bright), vec3(3.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec2 px = 1.0 / iResolution;
	vec3 c = gen(uv).rgb;
	vec3 b = (prev(uv + vec2(px.x * 3.0, px.y)).rgb + prev(uv - vec2(px.x * 3.0, px.y)).rgb
		+ prev(uv + vec2(-px.x, px.y * 3.0)).rgb + prev(uv - vec2(-px.x, px.y * 3.0)).rgb) * 0.25;
	c += b * (0.1 + 0.7 * gyBloom);
	c = c / (1.0 + 0.2 * max(c - vec3(0.85), vec3(0.0)));
	float lm = luma(c);
	c = mix(vec3(lm), c, saturation) * brightness;
	return vec4(c, 1.0);
}
