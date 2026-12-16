// Clouds: flying over a sea of clouds at sunset. Below you a deck of billowing cumulus rolls away
// to the horizon, with towering heads rising out of it; the low sun, glowing gold just above the
// far edge, rims every top with blazing light, while the bellies and the gaps between the towers
// sink into soft rose and violet shadow. The sky runs from deep blue overhead through pink to a
// burning gold horizon, and haze swallows the farthest clouds. The deck slides past beneath you,
// near towers sweeping by faster than far ones.
// The clouds are a short raymarch through a cloud deck (a height field of towers and puffs,
// roughened by 3D noise) into a low-resolution state buffer, lit by the sun through the height
// field's own shadow; the sky and sun are drawn at full resolution. The buffer keeps each texel's
// hit distance, or for a gap how near it passed a cloud, so outlines are rebuilt smooth at full
// resolution against gaps from that interpolated edge measure (like a distance-field font); clouds
// over clouds are softly filtered. The distance flown is
// integrated in a 1x1 state, so changing the speed never jumps.
// Core controls: Zoom pulls a soft glow outward from the sun above its resting 1.01, Rotate banks
// the camera, Decay sets how long that glow lasts, Hue Shift turns the light's colour over time,
// Input Mix shows the input in the sky.
// Macros: 1 flight speed, 2 cloud cover, 3 tower height, 4 time of day (gold to deep red dusk),
// 5 sun height, 6 rim light, 7 haze, 8 billow (how puffy the clouds are).

// @state clPos 1x1 full
// @state cloud 0.25
// @step clAdvance -> clPos
// @step clMarch -> cloud

// @group Sky
uniform float flight = 0.5; // @range 0 1 @macro 1 @label "Flight Speed"
uniform float cover = 0.5; // @range 0 1 @macro 2 @label "Cloud Cover"
uniform float towers = 0.5; // @range 0 1 @macro 3 @label "Tower Height"
uniform float dusk = 0.5; // @range 0 1 @macro 4 @label "Time of Day"
uniform float sunHeight = 0.5; // @range 0 1 @macro 5 @label "Sun Height"
uniform float rim = 0.5; // @range 0 1 @macro 6 @label "Rim Light"
uniform float haze = 0.5; // @range 0 1 @macro 7 @label "Haze"
uniform float billow = 0.5; // @range 0 1 @macro 8 @label "Billow"
// @group Camera
uniform float sunX = 0.35; // @range 0 1 @step 0.01 @label "Sun Position"
uniform float altitude = 0.5; // @range 0 1 @step 0.05 @label "Altitude"
uniform float exposure = 1.0; // @range 0.4 2 @step 0.05 @label "Exposure"
uniform float afterglow = 0.25; // @range 0 1 @step 0.05 @label "Afterglow"

float cl_hash3(vec3 p)
{
	vec3 p3 = fract(p * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}

float cl_noise3(vec3 p)
{
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(cl_hash3(i), cl_hash3(i + vec3(1.0, 0.0, 0.0)), f.x);
	float b = mix(cl_hash3(i + vec3(0.0, 1.0, 0.0)), cl_hash3(i + vec3(1.0, 1.0, 0.0)), f.x);
	float c = mix(cl_hash3(i + vec3(0.0, 0.0, 1.0)), cl_hash3(i + vec3(1.0, 0.0, 1.0)), f.x);
	float d = mix(cl_hash3(i + vec3(0.0, 1.0, 1.0)), cl_hash3(i + vec3(1.0, 1.0, 1.0)), f.x);
	return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);
}

// the sun's direction (low, ahead and to one side)
vec3 cl_sun()
{
	float el = 0.02 + 0.2 * sunHeight;
	float az = (sunX - 0.5) * 2.2;
	return normalize(vec3(sin(az), el, cos(az)));
}

// the light: x = sun colour, sky colours by time of day
vec3 cl_sunCol()
{
	float h = mix(0.095, 0.035, dusk) + iHuePhase;
	return hsv2rgb(vec3(fract(h), mix(0.78, 0.92, dusk), 1.0));
}

vec3 cl_sky(vec3 rd)
{
	float ph = dusk - 0.5;
	float y = max(rd.y, 0.0);
	vec3 top = hsv2rgb(vec3(fract(0.67 + ph * 0.06 + iHuePhase), 0.85, mix(0.7, 0.45, dusk)));
	vec3 mid = hsv2rgb(vec3(fract(0.93 + ph * 0.06 + iHuePhase), 0.7, 0.95));
	vec3 low = hsv2rgb(vec3(fract(0.072 - ph * 0.03 + iHuePhase), 0.85, 1.0));
	vec3 c = mix(low, mid, smoothstep(0.0, 0.18, y));
	c = mix(c, top, smoothstep(0.12, 0.6, y));
	// the glow round the sun
	float sd = max(dot(rd, cl_sun()), 0.0);
	c += cl_sunCol() * (pow(sd, 8.0) * 0.5 + pow(sd, 60.0) * 0.6);
	return c;
}

float cl_hash2(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// rounded heads on a jittered grid (cell size 1): the tallest dome over xz
float cl_domes(vec2 xz, float fill, float seed)
{
	// a dome stays within 0.7 of a centre that sits within 0.2 of its cell's middle, so only the
	// four cells round the nearest corner can reach this point
	vec2 c0 = floor(xz);
	vec2 sd = step(0.5, xz - c0) * 2.0 - 1.0;
	float h = -1.0;
	for (int j = 0; j < 2; j++) {
		for (int i = 0; i < 2; i++) {
			vec2 c = c0 + vec2(float(i), float(j)) * sd;
			float hs = cl_hash2(c + seed);
			vec2 ctr = c + 0.5 + (vec2(hs, cl_hash2(c + seed + 7.7)) - 0.5) * 0.4;
			float r = 0.45 + 0.25 * cl_hash2(c + seed + 3.3);
			float d = length(xz - ctr) / r;
			float on = step(1.0 - fill, cl_hash2(c + seed + 5.1));
			float dome = sqrt(max(1.0 - d * d, 0.0)) * (0.6 + 0.8 * hs) * on;
			h = max(h, dome * r * 1.3);
		}
	}
	return h;
}

// the cloud deck's top height at xz: a rolling deck of puffs with great towers standing out of it
float cl_top(vec2 xz)
{
	float deck = noise(xz * 0.3) * 0.6 + noise(xz * 0.75 + 3.0) * 0.4;
	float big = cl_domes(xz * 0.2 + (vec2(noise(xz * 0.4 + 9.0), noise(xz * 0.4 + 21.0)) - 0.5) * 0.5, 0.3 + 0.45 * cover, 0.0) / 0.2;
	float base = (deck - 0.5) * 1.6 + (cover - 0.5) * 0.8;
	return max(base, big * (0.2 + 0.6 * towers) - 0.6 + 0.9 * deck);
}

// inside the cloud where positive: below the deck's surface, roughened into billowing heads
float cl_d(vec3 p)
{
	float b3 = cl_noise3(p * 1.3) * 0.65 + cl_noise3(p * 3.1 + 5.0) * 0.35;
	return cl_top(p.xz) - p.y + (b3 - 0.5) * (0.5 + 1.2 * billow);
}

float cl_z()
{
	return clPos(vec2(0.5, 0.5)).x;
}

vec4 clAdvance(vec2 uv)
{
	vec4 v = clPos(uv);
	return vec4(v.x + iDelta * (0.15 + 1.4 * flight), fract((v.y + iDelta * rotate * 2.0) / 6.2832) * 6.2832, 0.0, 1.0);
}

vec3 cl_ray(vec2 uv)
{
	vec2 s = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	// screen y runs down: a pixel low on the screen looks down
	vec3 rd = normalize(vec3(s.x, -s.y - 0.1, 1.25));
	float roll = clPos(vec2(0.5, 0.5)).y + 0.04 * sin(iTime * 0.13);
	rd.xy = rot(rd.xy, roll);
	return rd;
}

// the highest a tower (plus its billows) can reach; the camera always flies above it
float cl_ymax()
{
	return 6.4 * (0.2 + 0.6 * towers) + 1.2;
}

vec3 cl_cam()
{
	float cz = cl_z();
	return vec3(sin(cz * 0.05) * 3.0, cl_ymax() + 0.4 + 2.4 * altitude, cz);
}

// the clouds at low resolution: rgb = colour, a = a signed edge measure: for a ray that met a cloud,
// how deep it got (0 to 1, against its footprint); for one that met none, -1 minus how near it
// passed a cloud (-2 = nowhere near)
vec4 clMarch(vec2 uv)
{
	vec3 rd = cl_ray(uv);
	float ymax = cl_ymax();
	vec3 ro = cl_cam();
	float camY = ro.y;
	vec3 sun = cl_sun();
	vec3 sunC = cl_sunCol();
	vec3 horizon = cl_sky(normalize(vec3(rd.x, 0.0, rd.z)));
	vec3 shadeC = hsv2rgb(vec3(fract(0.8 + (dusk - 0.5) * 0.1 + iHuePhase), 0.6, 0.6));
	// only rays heading down can meet the deck below
	if (rd.y > -0.002)
		return vec4(cl_sky(rd), -2.0);
	float t = max((camY - ymax) / -rd.y, 0.0);
	float tEnd = min((camY + 1.2) / -rd.y, 140.0);
	float hz = 0.004 + 0.016 * haze;
	// 1: stride through the clear air to the first cloud surface
	float tPrev = t;
	float hit = 0.0;
	float closest = -1.0;
	for (int i = 0; i < 30; i++) {
		vec3 p = ro + rd * t;
		// far above the deck the billows cannot reach: the height field alone will do
		float d = cl_top(p.xz) - p.y;
		if (d > -0.5) {
			// the coarse billow octave first: only if the fine one could still matter is it added
			float amp = 0.5 + 1.2 * billow;
			float n1 = cl_noise3(p * 1.3) * 0.65;
			float hi = d + (n1 + 0.35 - 0.5) * amp;
			d = hi > -0.15 ? d + (n1 + cl_noise3(p * 3.1 + 5.0) * 0.35 - 0.5) * amp : hi;
		}
		if (d > 0.0) {
			hit = 1.0;
			break;
		}
		if (t > tEnd)
			break;
		closest = max(closest, d / (0.03 + t * 0.012));
		tPrev = t;
		t += max(0.08 + t * 0.016, -d * 0.6);
	}
	if (hit < 0.5) {
		// a gap all the way down: haze over the shadowed lower deck far below
		return vec4(mix(shadeC * 0.3, horizon, 0.35 + 0.6 * smoothstep(0.0, 80.0, t)), -1.0 + clamp(closest, -1.0, 0.0));
	}
	// 2: pin the surface down
	float ta = tPrev;
	float tb = t;
	for (int i = 0; i < 3; i++) {
		float tm = 0.5 * (ta + tb);
		if (cl_d(ro + rd * tm) > 0.0)
			tb = tm;
		else
			ta = tm;
	}
	t = ta;
	float tHit0 = ta;
	float dmax = 0.0;
	// 3: a few short steps into the cloud's skin, lit by the sun through its own shadow
	vec3 acc = vec3(0.0);
	float tr = 1.0;
	vec2 sdir = sun.xz / max(length(sun.xz), 0.001);
	float slope = sun.y / max(length(sun.xz), 0.001);
	float fwd = pow(max(dot(rd, sun), 0.0), 5.0);
	float fog = 1.0 - exp(-t * hz);
	float stepIn = 0.147 + t * 0.0107;
	vec3 last = horizon;
	float topHit = cl_top((ro + rd * t).xz);
	vec3 zen = mix(shadeC, cl_sky(vec3(0.0, 1.0, 0.0)), 0.35);
	// the sun's light reaching the skin, taken once where the ray meets it (the skin is thin)
	vec3 ph = ro + rd * (t + stepIn);
	float occl = max(cl_d(ph + vec3(sdir.x, slope, sdir.y) * 1.2), 0.0) + max(cl_top(ph.xz + sdir * 4.0) - ph.y - slope * 4.0, 0.0);
	for (int i = 0; i < 3; i++) {
		vec3 p = ro + rd * t;
		float d = cl_d(p);
		dmax = max(dmax, d);
		float dens = smoothstep(0.0, 0.25, d) * 5.0;
		float lit = exp(-occl * 1.6);
		float edge = exp(-max(d, 0.0) * 8.0);
		vec3 col = sunC * lit * (1.0 + rim * 3.0 * edge * (0.2 + 1.6 * fwd)) + vec3(1.0, 0.85, 0.6) * pow(lit, 6.0) * 0.15;
		float amb = smoothstep(-2.0, 0.3, p.y - topHit + 0.3);
		col += mix(shadeC, zen, amb) * (0.16 + 0.42 * amb) * (1.0 - 0.75 * lit);
		col = mix(col, horizon, fog);
		float a = 1.0 - exp(-dens * stepIn);
		acc += tr * a * col;
		tr *= 1.0 - a;
		t += stepIn;
		last = col;
	}
	// the rest of the way in looks like the skin above it
	acc += tr * last;
	return vec4(acc, clamp(dmax / (0.03 + tHit0 * 0.012), 0.001, 1.0));
}

vec4 generate(vec2 uv)
{
	vec3 rd = cl_ray(uv);
	vec3 c = cl_sky(rd);
	vec3 sun = cl_sun();
	float sd = dot(rd, sun);
	// the sun's disc, a touch above the far haze
	c += cl_sunCol() * 3.0 * smoothstep(0.99975, 0.99985, sd);
	c += vec3(1.0, 0.95, 0.85) * smoothstep(0.9998, 0.9999, sd);
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a * smoothstep(-0.02, 0.1, rd.y));
	// the clouds come up from low resolution: inside a cloud plain filtering does, but where an
	// outline crosses (the four nearest texels see surfaces at very different depths, or none) the
	// edge is found again at full resolution with a short march round the front surface's depth
	vec2 px = uv * cloudSize - 0.5;
	vec2 i0 = floor(px);
	vec2 fr = px - i0;
	vec4 c00 = cloud((i0 + vec2(0.5, 0.5)) * cloudTexel);
	vec4 c10 = cloud((i0 + vec2(1.5, 0.5)) * cloudTexel);
	vec4 c01 = cloud((i0 + vec2(0.5, 1.5)) * cloudTexel);
	vec4 c11 = cloud((i0 + vec2(1.5, 1.5)) * cloudTexel);
	float w00 = (1.0 - fr.x) * (1.0 - fr.y);
	float w10 = fr.x * (1.0 - fr.y);
	float w01 = (1.0 - fr.x) * fr.y;
	float w11 = fr.x * fr.y;
	vec3 cc = c00.rgb * w00 + c10.rgb * w10 + c01.rgb * w01 + c11.rgb * w11;
	vec4 aq = vec4(c00.a, c10.a, c01.a, c11.a);
	vec4 wq = vec4(w00, w10, w01, w11);
	vec4 hq = step(0.0, aq);
	float wh = dot(hq, wq);
	if (wh > 0.0001 && wh < 0.9999) {
		// a cloud against a gap or the far haze: the gaps remember how near they passed a cloud, so
		// an interpolated edge measure draws the outline smoothly between the texels
		vec3 front = (c00.rgb * hq.x * w00 + c10.rgb * hq.y * w10 + c01.rgb * hq.z * w01 + c11.rgb * hq.w * w11) / wh;
		vec3 back = (cc - front * wh) / (1.0 - wh);
		vec4 eq = mix(aq + 1.0, aq, hq);
		float e = dot(eq, wq);
		cc = mix(back, front, smoothstep(-0.2, 0.2, e));
	} else if (wh > 0.9999) {
		// clouds behind clouds: a soft four-tap filter, so a nearer outline over a farther cloud
		// shows no texel steps
		vec2 ht = cloudTexel * 0.5;
		cc = 0.25 * (cloud(uv + ht).rgb + cloud(uv - ht).rgb + cloud(uv + vec2(ht.x, -ht.y)).rgb + cloud(uv - vec2(ht.x, -ht.y)).rgb);
	}
	c = mix(c, cc, smoothstep(0.01, -0.01, rd.y));
	c = vec3(1.0) - exp(-c * exposure * 1.3);
	// a touch of extra colour, like a sunset photograph
	c = max(mix(vec3(luma(c)), c, 1.25), vec3(0.0));
	return vec4(c, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 p = (uv - 0.5) / pow(zoom, 1.5) + 0.5;
	vec3 tr = prev(p).rgb;
	if (hueShift != 0.0)
		tr = hue_rotate(tr, hueShift * 0.2);
	vec3 g = gen(uv).rgb;
	float keep = pow(afterglow * 0.7 * clamp((decay - 0.8) / 0.2, 0.0, 1.0), f60);
	return vec4(mix(g, max(g, tr), keep), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	vec2 d = uv - 0.5;
	c *= 1.0 - 0.3 * dot(d, d);
	float l = luma(c);
	c = mix(vec3(l), c, saturation * 1.1) * brightness;
	return vec4(c, 1.0);
}
