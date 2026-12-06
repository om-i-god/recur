// Snowflake: snow crystals grown live by Reiter's hexagonal cellular model (2005). Water vapour
// diffuses across a hexagonal lattice; cells that touch ice take vapour in and freeze once they
// hold enough, so the ice grows six-fold from a seed into plates, stars or feathery fern-like
// dendrites, depending on how much vapour is about (beta) and how fast the ice gathers it (gamma).
// One big crystal or several grow at once, each with its own slight twist on the settings; when a
// crystal reaches the edge of its cloud (or has grown for long enough) it melts away and a fresh
// seed starts over, so the sky is never still. A big crystal grows to about three quarters of the
// frame height; several fill the frame. The output renders the ice as glassy refracting crystal
// with thin-film iridescence: thickness (ice keeps gathering vapour as it ages), growth rings and
// the tilt of each facet set its interference colours, bright highlights catch the light, and the
// deep night sky behind (teal, indigo, violet or magenta on the Palette macro) bends through it
// in split red / green / blue, with the vapour-starved halo round each crystal glowing softly.
// Core controls: Zoom moves the view in and out, Rotate turns it (both scaled by View Drift), Decay
// sets how long a full crystal lingers before it melts, Hue Shift turns the palette over time.
// Macros: 1 form (plates > stars > ferns), 2 crystals (one big > three > six), 3 ice gathering
// (gamma: lacy > solid),
// 4 palette, 5 refraction, 6 sky glow.
// Audio: kicks puff bursts of vapour into the clouds (growth spurts that sprout side branches), hats
// glint the facets, the flow of the music brightens the sky.

// @state ice 208x112 full
// @state life 8x1 full
// @state cam 1x1 full
// @step view -> cam
// @step cycle -> life
// @step grow -> ice x14

// @group Snowflake
uniform float form = 0.5; // @range 0 1 @macro 1 @label "Form (Plates > Stars > Ferns)"
uniform float crystals = 0.5; // @range 0 1 @macro 2 @label "Crystals (One > Three > Six)"
uniform float thickening = 0.5; // @range 0 1 @macro 3 @label "Ice Gathering (Lacy > Solid)"
uniform float paletteTurn = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float refraction = 0.5; // @range 0 1 @macro 5 @label "Refraction"
uniform float skyGlow = 0.5; // @range 0 1 @macro 6 @label "Sky Glow"
// @group Crystal
uniform float vapourBursts = 1.0; // @range 0 2 @step 0.05 @label "Vapour Bursts (Kicks)"
uniform float viewDrift = 0.35; // @range 0 1 @step 0.05 @label "View Drift (Zoom / Rotate Strength)"
uniform float sparkle = 1.0; // @range 0 2 @step 0.05 @label "Sparkle"
uniform float halo = 0.6; // @range 0 1.5 @step 0.05 @label "Vapour Halo"

// state layout
//   ice:  one texel per hexagonal cell in axial coordinates (q, r) = texel - (104, 56);
//         r = mass s (ice once s >= 1), g = 1 if the cell was receptive (ice or touching ice) on the
//         last pass, b = the crystal's age when the cell froze (s), a = which crystal (and layout) it belongs to * 4096 + 1 + its generation (mod 4096)
//   life: texel i = crystal i: x = generation (0 = not started), y = 1 while melting, z = when the
//         current phase began (s), w = unused
//   cam:  x = view angle, y = log view scale
// The picture is laid out on a 1280x720 reference frame (pixels, centred) whatever the render size;
// a hexagonal cell is 5 reference pixels across (the render smooths it).

#define SF_CELL 5.0

float sf_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// axial (q, r) of reference-frame point p, and back
vec2 sf_axial(vec2 p)
{
	return vec2(0.57735027 * p.x - 0.33333333 * p.y, 0.66666667 * p.y) / SF_CELL;
}

vec2 sf_world(vec2 a)
{
	return vec2(1.7320508 * a.x + 0.8660254 * a.y, 1.5 * a.y) * SF_CELL;
}

float sf_count()
{
	return crystals < 0.34 ? 1.0 : (crystals < 0.67 ? 3.0 : 6.0);
}

// crystal i of the current layout: xy = centre (reference px), z = cloud radius (0 = none)
vec3 sf_region(float i)
{
	float n = sf_count();
	if (i >= n)
		return vec3(0.0, 0.0, 0.0);
	if (n < 1.5)
		return vec3(0.0, 0.0, 345.0);
	if (n < 3.5)
		return vec3((i - 1.0) * 425.0, (i - 1.0) * 40.0 * (1.0 - abs(i - 1.0) * 2.0) + 0.0, 235.0);
	float row = floor(i / 3.0);
	float col = i - row * 3.0;
	return vec3((col - 1.0) * 400.0 + (row - 0.5) * 120.0, (row - 0.5) * 345.0, 195.0);
}

// growth parameters of crystal i in generation g: x = beta (background vapour), y = gamma (vapour
// gathered by ice per pass), z = alpha (diffusion)
vec3 sf_params(float i, float g)
{
	float f = clamp(form + (sf_hash(vec2(i * 7.1 + 1.3, g * 3.7 + iSeed * 91.0)) - 0.5) * 0.45, 0.0, 1.0);
	// plates: lots of vapour, fast gathering; stars; ferns: thin vapour, slow gathering
	vec2 plate = vec2(0.8, 0.002);
	vec2 star = vec2(0.4, 0.001);
	vec2 fern = vec2(0.35, 0.0002);
	vec2 bg = f < 0.5 ? mix(plate, star, f * 2.0) : mix(star, fern, f * 2.0 - 2.0 * 0.5);
	return vec3(bg, 1.0);
}

vec4 view(vec2 uv)
{
	vec4 c = cam(uv);
	float k = viewDrift;
	float ang = c.x + rotate * k * 0.5 + 0.0004 * sin(iTime * 0.05);
	ang = rc_mod(ang + 3.14159265, 6.2831853) - 3.14159265;
	float aim = clamp((zoom - 1.01) * 20.0 * k, -0.35, 0.9);
	return vec4(ang, mix(c.y, aim, 0.03), 0.0, 1.0);
}

// probe crystal i's cloud near its rim: 1 if ice has reached it
float sf_full(float i)
{
	vec3 rg = sf_region(i);
	float hit = 0.0;
	// the six tips run along the lattice axes (every 60 degrees), plate corners between them
	for (int k = 0; k < 24; k++) {
		float a = floor(float(k) * 0.5) * 0.5235988;
		vec2 p = rg.xy + vec2(cos(a), sin(a)) * rg.z * (rc_mod(float(k), 2.0) > 0.5 ? 0.86 : 0.9);
		vec2 t = floor(sf_axial(p) + vec2(104.5, 56.5));
		hit = max(hit, step(1.0, iceAt(t).r));
	}
	return hit;
}

vec4 cycle(vec2 uv)
{
	vec4 l = life(uv);
	float i = floor(uv.x * lifeSize.x);
	float t = iTime;
	if (l.x < 0.5)
		return vec4(1.0, 0.0, t, 0.0);
	if (sf_region(i).z < 1.0)
		return l;
	float age = t - l.z;
	if (l.y < 0.5) {
		// a crystal that has reached its rim lingers (Decay) and then melts; one that stalls melts
		// after a minute anyway
		float linger = mix(0.5, 6.0, clamp((decay - 0.8) * 5.0, 0.0, 1.0)) * (0.6 + 0.8 * sf_hash(vec2(i, l.x + 3.1)));
		if (l.w > 0.5 && age - l.w > linger)
			return vec4(l.x, 1.0, t, 0.0);
		if (age > 60.0)
			return vec4(l.x, 1.0, t, 0.0);
		if (l.w < 0.5 && sf_full(i) > 0.5)
			return vec4(l.x, 0.0, l.z, max(age, 0.6));
		return l;
	}
	if (age > 2.2)
		return vec4(l.x + 1.0, 0.0, t, 0.0);
	return l;
}

// one Reiter step for the cell at px (from the buffer as it stands): receptive cells (ice, or
// touching ice) keep their mass and gather gamma; the rest of the vapour diffuses, receptive
// neighbours counting as 0 (by the flag each cell stored last pass). Returns (mass, receptive).
vec2 sf_iter(vec2 px, vec3 rg, float beta, float gam, float kick)
{
	vec4 c = iceAt(px);
	float dist = length(sf_world(px - vec2(104.0, 56.0)) - rg.xy);
	if (dist > rg.z * 0.97) // cloud edge: the vapour reservoir
		return vec2(min(beta + kick * 2.3, 0.97), 0.0);
	vec4 n0 = iceAt(px + vec2(1.0, 0.0));
	vec4 n1 = iceAt(px + vec2(-1.0, 0.0));
	vec4 n2 = iceAt(px + vec2(0.0, 1.0));
	vec4 n3 = iceAt(px + vec2(0.0, -1.0));
	vec4 n4 = iceAt(px + vec2(1.0, -1.0));
	vec4 n5 = iceAt(px + vec2(-1.0, 1.0));
	float frozenNb = max(max(max(step(1.0, n0.r), step(1.0, n1.r)), max(step(1.0, n2.r), step(1.0, n3.r))),
			     max(step(1.0, n4.r), step(1.0, n5.r)));
	// ice never reaches the cloud's rim, where the reservoir would feed it all the way round
	frozenNb *= step(dist, rg.z * 0.93);
	float s = c.r;
	float rec = max(step(1.0, s), frozenNb);
	float u = rec > 0.5 ? 0.0 : s;
	float v = rec > 0.5 ? s + gam : 0.0;
	float un = (n0.g > 0.5 ? 0.0 : n0.r) + (n1.g > 0.5 ? 0.0 : n1.r) + (n2.g > 0.5 ? 0.0 : n2.r) +
		   (n3.g > 0.5 ? 0.0 : n3.r) + (n4.g > 0.5 ? 0.0 : n4.r) + (n5.g > 0.5 ? 0.0 : n5.r);
	u = u + 1.0 / 12.0 * (un - 6.0 * u);
	u = rec > 0.5 ? u : min(u + kick * step(0.0, 0.97 - u), 0.97);
	float s1 = min(u + v, 4.0);
	return vec2(s1, max(step(1.0, s1), frozenNb));
}

vec4 grow(vec2 uv)
{
	vec2 px = floor(uv * iceSize);
	vec2 ax = px - vec2(104.0, 56.0);
	vec2 w = sf_world(ax);
	vec4 c = iceAt(px);
	float t = iTime;
	// which crystal's cloud this cell is in: kept in the cell (code = layout * 8 + crystal, 7 = none)
	// and worked out again only when the layout changes
	float n = sf_count();
	float code = floor(c.a / 4096.0);
	float cn = floor(code / 8.0);
	float idx = code - cn * 8.0;
	float fresh = 0.0;
	if (abs(cn - n) > 0.5) {
		idx = 7.0;
		float best = 1e5;
		for (int k = 0; k < 6; k++) {
			vec3 q = sf_region(float(k));
			float dd = length(w - q.xy);
			if (q.z > 1.0 && dd < q.z && dd < best) {
				best = dd;
				idx = float(k);
			}
		}
		code = n * 8.0 + idx;
		fresh = 1.0;
	}
	if (idx > 6.5) // between clouds: thin vapour, and stray ice fades away
		return vec4(c.r > 1.0 ? max(c.r - 0.01, 0.3) : 0.3, 0.0, c.b, code * 4096.0);
	vec3 rg = sf_region(idx);
	float dist = length(w - rg.xy);
	vec4 l = lifeAt(vec2(idx, 0.0));
	vec3 pr = sf_params(idx, l.x);
	float beta = pr.x;
	float gen1 = rc_mod(l.x, 4096.0) + 1.0;
	if (fresh > 0.5 || abs(c.a - code * 4096.0 - gen1) > 0.5) {
		// a new generation: still vapour, with one frozen seed cell at the centre
		vec2 cen = floor(sf_axial(rg.xy) + 0.5);
		vec2 dq = ax - cen;
		float hexd = max(max(abs(dq.x), abs(dq.y)), abs(dq.x + dq.y)); // hexagonal distance
		float seed = step(hexd, 1.5);
		return vec4(seed > 0.5 ? 1.0 : beta, seed, 0.0, code * 4096.0 + gen1);
	}
	float s = c.r;
	if (l.y > 0.5) {
		// melting: thin ice goes first (tips and young branches), the thick old core last
		float m = s >= 1.0 ? max(s - 0.00036 * (0.4 + (t - l.z) * 0.8), 0.9) : mix(s, beta, 0.02);
		return vec4(m, 0.0, c.b, c.a);
	}
	// a full crystal holds still while it lingers (else it would creep along the rich cloud edge)
	if (l.w > 0.5)
		return c;
	// cloud edge: the vapour reservoir; kicks puff extra vapour in
	float kick = iStep < 0.5 ? iKick * 0.035 * vapourBursts : 0.0;
	if (dist > rg.z * 0.97)
		return vec4(min(beta + iKick * 0.08 * vapourBursts, 0.97), 0.0, 0.0, c.a);
	// two Reiter steps per pass (half the draws): the first is worked out for this cell and its six
	// neighbours, the second from those
	float gam = pr.y * mix(0.4, 2.0, thickening);
	vec2 a0 = sf_iter(px, rg, beta, gam, kick);
	vec2 a1 = sf_iter(px + vec2(1.0, 0.0), rg, beta, gam, kick);
	vec2 a2 = sf_iter(px + vec2(-1.0, 0.0), rg, beta, gam, kick);
	vec2 a3 = sf_iter(px + vec2(0.0, 1.0), rg, beta, gam, kick);
	vec2 a4 = sf_iter(px + vec2(0.0, -1.0), rg, beta, gam, kick);
	vec2 a5 = sf_iter(px + vec2(1.0, -1.0), rg, beta, gam, kick);
	vec2 a6 = sf_iter(px + vec2(-1.0, 1.0), rg, beta, gam, kick);
	float frozenNb = max(max(max(step(1.0, a1.x), step(1.0, a2.x)), max(step(1.0, a3.x), step(1.0, a4.x))),
			     max(step(1.0, a5.x), step(1.0, a6.x))) * step(dist, rg.z * 0.93);
	float rec = max(step(1.0, a0.x), frozenNb);
	float u = rec > 0.5 ? 0.0 : a0.x;
	float v = rec > 0.5 ? a0.x + gam : 0.0;
	float un = (a1.y > 0.5 ? 0.0 : a1.x) + (a2.y > 0.5 ? 0.0 : a2.x) + (a3.y > 0.5 ? 0.0 : a3.x) +
		   (a4.y > 0.5 ? 0.0 : a4.x) + (a5.y > 0.5 ? 0.0 : a5.x) + (a6.y > 0.5 ? 0.0 : a6.x);
	u = u + pr.z / 12.0 * (un - 6.0 * u);
	float s2 = min(u + v, 4.0);
	float b = c.b;
	if (s2 >= 1.0 && s < 1.0)
		b = t - l.z;
	return vec4(s2, max(step(1.0, s2), frozenNb), b, c.a);
}

vec4 generate(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }
vec4 feedback(vec2 uv) { return vec4(0.0, 0.0, 0.0, 1.0); }

// the sky's base hue: Palette picks among deep night colours (teal > indigo > violet > magenta),
// Hue Shift turns it over time
float sf_skyHue()
{
	return 0.67 + (paletteTurn - 0.5) * 0.32 + iHuePhase;
}

// the sky behind the crystals at reference point p: a deep gradient with a coloured bloom behind
// the middle, slow veils and soft out-of-focus lights
vec3 sf_sky(vec2 p, float hue)
{
	vec2 q = p / 720.0;
	vec3 top = hsv2rgb(vec3(fract(hue + 0.04), 0.95, 0.24));
	vec3 bot = hsv2rgb(vec3(fract(hue - 0.14), 0.95, 0.34));
	vec3 c = mix(top, bot, smoothstep(-0.55, 0.55, q.y + 0.25 * q.x));
	float bloom = exp(-dot(q * vec2(0.8, 1.2), q * vec2(0.8, 1.2)) * 3.0);
	c += hsv2rgb(vec3(fract(hue + 0.14), 0.85, 1.0)) * bloom * (0.12 + 0.18 * skyGlow);
	float v = noise(q * 2.2 + vec2(iTime * 0.03, -iTime * 0.02)) * noise(q * 4.1 - iTime * 0.025);
	c += hsv2rgb(vec3(fract(hue + 0.2 + q.x * 0.12), 0.9, 1.0)) * v * (0.3 + 0.6 * skyGlow) * (0.8 + 0.6 * iFlow);
	vec2 cell = floor(q * 9.0);
	vec2 f = fract(q * 9.0) - 0.5;
	float h = sf_hash(cell + 3.7);
	vec2 o = (vec2(sf_hash(cell + 1.1), sf_hash(cell + 2.3)) - 0.5) * 0.6;
	float rb = 0.08 + 0.14 * sf_hash(cell + 5.9);
	float bokeh = smoothstep(rb, rb - 0.05, length(f - o)) * step(0.87, h);
	c += hsv2rgb(vec3(fract(hue - 0.1 + h * 0.35), 0.75, 1.0)) * bokeh * 0.2 * (0.5 + skyGlow);
	return c;
}

// ice texel coordinate (0..1 over the ice buffer) of reference point p
vec2 sf_tex(vec2 p)
{
	return (sf_axial(p) + vec2(104.5, 56.5)) * iceTexel;
}

vec4 output(vec2 uv)
{
	vec4 cm = camAt(vec2(0.0, 0.0));
	float sc = exp(cm.y);
	vec2 p = rot((uv - 0.5) * vec2(1280.0, 720.0), cm.x) / sc;
	float hue = sf_skyHue();
	float e = 3.5;
	vec4 c = ice(sf_tex(p));
	float sl = ice(sf_tex(p - vec2(e, 0.0))).r;
	float sr = ice(sf_tex(p + vec2(e, 0.0))).r;
	float su = ice(sf_tex(p - vec2(0.0, e))).r;
	float sd = ice(sf_tex(p + vec2(0.0, e))).r;
	float s = c.r;
	// ice relief: a bevel where it freezes plus its thickness (older ice is thicker)
	// the lattice is coarse (5 px cells), so the edge is taken from the mass averaged with its
	// four neighbours, which rounds off the cell steps
	float sm = s * 0.4 + (sl + sr + su + sd) * 0.15;
	float mask = smoothstep(0.93, 1.04, sm);
	vec2 g = vec2(smoothstep(0.93, 1.04, sr) - smoothstep(0.93, 1.04, sl), smoothstep(0.93, 1.04, sd) - smoothstep(0.93, 1.04, su));
	g += vec2(sr - sl, sd - su) * 6.0 * mask;
	g = rot(g, -cm.x);
	vec3 n = normalize(vec3(-g * 1.4, 1.0));
	float rf = mix(15.0, 80.0, refraction) * mask;
	vec2 pv = (uv - 0.5) * vec2(1280.0, 720.0);
	// dispersion: red, green and blue bend by different amounts
	vec3 sky = sf_sky(pv, hue);
	vec3 refr = sky;
	if (mask > 0.002) // the bent sky is only needed through the ice
		refr = vec3(sf_sky(pv + n.xy * rf * 0.8, hue).r, sf_sky(pv + n.xy * rf, hue).g, sf_sky(pv + n.xy * rf * 1.25, hue).b);
	// thin-film iridescence: the film's thickness follows the ice's thickness, when it froze (growth
	// rings) and the facet's tilt, and each colour interferes at its own wavelength
	float ring = c.b;
	vec2 tilt = rot(n.xy, iTime * 0.15);
	float film = (s - 1.0) * 1.6 + ring * 0.22 + tilt.x * 0.8 + tilt.y * 0.5 + length(p) * 0.0012;
	vec3 irid = 0.5 + 0.5 * cos(6.2831853 * (film * vec3(1.0, 1.18, 1.36) + vec3(0.0, 0.33, 0.67) + hue));
	irid = mix(vec3(luma(irid)), irid, 1.6);
	irid = clamp(irid, 0.0, 1.2);
	float fres = clamp(1.0 - n.z, 0.0, 1.0);
	vec3 lightDir = normalize(vec3(0.5 * sin(iTime * 0.2), -0.6, 0.7));
	float spec = pow(clamp(dot(reflect(-lightDir, n), vec3(0.0, 0.0, 1.0)), 0.0, 1.0), 40.0);
	float glint = step(0.996 - 0.01 * iHat, sf_hash(floor(p * 0.5) + floor(iTime * 8.0))) * mask * fres * 3.0;
	vec3 glass = refr * 0.8 + irid * (0.55 + 0.9 * fres) + vec3(1.0, 1.0, 1.0) * (spec * 1.3 + glint) * sparkle;
	glass += irid * clamp((s - 1.0) * 1.5, 0.0, 0.6) * 0.4;
	// the vapour-starved halo around each crystal (s well below the cloud's own vapour)
	float starved = (1.0 - mask) * clamp((0.28 - s) * 4.0, 0.0, 1.0) * step(0.01, s);
	vec3 col = sky + hsv2rgb(vec3(fract(hue + 0.1), 0.8, 1.0)) * starved * halo * 0.35;
	col = mix(col, glass, mask * 0.95);
	float l = luma(col);
	col = mix(vec3(l), col, saturation) * brightness;
	return vec4(col, 1.0);
}
