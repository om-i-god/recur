// Slitscan: a time smear in the manner of the old slit-scan camera. A single slit reads one line
// of the picture each frame and stamps it at the centre of the screen; everything already
// stamped is pushed outward, so the screen is a record of that one line over the last few
// seconds. Still things stretch into long stripes, things crossing the slit bloom into lens and
// teardrop shapes, and a face turning in front of a camera becomes a ribbon. The slit sweeps
// back and forth over the picture, the history bends into waves as it flows and its colour
// drifts as it ages, so the corridor of ribbons keeps changing.
// With an input selected the input is what the slit reads: Input Feed (1 by default) puts it in
// fully, by its own alpha, so a camera is scanned as soon as it is picked. Input Mix lays the
// clean input back over the result. With no input the slit reads glowing discs and bars that
// drift over rainbow bands.
// Core controls: Zoom accelerates the flow outward (perspective), Rotate twists the history,
// Decay (scaled by Fade) darkens the history as it ages, Hue Shift turns its colour.
// Macros: 1 scan speed, 2 direction (up > sideways > down), 3 slit sweep, 4 bend, 5 palette,
// 6 colour drift with age.

// @group Scan
uniform float scanSpeed = 0.5; // @range 0 1 @macro 1 @label "Scan Speed"
uniform float scanAngle = 0.0; // @range -1 1 @macro 2 @label "Direction (Up > Sideways > Down)"
uniform float sweep = 0.5; // @range 0 1 @macro 3 @label "Slit Sweep"
uniform float bend = 0.35; // @range 0 0.7 @macro 4 @label "Bend"
uniform float slitPalette = 0.5; // @range 0 1 @macro 5 @label "Palette"
uniform float ageHue = 0.5; // @range 0 1 @macro 6 @label "Colour Drift With Age"
// @group Slit
uniform float centred = 1.0; // @toggle @label "Stamp At Centre (off: at edge)"
uniform float sweepRate = 0.5; // @range 0 2 @step 0.05 @label "Sweep Rate"
uniform float bendWaves = 9.0; // @range 1 24 @step 0.5 @label "Bend Waves"
uniform float fade = 0.15; // @range 0 1 @step 0.05 @label "Fade (share of Decay)"
uniform float slitGlow = 0.6; // @range 0 2 @step 0.05 @label "Slit Glow"
// @group Source
uniform float inputFeed = 1.0; // @range 0 1 @step 0.05 @label "Input Feed"
uniform float shapeSpeed = 0.5; // @range 0 1 @step 0.05 @label "Shape Speed (no input)"

// no input: glowing discs and bars drifting over rainbow bands, all crossing the slit
vec4 generate(vec2 uv)
{
	vec2 p = (uv - 0.5) * vec2(iResolution.x / iResolution.y, 1.0);
	float t = iTime * (0.2 + 1.6 * shapeSpeed);
	float bands = 0.5 + 0.5 * sin(p.y * 60.0 + sin(p.x * 3.0 + t * 0.7) * 4.0 + t * 2.0);
	vec3 c = hsv2rgb(vec3(fract(slitPalette + p.y * 0.8 + 0.12 * bands + t * 0.03), 0.92, 0.45 + 0.5 * bands * bands));
	for (int i = 0; i < 6; i++) {
		float fi = float(i);
		vec2 ctr = vec2(sin(t * (0.41 + 0.13 * fi) + fi * 1.7) * 0.55, sin(t * (0.29 + 0.11 * fi) + fi * 2.9) * 0.4);
		float d = length(p - ctr);
		float r = 0.05 + 0.03 * fi;
		vec3 dc = hsv2rgb(vec3(fract(slitPalette + 0.45 + fi * 0.13), 0.85, 1.0));
		c = mix(c, dc * (1.15 - 0.6 * d / r), smoothstep(r, r - 0.012, d));
	}
	vec2 q = rot(p, t * 0.35);
	float bar = smoothstep(0.03, 0.02, abs(q.y - 0.15 * sin(t)));
	c = mix(c, hsv2rgb(vec3(fract(slitPalette + 0.2), 0.7, 1.0)), bar);
	return vec4(c, 1.0);
}

vec3 ss_source(vec2 uv)
{
	vec4 inp = input(uv);
	return mix(gen(uv).rgb, inp.rgb, inp.a * inputFeed);
}

vec4 feedback(vec2 uv)
{
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	vec2 p = (uv - 0.5) * asp;
	float a = scanAngle * 1.5708;
	vec2 dir = vec2(cos(a), sin(a));
	vec2 perp = vec2(-dir.y, dir.x);
	float d = dot(p, dir);
	float q = dot(p, perp);
	// how far the history moves this frame, in screen-height units
	float spd = (1.5 + 14.0 * scanSpeed * scanSpeed) * iDelta * 60.0 / iResolution.y;
	float halfExtent = 0.5 * (abs(dir.x) * asp.x + abs(dir.y));
	float dist = centred > 0.5 ? abs(d) : d + halfExtent;
	float side = centred > 0.5 ? (d < 0.0 ? -1.0 : 1.0) : 1.0;
	vec3 c;
	if (dist < max(spd, 1.0 / iResolution.y)) {
		// the slit: one line of the source, at a position that sweeps across the picture (the two
		// halves of a centred stamp read from two slits sweeping out of step)
		float slitAt = sweep * 0.8 * halfExtent * sin(iTime * sweepRate + (side < 0.0 ? 2.1 : 0.0));
		vec2 sp = dir * slitAt + perp * q;
		c = ss_source(sp / asp + 0.5);
	} else {
		// history: pushed away from the slit (accelerated by Zoom), bent into waves, twisted by Rotate
		float back = (dist - spd) / zoom;
		float bendOff = bend * 0.9 * spd * sin(q * bendWaves + iTime * 1.3);
		float sd = centred > 0.5 ? side * back : back - halfExtent;
		vec2 hp = rot(dir * sd + perp * (q - bendOff), -rotate);
		c = prev(hp / asp + 0.5).rgb * pow(decay, fade);
		c = hue_rotate(c, hueShift + ageHue * 0.006 * iDelta * 60.0);
	}
	// a cleared buffer (first frame, new size) is exact 0 and starts as the plain source; every
	// stored colour keeps a floor of 0.001 (invisible), so true black history is never "empty"
	if (dot(prev(uv).rgb, vec3(1.0)) < 0.001)
		c = ss_source(uv);
	return vec4(max(c, vec3(0.001)), 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	// the stamp line glows, in the colour it is stamping
	vec2 asp = vec2(iResolution.x / iResolution.y, 1.0);
	float a = scanAngle * 1.5708;
	float d = dot((uv - 0.5) * asp, vec2(cos(a), sin(a)));
	float dist = centred > 0.5 ? abs(d) : d + 0.5 * (abs(cos(a)) * asp.x + abs(sin(a)));
	c += (c + 0.25) * slitGlow * exp(-dist * iResolution.y / 6.0);
	vec4 inp = input(uv);
	c = mix(c, inp.rgb, inputMix * inp.a);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
