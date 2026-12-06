/* rc_sim tests: @state / @step / @scatter declarations. */
#include "check.h"
#include "core/rc_sim.h"
#include <string.h>

static const char *fluid = "// a fluid\n"
			   "// @state velocity 0.5\n"
			   "// @state pressure 0.5 full\n"
			   "// @step advect -> velocity\n"
			   "// @step jacobi -> pressure x20\n"
			   "//   @step project -> velocity\n"
			   "uniform float visc = 0.5; // @range 0 1 @step 0.05\n"
			   "vec4 advect(vec2 uv) { return velocity(uv); }\n"
			   "vec4 jacobi(vec2 uv) { return pressure(uv); }\n"
			   "float4 project (vec2 uv) { return velocity(uv); }\n";

static void parses_fluid(void)
{
	rc_sim_decl d;
	int r = rc_sim_parse(fluid, &d);
	CHECK(r == 0, "parse ok (%s)", d.error);
	CHECK(d.nstates == 2 && d.nsteps == 3, "counts %d %d", d.nstates, d.nsteps);
	CHECK(!strcmp(d.s[0].name, "velocity") && d.s[0].scale == 0.5f && !d.s[0].full && !d.s[0].fixed_w, "velocity");
	CHECK(!strcmp(d.s[1].name, "pressure") && d.s[1].full && d.s[1].line == 3, "pressure");
	CHECK(!strcmp(d.st[0].fn, "advect") && d.st[0].target == 0 && d.st[0].repeat == 1 && !d.st[0].scatter, "advect");
	CHECK(!strcmp(d.st[1].fn, "jacobi") && d.st[1].target == 1 && d.st[1].repeat == 20 && d.st[1].line == 5, "jacobi");
	CHECK(!strcmp(d.st[2].fn, "project") && d.st[2].target == 0, "project");
	CHECK(rc_sim_draws(&d) == 22, "draws %d", rc_sim_draws(&d));
	int w, h;
	rc_sim_state_size(&d.s[0], 1280, 720, &w, &h);
	CHECK(w == 640 && h == 360, "scaled size %dx%d", w, h);
}

static void parses_scatter(void)
{
	const char *code = "// @state agents 256x128 full wrap\n"
			   "// @state trail 0.25 wrap\n"
			   "// @step move -> agents\n"
			   "// @scatter deposit agents -> trail accumulate\n"
			   "// @scatter deposit agents -> trail\n"
			   "vec4 move(vec2 uv) { return agents(uv); }\n"
			   "Splat deposit(vec2 uv) { Splat s; s.pos = uv; s.color = vec4(1.0); return s; }\n";
	rc_sim_decl d;
	int r = rc_sim_parse(code, &d);
	CHECK(r == 0, "parse ok (%s)", d.error);
	CHECK(d.nstates == 2 && d.nsteps == 3, "counts %d %d", d.nstates, d.nsteps);
	CHECK(d.s[0].fixed_w == 256 && d.s[0].fixed_h == 128 && d.s[0].full && d.s[0].wrap && d.s[0].scale == 0.0f,
	      "agents");
	CHECK(d.s[1].wrap && !d.s[1].full, "trail");
	CHECK(d.st[1].scatter && d.st[1].source == 0 && d.st[1].target == 1 && d.st[1].accumulate &&
		      d.st[1].repeat == 1,
	      "scatter accumulate");
	CHECK(d.st[2].scatter && !d.st[2].accumulate, "scatter clear");
	CHECK(d.st[0].source == -1, "gather has no source");
	int w, h;
	rc_sim_state_size(&d.s[0], 1280, 720, &w, &h);
	CHECK(w == 256 && h == 128, "fixed size %dx%d", w, h);
	rc_sim_state_size(&d.s[1], 1280, 720, &w, &h);
	CHECK(w == 320 && h == 180, "quarter size %dx%d", w, h);
	rc_sim_state_size(&d.s[1], 2, 2, &w, &h);
	CHECK(w == 1 && h == 1, "never 0 (%dx%d)", w, h);
}

static void no_declarations(void)
{
	rc_sim_decl d;
	CHECK(rc_sim_parse("vec4 generate(vec2 uv) { return vec4(1.0); }\n// @group X\n", &d) == 0, "ok");
	CHECK(d.nstates == 0 && d.nsteps == 0 && rc_sim_draws(&d) == 0, "none");
	CHECK(rc_sim_parse("", &d) == 0 && d.nstates == 0, "empty");
	CHECK(rc_sim_parse(NULL, &d) == 0 && d.nstates == 0, "null");
	/* inside a block comment, or after code on the line: not a declaration */
	CHECK(rc_sim_parse("/*\n// @state a 0.5\n*/\nfloat x; // @state b 0.5\n", &d) == 0 && d.nstates == 0,
	      "block / trailing ignored (%d)", d.nstates);
}

static void expect_error(const char *code, int line, const char *what)
{
	rc_sim_decl d;
	int r = rc_sim_parse(code, &d);
	char want[32];
	snprintf(want, sizeof want, "line %d: ", line);
	CHECK(r == -1, "%s: should fail", what);
	CHECK(!strncmp(d.error, want, strlen(want)), "%s: error [%s], want line %d", what, d.error, line);
	CHECK(strstr(d.error, what) != NULL, "error [%s] should mention '%s'", d.error, what);
}

static void errors(void)
{
	const char *fn = "vec4 f(vec2 uv) { return vec4(0.0); }\nSplat g(vec2 uv) { Splat s; return s; }\n";
	char buf[2048];
	snprintf(buf, sizeof buf, "// @state a 0.5\n// @state b 0.5\n// @state c 0.5\n// @state d 0.5\n// @state e 0.5\n%s", fn);
	expect_error(buf, 5, "at most 4");
	snprintf(buf, sizeof buf, "// @state a 0.5\n\n// @step f -> nope\n%s", fn);
	expect_error(buf, 3, "unknown state 'nope'");
	snprintf(buf, sizeof buf, "// @state a 0.5\n// @step f -> a x40\n// @step f -> a x25\n%s", fn);
	expect_error(buf, 3, "64 draws");
	snprintf(buf, sizeof buf, "// @state a 0.5\n// @step f -> a x65\n%s", fn);
	expect_error(buf, 2, "1..64");
	snprintf(buf, sizeof buf, "// @state a 2048x16\n%s", fn);
	expect_error(buf, 1, "1..1024");
	snprintf(buf, sizeof buf, "// @state a 0.1\n%s", fn);
	expect_error(buf, 1, "0.25..1");
	snprintf(buf, sizeof buf, "// @state a 0.5\n// @step missing -> a\n%s", fn);
	expect_error(buf, 2, "vec4 missing(vec2 uv)");
	snprintf(buf, sizeof buf, "// @state a 0.5\n// @state b 0.5\n// @scatter f a -> b\n%s", fn);
	expect_error(buf, 3, "Splat f(vec2 uv)");
	snprintf(buf, sizeof buf, "// @state a 0.5\n// @scatter g a -> a\n%s", fn);
	expect_error(buf, 2, "source and target");
	snprintf(buf, sizeof buf, "// @state a 0.5\n// @state a 0.25\n%s", fn);
	expect_error(buf, 2, "duplicate state 'a'");
	snprintf(buf, sizeof buf, "// @state prev 0.5\n%s", fn);
	expect_error(buf, 1, "'prev' is a built-in");
	snprintf(buf, sizeof buf, "// @state a 0.5 shiny\n%s", fn);
	expect_error(buf, 1, "unknown word 'shiny'");
	snprintf(buf, sizeof buf, "// @state a 0.5\n// @step f a\n%s", fn);
	expect_error(buf, 2, "@step <fn> -> <state>");
	snprintf(buf, sizeof buf, "// @step f -> a\n// @state a 0.5\n%s", fn);
	CHECK(rc_sim_parse(buf, &(rc_sim_decl){0}) == 0, "states may follow steps");
	/* 13 steps */
	rc_buf b;
	rc_buf_init(&b);
	rc_buf_append(&b, "// @state a 0.5\n");
	for (int i = 0; i < 13; i++)
		rc_buf_append(&b, "// @step f -> a\n");
	rc_buf_append(&b, fn);
	expect_error(b.s, 14, "at most 12");
	rc_buf_free(&b);
	/* a step without any state */
	snprintf(buf, sizeof buf, "\n// @step f -> a\n%s", fn);
	expect_error(buf, 2, "unknown state 'a'");
	/* a state no step writes */
	snprintf(buf, sizeof buf, "// @state a 0.5\n// @state b 0.5\n// @step f -> a\n%s", fn);
	expect_error(buf, 2, "no step writes 'b'");
}

int main(void)
{
	parses_fluid();
	parses_scatter();
	no_declarations();
	errors();
	if (fails)
		printf("%d failures\n", fails);
	else
		printf("sim: ok\n");
	return fails != 0;
}
