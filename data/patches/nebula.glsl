// Nebula: a slow flight through a vast emission nebula, toward a blazing young star cluster.
// Around the cluster, veils of magenta hydrogen and teal oxygen interleave, laced with fine bright
// wisps. Between you and it stand banks of dust: dark rust-brown pillars and cliffs sculpted by the
// cluster's light, all pointing at it, with crisp ragged edges. The edges facing the cluster burn
// with thin gold-white ionised rims, with a glow spilling off them. Near banks are dark silhouettes
// and far ones glow with the gas behind them. Young stars sit among the banks, which fly toward you
// in depth with real parallax, parting round the lane you follow and thinning as you pass.
// The banks come from radially stretched fbm (so they point at the cluster). Their soft parts
// (the broad octaves, which way an edge faces, and the warp) and the far gas are worked out in
// low-resolution state buffers; the fine octave and the ragged edges at full resolution, near to
// far, stopping once the near banks hide the rest. The distance flown and the camera roll are
// integrated in a 1x1 state, so changing the speed or roll never jumps.
// Core controls: Zoom pulls a soft afterglow outward from the centre above its resting 1.01, Rotate
// rolls the camera, Decay sets how long that afterglow lasts, Hue Shift turns the whole palette over
// time, Input Mix shows the input as the far glow behind the gas.
// Macros: 1 flight speed, 2 gas density, 3 dust lanes, 4 palette, 5 star clusters, 6 glow,
// 7 turbulence (wispiness), 8 clear path (how wide the lane through the clouds is).
// 7 turbulence (wispiness), 8 clear path (how wide the lane through the clouds is).

// @state nbpos 1x1 full
// @state gas 0.25
// @state banks 0.3
// @state bankWarp 0.25
// @step nbAdvance -> nbpos
// @step nbGas -> gas
// @step nbBankWarp -> bankWarp
// @step nbBanks -> banks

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

// the two broad octaves of the banks' fbm (normalised to 0..1)
float nb_broad(vec2 p)
{
	vec2 q = vec2(1.6 * p.x - 1.2 * p.y, 1.2 * p.x + 1.6 * p.y) + vec2(3.1, 1.7);
	return (noise(p) * 0.5 + noise(q) * 0.25) / 0.75;
}

// the two fine octaves, continuing from the broad ones (0..1)
float nb_fine(vec2 p)
{
	vec2 q = vec2(1.6 * p.x - 1.2 * p.y, 1.2 * p.x + 1.6 * p.y) + vec2(3.1, 1.7);
	q = vec2(1.6 * q.x - 1.2 * q.y, 1.2 * q.x + 1.6 * q.y) + vec2(3.1, 1.7);
	vec2 r = vec2(1.6 * q.x - 1.2 * q.y, 1.2 * q.x + 1.6 * q.y) + vec2(3.1, 1.7);
	return (noise(q) * 0.5 + noise(r) * 0.25) / 0.75;
}

// the third octave alone (the finest detail comes from the full-resolution edge octave)
float nb_fine1(vec2 p)
{
	vec2 q = vec2(1.6 * p.x - 1.2 * p.y, 1.2 * p.x + 1.6 * p.y) + vec2(3.1, 1.7);
	q = vec2(1.6 * q.x - 1.2 * q.y, 1.2 * q.x + 1.6 * q.y) + vec2(3.1, 1.7);
	return noise(q);
}

float nb_wisp(vec2 p)
{
	float n = 1.0 - abs(2.0 * noise(p) - 1.0);
	return n * n * n;
}

// the far gas, at half resolution (it is all broad, soft structure): hydrogen and oxygen veils
// interleaved, brightest round the cluster
vec4 nbGas(vec2 uv)
{
	vec2 s = nb_screen(uv);
	float cz = nb_z();
	vec2 cam = nb_path(cz);
	vec2 vp = nb_vp(cz);
	vec2 b = s * 1.2 + cam * 0.05 + vec2(cz * 0.004, 0.0);
	float h = nb_broad(b * 1.5 + 4.0) * 0.75 + nb_fine(b * 1.5 + 4.0) * 0.25;
	float o = nb_broad(rot(b, 1.1) * 1.8 + 17.0) * 0.75 + nb_fine(rot(b, 1.1) * 1.8 + 17.0) * 0.25;
	return vec4(h, o, 0.0, 1.0);
}

// bank k (0 far .. 3 near) at screen point s: x = distance, y = identity
vec2 nb_bankAt(float fk, float cz)
{
	float span = 7.0;
	float id = floor(cz / span * 4.0) + 4.0 - fk;
	return vec2(id * span / 4.0 - cz, id);
}

// a bank's pillar-stretched noise coordinate at s (before its warp); z = distance from the lane
vec3 nb_bankV(vec2 s, float fk, float cz, vec2 cam, vec2 vp)
{
	vec2 bi = nb_bankAt(fk, cz);
	vec2 off = vec2(fract(bi.y * 0.6180339) * 97.0, fract(bi.y * 0.3819660) * 89.0);
	vec2 pl = (s - vp) * bi.x / 1.4;
	float r = length(pl);
	vec2 dir = pl / max(r, 0.0001);
	// the radius is stretched so the shapes point at the cluster, like pillars
	return vec3(vp * bi.x / 1.4 + cam + dir * (1.2 + 0.35 * (r - 1.2)) + off, r);
}

// the warped coordinate, from the stretched one and its (soft) warp
vec2 nb_warpQ(vec2 v, float wn)
{
	return v * 1.7 + vec2(wn, -wn) * (0.8 + 2.0 * turbulence);
}

// a bank's warped, pillar-stretched noise coordinate at s; z = distance from the lane (world)
vec3 nb_bankQ(vec2 s, float fk, float cz, vec2 cam, vec2 vp)
{
	vec3 v = nb_bankV(s, fk, cz, cam, vp);
	return vec3(nb_warpQ(v.xy, noise(v.xy * 0.8) - 0.5), v.z);
}

// each bank's warp (soft) at low resolution, one bank per channel
vec4 nbBankWarp(vec2 uv)
{
	vec2 s = nb_screen(uv);
	float cz = nb_z();
	vec2 cam = nb_path(cz);
	vec2 vp = nb_vp(cz);
	vec4 o = vec4(0.0);
	for (int k = 0; k < 4; k++) {
		vec3 v = nb_bankV(s, float(k), cz, cam, vp);
		float w = noise(v.xy * 0.8) - 0.5;
		if (k == 0) o.x = w;
		if (k == 1) o.y = w;
		if (k == 2) o.z = w;
		if (k == 3) o.w = w;
	}
	return o;
}

// the banks' broad shapes are soft: they are worked out at half resolution, one bank per channel
// (the two broad octaves, less the clearing along the lane)
vec4 nbBanks(vec2 uv)
{
	vec2 s = nb_screen(uv);
	float cz = nb_z();
	vec2 cam = nb_path(cz);
	vec2 vp = nb_vp(cz);
	float Rh = 0.35 + 1.2 * clearPath;
	vec4 o = vec4(0.0);
	vec4 bw = bankWarp(uv);
	for (int k = 0; k < 4; k++) {
		vec3 bv = nb_bankV(s, float(k), cz, cam, vp);
		vec3 q = vec3(nb_warpQ(bv.xy, k == 0 ? bw.x : (k == 1 ? bw.y : (k == 2 ? bw.z : bw.w))), bv.z);
		float v = nb_broad(q.xy) - 0.7 * smoothstep(Rh * 1.4, Rh * 0.5, q.z);
		if (k == 0) o.x = v;
		if (k == 1) o.y = v;
		if (k == 2) o.z = v;
		if (k == 3) o.w = v;
	}
	return o;
}

vec4 generate(vec2 uv)
{
	float t = iTime;
	vec2 s = nb_screen(uv);
	float cz = nb_z();
	vec2 cam = nb_path(cz);
	vec2 vp = nb_vp(cz);
	vec3 hyd = nb_col(0.0);
	vec3 oxy = nb_col(1.0);
	vec3 gold = nb_col(2.0);
	vec3 deep = nb_col(3.0);
	vec2 dv = s - vp;
	float rv = length(dv);
	// dust banks, near to far, flying toward you: pillars sculpted by the cluster's light, their
	// edges facing it lit into bright ionised rims; far banks glow, near ones are dark silhouettes.
	// Composited front to back, so once the near banks hide everything the rest is skipped
	float th = 0.56 - 0.14 * gasDensity;
	float ph = nebPalette - 0.5 + iHuePhase;
	vec3 dust = hsv2rgb(vec3(fract(0.04 + ph * 0.3), 0.88, 0.22));
	vec3 rimC = mix(gold, vec3(1.0, 0.95, 0.85), 0.4);
	vec4 bnk = banks(uv);
	vec4 bwp = bankWarp(uv);
	// which way each bank's edges face: density rising away from the cluster means an edge that
	// faces it (read off the broad shapes a little way toward the cluster)
	vec2 toward = -dv / max(rv, 0.0001);
	vec4 bnk2 = banks(uv + toward * vec2(iResolution.y / iResolution.x, 1.0) * 0.012);
	vec4 bfc = clamp((bnk - bnk2) * 6.0 + 0.1, 0.0, 1.0);
	vec3 acc = vec3(0.0);
	float T = 1.0;
	for (int k = 0; k < 4; k++) {
		if (T < 0.02)
			break;
		float fk = 3.0 - float(k);
		float nb = k == 0 ? bnk.w : (k == 1 ? bnk.z : (k == 2 ? bnk.y : bnk.x));
		vec2 bi = nb_bankAt(fk, cz);
		float dist = bi.x;
		float id = bi.y;
		float fade = smoothstep(7.0, 7.0 * 0.72, dist) * smoothstep(0.25, 1.1, dist);
		// nothing can reach the edge here: only what lies behind shows
		if (nb * 0.8 + 0.2 < th - 0.16 || fade <= 0.0)
			continue;
		float facing = k == 0 ? bfc.w : (k == 1 ? bfc.z : (k == 2 ? bfc.y : bfc.x));
		float zf = dist / 7.0;
		vec2 off = vec2(fract(id * 0.6180339) * 97.0, fract(id * 0.3819660) * 89.0);
		vec3 v = nb_bankV(s, fk, cz, cam, vp);
		vec3 q = vec3(nb_warpQ(v.xy, k == 0 ? bwp.w : (k == 1 ? bwp.z : (k == 2 ? bwp.y : bwp.x))), v.z);
		float r = q.z;
		float nf = nb_fine1(q.xy);
		// with the fine octave known, the edge octave can only move n by 0.035: past the halo, skip
		if (nb * 0.8 + nf * 0.2 + 0.035 < th - 0.12)
			continue;
		// crisp ragged edges: a fine full-resolution octave right at the threshold
		vec2 pw = (s * dist / 1.4 + cam) + off;
		float edgeN = noise(pw * 14.0 + 3.0) - 0.5;
		float n = nb * 0.8 + nf * 0.2 + edgeN * 0.07;
		float alpha = smoothstep(th - 0.008, th + 0.008, n);
		float depthIn = max(n - th, 0.0);
		float lit = (0.4 + 1.4 * coreLight) / (1.0 + r * r * 0.2);
		// body: dark textured dust near, glowing gas far (aerial depth)
		float iso = noise(pw * 4.5 + 9.0);
		float tex = 0.3 + 0.6 * nf + 0.8 * iso + 0.15 * edgeN;
		float e6 = exp(-depthIn / 0.06);
		vec3 body = dust * tex * (1.0 + 2.5 * e6 * facing * lit);
		body += gold * 0.12 * e6 * facing * lit;
		vec3 gasc = mix(hyd, oxy, smoothstep(0.4, 0.6, nb + 0.3 * (fract(id * 0.37) - 0.5)));
		float farK = smoothstep(0.68, 1.0, zf) * (1.0 - 0.5 * dustLanes);
		body = mix(body, gasc * (0.1 + 0.6 * tex * tex) * (0.6 + lit), farK);
		// the ionised rim: a hot thin skin just inside the edge, and a glow spilling off it
		float skin = alpha * e6 * e6 * e6;
		vec3 add = rimC * skin * facing * lit * (0.9 + 1.6 * nebGlow);
		float halo = smoothstep(th - 0.12, th, n) * (1.0 - alpha);
		add += mix(hyd, gold, 0.3) * halo * halo * facing * lit * 0.45 * (0.6 + nebGlow);
		add *= fade;
		// young stars sitting in front of this bank (only worked out in cells that hold one)
		vec2 sp = pw * 1.3;
		vec2 cell = floor(sp);
		float on = step(1.0 - (0.08 + 0.4 * clusters), nb_hash(cell + 1.3)) * smoothstep(th - 0.12, th, n);
		if (on > 0.0) {
			float hs = nb_hash(cell);
			vec2 sd = (sp - cell - 0.25 - 0.5 * vec2(hs, nb_hash(cell + 3.7))) / (1.3 * dist / 1.4);
			float sz = 1.0 + 3.0 / dist;
			float sr2 = dot(sd, sd) / (sz * sz);
			vec2 ad = abs(sd) / sz;
			float spike = (exp(-ad.x * 2500.0 - ad.y * 140.0) + exp(-ad.y * 2500.0 - ad.x * 140.0)) * smoothstep(0.75, 0.9, hs);
			vec3 stc = mix(vec3(0.7, 0.85, 1.0), vec3(1.0, 0.88, 0.7), hs);
			add += stc * on * fade * (exp(-sr2 * 400000.0) * 3.0 + exp(-sr2 * 20000.0) * 0.3 + spike * 1.2);
		}
		float a = alpha * fade * mix(0.98, 0.55, farK);
		acc += T * (body * a + add);
		T *= 1.0 - a;
	}
	vec3 c = acc;
	if (T >= 0.02) {
		// how strongly the cluster lights things at this point of the screen
		float lightFall = 1.0 / (1.0 + rv * rv * 9.0);
		// far gas: soft veils from the half-resolution buffer, laced here with crisp fine wisps
		vec4 g = gas(uv);
		vec2 b = s * 1.2 + cam * 0.05 + vec2(cz * 0.004, 0.0);
		float wh = nb_wisp(b * 8.0 + g.x * 4.0);
		float wo = nb_wisp(rot(b, 0.6) * 10.0 + g.y * 4.0 + 5.0);
		vec3 bg = deep * (0.7 + 1.0 * g.x);
		bg += hyd * smoothstep(0.35, 0.8, g.x) * (0.55 + 0.6 * wh);
		bg += oxy * smoothstep(0.38, 0.8, g.y) * (0.5 + 0.6 * wo);
		bg *= 0.55 + 1.5 * lightFall * (0.5 + coreLight);
		vec4 inp = input(uv);
		bg = mix(bg, inp.rgb * 0.8, inputMix * inp.a * 0.8);
		// field stars far behind
		vec2 sc = floor(uv * iResolution / 2.0);
		float sh = nb_hash(sc);
		bg += vec3(0.9, 0.95, 1.0) * step(1.0 - 0.006 * fieldStars, sh) * (0.3 + 0.3 * sin(t * 2.0 + sh * 300.0));
		// the young cluster at the end of the lane: a blazing core in a swarm of blue-white stars
		// (nothing of it reaches past this distance)
		if (rv < 0.75) {
			vec3 hot = vec3(0.75, 0.88, 1.0);
			vec3 cl = hot * (exp(-rv * 40.0) * 2.2 + exp(-rv * 9.0) * 0.6);
			vec2 cs = dv * 80.0;
			vec2 cc = floor(cs);
			float ch = nb_hash(cc + 50.0);
			vec2 cd = (cs - cc - 0.3 - 0.4 * vec2(ch, nb_hash(cc + 61.0))) / 80.0;
			cl += mix(hot, vec3(1.0, 0.9, 0.75), ch) * step(1.0 - 0.45 * exp(-rv * 12.0), nb_hash(cc + 72.0)) * exp(-dot(cd, cd) * 300000.0) * 2.0;
			vec2 ad0 = abs(dv);
			cl += hot * (exp(-ad0.x * 900.0 - ad0.y * 9.0) + exp(-ad0.y * 900.0 - ad0.x * 9.0)) * 0.5;
			bg += cl * coreLight * 1.4;
		}
		c += T * bg;
	}
	c = vec3(1.0) - exp(-c * (0.9 + 0.7 * nebGlow));
	c = mix(c, c * c * (3.0 - 2.0 * c), 0.5);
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
