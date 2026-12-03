// Branch: a recursive tree on a bright sky, swaying in the wind, growing and shedding leaves.
// The trunk forks again and again into ever finer twigs (each fork a little uneven), and the
// whole crown bends and shivers as gusts pass through it, the twigs swaying more than the
// boughs. Every twig tip carries a leaf with its own life: it buds, swells green, turns through
// yellow and orange to red and magenta, and lets go; loose leaves tumble down through the air,
// spinning and drifting with the wind, and settle on the hill below. When the patch starts the
// tree grows up out of the ground in a couple of seconds, and Growth keeps the outermost twigs
// creeping out and drawing back.
// The feedback buffer keeps afterimages: swaying twigs and falling leaves leave soft ghosts
// that fade back into the sky.
// Core controls: Zoom / Rotate pull and turn the ghosts (softened by Ghost Drift), Decay (with Trail Length) sets how long
// a ghost lasts, Hue Shift turns the ghosts' colour, Input Mix shows the input as the sky behind
// the tree.
// Macros: 1 wind, 2 branch angle, 3 growth (levels of forking), 4 leaf size, 5 seasons (how
// fast leaves turn and fall), 6 palette, 7 trail length, 8 sky (day > dusk).

// @group Tree
uniform float wind = 0.5; // @range 0 1 @macro 1 @label "Wind"
uniform float spreadAng = 0.5; // @range 0.25 0.75 @macro 2 @label "Branch Angle"
uniform float growth = 8.5; // @range 7 10 @macro 3 @label "Growth (Fork Levels)"
uniform float leafSize = 0.5; // @range 0 1 @macro 4 @label "Leaf Size"
uniform float seasons = 0.5; // @range 0 1 @macro 5 @label "Seasons (Turn + Fall Rate)"
uniform float treePalette = 0.5; // @range 0 1 @macro 6 @label "Palette"
uniform float trailKeep = 0.9; // @range 0.8 1 @macro 7 @label "Trail Length"
uniform float skyTone = 0.5; // @range 0 1 @macro 8 @label "Sky (Day > Dusk)"
// @group Shape
uniform float trunkHeight = 0.22; // @range 0.14 0.3 @step 0.01 @label "Trunk Height"
uniform float taper = 0.74; // @range 0.62 0.82 @step 0.01 @label "Twig Length Ratio"
uniform float lean = 0.0; // @range -0.3 0.3 @step 0.01 @label "Lean"
uniform float ghostDrift = 0.3; // @range 0 1 @step 0.05 @label "Ghost Drift (Zoom / Rotate Strength)"
uniform float unevenness = 0.35; // @range 0 1 @step 0.05 @label "Unevenness"
// @group Leaves
uniform float falling = 0.6; // @range 0 1 @step 0.05 @label "Falling Leaves"
uniform float leafHue = 0.3; // @range 0 1 @step 0.01 @label "Spring Leaf Hue"
uniform float barkHue = 0.78; // @range 0 1 @step 0.01 @label "Bark Hue"

float br_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// sway of one fork level: a slow lean with the wind plus faster shivers that grow toward the twigs
// the gusts are the same for every branch: br_gust() once per pixel, handed to br_sway
float br_gust(float t)
{
	return 0.6 + 0.4 * sin(t * 0.37) + 0.3 * sin(t * 0.91 + 1.3);
}

float br_sway(float level, float id, float t, float gust)
{
	float w = wind * (0.25 + 0.75 * level / 9.0);
	float s = sin(t * 1.3 - level * 0.45 + id * 0.17) * 0.11 * gust + sin(t * 3.7 + id * 1.9) * 0.035 * level / 9.0;
	return w * s + lean * 0.12;
}

// the sky: a bright gradient, day (blue to cyan) to dusk (violet to hot orange), with a soft sun
vec3 br_sky(vec2 uv)
{
	float h = uv.y;
	// hues travel round the wheel (never through grey): blue over turquoise by day, violet over
	// hot orange at dusk
	vec3 top = hsv2rgb(vec3(fract(treePalette + 0.12 + 0.16 * skyTone), 0.8, 0.95 - 0.15 * skyTone));
	vec3 low = hsv2rgb(vec3(fract(treePalette + 0.0 + 0.58 * skyTone * skyTone * skyTone), 0.5 + 0.35 * skyTone, 1.0));
	vec3 c = mix(top, low, smoothstep(0.0, 1.0, h));
	vec2 sp = (uv - vec2(0.72, 0.3)) * vec2(iResolution.x / iResolution.y, 1.0);
	float sun = exp(-dot(sp, sp) * 40.0);
	c += hsv2rgb(vec3(fract(treePalette - 0.38 - 0.05 * skyTone), 0.5, 1.0)) * sun * 0.6;
	return c;
}

// a leaf's colour through its life: spring green through yellow and orange to red and magenta
vec3 br_leaf_col(float life, float id)
{
	float h = leafHue - 0.36 * smoothstep(0.15, 0.85, life) - 0.04 * br_hash(vec2(id, 3.1));
	return hsv2rgb(vec3(fract(h + treePalette - 0.5), 0.95, 1.0));
}

// a leaf in its tip frame (y along the twig): a pointed oval with a pale midrib; returns cover
float br_leaf_shape(vec2 q, float ls)
{
	vec2 c = vec2(q.x, q.y - ls);
	float d = length(vec2(abs(c.x) * 1.0 + ls * 0.55, c.y)) - ls * 1.05;
	return smoothstep(0.004, -0.002, d);
}

vec4 br_scene(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	// world: y up from the ground line, x from the trunk
	vec2 p = vec2((uv.x - 0.5) * asp + 0.12, (1.0 - uv.y) - 0.1);
	float t = iTime;
	float gust = br_gust(t);
	// the tree grows up out of the ground at the start, then Growth breathes the outer twigs
	float g = min(growth - 0.5 + 0.5 * sin(t * 0.21), (t + 0.2) * 5.0);
	float lifeRate = mix(0.02, 0.16, seasons);
	float ang = mix(0.25, 0.75, spreadAng);
	float px = 1.5 / iResolution.y;

	vec3 col = vec3(0.0);
	float cover = 0.0;
	float barkD = 1e3;
	float barkLevel = 0.0;
	vec2 q = p;
	float len = trunkHeight;
	float w = 0.024;
	float id = 1.0;
	// follow the fork nearest the pixel down to the third-last level
	float levels = floor(g);
	float base = max(levels - 2.0, 0.0);
	float ls = mix(0.014, 0.042, leafSize);
	// Out of reach: every twig is at most rr times its parent, so all that hangs from a fork lies
	// within len * reach of it (reach = 1 + rr + rr^2 ... over the levels left), plus bark, a leaf
	// and a pixel. Rotations keep distances, so a pixel further than that from a fork sees nothing
	// below it: the walk stops there and the last two levels are skipped.
	float rr = taper * (1.0 + 0.2 * unevenness);
	float reach = (1.0 - pow(rr, base + 2.0)) / (1.0 - rr);
	float slack = 0.03 + 2.6 * ls + px;
	bool gone = false;
	for (int i = 0; i < 8; i++) {
		float fi = float(i);
		if (fi > levels - 3.0)
			break;
		q = rot(q, br_sway(fi, id, t, gust));
		float h = clamp(q.y / len, 0.0, 1.0);
		float d = length(q - vec2(0.0, len * h)) - mix(w, w * 0.72, h);
		if (d < barkD) {
			barkD = d;
			barkLevel = fi;
		}
		q.y -= len;
		float side = q.x > 0.0 ? 1.0 : -1.0;
		float jit = (br_hash(vec2(id, fi)) - 0.5) * unevenness * 0.6;
		q = rot(q, side * (ang + jit));
		id = id * 2.0 + (side > 0.0 ? 1.0 : 0.0);
		len *= taper * (1.0 + (br_hash(vec2(id, 7.0)) - 0.5) * unevenness * 0.4);
		w *= 0.7;
		// (levels fi + 1 .. base + 1 are left: reach drops its first term)
		reach = (reach - 1.0) / rr;
		if (dot(q, q) > (len * reach + slack) * (len * reach + slack)) {
			gone = true;
			break;
		}
	}
	// the last two levels are walked in full (both twigs, two leaves each), so leaves are never
	// cut at a fork
	float frac2 = clamp(g - levels, 0.0, 1.0);
	if (!gone) {
		vec2 q0 = rot(q, br_sway(base, id, t, gust));
		float h0 = clamp(q0.y / len, 0.0, 1.0);
		float d0 = length(q0 - vec2(0.0, len * h0)) - mix(w, w * 0.72, h0);
		if (d0 < barkD) {
			barkD = d0;
			barkLevel = base;
	}
	q0.y -= len;
	float jit0 = (br_hash(vec2(id, base)) - 0.5) * unevenness * 0.6;
	float w2 = w * 0.7;
	for (int j = 0; j < 2; j++) {
		float s1 = j == 0 ? -1.0 : 1.0;
		float id1 = id * 2.0 + (s1 > 0.0 ? 1.0 : 0.0);
		vec2 q1 = rot(q0, s1 * (ang + jit0));
		float len2 = len * taper * (1.0 + (br_hash(vec2(id1, 7.0)) - 0.5) * unevenness * 0.4) * (0.35 + 0.65 * frac2);
		vec2 q2 = rot(q1, br_sway(base + 1.0, id1, t, gust));
		float h2 = clamp(q2.y / len2, 0.0, 1.0);
		float d2 = length(q2 - vec2(0.0, len2 * h2)) - mix(w2, w2 * 0.72, h2);
		if (d2 < barkD) {
			barkD = d2;
			barkLevel = base + 1.0;
		}
		q2.y -= len2;
		if (dot(q2, q2) > ls * ls * 9.0)
			continue;
		for (int k = 0; k < 2; k++) {
			float s2 = k == 0 ? -1.0 : 1.0;
			float id2 = id1 * 2.0 + (s2 > 0.0 ? 1.0 : 0.0);
			vec2 q3 = rot(q2, s2 * ang * 0.8);
			// this twig's leaf: buds, swells, turns colour, falls (gone until it buds again)
			float life = fract(t * lifeRate + br_hash(vec2(id2, 1.7)));
			float size = ls * smoothstep(0.0, 0.12, life) * (1.0 - step(0.9, life)) * (0.8 + 0.4 * br_hash(vec2(id2, 5.3)));
			float lc = br_leaf_shape(q3, size + 1e-5);
			if (lc > 0.0) {
				vec3 lcol = br_leaf_col(life, id2);
				// a pale midrib and a little shading across the leaf
				lcol *= 0.8 + 0.35 * smoothstep(-size, size, q3.x);
				lcol = mix(lcol, vec3(1.0, 1.0, 0.85), 0.5 * smoothstep(size * 0.12, 0.0, abs(q3.x)) * step(0.0, q3.y));
				col = mix(col, lcol, lc * (1.0 - cover));
				cover = max(cover, lc);
			}
		}
	}
	}
	// bark: deep coloured wood with a sunlit edge, the twigs lighter than the trunk
	float bark = smoothstep(px, -px, barkD);
	vec3 barkCol = hsv2rgb(vec3(fract(barkHue + treePalette - 0.5), 0.75, 0.22 + 0.05 * barkLevel));
	barkCol += hsv2rgb(vec3(fract(barkHue + treePalette - 0.4), 0.6, 0.7)) * smoothstep(-0.006, 0.0, barkD) * 0.6;
	col = mix(barkCol, col, cover);
	cover = max(cover, bark);

	// falling leaves: the air is split into slanted columns (two offset layers), each with at most
	// one leaf that lets go from crown height, tumbles down along the wind's slant and rests on the
	// hill; a pixel only looks at its own column, so many leaves cost little
	float lifeP = mix(9.0, 3.0, seasons);
	float slant = (0.15 + 0.5 * wind) + lean;
	for (int k = 0; k < 2; k++) {
		float fk = float(k);
		float cw = 0.16;
		float u = p.x + slant * p.y + fk * cw * 0.5;
		float colI = floor(u / cw);
		float h1 = br_hash(vec2(colI, fk + 2.2));
		float h2 = br_hash(vec2(colI, fk + 9.1));
		if (h2 > falling)
			continue;
		float per = lifeP * (0.8 + 0.5 * h1);
		float tt = t / per + h2 * 7.0;
		float cyc = floor(tt);
		float ph = fract(tt);
		float h3 = br_hash(vec2(colI + cyc * 3.7, fk + 4.0));
		float fallT = ph * per;
		float y = 0.5 + 0.3 * h3 - fallT * mix(0.07, 0.11, h1) * (0.7 + 0.6 * wind);
		float rest = step(y, -0.035);
		y = max(y, -0.035 - 0.03 * h3);
		// a side-to-side flutter that stays inside the column
		float x = (colI + 0.5) * cw + sin(fallT * 2.3 + h1 * 6.0) * 0.03 * (1.0 - rest);
		vec2 lp = vec2(u - x, p.y - y);
		lp = rot(lp, fallT * (2.0 + 2.0 * h3) * (1.0 - rest) + h1 * 6.0 + rest * 1.4);
		lp.y += ls;
		float fade = 1.0 - smoothstep(0.85, 1.0, ph);
		float lc = br_leaf_shape(lp, ls) * fade;
		vec3 lcol = br_leaf_col(0.55 + 0.4 * h3, colI + cyc * 13.0);
		col = mix(col, lcol, lc * (1.0 - cover));
		cover = max(cover, lc);
	}

	// the hill the tree stands on
	float hill = (1.0 - uv.y) - 0.1 + 0.015 * sin(uv.x * 9.0 + 1.0) - 0.03 * (uv.x - 0.5) * (uv.x - 0.5) * 4.0;
	float ground = smoothstep(px, -px, hill);
	vec3 gcol = hsv2rgb(vec3(fract(treePalette + 0.85 + 0.05 * sin(uv.x * 20.0)), 0.8, 0.55 + 0.25 * smoothstep(-0.1, 0.0, hill)));
	col = mix(gcol, col, cover);
	cover = max(cover, ground);
	return vec4(col, cover);
}

// generate: the bare background (the scene itself is drawn in feedback, which needs its coverage)
vec4 generate(vec2 uv)
{
	return vec4(br_sky(uv), 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec3 sky = gen(uv).rgb;
	vec4 inp = input(uv);
	sky = mix(sky, inp.rgb, inputMix * inp.a);
	vec2 p = rot(uv - 0.5, rotate * ghostDrift) / mix(1.0, zoom, ghostDrift) + 0.5;
	vec3 ghost = prev(p).rgb;
	if (hueShift != 0.0)
		ghost = hue_rotate(ghost, hueShift);
	// an empty buffer (first frame, new size) opens on clear sky
	float keep = pow(decay * trailKeep, f60) * step(0.001, dot(prev(uv).rgb, vec3(1.0)));
	vec3 c = mix(sky, ghost, keep);
	vec4 g = br_scene(uv);
	c = mix(c, g.rgb, g.a);
	return vec4(max(c, vec3(0.0)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
