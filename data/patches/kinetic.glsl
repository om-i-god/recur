// Kinetic: a kinetic sculpture in a gallery. Hundreds of polished brass discs hang on fine wires
// in a square grid and rise and fall together in smooth travelling waves, so the field forms
// shapes: a swell rolling across it, rings spreading from the middle, crossing ridges, a single
// great dome. Each disc tilts with the slope of the wave under it and is gently domed, so as the
// waves pass, the reflections of the studio's warm light bars and coloured gels roll across the
// field in bright sweeping bands. Seen in perspective from a slowly orbiting camera, with the
// wires catching the light above and a gel-washed gallery behind.
// The sculpture is ray-traced in Generate (one disc per grid cell, walked front to back); a
// one-texel clock keeps the waves' time so Speed glides, and a 23x23 table holds every disc's
// height and slope for the frame; the feedback buffer keeps a short soft motion trail.
// Core controls: Zoom / Rotate drift the motion trail, Decay sets how long the trail lasts, Hue
// Shift turns the gel colours, Input Mix shows the input on the gallery wall and in the discs.
// Macros: 1 wave height, 2 speed, 3 form (which shapes the waves make), 4 gel palette,
// 5 brass to chrome, 6 tilt (how far discs follow the slope), 7 gel light, 8 camera orbit.

// the sculpture's own clock, so Speed changes the pace without jumping the waves
// @state clock 1x1 full
// @state field 23x23 full
// @step tick -> clock
// @step shape -> field

// @group Sculpture
uniform float waveHeight = 0.5; // @range 0 1 @macro 1 @label "Wave Height"
uniform float waveSpeed = 0.5; // @range 0 1 @macro 2 @label "Speed"
uniform float form = 0.5; // @range 0 1 @macro 3 @label "Form"
uniform float knPalette = 0.5; // @range 0 1 @macro 4 @label "Gel Palette"
uniform float metal = 0.5; // @range 0 1 @macro 5 @label "Brass / Chrome"
uniform float tilt = 0.5; // @range 0 1 @macro 6 @label "Disc Tilt"
uniform float gelLight = 0.5; // @range 0 1 @macro 7 @label "Gel Light"
uniform float orbit = 0.5; // @range 0 1 @macro 8 @label "Camera Orbit"
// @group Studio
uniform float discSize = 0.5; // @range 0 1 @step 0.05 @label "Disc Size"
uniform float camHeight = 0.5; // @range 0 1 @step 0.05 @label "Camera Height"
uniform float wires = 0.5; // @range 0 1 @step 0.05 @label "Wires"
uniform float trail = 0.3; // @range 0 1 @step 0.05 @label "Motion Trail"

float kn_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// the sculpture's time runs at Speed's pace
vec4 tick(vec2 uv)
{
	vec4 c = clock(uv);
	return vec4(c.x + iDelta * (0.25 + 1.1 * waveSpeed), 0.0, 0.0, 1.0);
}

float kn_time()
{
	return clockAt(vec2(0.0, 0.0)).x;
}


// four forms the field moves between: travelling swell, spreading rings, crossing ridges, a dome
// that wanders. The weights glide on a slow cycle that Form offsets.
vec4 kn_weights()
{
	float ph = iTime * 0.045 + form * 4.0;
	vec4 w = vec4(0.0);
	w.x = pow(0.5 + 0.5 * cos((ph - 0.0) * 1.5708), 3.0);
	w.y = pow(0.5 + 0.5 * cos((ph - 1.0) * 1.5708), 3.0);
	w.z = pow(0.5 + 0.5 * cos((ph - 2.0) * 1.5708), 3.0);
	w.w = pow(0.5 + 0.5 * cos((ph - 3.0) * 1.5708), 3.0);
	return w / (w.x + w.y + w.z + w.w);
}

// height of the field at grid point g (spacing 1), in grid units, with its slope: (h, dh/dx, dh/dz)
vec3 kn_height(vec2 g, vec4 w, float t)
{
	vec3 h = vec3(0.0);
	// a long swell travelling diagonally, with a second softer one across it
	vec2 a1 = vec2(0.36, 0.22);
	vec2 a2 = vec2(-0.12, 0.3);
	float p1 = dot(g, a1) - t * 1.3;
	float p2 = dot(g, a2) - t * 0.9;
	h += w.x * vec3(sin(p1) * 0.8 + 0.35 * sin(p2), cos(p1) * 0.8 * a1 + cos(p2) * 0.35 * a2);
	// rings spreading from the middle, softening toward the edges
	float r = max(length(g), 0.001);
	float en = exp(-r * r * 0.012);
	float env = 0.55 + 0.45 * en;
	float pr = r * 0.62 - t * 1.6;
	float dr = 0.62 * cos(pr) * env - sin(pr) * 0.45 * en * 0.024 * r;
	h += w.y * vec3(sin(pr) * env, g / r * dr);
	// crossing ridges
	float sx = sin(g.x * 0.42 + t);
	float cz = cos(g.y * 0.38 - t * 0.8);
	h += w.z * 1.15 * vec3(sx * cz, 0.42 * cos(g.x * 0.42 + t) * cz, -0.38 * sx * sin(g.y * 0.38 - t * 0.8));
	// a dome that wanders over the field, with the field sagging round it
	vec2 dc = g - vec2(sin(t * 0.37) * 5.0, cos(t * 0.29) * 4.0);
	float E = exp(-dot(dc, dc) * 0.03) * 2.2;
	h += w.w * vec3(E - 0.6, -0.06 * dc * E);
	return h * (0.45 + 1.6 * waveHeight);
}

// every disc's height and slope, worked out once per frame: texel (i, j) is cell (i - 11, j - 11)
vec4 shape(vec2 uv)
{
	vec2 cell = floor(uv * 23.0) - 11.0;
	return vec4(kn_height(cell, kn_weights(), kn_time()), 1.0);
}

// the studio, as seen in a mirror: dark gallery, a warm key light bar, two coloured gel bars,
// coloured washes low on the walls
vec3 kn_env(vec3 d, vec3 gelA, vec3 gelB, vec3 gelC)
{
	float el = d.y;
	vec3 warm = vec3(1.0, 0.72, 0.38);
	float g = 0.4 + 1.2 * gelLight;
	// the room: gel washes low on the walls, a dark warm ceiling
	float s1 = 0.5 + 0.5 * sin(d.x * 2.6 + d.z * 1.1);
	vec3 wall = mix(gelB, gelA, s1);
	vec3 c = wall * g * 0.22 * smoothstep(0.6, 0.0, el) * smoothstep(-0.5, 0.1, el);
	c += vec3(0.04, 0.03, 0.025);
	// the ceiling glows warm, tinted by the gels from either side
	float side = smoothstep(-0.7, 0.7, d.x * 0.8 + d.z * 0.6);
	vec3 tint = mix(mix(gelA, gelB, side), gelC, 0.35 * smoothstep(0.2, 0.9, d.z));
	vec3 soft = mix(warm, tint, 0.15 + 0.35 * gelLight);
	c += soft * 0.62 * smoothstep(0.0, 0.6, el);
	// light bars: long soft strips crossing the ceiling; the discs that face one light up together
	// three parallel bars overhead, so the reflections sweep across the field as bands
	float kb = dot(d, normalize(vec3(0.94, 0.0, 0.34)));
	float k1 = abs(kb);
	float k2 = abs(kb - 0.42);
	float k3 = abs(kb + 0.42);
	float up = smoothstep(0.05, 0.3, el);
	c += warm * up * (exp(-k1 * k1 * 300.0) * 2.2 + exp(-k1 * 6.0) * 0.3);
	c += gelA * up * g * (exp(-k2 * k2 * 260.0) * 1.8 + exp(-k2 * 6.0) * 0.3);
	c += gelB * up * g * (exp(-k3 * k3 * 260.0) * 1.8 + exp(-k3 * 6.0) * 0.3);
	return c;
}

// the camera: position and basis (ro, forward, right, up packed for the caller)
vec3 kn_campos()
{
	float az = 0.55 + (orbit - 0.5) * 2.6 + 0.25 * sin(iTime * 0.05);
	float hgt = 6.0 + 7.0 * camHeight;
	return vec3(sin(az) * 19.0, hgt, -cos(az) * 19.0);
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 sp = vec2((uv.x - 0.5) * asp, 0.5 - uv.y);
	vec3 ro = kn_campos();
	vec3 look = vec3(0.0, -1.0, 0.0);
	vec3 fw = normalize(look - ro);
	vec3 rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
	vec3 up = cross(fw, rt);
	float fl = 1.25;
	vec3 rd = normalize(fw * fl + rt * sp.x + up * sp.y);
	float pa = 1.0 / (iResolution.y * fl);
	float pal = knPalette - 0.5 + iHuePhase;
	float R = 0.3 + 0.16 * discSize;
	float N = 11.0;
	vec3 brass = mix(vec3(1.0, 0.66, 0.24), vec3(0.93, 0.94, 0.97), metal * metal);

	// the gallery behind: gel-washed walls round the room and a dark polished floor below
	vec3 bg;
	float floorY = -9.0;
	float tw = 1e5;
	if (abs(rd.x) > 0.001)
		tw = min(tw, ((rd.x > 0.0 ? 34.0 : -34.0) - ro.x) / rd.x);
	if (abs(rd.z) > 0.001)
		tw = min(tw, ((rd.z > 0.0 ? 34.0 : -34.0) - ro.z) / rd.z);
	float tf = rd.y < -0.001 ? (floorY - ro.y) / rd.y : 1e5;
	vec3 gA = hsv2rgb(vec3(fract(0.88 + pal), 0.9, 1.0));
	vec3 gB = hsv2rgb(vec3(fract(0.58 + pal), 0.85, 1.0));
	vec3 gC = hsv2rgb(vec3(fract(0.07 + pal), 0.9, 1.0));
	if (tw < tf) {
		vec3 wp = ro + rd * tw;
		float along = wp.x + wp.z;
		// uplights at the foot of the wall throw tall coloured pools
		// each uplight throws a tall soft scallop up the wall, alternating gels
		float cellw = along / 9.0;
		float fc = fract(cellw) - 0.5;
		vec3 wc = mix(gA, gB, step(0.5, fract(floor(cellw) * 0.5)));
		float hgt = (wp.y - floorY) / 20.0;
		float scallop = exp(-fc * fc / (0.015 + 0.12 * hgt)) * exp(-hgt * 2.4);
		bg = wc * (0.05 + 0.5 * scallop) * (0.35 + 1.0 * gelLight);
	} else {
		vec3 fp = ro + rd * tf;
		// the floor mirrors the coloured walls and gets a warm pool of light under the sculpture
		vec3 fr = mix(gA, gB, 0.5 + 0.5 * sin((fp.x + fp.z) * 0.08));
		bg = fr * 0.1 * (0.35 + 1.0 * gelLight) + vec3(1.0, 0.72, 0.45) * 0.12 * exp(-dot(fp.xz, fp.xz) * 0.008);
	}
	vec4 inp = input(uv);
	bg = mix(bg, inp.rgb * 0.8, inputMix * inp.a);

	// walk the grid front to back, one plane of cells at a time along the ray's main axis
	bool useX = abs(rd.x) > abs(rd.z);
	float ra = useX ? ro.x : ro.z;
	float da = useX ? rd.x : rd.z;
	float rb = useX ? ro.z : ro.x;
	float db = useX ? rd.z : rd.x;
	float sg = da > 0.0 ? 1.0 : -1.0;
	vec3 acc = vec3(0.0);
	float A = 0.0;
	float hmax = 2.0 * (0.45 + 1.6 * waveHeight) + R;
	float tk = 0.4 + 1.4 * tilt;
	// how far from a disc's centre height a ray can cross its plane and still meet the disc
	float reach = R * (1.0 + abs(rd.y / da)) + 0.1;
	for (int k = 0; k < 23; k++) {
		float ia = -sg * N + sg * float(k);
		float tp = (ia - ra) / da;
		float yp = ro.y + rd.y * tp;
		// past the field's lowest reach: nothing further along can be hit
		if ((rd.y < 0.0 && yp < -hmax - 1.5) || A > 0.96)
			break;
		if (tp < 0.0 || yp > hmax + 5.0)
			continue;
		float bp = rb + db * tp;
		float ib0 = floor(bp + 0.5);
		float ib1 = ib0 + (bp > ib0 ? 1.0 : -1.0);
		// the neighbouring cell only matters when the ray crosses into its disc within this plane
		float need1 = step(1.0 - R * (1.0 + abs(db / da)) - 0.02, abs(bp - ib0));
		for (int m = 0; m < 2; m++) {
			float ib = m == 0 ? ib0 : ib1;
			if (abs(ib) > N || (m == 1 && need1 < 0.5))
				continue;
			vec2 cell = useX ? vec2(ia, ib) : vec2(ib, ia);
			// rays passing above the field's reach can only meet wires: skip the wave there
			vec3 hh = yp < hmax + 1.0 ? fieldAt(cell + 11.0).xyz : vec3(-50.0, 0.0, 0.0);
			vec3 C = vec3(cell.x, hh.x, cell.y);
			// the wire, from the disc up to the ceiling: drawn behind its disc
			vec2 o2 = ro.xz - C.xz;
			vec2 d2 = rd.xz;
			float tl = -dot(o2, d2) / dot(d2, d2);
			float wd = length(o2 + d2 * tl);
			float wy = ro.y + rd.y * tl;
			float wpx = pa * tl;
			float wire = wires * smoothstep(wpx * 1.2, 0.0, wd) * min(0.012 / max(wpx, 0.001), 1.0) * step(C.y, wy);
			wire *= smoothstep(C.y, C.y + 0.4, wy) * exp(-max(wy - 0.5 * hmax, 0.0) * 0.6) * 0.9;
			// the disc: a plane through C tilted with the wave's slope, cut to radius R; only worth
			// solving when the ray passes this plane near the disc's height
			float cov = 0.0;
			float th = 0.0;
			float rr = 0.0;
			float edge = 0.0;
			float dn = 0.0;
			vec3 q = vec3(0.0);
			vec3 n = vec3(0.0, 1.0, 0.0);
			if (abs(yp - C.y) < reach) {
				n = normalize(vec3(-hh.y * tk, 1.0, -hh.z * tk));
				dn = dot(rd, n);
				th = dot(C - ro, n) / (abs(dn) > 0.0001 ? dn : 0.0001);
				q = ro + rd * th - C;
				rr = length(q);
				edge = pa * th / max(abs(dn), 0.25);
				cov = smoothstep(R + edge, R - edge, rr) * step(0.0, th);
			}
			if (cov < 0.002 && wire < 0.002)
				continue;
			// domed face: the normal leans out toward the rim, so every disc carries a gradient
			vec3 nf = n * (dn > 0.0 ? -1.0 : 1.0);
			vec3 nd = normalize(nf + q * (0.9 / R) * 0.22);
			vec3 rf = reflect(rd, nd);
			float fr = pow(1.0 - clamp(dot(nd, -rd), 0.0, 1.0), 5.0);
			vec3 F = brass + (1.0 - brass) * fr;
			vec3 col = kn_env(rf, gA, gB, gC) * F;
			// a soft machined rim
			col += brass * 0.18 * smoothstep(R - edge * 1.5 - 0.02, R - edge * 0.5, rr);
			col += mix(bg, inp.rgb, inputMix * inp.a) * 0.08 * brass;
			// the wire glints in the key light
			vec3 wcol = mix(vec3(1.0, 0.8, 0.6), brass, 0.4) * 0.7;
			acc += (1.0 - A) * wire * wcol;
			A += (1.0 - A) * wire * 0.6;
			acc += (1.0 - A) * cov * col;
			A += (1.0 - A) * cov;
		}
	}
	// a soft haze over the far field
	vec3 c = A > 0.96 ? acc / A : acc + (1.0 - A) * bg;
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	// the trail holds still at the resting Zoom (1.01) and drifts as Zoom / Rotate move off it
	vec2 p = rot(uv - 0.5, rotate) / (zoom / 1.01) + 0.5;
	vec3 pr = prev(p).rgb;
	if (hueShift != 0.0)
		pr = hue_rotate(pr, hueShift * 0.2);
	float keep = pow(clamp(trail * decay * 0.9, 0.0, 0.95), f60);
	return vec4(mix(gen(uv).rgb, pr, keep), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// a photographic shoulder so the brightest glints burn out cleanly
	c = 1.0 - exp(-c * 1.2);
	vec2 d = uv - 0.5;
	c *= 1.0 - 0.4 * dot(d, d);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
