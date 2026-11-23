// Cells: Voronoi cells like stained glass, each a flat saturated pane with a bright leaded
// edge. The feedback melts the glass: panes run downward in uneven drips and sag sideways,
// then the cells re-form in a pulse and melt again, while the seed points wander so the
// cells themselves keep splitting and merging.
// Core controls: Zoom (scaled by Zoom Pull) / Rotate pull the melt, Decay sets how long a melted pane survives
// before it re-forms, Hue Shift turns the melting colour, Input Mix shows the input in the glass.
// Macros: 1 cell count, 2 melt, 3 re-form pulse rate, 4 palette, 5 edge glow.

// @group Cells
uniform float cellCount = 6.0; // @range 2 10 @macro 1 @label "Cell Count"
uniform float melt = 0.5; // @range 0 1 @macro 2 @label "Melt"
uniform float reformRate = 0.5; // @range 0 1 @macro 3 @label "Re-form Pulse"
uniform float cellPalette = 0.5; // @range 0 1 @macro 4 @label "Palette"
uniform float edgeGlow = 1.0; // @range 0 2 @macro 5 @label "Edge Glow"
// @group Glass
uniform float wander = 0.5; // @range 0 1 @step 0.05 @label "Seed Wander"
uniform float hueSpread = 0.8; // @range 0 1 @step 0.01 @label "Hue Spread"
uniform float paneShade = 0.5; // @range 0 1 @step 0.05 @label "Pane Shading"
// @group Melt
uniform float dripSag = 0.4; // @range 0 1 @step 0.05 @label "Sideways Sag"
uniform float zoomPull = 0.3; // @range 0 1 @step 0.05 @label "Zoom Pull"

vec2 ce_hash2(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

vec4 generate(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0) * cellCount;
	vec2 ip = floor(p);
	vec2 fp = fract(p);
	float f1 = 9.0;
	float f2 = 9.0;
	vec2 best = vec2(0.0);
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = ce_hash2(ip + g);
			vec2 pt = g + 0.5 + (0.5 * wander + 0.05) * sin(iTime * 0.4 + o * 6.2831) - fp;
			float d = dot(pt, pt);
			if (d < f1) {
				f2 = f1;
				f1 = d;
				best = ip + g;
			} else if (d < f2) {
				f2 = d;
			}
		}
	}
	f1 = sqrt(f1);
	f2 = sqrt(f2);
	vec2 o = ce_hash2(best + 17.0);
	float h = cellPalette - 0.5 + floor(o.x * 5.0) / 5.0 * hueSpread + iTime * 0.015;
	// panes: flat colour, a little lighter at the heart
	vec3 pane = hsv2rgb(vec3(fract(h), 0.88 + 0.12 * o.y, 0.8 + 0.2 * o.y));
	pane *= 1.0 - paneShade * 0.45 * smoothstep(0.0, 0.7, f1);
	// the lead: a bright edge along the cell borders
	float edge = f2 - f1;
	float lead = smoothstep(0.09, 0.02, edge);
	// below 1 the edge fades out (never greys); above 1 it blooms into the panes
	vec3 leadCol = hsv2rgb(vec3(fract(h + 0.5), 0.35, 1.0));
	vec3 c = mix(pane, leadCol, lead * min(edgeGlow, 1.0));
	c += leadCol * smoothstep(0.25, 0.0, edge) * 0.25 * edgeGlow;
	return vec4(c, 1.0);
}

float ce_noise(float x)
{
	float i = floor(x);
	float f = fract(x);
	float a = fract(sin(i * 127.1) * 43758.5453);
	float b = fract(sin((i + 1.0) * 127.1) * 43758.5453);
	return mix(a, b, f * f * (3.0 - 2.0 * f));
}

vec4 feedback(vec2 uv)
{
	// uneven drips: each thin column of glass runs at its own speed, and sags side to side
	float col = ce_noise(uv.x * 40.0) * 0.7 + ce_noise(uv.x * 9.0 + 3.0) * 0.3;
	float run = melt * (0.0015 + 0.006 * col * col);
	float sag = dripSag * melt * 0.0025 * sin(uv.y * 14.0 + iTime * 0.9 + col * 6.0);
	vec2 p = rot(uv - 0.5, rotate) / pow(zoom, zoomPull) + 0.5 + vec2(sag, -run);
	vec3 c = prev(p).rgb;
	c = hue_rotate(c, hueShift + 0.002);
	// re-form pulse: mostly melting, then the fresh cells flood back in
	float pulse = pow(0.5 + 0.5 * sin(iTime * (0.3 + 2.2 * reformRate)), 8.0);
	float keep = pow(decay, 0.6) * (1.0 - 0.4 * pulse);
	c = c * keep + gen(uv).rgb * (1.0 - keep);
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	return vec4(c, 1.0);
}
