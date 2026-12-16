// Nebula: a slow flight forward through a vast emission nebula. Towering clouds of glowing gas
// fill the frame (magenta hydrogen, teal oxygen and hot gold) with soft luminous outskirts, fine
// wisps and dense dark hearts, threaded by dark dust lanes. The flight follows a clear lane that
// winds through the clouds toward a blazing young star cluster far ahead (a white-hot core in a
// swarm of blue-white stars with diffraction spikes); young stars sit in the gas around you. The
// clouds open around the camera and slide past with real depth and parallax, near banks sweeping
// by and thinning as you pass through them, far ones hazing into the deep violet behind.
// The gas is a short raymarch through 3D noise into a low-resolution state buffer (glowing skins,
// absorbing hearts and dust); the stars are drawn crisp over it at full resolution, hidden where
// the gas in front is thick. The distance flown and the camera roll are integrated in a 1x1 state,
// so changing the speed or roll never jumps.
// Core controls: Zoom pulls a soft afterglow outward from the centre above its resting 1.01, Rotate
// rolls the camera, Decay sets how long that afterglow lasts, Hue Shift turns the whole palette over
// time, Input Mix shows the input as the far glow behind the gas.
// Macros: 1 flight speed, 2 gas density, 3 dust lanes, 4 palette, 5 star clusters, 6 glow,
// 7 turbulence (wispiness), 8 clear path (how wide the lane through the clouds is).
// 7 turbulence (wispiness), 8 clear path (how wide the lane through the clouds is).

// @state nbpos 1x1 full
// @state neb 0.3
// @step nbAdvance -> nbpos
// @step nbClouds -> neb

// @group Nebula
uniform float flight = 0.5; // @range 0 1 @macro 1 @label "Flight Speed"
uniform float gasDensity = 0.5; // @range 0 1 @macro 2 @label "Gas Density"
uniform float dustLanes = 0.5; // @range 0 1 @macro 3 @label "Dust Lanes"
uniform float nebPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float clusters = 0.5; // @range 0 1 @macro 5 @label "Star Clusters"
uniform float nebGlow = 0.5; // @range 0 1 @macro 6 @label "Glow"
uniform float turbulence = 0.5; // @range 0 1 @macro 7 @label "Turbulence (Wisps)"
uniform float clearPath = 0.5; // @range 0 1 @macro 8 @label "Clear Path"
// @group Flight
uniform float drift = 0.5; // @range 0 1 @step 0.05 @label "Camera Drift"
uniform float coreLight = 0.6; // @range 0 1 @step 0.05 @label "Cluster Light Ahead"
uniform float fieldStars = 0.5; // @range 0 1 @step 0.05 @label "Field Stars"
uniform float afterglow = 0.3; // @range 0 1 @step 0.05 @label "Afterglow"

float nb_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float nb_hash3(vec3 p)
{
	vec3 p3 = fract(p * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}

float nb_noise3(vec3 p)
{
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(nb_hash3(i), nb_hash3(i + vec3(1.0, 0.0, 0.0)), f.x);
	float b = mix(nb_hash3(i + vec3(0.0, 1.0, 0.0)), nb_hash3(i + vec3(1.0, 1.0, 0.0)), f.x);
	float c = mix(nb_hash3(i + vec3(0.0, 0.0, 1.0)), nb_hash3(i + vec3(1.0, 0.0, 1.0)), f.x);
	float d = mix(nb_hash3(i + vec3(0.0, 1.0, 1.0)), nb_hash3(i + vec3(1.0, 1.0, 1.0)), f.x);
	return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);
}

// the palette: hydrogen, oxygen, dust gold, deep space
vec3 nb_col(float which)
{
	float hue = nebPalette - 0.5 + iHuePhase;
	if (which < 0.5)
		return hsv2rgb(vec3(fract(0.93 + hue * 0.5), 0.85, 1.0));
	if (which < 1.5)
		return hsv2rgb(vec3(fract(0.5 + hue * 0.5), 0.85, 1.0));
	if (which < 2.5)
		return hsv2rgb(vec3(fract(0.075 + hue * 0.3), 0.88, 1.0));
	return hsv2rgb(vec3(fract(0.72 + hue * 0.5), 0.9, 0.16));
}

vec2 nb_screen(vec2 uv)
{
	return rot((uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0), nbpos(vec2(0.5, 0.5)).y);
}

// how far the camera has flown (world units), integrated so a speed change never jumps
float nb_z()
{
	return nbpos(vec2(0.5, 0.5)).x;
}

vec4 nbAdvance(vec2 uv)
{
	vec4 v = nbpos(uv);
	// x = distance flown, y = camera roll (Rotate turns it)
	return vec4(v.x + iDelta * (0.08 + 0.7 * flight), fract((v.y + iDelta * rotate * 3.0) / 6.2832) * 6.2832, 0.0, 1.0);
}

// the clear lane's centre at depth z: the flight follows it
vec2 nb_path(float z)
{
	return vec2(sin(z * 0.13) * 1.6 + sin(z * 0.051 + 1.0) * 1.2, cos(z * 0.097) * 1.0) * (0.3 + 1.4 * drift);
}

// where the lane leads on screen: the cluster far ahead
vec2 nb_vp(float cz)
{
	vec2 o = nb_path(cz);
	return (nb_path(cz + 16.0) - o) / 16.0 * 1.4 - (nb_path(cz + 6.0) - o) * 0.04;
}

// gas density at p (positive = inside a cloud), carved open along the lane; y = dust
vec2 nb_density(vec3 p)
{
	vec3 q = p * 0.4;
	float w = nb_noise3(q * 0.45 + 19.0);
	q.xy += (vec2(w, 1.0 - w) - 0.5) * (0.6 + 2.2 * turbulence);
	q.z += w * 0.8;
	float f = nb_noise3(q) * 0.55 + nb_noise3(q * 2.13 + 5.0) * 0.28 + nb_noise3(q * 4.7 + 11.0) * 0.17;
	float lane = length(p.xy - nb_path(p.z));
	float R = 0.8 + 2.6 * clearPath;
	float g = f - (0.65 - 0.2 * gasDensity) + 0.12 * smoothstep(R, R * 3.0, lane) - 0.6 * smoothstep(R, 0.0, lane);
	// dust: thin dark sheets winding through the gas
	float sheet = 1.0 - abs(2.0 * nb_noise3(q * vec3(1.1, 1.1, 0.5) + 31.0 + f * 0.7) - 1.0);
	float dust = smoothstep(0.6 - 0.2 * dustLanes, 1.0, sheet) * (0.5 + 0.5 * dustLanes) * step(0.02, dustLanes) * smoothstep(R * 0.5, R * 1.3, lane) * smoothstep(-0.04, 0.1, g);
	return vec2(g, dust);
}

// the gas, at half resolution: a short raymarch down the lane, glowing and absorbing
vec4 nbClouds(vec2 uv)
{
	vec2 s = nb_screen(uv);
	float cz = nb_z();
	vec3 ro = vec3(nb_path(cz), cz);
	vec2 ahead = nb_path(cz + 6.0) - ro.xy;
	vec3 rd = normalize(vec3(s + ahead * 0.04, 1.4));
	vec3 hyd = nb_col(0.0);
	vec3 oxy = nb_col(1.0);
	vec3 gold = nb_col(2.0);
	vec3 deep = nb_col(3.0);
	// far background: deep violet haze and the cluster at the far end of the lane
	vec2 vp = nb_vp(cz);
	float rv = length(s - vp);
	float bgn = noise(s * 2.3 + 11.0) * 0.6 + noise(s * 5.1 - 4.0) * 0.4;
	vec3 bg = deep * (0.4 + 1.4 * bgn * bgn) + mix(hyd, oxy, bgn) * 0.12 * bgn;
	vec4 inp = input(uv);
	bg = mix(bg, inp.rgb * 0.8, inputMix * inp.a * 0.8);
	bg += mix(oxy, vec3(0.7, 0.85, 1.0), 0.5) * exp(-rv * 3.5) * 0.6 * coreLight;
	vec3 acc = vec3(0.0);
	float tr = 1.0;
	float t = 0.3;
	float gain = 0.32 + 0.6 * nebGlow;
	for (int i = 0; i < 16; i++) {
		vec3 p = ro + rd * t;
		float dt = 0.34 + t * 0.115;
		vec2 dd = nb_density(p);
		// thin out right at the camera, so nothing smears across the lens
		float nearFade = smoothstep(0.3, 2.5, t);
		dd.y *= smoothstep(1.5, 4.0, t);
		dd.x = mix(-0.2, dd.x, nearFade);
		float d = dd.x;
		float lane = length(p.xy - nb_path(p.z));
		float lit = 0.45 + 1.8 * coreLight * exp(-lane * 0.3);
		if (d > -0.1) {
			// a cloud glows softly from its thin outskirts into its skin, then darkens into its dense heart
			float skin = smoothstep(-0.1, 0.06, d) * exp(-max(d, 0.0) * 4.5);
			float m = smoothstep(0.42, 0.58, noise(p.xz * 0.16 + vec2(p.y * 0.1, 3.0)));
			float mg = smoothstep(0.55, 0.7, noise(p.yz * 0.21 + vec2(p.x * 0.1, 17.0)));
			vec3 gc = mix(mix(hyd, gold, mg * 0.8), oxy, m);
			// fine wisps in the glow
			skin *= 0.55 + 0.9 * nb_noise3(p * 2.6 + 7.0);
			acc += tr * gc * skin * lit * dt * gain * (1.0 - 0.8 * dd.y);
			tr *= exp(-max(d, 0.0) * dt * 2.4);
		}
		// dust sheets: dark, their edges lit gold
		tr *= exp(-dd.y * dt * 9.0);
		t += dt;
		if (tr < 0.02)
			break;
	}
	return vec4(acc + bg * tr, tr);
}

vec4 generate(vec2 uv)
{
	float t = iTime;
	vec2 s = nb_screen(uv);
	float cz = nb_z();
	vec2 cam = nb_path(cz);
	vec4 nbv = neb(uv);
	vec3 c = nbv.rgb;
	float clear = nbv.a;
	// field stars far behind
	vec2 sc = floor(uv * iResolution / 2.0);
	float sh = nb_hash(sc);
	c += vec3(0.9, 0.95, 1.0) * step(1.0 - 0.006 * fieldStars, sh) * (0.3 + 0.3 * sin(t * 2.0 + sh * 300.0)) * clear;
	// the young cluster at the end of the lane: a blazing core in a swarm of blue-white stars
	vec2 vp = nb_vp(cz);
	vec2 dv = s - vp;
	float rv = length(dv);
	vec3 hot = vec3(0.75, 0.88, 1.0);
	vec3 cl = hot * (exp(-rv * 40.0) * 2.2 + exp(-rv * 11.0) * 0.7);
	vec2 cs = dv * 70.0;
	vec2 cc = floor(cs);
	float ch = nb_hash(cc + 50.0);
	vec2 cd = (cs - cc - 0.3 - 0.4 * vec2(ch, nb_hash(cc + 61.0))) / 70.0;
	float dens = exp(-rv * 9.0);
	cl += mix(hot, vec3(1.0, 0.9, 0.75), ch) * step(1.0 - 0.55 * dens, nb_hash(cc + 72.0)) * exp(-dot(cd, cd) * 250000.0) * 2.0;
	vec2 ad0 = abs(dv);
	cl += hot * (exp(-ad0.x * 900.0 - ad0.y * 9.0) + exp(-ad0.y * 900.0 - ad0.x * 9.0)) * 0.5;
	c += cl * coreLight * 1.4 * clear;
	// young stars in the gas, on sheets that fly past at the camera's speed, crisp at full resolution
	float span = 9.0;
	float base = floor(cz / span * 6.0);
	for (int k = 0; k < 6; k++) {
		float fk = float(k);
		float id = base + 6.0 - fk;
		float dist = id * span / 6.0 - cz;
		float fade = smoothstep(span, span * 0.75, dist) * smoothstep(0.2, 1.0, dist);
		vec2 p = s * dist / 1.4 + cam;
		vec2 off = vec2(fract(id * 0.6180339) * 97.0, fract(id * 0.3819660) * 89.0);
		vec2 sp = p * 1.3 + off;
		vec2 cell = floor(sp);
		float hs = nb_hash(cell);
		vec2 sd = (sp - cell - 0.25 - 0.5 * vec2(hs, nb_hash(cell + 3.7))) / (1.3 * dist / 1.4);
		float mask = smoothstep(0.4, 0.75, noise(p * 0.3 + off + 9.0));
		float on = step(1.0 - (0.08 + 0.5 * clusters) * mask, nb_hash(cell + 1.3));
		float sz = 1.0 + 3.0 / dist;
		float sr2 = dot(sd, sd) / (sz * sz);
		vec2 ad = abs(sd) / sz;
		// the brightest carry four-point diffraction spikes, like a telescope's
		float spike = (exp(-ad.x * 2500.0 - ad.y * 140.0) + exp(-ad.y * 2500.0 - ad.x * 140.0)) * smoothstep(0.75, 0.9, hs);
		vec3 stc = mix(vec3(0.7, 0.85, 1.0), vec3(1.0, 0.88, 0.7), hs);
		c += stc * on * fade * (exp(-sr2 * 400000.0) * 3.0 + exp(-sr2 * 20000.0) * 0.3 + spike * 1.2);
	}
	c = vec3(1.0) - exp(-c * (0.9 + 0.7 * nebGlow));
	// a gentle S-curve: deep gaps, saturated gas
	c = mix(c, c * c * (3.0 - 2.0 * c), 0.6);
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
	float keep = pow(afterglow * 0.75 * clamp((decay - 0.8) / 0.2, 0.0, 1.0), f60);
	return vec4(mix(g, max(g, tr), keep), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	vec2 d = uv - 0.5;
	c *= 1.0 - 0.35 * dot(d, d);
	float l = luma(c);
	c = mix(vec3(l), c, saturation * 1.1) * brightness;
	return vec4(c, 1.0);
}
