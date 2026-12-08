/* rc_pad_view — what the game controller is doing right now, as the dock's PAD page shows it: both sticks,
 * both triggers and which buttons are held. Shared by the glue (rc_gamepad, which fills it from SDL and
 * from the panel's mouse) and the panel (rc_panel, which draws it). Plain C++, no Qt, no SDL. */
#pragma once

namespace rcpad {

/* the controls by position, named as an SN30 Pro labels them (east A, south B, north X, west Y) */
enum Ctl { A, B, X, Y, Select, Start, LStick, RStick, L, R, Up, Down, Left, Right, L2, R2, CtlCount };

inline unsigned bit(int c)
{
	return 1u << c;
}

struct View {
	float lx = 0, ly = 0, rx = 0, ry = 0; /* raw stick positions, -1..1, y up */
	float l2 = 0, r2 = 0;                 /* triggers, 0..1 */
	unsigned held = 0;                    /* bit(Ctl) per control held down (L2/R2: past the SMEAR/FLASH point) */
	bool operator==(const View &o) const
	{
		return lx == o.lx && ly == o.ly && rx == o.rx && ry == o.ry && l2 == o.l2 && r2 == o.r2 && held == o.held;
	}
	bool operator!=(const View &o) const { return !(*this == o); }
};

} // namespace rcpad
