// Hopf: the Hopf fibration, the way topologists draw it. Every point of a sphere owns a circle in
// four-dimensional space, and no two of those circles touch, yet every pair is linked exactly once.
// Here the circles over a few rings of latitude are projected stereographically into our space,
// where each ring of base points becomes a torus of interlocking circles, the tori nest inside one
// another around a single axis, and each circle is a thin luminous glass tube coloured by its base
// point: going once around a torus walks the whole rainbow wheel. The base sphere turns slowly, so
// the fibres slide around their tori and the tori tilt and breathe; beads of light run along
// every fibre, and a soft bloom glows round the whole object.
// The feedback buffer holds only the bloom: each frame the fibres' highlights are blurred into it,
// and it is pulled and turned by Zoom / Rotate as it fades.
// Core controls: Zoom / Rotate push and twist the bloom trails, Decay sets how long the bloom
// lingers, Hue Shift turns the fibres around the colour wheel, Input Mix shows the input as the
// backdrop behind the fibration.
// Macros: 1 flow (how fast the base sphere turns), 2 fibres per torus, 3 torus spread (how far
// the rings of latitude reach), 4 palette, 5 tube thickness, 6 tilt (how far the tori rock),
// 7 glow, 8 camera distance.

// @group Fibration
uniform float flow = 0.5; // @range 0 1 @macro 1 @label "Flow"
uniform float fibres = 0.5; // @range 0 1 @macro 2 @label "Fibres per Torus"
uniform float spread = 0.5; // @range 0 1 @macro 3 @label "Torus Spread"
uniform float hfPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float thickness = 0.5; // @range 0 1 @macro 5 @label "Tube Thickness"
uniform float tilt = 0.5; // @range 0 1 @macro 6 @label "Tilt"
uniform float glow = 0.5; // @range 0 1 @macro 7 @label "Glow"
uniform float camDist = 0.5; // @range 0 1 @macro 8 @label "Camera Distance"
// @group Look
uniform float tori = 4.0; // @range 2 6 @step 1 @int @label "Tori"
uniform float beads = 0.6; // @range 0 1 @step 0.05 @label "Light Beads"
uniform float orbit = 0.4; // @range 0 1 @step 0.05 @label "Camera Orbit"
uniform float backdrop = 0.5; // @range 0 1 @step 0.05 @label "Backdrop"

// level k's latitude on the base sphere (as eta, 0 = the axis circle, pi/2 = the projection pole)
float hf_eta(float k)
{
	float hi = mix(0.7, 1.15, spread);
	return mix(0.16, hi, (k + 0.5) / tori);
}

// fibres on level k
float hf_count(float k)
{
	float e = hf_eta(k);
	return floor(mix(4.0, 13.0, fibres) * (0.45 + 0.75 * sin(2.0 * e)) + 0.5);
}

// distance to the nearest fibre of level k; returns (distance in S3, hue, bead phase)
vec3 hf_level(float k, float eta, float c)
{
	float e = hf_eta(k);
	float m = hf_count(k);
	float stepc = 6.2831853 / m;
	float d = c - k * 0.61;
	float j = floor(d / stepc + 0.5);
	d -= j * stepc;
	float de = eta - e;
	float s2 = 0.5 * sin(2.0 * e);
	float ds = sqrt(de * de + d * d * s2 * s2);
	float hue = (k * 0.61 + j * stepc) / 6.2831853;
	return vec3(ds, hue, j);
}

// x = distance, y = hue, z = level (0..1), w = fibre index on its torus
vec4 hf_map(vec3 p, float ca, float sa, float spin)
{
	float s = dot(p, p);
	vec4 q = vec4(2.0 * p, s - 1.0) / (s + 1.0);
	// turn the base sphere: a unitary map of C2 carries fibres to fibres
	vec2 a = ca * q.xy + sa * q.zw;
	vec2 b = ca * q.zw - sa * q.xy;
	float la = length(a);
	float lb = length(b);
	float eta = atan(lb, la);
	// the fibre's place around its torus: arg(b) - arg(a), in one atan
	float c = atan(a.x * b.y - a.y * b.x, a.x * b.x + a.y * b.y) + spin;
	float u = (eta - 0.16) / (hf_eta(tori - 0.5) - 0.16) * tori;
	float k0 = clamp(floor(u), 0.0, tori - 1.0);
	float k1 = clamp(k0 + (fract(u) > 0.5 ? 1.0 : -1.0), 0.0, tori - 1.0);
	vec3 r0 = hf_level(k0, eta, c);
	vec3 r1 = hf_level(k1, eta, c);
	float kk = k0;
	if (r1.x < r0.x) {
		r0 = r1;
		kk = k1;
	}
	float conf = 0.5 * (1.0 + s);
	float rad = (0.01 + 0.032 * thickness) * sqrt(conf);
	return vec4(r0.x * conf - rad, r0.y, kk / max(tori - 1.0, 1.0), r0.z);
}

vec3 hf_sky(vec2 uv)
{
	float pal = hfPalette - 0.5 + iHuePhase;
	vec3 top = hsv2rgb(vec3(fract(0.7 + pal * 0.3), 0.85, 0.2 + 0.2 * backdrop));
	vec3 low = hsv2rgb(vec3(fract(0.8 + pal * 0.3), 0.8, 0.26 + 0.25 * backdrop));
	vec3 c = mix(low, top, uv.y);
	vec2 d = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	c += hsv2rgb(vec3(fract(0.76 + pal * 0.3), 0.6, 1.0)) * 0.25 * (0.4 + backdrop) * exp(-dot(d, d) * 5.0);
	return c;
}

vec3 hf_fibrecol(float hue, float lvl)
{
	float h = fract(hue + hfPalette - 0.5 + iHuePhase);
	return hsv2rgb(vec3(h, mix(0.6, 0.95, lvl), 1.0));
}

float hf_dist()
{
	return mix(7.4, 10.5, camDist);
}

// the camera circles the axis of the tori, looking down at them from above; z is the tori's axis
vec3 hf_ro()
{
	float t = iTime;
	float ang = 0.6 + t * 0.06 * orbit;
	float elev = 0.95 + 0.25 * sin(t * 0.05);
	vec3 ro = hf_dist() * vec3(cos(ang) * cos(elev), sin(elev), sin(ang) * cos(elev));
	return ro.xzy;
}

vec3 hf_rd(vec2 uv, vec3 ro)
{
	vec2 sp = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	vec3 fw = normalize(-ro);
	vec3 rt = normalize(cross(fw, vec3(0.0, 0.0, 1.0)));
	vec3 up = cross(rt, fw);
	return normalize(fw * 1.75 + rt * sp.x + up * sp.y);
}

// the base sphere turning: a rocking tilt (x = cos, y = sin) and a steady spin around the pole (z)
vec3 hf_turn()
{
	float ta = tilt * 0.3 * sin(iTime * 0.11) + tilt * 0.05;
	return vec3(cos(ta), sin(ta), iTime * (0.04 + 0.4 * flow));
}

// the coarse march at half resolution: rgb = the glow gathered along the ray (weight, and its hue
// as a weighted cos / sin), a = the depth of the first fibre hit, or -1
// @state hfCoarse 0.5 full
// @step hf_coarse -> hfCoarse
vec4 hf_coarse(vec2 uv)
{
	vec3 ro = hf_ro();
	vec3 rd = hf_rd(uv, ro);
	vec3 tr = hf_turn();
	// bound: the outermost torus reaches sec(e) + tan(e) from the centre, e its latitude plus the tilt
	float eo = min(hf_eta(tori - 0.5) + abs(atan(tr.y, tr.x)), 1.4);
	float bR = 1.0 / cos(eo) + tan(eo) + 0.15;
	float bb = dot(ro, rd);
	float disc = bb * bb - dot(ro, ro) + bR * bR;
	if (disc < 0.0)
		return vec4(0.0, 0.0, 0.0, -1.0);
	float tt = max(-bb - sqrt(disc), 0.0);
	float tf = -bb + sqrt(disc);
	vec3 halo = vec3(0.0);
	float hit = -1.0;
	for (int i = 0; i < 52; i++) {
		vec4 m = hf_map(ro + rd * tt, tr.x, tr.y, tr.z);
		float gw = exp(-max(m.x, 0.0) * 30.0);
		halo += gw * vec3(1.0, cos(m.y * 6.2831853), sin(m.y * 6.2831853));
		// a half-res pixel is twice as wide: stop a little short so the full-res pass finds the edge
		if (m.x < 0.005 * tt) {
			hit = tt;
			break;
		}
		tt += clamp(m.x * 0.75, 0.008, 0.6);
		if (tt > tf)
			break;
	}
	return vec4(halo, hit);
}

vec4 generate(vec2 uv)
{
	float t = iTime;
	vec3 ro = hf_ro();
	vec3 rd = hf_rd(uv, ro);
	vec3 tr = hf_turn();
	float ca = tr.x;
	float sa = tr.y;
	float spin = tr.z;
	float dist = hf_dist();
	vec3 bg = hf_sky(uv);
	vec4 inp = input(uv);
	bg = mix(bg, inp.rgb, inputMix * inp.a);
	// the nearest fibre depth the coarse march found around this pixel
	vec2 cp = uv * hfCoarseSize - 0.5;
	float tmin = 1e4;
	float tmax = -1.0;
	for (int j = 0; j < 9; j++) {
		float fj = float(j);
		vec2 o = vec2(fj - 3.0 * floor(fj / 3.0), floor(fj / 3.0)) - 0.5;
		float dd = hfCoarseAt(floor(cp) + o).a;
		if (dd > 0.0) {
			tmin = min(tmin, dd);
			tmax = max(tmax, dd);
		}
	}
	vec3 col = bg;
	vec4 m = vec4(1.0, 0.0, 0.0, 0.0);
	float hit = 0.0;
	float tt = tmin - 0.12;
	if (tmin < 1e3) {
		// finish the march at full resolution from just in front of it
		// (when it slips past the nearest neighbour's fibre, it tries the farthest one's depth, then
		// carries on to whatever lies behind)
		float lim = tmin + 0.35;
		float phase = 0.0;
		for (int i = 0; i < 28; i++) {
			m = hf_map(ro + rd * tt, ca, sa, spin);
			if (m.x < 0.0008 * tt) {
				hit = 1.0;
				break;
			}
			tt += clamp(m.x * 0.85, 0.003, 0.5);
			if (tt > lim) {
				if (phase > 1.5)
					break;
				if (phase < 0.5 && tmax > tmin + 0.3) {
					tt = tmax - 0.12;
					lim = tmax + 0.35;
				} else
					lim = dist + 7.0;
				phase += 1.0;
			}
		}
	}
	if (hit > 0.5) {
		vec3 p = ro + rd * tt;
		float e = 0.0015;
		float d0 = hf_map(p, ca, sa, spin).x;
		vec3 n = normalize(vec3(hf_map(p + vec3(e, 0.0, 0.0), ca, sa, spin).x, hf_map(p + vec3(0.0, e, 0.0), ca, sa, spin).x,
					hf_map(p + vec3(0.0, 0.0, e), ca, sa, spin).x) - d0);
		vec3 base = hf_fibrecol(m.y, m.z);
		vec3 L = normalize(vec3(0.5, 0.4, 0.9));
		float dif = clamp(dot(n, L) * 0.6 + 0.4, 0.0, 1.0);
		vec3 hv = normalize(L - rd);
		float spec = pow(clamp(dot(n, hv), 0.0, 1.0), 60.0);
		float fres = pow(1.0 - clamp(dot(n, -rd), 0.0, 1.0), 3.0);
		// occlusion: fibres deep inside the nest, and on the far side of the tube's own torus, sit in shade
		float ao = 0.55 + 0.45 * smoothstep(-0.3, 0.6, dot(n, normalize(p)));
		// beads of light running along the fibre (arg z1 moves along it)
		float s3 = dot(p, p);
		vec4 q = vec4(2.0 * p, s3 - 1.0) / (s3 + 1.0);
		vec2 a = ca * q.xy + sa * q.zw;
		float along = atan(a.y, a.x) * 2.0 + m.w * 2.3 + m.z * 4.4;
		float bead = pow(0.5 + 0.5 * cos(along - t * (0.8 + 2.5 * flow)), 10.0) * beads;
		col = base * (0.18 + 0.85 * dif) * ao;
		col += base * bead * 1.4;
		col += mix(base, vec3(1.0), 0.6) * spec * 0.9;
		col += hsv2rgb(vec3(fract(m.y + 0.5 + hfPalette + iHuePhase), 0.5, 1.0)) * fres * 0.45;
		// depth: far fibres sink toward the backdrop
		float fog = smoothstep(dist - 3.5, dist + 4.0, tt);
		col = mix(col, bg + base * 0.15, fog * 0.6);
	}
	vec3 halo = hfCoarse(uv).rgb;
	float gh = atan(halo.z, halo.y) / 6.2831853;
	col += hf_fibrecol(gh, 0.6) * halo.x * 0.012 * (0.3 + 1.2 * glow);
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 3.0 / iResolution;
	vec2 p = rot(uv - 0.5, rotate) / zoom + 0.5;
	vec3 c = prev(p).rgb * pow(decay * 0.9, f60);
	// the fibres' highlights, blurred into the bloom
	vec3 g = gen(uv + vec2(px.x, px.y)).rgb + gen(uv + vec2(-px.x, px.y)).rgb + gen(uv + vec2(px.x, -px.y)).rgb
		 + gen(uv - px).rgb;
	g = max(g * 0.25 - 0.55, 0.0);
	if (hueShift != 0.0)
		c = hue_rotate(c, hueShift);
	c += g * 0.18 * (0.4 + glow);
	return vec4(min(c, vec3(2.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = gen(uv).rgb + prev(uv).rgb * (0.5 + glow);
	// a soft shoulder so highlights glow rather than clip
	c = c / (1.0 + max(luma(c) - 1.0, 0.0) * 0.5);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
