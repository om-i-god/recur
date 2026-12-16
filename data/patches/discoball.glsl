// Discoball: a mirror ball spinning in a dark, hazy club. The ball hangs big in the middle of the
// frame, covered in hundreds of small square mirror tiles set in dark grout; each tile catches
// the coloured spotlights, so the ball glitters with saturated gel colours and white-hot glints
// as it turns. Four gel spots (magenta, cyan, amber, violet by default) hit it from round the
// room, and every tile throws a little square fleck of its light onto the walls, floor and
// ceiling: hundreds of flecks in four colours sweep around the room together as the ball spins,
// and the brightest reflections show as thin beams through the haze, from the ball out to their
// flecks. The spotlights' own beams cut through the smoke toward the ball.
// The scene is ray-traced in Generate: each wall point finds the one tile that could reflect each
// light onto it (the half-vector, snapped to the tile grid), so the flecks are exact. A one-texel
// clock keeps the spin so Spin Speed glides; small tables hold the four gel colours and the haze
// beams' ends, the beams sorted by angle round the ball so each pixel only tests the few near it.
// The feedback buffer adds a soft bloom.
// Core controls: Zoom / Rotate drift the bloom, Decay sets how far the glow spreads, Hue Shift
// turns the gel colours, Input Mix shows the input on the back wall.
// Macros: 1 spot power, 2 spin speed, 3 haze, 4 gel palette, 5 tile size, 6 beams in the haze,
// 7 room wash, 8 ball size.

// @state clock 1x1 full
// @state beams 24x1 full
// @state gels 4x1 full
// @step tick -> clock
// @step tint -> gels
// @state bins 96x8 full
// @step aim -> beams
// @step sortBeams -> bins

// @group Club
uniform float spotPower = 0.5; // @range 0 1 @macro 1 @label "Spot Power"
uniform float spinSpeed = 0.5; // @range 0 1 @macro 2 @label "Spin Speed"
uniform float haze = 0.5; // @range 0 1 @macro 3 @label "Haze"
uniform float dbPalette = 0.5; // @range 0 1 @macro 4 @label "Gel Palette"
uniform float tileSize = 0.5; // @range 0 1 @macro 5 @label "Tile Size"
uniform float beamAmt = 0.5; // @range 0 1 @macro 6 @label "Beams in the Haze"
uniform float wash = 0.5; // @range 0 1 @macro 7 @label "Room Wash"
uniform float ballSize = 0.5; // @range 0 1 @macro 8 @label "Ball Size"
// @group Ball
uniform float jitter = 0.4; // @range 0 1 @step 0.05 @label "Tile Wobble"
uniform float fleckSize = 0.5; // @range 0 1 @step 0.05 @label "Fleck Size"
uniform float bloom = 0.5; // @range 0 1 @step 0.05 @label "Bloom"
uniform float tiltBall = 0.3; // @range 0 1 @step 0.05 @label "Ball Tilt"

float db_hash(vec2 p)
{
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec3 db_center()
{
	return vec3(0.0, 0.3, 6.0);
}

float db_radius()
{
	return 1.0 + 0.8 * ballSize;
}

// tile rows across the ball, pole to pole
float db_rows()
{
	return floor(mix(60.0, 30.0, tileSize));
}

float db_spin()
{
	return clockAt(vec2(0.0, 0.0)).x;
}

// the four spotlights: where they hang, and their gel colours
vec3 db_lightpos(float k)
{
	if (k < 0.5)
		return vec3(-8.0, 5.5, 0.5);
	if (k < 1.5)
		return vec3(8.5, 4.5, 1.5);
	if (k < 2.5)
		return vec3(-6.0, -2.5, 3.0);
	return vec3(6.5, -1.0, 13.0);
}

vec3 db_lightcol(float k)
{
	float h = dbPalette - 0.5 + iHuePhase;
	float hk = k < 0.5 ? 0.9 : (k < 1.5 ? 0.52 : (k < 2.5 ? 0.08 : 0.75));
	return hsv2rgb(vec3(fract(hk + h), k < 2.5 ? 0.85 : 0.7, 1.0));
}

// ball-local frame: spin about the hanging axis, with a slight tilt toward the camera. The turn
// is passed as (cos spin, sin spin, cos tilt, sin tilt) so it is worked out once per pixel.
vec4 db_turn(float spin)
{
	float tl = 0.15 + 0.45 * tiltBall;
	return vec4(cos(spin), sin(spin), cos(tl), sin(tl));
}

vec3 db_tolocal(vec3 v, vec4 q)
{
	vec3 a = vec3(v.x, q.z * v.y - q.w * v.z, q.w * v.y + q.z * v.z);
	return vec3(q.x * a.x + q.y * a.z, a.y, -q.y * a.x + q.x * a.z);
}

vec3 db_toworld(vec3 v, vec4 q)
{
	vec3 a = vec3(q.x * v.x - q.y * v.z, v.y, q.y * v.x + q.x * v.z);
	return vec3(a.x, q.z * a.y + q.w * a.z, -q.w * a.y + q.z * a.z);
}

// the tile under local direction n: x,y = offset from the tile's centre in tile units (-0.5..0.5),
// zw = the tile's id
vec4 db_tile(vec3 n)
{
	float rows = db_rows();
	float rowH = 3.14159265 / rows;
	float lat = asin(clamp(n.y, -1.0, 1.0));
	float lon = atan(n.z, n.x);
	float r = floor((lat + 1.5707963) / rowH);
	float latc = -1.5707963 + (r + 0.5) * rowH;
	float cnt = max(floor(6.2831853 * cos(latc) / rowH), 3.0);
	float lw = 6.2831853 / cnt;
	float c = floor((lon + 3.14159265) / lw);
	float lonc = -3.14159265 + (c + 0.5) * lw;
	return vec4((lat - latc) / rowH, (lon - lonc) / lw, r, c);
}

// a tile's centre normal (local), with its own small wobble
vec3 db_tilenormal(vec2 id)
{
	float rows = db_rows();
	float rowH = 3.14159265 / rows;
	float latc = -1.5707963 + (id.x + 0.5) * rowH;
	float cnt = max(floor(6.2831853 * cos(latc) / rowH), 3.0);
	float lonc = -3.14159265 + (id.y + 0.5) * 6.2831853 / cnt;
	latc += (db_hash(id * 1.7 + 3.1) - 0.5) * rowH * 0.35 * jitter;
	lonc += (db_hash(id * 2.3 + 7.7) - 0.5) * rowH * 0.35 * jitter;
	return vec3(cos(latc) * cos(lonc), sin(latc), cos(latc) * sin(lonc));
}

// how much of light k the ball throws toward direction d (world, from the ball's centre): the one
// tile whose normal is the half-vector, if the half-vector lands on that tile's centre
float db_fleck(vec3 d, vec3 L, vec4 rq)
{
	// the ball's own shadow: nothing reaches straight on past it, where the tiles only graze
	float shade = smoothstep(0.92, 0.6, dot(d, L));
	if (shade <= 0.0)
		return 0.0;
	vec3 h = normalize(d - L);
	vec3 hl = db_tolocal(h, rq);
	// the tile under the half-vector, as in db_tile and db_tilenormal, but turning the half-vector
	// onto the tile's centre by its small offsets rather than rebuilding the centre from angles
	float rows = db_rows();
	float rowH = 3.14159265 / rows;
	float sl = clamp(hl.y, -1.0, 1.0);
	float cl = max(length(hl.xz), 1e-6);
	float lat = asin(sl);
	float lon = atan(hl.z, hl.x);
	float r = floor((lat + 1.5707963) / rowH);
	float latc = -1.5707963 + (r + 0.5) * rowH;
	float e0 = lat - latc;
	// the row's tile count, from its centre exactly as db_tile has it, so every pixel agrees
	float cnt = max(floor(6.2831853 * cos(latc) / rowH), 3.0);
	float lw = 6.2831853 / cnt;
	float c = floor((lon + 3.14159265) / lw);
	vec2 id = vec2(r, c);
	float lonc = -3.14159265 + (c + 0.5) * lw;
	// the tile's wobbled centre, as offsets from the half-vector
	float e1 = e0 - (db_hash(id * 1.7 + 3.1) - 0.5) * rowH * 0.35 * jitter;
	float e2 = lon - lonc - (db_hash(id * 2.3 + 7.7) - 0.5) * rowH * 0.35 * jitter;
	// far off the tile's centre the fleck is dark: the reflection moves at least 2 cos(incidence)
	// times as far as the normal does, so skip the rest once even its faint halo is gone
	float w = 0.12 + 0.14 * fleckSize;
	float off = sqrt(e1 * e1 + e2 * e2 * cl * cl);
	if (2.0 * dot(h, -L) * off > 3.3 * w * rowH)
		return 0.0;
	float e12 = e1 * e1;
	float c1 = 1.0 - e12 * 0.5 + e12 * e12 / 24.0;
	float s1 = e1 - e1 * e12 / 6.0;
	float cLat = cl * c1 + sl * s1;
	float sLat = sl * c1 - cl * s1;
	float co = hl.x / cl;
	float so = hl.z / cl;
	float c2 = cos(e2);
	float s2 = sin(e2);
	vec3 nc = vec3(cLat * (co * c2 + so * s2), sLat, cLat * (so * c2 - co * s2));
	// the fleck is the light this tile really sends out: a round spot about its reflection direction
	vec3 dc = reflect(L, db_toworld(nc, rq));
	float ang = length(d - dc) / rowH;
	float b = smoothstep(w, w * 0.55, ang) + 0.18 * exp(-ang * ang / (w * w * 2.5));
	// some tiles are dull or missing, most are bright
	float tb = 0.45 + 0.75 * db_hash(id + 11.0);
	return b * tb * shade;
}

// the four gel colours, worked out once per frame
vec4 tint(vec2 uv)
{
	return vec4(db_lightcol(floor(uv.x * 4.0)), 1.0);
}

vec4 tick(vec2 uv)
{
	vec4 c = clock(uv);
	float a = c.x + iDelta * (0.05 + 0.55 * spinSpeed);
	return vec4(rc_mod(a, 6.2831853), 0.0, 0.0, 1.0);
}

// distance from the ball's centre to the room's walls along d
float db_roomhit(vec3 o, vec3 d)
{
	vec3 lo = vec3(-11.0, -3.2, -2.0);
	vec3 hi = vec3(11.0, 7.5, 17.0);
	vec3 t1 = (lo - o) / d;
	vec3 t2 = (hi - o) / d;
	vec3 tf = max(t1, t2);
	return min(tf.x, min(tf.y, tf.z));
}

float db_fl()
{
	return 1.35;
}

vec2 db_project(vec3 p)
{
	return p.xy * db_fl() / max(p.z, 0.05);
}

// each haze beam: a picked tile reflecting one light; x,y = its start on screen, z,w = its end
vec4 aim(vec2 uv)
{
	float i = floor(uv.x * 24.0);
	float k = rc_mod(i, 4.0);
	float spin = db_spin();
	vec3 C = db_center();
	vec3 L = normalize(C - db_lightpos(k));
	float rows = db_rows();
	// a tile on the side the light falls on
	vec2 id = vec2(floor(db_hash(vec2(i, 3.0)) * rows), 0.0);
	float rowH = 3.14159265 / rows;
	float latc = -1.5707963 + (id.x + 0.5) * rowH;
	float cnt = max(floor(6.2831853 * cos(latc) / rowH), 3.0);
	id.y = floor(db_hash(vec2(i, 9.0)) * cnt);
	vec4 rq = db_turn(spin);
	vec3 n = db_toworld(db_tilenormal(id), rq);
	// a tile turned away from its light: take the one on the far side of the ball instead
	if (dot(n, -L) < 0.05) {
		id.y = rc_mod(id.y + floor(cnt * 0.5), cnt);
		n = db_toworld(db_tilenormal(id), rq);
	}
	if (dot(n, -L) < 0.05)
		return vec4(0.0);
	vec3 d = reflect(L, n);
	float th = db_roomhit(C, d);
	vec3 E = C + d * th;
	// clip beams that run back past the camera
	if (E.z < 0.6) {
		float tc = (0.6 - C.z) / d.z;
		E = C + d * tc;
	}
	vec2 s = db_project(C + d * db_radius());
	vec2 e = db_project(E);
	return vec4(s, e);
}

// the beams sorted by their angle round the ball on screen (every beam is a radial line from
// the ball's centre): texel (b, slot) holds the slot-th beam that can light angle bin b, as
// (angle, start radius, end radius, beam number + 1); 0 when the bin has no more
vec4 sortBeams(vec2 uv)
{
	float b = floor(uv.x * 96.0);
	float slot = floor(uv.y * 8.0);
	vec3 C = db_center();
	vec2 bs = db_project(C);
	float sR = db_radius() * db_fl() / C.z;
	float th = (b + 0.5) / 96.0 * 6.2831853 - 3.14159265;
	// how far off its line a beam's glow still shows, as an angle, for pixels outside the ball
	float px = 1.0 / iResolution.y;
	float margin = asin(min(30.0 * px / (sR * 0.97), 1.0)) + 3.14159265 / 96.0;
	float n = 0.0;
	vec4 found = vec4(0.0);
	for (int i = 0; i < 24; i++) {
		vec4 bm = beamsAt(vec2(float(i), 0.0));
		vec2 ab = bm.zw - bm.xy;
		if (dot(ab, ab) < 0.0001)
			continue;
		vec2 qs = bm.xy - bs;
		vec2 qe = bm.zw - bs;
		vec2 qd = dot(qe, qe) > dot(qs, qs) ? qe : qs;
		float phi = atan(qd.y, qd.x);
		float dp = phi - th;
		dp -= 6.2831853 * floor((dp + 3.14159265) / 6.2831853);
		if (abs(dp) > margin)
			continue;
		if (abs(n - slot) < 0.5)
			found = vec4(phi, length(qs), length(qe), float(i) + 1.0);
		n += 1.0;
	}
	return found;
}

vec4 generate(vec2 uv)
{
	float asp = iResolution.x / iResolution.y;
	vec2 sp = vec2((uv.x - 0.5) * asp, 0.5 - uv.y);
	vec3 rd = normalize(vec3(sp, db_fl()));
	float px = 1.0 / iResolution.y;
	vec3 C = db_center();
	float R = db_radius();
	float spin = db_spin();
	float t = iTime;
	float pw = 0.35 + 1.3 * spotPower;
	vec3 L0 = normalize(C - db_lightpos(0.0));
	vec3 L1 = normalize(C - db_lightpos(1.0));
	vec3 L2 = normalize(C - db_lightpos(2.0));
	vec3 L3 = normalize(C - db_lightpos(3.0));
	vec3 c0 = gelsAt(vec2(0.0, 0.0)).rgb * pw;
	vec3 c1 = gelsAt(vec2(1.0, 0.0)).rgb * pw;
	vec3 c2 = gelsAt(vec2(2.0, 0.0)).rgb * pw;
	vec3 c3 = gelsAt(vec2(3.0, 0.0)).rgb * pw;
	vec3 mixc = (c0 + c1 + c2 + c3) * 0.25;

	// haze density drifting slowly through the room
	vec2 hq = uv * vec2(asp, 1.0);
	float hz = 0.55 * noise(hq * 2.2 + vec2(t * 0.05, -t * 0.03)) + 0.45 * noise(hq * 5.0 - vec2(t * 0.08, t * 0.02));
	hz = (0.35 + 0.9 * haze) * (0.45 + 0.8 * hz);

	// the ball's coverage first: where it hides the room completely, the room is not drawn
	vec3 oc = -C;
	float bb = dot(oc, rd);
	float cc = dot(oc, oc) - R * R;
	float disc = bb * bb - cc;
	float dl = sqrt(max(dot(oc, oc) - bb * bb, 0.0));
	float bcov = smoothstep(R + px * C.z * 1.2, R - px * C.z * 1.2, dl);
	vec4 rq = db_turn(spin);
	vec2 bs = db_project(C);
	float sR = R * db_fl() / C.z;
	vec3 col = vec3(0.0);
	if (bcov < 0.999) {
		// the room: where the view ray lands, and the flecks there
		float tr = db_roomhit(vec3(0.0), rd);
		vec3 P = rd * tr;
		vec3 N = vec3(0.0);
		vec3 lo = vec3(-11.0, -3.2, -2.0);
		vec3 hi = vec3(11.0, 7.5, 17.0);
		if (abs(P.x - lo.x) < 0.01)
			N = vec3(1.0, 0.0, 0.0);
		else if (abs(P.x - hi.x) < 0.01)
			N = vec3(-1.0, 0.0, 0.0);
		else if (abs(P.y - lo.y) < 0.01)
			N = vec3(0.0, 1.0, 0.0);
		else if (abs(P.y - hi.y) < 0.01)
			N = vec3(0.0, -1.0, 0.0);
		else
			N = vec3(0.0, 0.0, -1.0);
		vec3 dP = P - C;
		float dist = length(dP);
		vec3 d = dP / dist;
		float fall = 30.0 / (dist * dist + 12.0);
		float facing = sqrt(max(dot(-d, N), 0.0));
		vec3 fl = c0 * db_fleck(d, L0, rq) + c1 * db_fleck(d, L1, rq) + c2 * db_fleck(d, L2, rq) + c3 * db_fleck(d, L3, rq);
		fl *= fall * facing * 3.0;
		// the room's own light: gel washes spilling across the walls, a darker floor
		float side = smoothstep(-8.0, 8.0, P.x);
		vec3 washc = mix(c0, c1, side);
		washc = mix(washc, c3, smoothstep(10.0, 17.0, P.z) * 0.5);
		float wl = (0.06 + 0.22 * wash) * (0.55 + 0.45 * sin(P.x * 0.35 + P.y * 0.5 + 1.0));
		vec3 room = washc * wl * (N.y > 0.5 ? 0.55 : 1.0);
		vec4 inp = input(uv);
		room = mix(room, inp.rgb * 0.6, inputMix * inp.a * step(0.5, -N.z));
		col = room + fl;

		// haze: light scattered round the ball and along the spotlights' beams
		vec2 q = sp - bs;
		float glow = exp(-max(length(q) - sR, 0.0) * 2.2);
		vec3 fog = mixc * glow * 0.35 * hz;
		for (int k = 0; k < 4; k++) {
			float fk = float(k);
			vec3 lp = db_lightpos(fk);
			vec3 lc = k == 0 ? c0 : (k == 1 ? c1 : (k == 2 ? c2 : c3));
			// the beam from the lamp to the ball, a soft cone in the smoke
			vec3 lpc = lp.z < 0.6 ? C + (lp - C) * ((0.6 - C.z) / (lp.z - C.z)) : lp;
			vec2 a = db_project(lpc);
			vec2 ab = bs - a;
			float h = clamp(dot(sp - a, ab) / dot(ab, ab), 0.0, 1.0);
			float dd = length(sp - a - ab * h);
			float wdt = mix(0.02, sR * 1.05, h);
			float cone = smoothstep(wdt, wdt * 0.3, dd) * (0.4 + 0.6 * h);
			fog += lc * cone * 0.32 * hz;
			// the lamp itself, where it is in frame
			if (lp.z > 0.6)
				fog += lc * exp(-length(sp - a) * 40.0) * 2.0 + vec3(1.0) * exp(-length(sp - a) * 120.0);
		}
		col += fog;

		// the reflected beams: thin bright lines from the ball out to their flecks
		vec3 bm = vec3(0.0);
		// only the few beams listed for this pixel's angle round the ball can reach it
		float pth = atan(q.y, q.x);
		float pr = length(q);
		float bin = min(floor((pth + 3.14159265) / 6.2831853 * 96.0), 95.0);
		for (int i = 0; i < 8; i++) {
			vec4 b = binsAt(vec2(bin, float(i)));
			if (b.w < 0.5)
				break;
			float ang = pth - b.x;
			float a = pr * cos(ang);
			float perp = pr * abs(sin(ang));
			float ac = clamp(a, min(b.y, b.z), max(b.y, b.z));
			float dd = length(vec2(a - ac, perp));
			float h = clamp((a - b.y) / (b.z - b.y), 0.0, 1.0);
			float core = smoothstep(px * 1.6, px * 0.3, dd);
			float soft = exp(-dd / (px * 6.0)) * 0.35;
			float k = rc_mod(b.w - 1.0, 4.0);
			vec3 lc = k < 0.5 ? c0 : (k < 1.5 ? c1 : (k < 2.5 ? c2 : c3));
			bm += lc * (core * 0.6 + soft) * (1.0 - h * 0.7);
		}
		col += bm * (0.35 + 2.3 * beamAmt) * hz;

		// the hanging rod
		float rodX = abs(sp.x - bs.x);
		float rod = smoothstep(px * 2.5, px * 0.8, rodX) * step(sp.y, 0.6) * step(bs.y + sR * 0.9, sp.y);
		col = mix(col, vec3(0.08, 0.08, 0.1) + mixc * 0.25 * smoothstep(px * 2.0, 0.0, rodX - px * 0.6), rod);

	}
	// the ball
	if (bcov > 0.0) {
		float th = -bb - sqrt(max(disc, 0.0));
		vec3 hp = rd * th;
		vec3 n = normalize(hp - C);
		vec3 nl = db_tolocal(n, rq);
		vec4 tl = db_tile(nl);
		vec3 ncl = db_tilenormal(tl.zw);
		vec3 nw = db_toworld(ncl, rq);
		vec3 rv = reflect(rd, nw);
		float tb = db_hash(tl.zw + 11.0);
		// what each mirror sees: the gel spots (white-hot when dead on), the coloured smoke
		vec3 bc = vec3(0.0);
		for (int k = 0; k < 4; k++) {
			float fk = float(k);
			vec3 Lk = k == 0 ? L0 : (k == 1 ? L1 : (k == 2 ? L2 : L3));
			vec3 lc = k == 0 ? c0 : (k == 1 ? c1 : (k == 2 ? c2 : c3));
			float al = max(dot(rv, -Lk), 0.0);
			// al^6, al^60 and al^900 by squaring
			float a3 = al * al * al;
			float a6 = a3 * a3;
			float a12 = a6 * a6;
			float a24 = a12 * a12;
			float a60 = a24 * a24 * a12;
			float a120 = a60 * a60;
			float a240 = a120 * a120;
			float a900 = a240 * a240 * a240 * a120 * a60;
			bc += lc * (a6 * 0.55 + a60 * 2.0) + (lc + 1.2) * a900 * 6.0;
		}
		// the room and the other mirrors, dimly
		float rs = 0.5 + 0.5 * sin(rv.x * 3.0 + rv.y * 2.0 + spin * 2.0);
		bc += mix(c0, c1, rs) * 0.22 + c2 * 0.1 * max(-rv.y, 0.0) + vec3(0.06);
		bc *= 0.55 + 0.7 * tb;
		// glitter: every tile flashes now and then as the turning ball swings it past a light
		float tw = pow(0.5 + 0.5 * sin(spin * (9.0 + 14.0 * tb) + db_hash(tl.zw + 5.0) * 6.2832), 160.0);
		vec3 twc = db_hash(tl.zw + 2.0) < 0.5 ? mix(c0, c1, tb) : mix(c2, c3, tb);
		bc += (twc * 1.5 + 0.5) * tw * pw;
		// dark grout between the tiles, and a bevel catching light on each tile's edge
		float e = max(abs(tl.x), abs(tl.y));
		float grout = smoothstep(0.38, 0.46, e);
		bc = mix(bc, vec3(0.02) + mixc * 0.04, grout);
		// a little shading toward the limb
		float ndv = max(dot(n, -rd), 0.0);
		bc *= 0.55 + 0.45 * ndv;
		bc += mixc * pow(1.0 - ndv, 3.0) * 0.4;
		col = mix(col, bc, bcov);
	}
	// star glints where the ball mirrors each spot straight at the camera
	for (int k = 0; k < 4; k++) {
		vec3 Lk = k == 0 ? L0 : (k == 1 ? L1 : (k == 2 ? L2 : L3));
		vec3 lc = k == 0 ? c0 : (k == 1 ? c1 : (k == 2 ? c2 : c3));
		vec3 nh = normalize(-Lk - normalize(C));
		vec3 sp3 = C + nh * R;
		if (dot(nh, -normalize(sp3)) < 0.1)
			continue;
		vec2 g = abs(sp - db_project(sp3));
		vec2 gd = abs(vec2(g.x - g.y, g.x + g.y)) * 0.7071;
		float r = length(g);
		// only the star's thin arms and its core reach visibly far
		if (min(g.x, g.y) > 0.03 && min(gd.x, gd.y) > 0.03 && r > 0.12)
			continue;
		float star = exp(-g.x * 260.0 - g.y * 9.0) + exp(-g.y * 260.0 - g.x * 9.0);
		star += 0.5 * (exp(-gd.x * 300.0 - gd.y * 18.0) + exp(-gd.y * 300.0 - gd.x * 18.0));
		col += (lc * 0.7 + vec3(0.5)) * (star * 0.9 + exp(-r * 70.0) * 1.5) * pw * 0.8;
	}
	return vec4(col, 1.0);
}

vec4 feedback(vec2 uv)
{
	float f60 = iDelta * 60.0;
	vec2 px = 1.0 / iResolution;
	// the bloom: last frame's light, softened and pulled with Zoom / Rotate, under this frame
	vec2 p = rot(uv - 0.5, rotate) / (zoom / 1.01) + 0.5;
	vec3 b = prev(p + vec2(px.x * 2.0, 0.0)).rgb + prev(p - vec2(px.x * 2.0, 0.0)).rgb
	       + prev(p + vec2(0.0, px.y * 2.0)).rgb + prev(p - vec2(0.0, px.y * 2.0)).rgb;
	b *= 0.25;
	if (hueShift != 0.0)
		b = hue_rotate(b, hueShift * 0.2);
	float keep = pow(clamp(decay * (0.1 + 0.4 * bloom), 0.0, 0.92), f60);
	vec3 g = gen(uv).rgb;
	return vec4(g + max(b - g, vec3(0.0)) * keep, 1.0);
}

vec4 output(vec2 uv)
{
	vec3 c = prev(uv).rgb;
	c = 1.0 - exp(-c * 1.25);
	vec2 d = uv - 0.5;
	c *= 1.0 - 0.35 * dot(d, d);
	float l = luma(c);
	c = mix(vec3(l), c, saturation) * brightness;
	return vec4(c, 1.0);
}
