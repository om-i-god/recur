/* rc_annot tests: uniform annotation parsing. */
#include "check.h"
#include "core/rc_annot.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static int near(float a, float b) { return fabsf(a - b) < 1e-5f; }

static void parses_full(void)
{
	rc_uniform_list l;
	int r = rc_annot_parse("// @group Shape\n"
			       "uniform float warp = 0.3; // @range 0 2 @macro 1 @label \"Warp\"\n",
			       &l);
	CHECK(r == 0, "r=%d %s", r, l.error);
	CHECK(l.count == 1, "count %d", l.count);
	rc_uniform *u = &l.u[0];
	CHECK(strcmp(u->name, "warp") == 0, "name %s", u->name);
	CHECK(u->type == RC_U_FLOAT, "type");
	CHECK(near(u->def[0], 0.3f), "def %f", u->def[0]);
	CHECK(near(u->min, 0) && near(u->max, 2), "range %f %f", u->min, u->max);
	CHECK(near(u->step, 0.002f), "step %f", u->step);
	CHECK(u->macro == 1, "macro %d", u->macro);
	CHECK(strcmp(u->label, "Warp") == 0, "label %s", u->label);
	CHECK(strcmp(u->group, "Shape") == 0, "group %s", u->group);
	CHECK(u->line == 2, "line %d", u->line);
}

static void color_parsed(void)
{
	rc_uniform_list l;
	int r = rc_annot_parse("uniform vec3 tint = vec3(1.0, 0.4, 0.8); // @color\n", &l);
	CHECK(r == 0, "r=%d %s", r, l.error);
	CHECK(l.count == 1 && l.u[0].type == RC_U_COLOR, "type");
	CHECK(near(l.u[0].def[0], 1) && near(l.u[0].def[1], 0.4f) && near(l.u[0].def[2], 0.8f), "def");
	CHECK(strcmp(l.u[0].group, "Patch") == 0, "default group %s", l.u[0].group);
	CHECK(strcmp(l.u[0].label, "tint") == 0, "default label");
}

static void default_range(void)
{
	rc_uniform_list l;
	int r = rc_annot_parse("uniform float a = 3.0;\nuniform float b = 0.2;\n", &l);
	CHECK(r == 0 && l.count == 2, "r=%d", r);
	CHECK(near(l.u[0].min, 0) && near(l.u[0].max, 6), "a %f %f", l.u[0].min, l.u[0].max);
	CHECK(near(l.u[1].min, 0) && near(l.u[1].max, 1), "b %f %f", l.u[1].min, l.u[1].max);
}

static void kinds(void)
{
	rc_uniform_list l;
	int r = rc_annot_parse("uniform int n = 3;\nuniform bool on = true;\nuniform float t; // @toggle\n"
			       "uniform float k = 2.0; // @int @step 0.5\nuniform int m;\n",
			       &l);
	CHECK(r == 0 && l.count == 5, "r=%d %s", r, l.error);
	CHECK(l.u[0].type == RC_U_INT && near(l.u[0].def[0], 3) && near(l.u[0].max, 10) && near(l.u[0].step, 1), "int");
	CHECK(l.u[1].type == RC_U_BOOL && near(l.u[1].def[0], 1), "bool");
	CHECK(l.u[2].type == RC_U_BOOL, "toggle");
	CHECK(l.u[3].type == RC_U_INT && near(l.u[3].step, 0.5f), "@int @step");
	CHECK(l.u[4].type == RC_U_INT && near(l.u[4].def[0], 0) && near(l.u[4].min, 0) && near(l.u[4].max, 10) &&
		      near(l.u[4].step, 1),
	      "uniform int m");
}

static void order_preserved(void)
{
	rc_uniform_list l;
	int r = rc_annot_parse("uniform float c;\nuniform float a;\nuniform float b;\n", &l);
	CHECK(r == 0 && l.count == 3, "r=%d", r);
	CHECK(!strcmp(l.u[0].name, "c") && !strcmp(l.u[1].name, "a") && !strcmp(l.u[2].name, "b"), "order");
}

static void builtin_name_rejected(void)
{
	rc_uniform_list l;
	CHECK(rc_annot_parse("uniform float zoom;\n", &l) == -1, "rejected");
	CHECK(strstr(l.error, "line 1") && strstr(l.error, "'zoom' is a built-in"), "err %s", l.error);
	CHECK(rc_is_builtin_name("rcAlphaSoftness") && rc_is_builtin_name("lfo4") && rc_is_builtin_name("macro8") &&
		      rc_is_builtin_name("iHuePhase") && rc_is_builtin_name("rcHueKick"),
	      "names");
	CHECK(!rc_is_builtin_name("warp") && !rc_is_builtin_name("macro9"), "non-names");
	CHECK(rc_is_builtin_name("iKick") && rc_is_builtin_name("iSnare") && rc_is_builtin_name("iHat") &&
		      rc_is_builtin_name("iFlow") && rc_is_builtin_name("iAudio"),
	      "audio uniforms are built-ins");
}

/* prelude helpers, stage names and prelude types are reserved too: a uniform using one gets the clear error */
static void prelude_names_rejected(void)
{
	static const char *const names[] = {"prev", "gen", "input", "output", "rc_input", "rc_output", "rot",
					    "hsv2rgb", "rgb2hsv", "hue_rotate", "noise", "palette", "luma", "rc_mod",
					    "rc_hash", "rcSampler", "VSDefault", "VertData"};
	for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
		char code[96], want[64];
		snprintf(code, sizeof code, "uniform float %s;\n", names[i]);
		snprintf(want, sizeof want, "'%s' is a built-in", names[i]);
		rc_uniform_list l;
		CHECK(rc_annot_parse(code, &l) == -1 && strstr(l.error, want), "%s: err '%s'", names[i], l.error);
	}
}

static void bad_macro_rejected(void)
{
	rc_uniform_list l;
	CHECK(rc_annot_parse("uniform float a; // @macro 9\n", &l) == -1, "9");
	CHECK(strstr(l.error, "line 1"), "err %s", l.error);
	CHECK(rc_annot_parse("uniform float a; // @macro 0\n", &l) == -1, "0");
}

static void duplicate_rejected(void)
{
	rc_uniform_list l;
	CHECK(rc_annot_parse("uniform float a;\nuniform float a;\n", &l) == -1, "dup");
	CHECK(strstr(l.error, "line 2"), "err %s", l.error);
}

static void vec3_without_color_rejected(void)
{
	rc_uniform_list l;
	CHECK(rc_annot_parse("uniform vec3 c;\n", &l) == -1, "vec3");
	CHECK(strstr(l.error, "vec3 uniforms need @color"), "err %s", l.error);
	CHECK(rc_annot_parse("uniform vec4 c;\n", &l) == -1, "vec4");
	CHECK(strstr(l.error, "unsupported uniform type"), "err %s", l.error);
}

static void ignores_commented_out(void)
{
	rc_uniform_list l;
	int r = rc_annot_parse("// uniform float x;\n/* a\n uniform float y;\n*/\n"
			       "/* z */ uniform float w; // ok\n",
			       &l);
	CHECK(r == 0, "r=%d %s", r, l.error);
	CHECK(l.count == 1 && !strcmp(l.u[0].name, "w") && l.u[0].line == 5, "count %d", l.count);
	r = rc_annot_parse("// uniform float x;\n/* uniform float y; */\n", &l);
	CHECK(r == 0 && l.count == 0, "count %d", l.count);
}

static void prose_comment_ignored(void)
{
	rc_uniform_list l;
	int r = rc_annot_parse("// tweak with @range later\nfloat x = 1.0; // see @macro 99\n"
			       "// @range 5 1 is not a group line\nuniform float a;\n",
			       &l);
	CHECK(r == 0 && l.count == 1, "r=%d %s", r, l.error);
}

static void bad_range_rejected(void)
{
	rc_uniform_list l;
	CHECK(rc_annot_parse("uniform float a; // @range 2 1\n", &l) == -1, "reversed");
	CHECK(strstr(l.error, "line 1: @range min must be below max"), "err %s", l.error);
	CHECK(rc_annot_parse("uniform float a; // @range 1 1\n", &l) == -1, "equal");
}

static void too_many_rejected(void)
{
	char buf[4096] = "";
	for (int i = 0; i < 33; i++)
		sprintf(buf + strlen(buf), "uniform float u%d;\n", i);
	rc_uniform_list l;
	CHECK(rc_annot_parse(buf, &l) == -1, "33");
	CHECK(strstr(l.error, "line 33"), "err %s", l.error);
}

int main(void)
{
	parses_full();
	color_parsed();
	default_range();
	kinds();
	order_preserved();
	builtin_name_rejected();
	prelude_names_rejected();
	bad_macro_rejected();
	duplicate_rejected();
	vec3_without_color_rejected();
	ignores_commented_out();
	prose_comment_ignored();
	bad_range_rejected();
	too_many_rejected();
	if (!fails)
		printf("ok\n");
	return fails ? 1 : 0;
}
