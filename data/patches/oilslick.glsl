// Oil Slick: a film of oil spreading over dark wet asphalt at night. Where the film lies, light
// interferes in it and paints the true thin-film colour sequence: from the black, silver and
// straw of the thinnest edges through gold, magenta and violet to peacock blue, teal and green,
// over and over in fine bands where the film is thick. The film flows, swirls and folds on itself,
// its bands drawing out into marbled filaments. Between the slicks the wet road shows: dark blue
// asphalt with glints on its stones, and the whole surface is glossy, mirroring a deep night sky
// and the long smeared reflections of street lights, brighter toward the top where the road
// recedes and the reflection grows.
// The feedback buffer (float) holds the film's thickness (a half-size state buffer holds the
// fresh pattern): each frame it is carried along a slow curling
// flow and relaxes toward a freshly warped pattern, so the bands fold and marble.
// Core controls: Zoom spreads the film outward from the centre (below 1 draws it in), Rotate
// turns it, Decay sets how long folded filaments last before relaxing, Hue Shift turns the
// film's colours, Input Mix shows the input reflected in the wet road.
// Macros: 1 flow, 2 film thickness (how many colour orders), 3 swirl, 4 iridescence, 5 band
// scale, 6 gloss, 7 coverage, 8 tilt (how far the road recedes).

// @group Film
uniform float flow = 0.5; // @range 0 1 @macro 1 @label "Flow"
uniform float thickness = 0.5; // @range 0 1 @macro 2 @label "Film Thickness"
uniform float swirl = 0.5; // @range 0 1 @macro 3 @label "Swirl"
uniform float iridescence = 0.5; // @range 0 1 @macro 4 @label "Iridescence"
uniform float bandScale = 0.5; // @range 0 1 @macro 5 @label "Band Scale"
uniform float gloss = 0.5; // @range 0 1 @macro 6 @label "Gloss"
uniform float coverage = 0.5; // @range 0 1 @macro 7 @label "Coverage"
uniform float tilt = 0.5; // @range 0 1 @macro 8 @label "Tilt"
// @group Road
uniform float lights = 0.6; // @range 0 1 @step 0.05 @label "Street Lights"
uniform float glints = 0.5; // @range 0 1 @step 0.05 @label "Stone Glints"
uniform float skyHue = 0.68; // @range 0 1 @step 0.01 @label "Sky Hue"

float os_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float os_fbm(vec2 p)
{
	float a = noise(p) * 0.5;
	p = rot(p, 0.7) * 2.03 + 1.7;
	a += noise(p) * 0.28;
	p = rot(p, 0.7) * 2.01 + 3.1;
	a += noise(p) * 0.15;
	return a / 0.93;
}

// screen -> road plane: xy = ground position, z = distance (for the fresnel)
vec3 os_ground(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float ys = 0.5 - uv.y;
	float hz = mix(3.0, 0.62, tilt);
	float z = 1.0 / (hz - ys);
	float z0 = 1.0 / (hz + 0.5);
	return vec3((uv.x - 0.5) * asp * z / z0, (z - z0) / z0 + ys * 0.0, z / z0);
}

// the film thickness the flow relaxes toward, in hundreds of nm
float os_thick(vec2 g)
{
	float t = iTime * (0.02 + 0.12 * flow);
	vec2 q = g * mix(5.0, 2.0, bandScale);
	vec2 w = vec2(os_fbm(q * 0.7 + vec2(t, -t * 0.6)), os_fbm(q * 0.7 + vec2(5.2 - t * 0.7, 1.3 + t * 0.4)));
	vec2 q2 = q + (w - 0.5) * (0.8 + 3.0 * swirl);
	float body = os_fbm(q2 + vec2(-t * 0.3, t * 0.2)) + 0.3 * noise(q2 * 3.3 - vec2(t * 0.5, 0.0));
	body = smoothstep(0.2, 1.05, body);
	// slicks: patches of film with clean road between
	float m = os_fbm(g * 1.5 + vec2(11.0 + t * 0.15, 4.0 - t * 0.08) + (w - 0.5) * 0.7);
	float cov = mix(0.68, 0.44, coverage);
	float mask = smoothstep(cov, cov + 0.1, m);
	// the rim thins fast through black, silver and straw; inside, the film is thick enough to colour
	float rim = smoothstep(0.0, 0.12, mask);
	return rim * 2.9 + mask * (2.0 + 7.0 * thickness) * body;
}

// colour reflected by an oil film d (hundreds of nm) thick on water: a few wavelengths of the
// visible spectrum, each interfering with itself, summed through rough colour-matching curves
vec3 os_film(float d)
{
	// sum of 0.5 - 0.5 cos(2 pi * 2 n d / lambda) over the visible wavelengths (400 to 700 nm in
	// 33 nm steps), weighted by the colour-matching curves and normalised; the weights and phase
	// rates are precomputed (the 700 nm term is too small to see)
	vec3 c = vec3(0.5);
	c -= 0.5 * cos(d * 4.555309) * vec3(0.00844, 0.0, 0.02174);
	c -= 0.5 * cos(d * 4.205224) * vec3(0.1256, 0.00038, 0.37131);
	c -= 0.5 * cos(d * 3.905109) * vec3(0.03976, 0.01372, 0.53955);
	c -= 0.5 * cos(d * 3.644976) * vec3(0.00101, 0.1412, 0.0667);
	c -= 0.5 * cos(d * 3.417336) * vec3(0.02385, 0.41337, 0.0007);
	c -= 0.5 * cos(d * 3.216458) * vec3(0.19237, 0.3442, 0.0);
	c -= 0.5 * cos(d * 3.037886) * vec3(0.38793, 0.08152, 0.0);
	c -= 0.5 * cos(d * 2.878098) * vec3(0.1956, 0.00549, 0.0);
	c -= 0.5 * cos(d * 2.734279) * vec3(0.02466, 0.00011, 0.0);
	c -= 0.5 * cos(d * 2.60415) * vec3(0.00078, 0.0, 0.0);
	// a real film is pale; push it toward the jewel colours it reads as
	float l = luma(c);
	c = max(vec3(l) + (c - vec3(l)) * (1.5 + 1.2 * iridescence), vec3(0.0));
	return c;
}

vec3 os_sky(vec2 r)
{
	// r: reflected direction mapped to the sky (x across, y up from the horizon)
	vec3 top = hsv2rgb(vec3(fract(skyHue), 0.8, 0.22));
	vec3 low = hsv2rgb(vec3(fract(skyHue - 0.08), 0.55, 0.5));
	return mix(low, top, smoothstep(0.0, 0.9, r.y));
}

// the fresh film pattern the flow relaxes toward is smooth, so it is worked out at half size
// @state osTarget 0.5
// @step os_target -> osTarget
// (with the slow curling flow that carries the film: the curl of a drifting noise field)
vec4 os_target(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float t = iTime * 0.05;
	vec2 q = vec2(uv.x * asp, uv.y) * 2.2;
	float e = 0.02;
	float n0 = noise(q + vec2(t, 0.0));
	float nx = noise(q + vec2(t + e, 0.0));
	float ny = noise(q + vec2(t, e));
	vec2 v = vec2(ny - n0, -(nx - n0)) / e;
	return vec4(os_thick(os_ground(uv).xy), v, 1.0);
}

// the road's slow undulation and mottling are smooth too: half size
// @state osRoad 0.5
// @step os_road -> osRoad
vec4 os_road(vec2 uv)
{
	vec2 gp = os_ground(uv).xy * 34.0;
	return vec4(noise(gp * 0.25 + 9.0), noise(gp * 0.25 + 3.0), noise(gp * 0.4), 1.0);
}

// the sky and the street lights the wet road mirrors: half size
// @state osEnv 0.5
// @step os_env -> osEnv
vec4 os_env(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	float t = iTime;
	vec2 nrm = (osRoad(uv).rg - 0.5) * 0.018;
	float yr = clamp(1.0 - uv.y, 0.0, 1.0);
	vec2 rdir = vec2((uv.x - 0.5) * asp + nrm.x * 3.0, 1.0 - yr + nrm.y * 3.0);
	vec3 env = os_sky(vec2(rdir.x, rdir.y * 0.8));
	// street lights: long vertical smears of light down the wet road
	vec3 slc = vec3(0.0);
	for (int i = 0; i < 4; i++) {
		float fi = float(i);
		float lx = (fi - 1.5) * 0.48 + 0.08 * sin(fi * 2.3);
		float dx = (uv.x - 0.5) * asp - lx + nrm.x * 1.5 + 0.004 * sin(uv.y * 60.0 + t + fi);
		float fall = smoothstep(1.15, 0.0, uv.y) * (0.6 + 0.4 * yr);
		float s = exp(-dx * dx * 900.0) * fall + exp(-dx * dx * 60.0) * fall * 0.25;
		vec3 lc = fi == 1.0 || fi == 3.0 ? vec3(1.0, 0.55, 0.18) : vec3(0.95, 0.75, 1.0);
		slc += lc * s;
	}
	return vec4(env + slc * lights * 1.4, luma(slc));
}

vec4 generate(vec2 uv)
{
	// the film is computed where it is carried, in the float feedback buffer
	return vec4(0.0, 0.0, 0.0, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	float asp = iResolution.x / iResolution.y;
	vec4 tg = osTarget(uv);
	vec2 v = tg.gb * (0.0005 + 0.0022 * flow) * (0.5 + swirl);
	v.x /= asp;
	vec2 p = rot(uv - 0.5, rotate * 0.25) / zoom + 0.5 - v * f60;
	vec4 pr = prev(p);
	float fresh = tg.r;
	if (pr.a < 0.5)
		return vec4(fresh, 0.0, 0.0, 1.0);
	float keep = pow(clamp(decay, 0.0, 0.995), f60);
	return vec4(mix(fresh, pr.r, keep), 0.0, 0.0, 1.0);
}

vec4 output(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec3 g = os_ground(uv);
	float d = prev(uv).r;
	float t = iTime;
	// the road: dark asphalt, its stones raised under a thin skin of water
	vec2 gp = g.xy * 34.0;
	float h1 = noise(gp * 3.0);
	float h2 = noise(gp * 7.3 + 4.0);
	vec4 rd = osRoad(uv);
	float stones = smoothstep(0.55, 0.8, h1 * 0.6 + h2 * 0.4);
	float grain = rd.b * 0.5 + h1 * 0.5;
	vec3 asphalt = vec3(0.016, 0.02, 0.03) * (0.6 + 0.8 * grain) + vec3(0.03, 0.033, 0.04) * stones;
	// the film smooths the surface where it lies
	float wet = smoothstep(0.05, 0.6, d);
	vec2 nrm = (rd.rg - 0.5) * 0.03 * (1.0 - 0.8 * wet);
	// fresnel: the reflection grows as the road recedes
	float yr = clamp(1.0 - uv.y, 0.0, 1.0);
	float fres = mix(0.1, 0.45, pow(yr, 1.8)) * (0.5 + gloss);
	// the sky and the street lights mirrored in the road (smooth: from the half-size buffer)
	vec4 envS = osEnv(uv);
	vec3 env = envS.rgb;
	vec3 slc = vec3(envS.a);
	vec4 inp = input(vec2(uv.x + nrm.x, 1.0 - uv.y + nrm.y));
	env = mix(env, inp.rgb, inputMix * inp.a);
	vec3 c = asphalt * (1.0 - fres) + env * fres * (0.75 + 0.5 * grain);
	// the film: interference colours lit by the sky and the lights
	vec3 fc = os_film(d);
	if (iHuePhase != 0.0)
		fc = hue_rotate(fc, iHuePhase);
	float fmask = smoothstep(0.02, 0.5, d);
	float lit = 0.6 + 0.35 * yr + 0.5 * luma(slc) * lights;
	c = mix(c, c * 0.15 + fc * lit * (0.75 + 0.5 * iridescence) * (0.8 + 0.3 * grain + 0.15 * stones), fmask * 0.95);
	// the gloss on top of the film: the sky and the lights still mirror in it
	c += env * fres * 0.5 * fmask;
	// glints off the raised stones and the film's glossy crests
	float gl = pow(clamp(h1 * 0.55 + h2 * 0.45, 0.0, 1.0), 8.0) * (1.0 - wet);
	c += vec3(0.8, 0.85, 1.0) * gl * glints * 0.3 * (0.3 + yr);
	// the film's own gloss: it swells where it is thick, and its slopes catch the light
	vec2 px = 1.0 / iResolution;
	float dx = prev(uv + vec2(px.x * 2.0, 0.0)).r - prev(uv - vec2(px.x * 2.0, 0.0)).r;
	float dy = prev(uv + vec2(0.0, px.y * 2.0)).r - prev(uv - vec2(0.0, px.y * 2.0)).r;
	vec3 fn = normalize(vec3(-dx, dy, 0.7));
	vec3 hv = normalize(vec3(0.25, 0.75, 1.0));
	float sp = pow(max(dot(fn, hv), 0.0), 60.0) * fmask;
	vec3 hv2 = normalize(vec3(-0.5, 0.3, 1.0));
	float sp2 = pow(max(dot(fn, hv2), 0.0), 120.0) * fmask;
	c += (vec3(1.0, 0.95, 0.9) * sp * 1.2 + vec3(0.7, 0.8, 1.0) * sp2) * gloss * 1.6;
	c = vec3(1.0) - exp(-c * 1.35);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
