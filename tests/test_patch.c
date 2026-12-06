/* rc_patch tests: assembly of prelude + user code + default stages + passes. */
#include "check.h"
#include "core/rc_patch.h"
#include <string.h>

static rc_patch_parts parts;

static int count_of(const char *hay, const char *needle)
{
	int n = 0;
	for (const char *p = hay; (p = strstr(p, needle)); p += strlen(needle))
		n++;
	return n;
}

static void load_parts(void)
{
	parts.prelude = read_data("patch/prelude.effect");
	parts.def_generate = read_data("patch/default_generate.effect");
	parts.def_feedback = read_data("patch/default_feedback.effect");
	parts.def_output = read_data("patch/default_output.effect");
	parts.passes = read_data("patch/passes.effect");
	CHECK(parts.prelude && parts.def_generate && parts.def_feedback && parts.def_output && parts.passes,
	      "data/patch files readable");
}

static void defaults_inserted(void)
{
	rc_patch_info info;
	char *s = rc_patch_assemble("vec4 generate(vec2 uv) { return vec4(1.0); }\n", &parts, &info);
	CHECK(s != NULL, "assemble");
	if (!s)
		return;
	CHECK(info.has_generate == 1 && info.has_feedback == 0 && info.has_output == 0, "flags %d %d %d",
	      info.has_generate, info.has_feedback, info.has_output);
	CHECK(count_of(s, "float4 feedback(") == 1, "feedback once");
	CHECK(count_of(s, "float4 rc_output(") == 1, "output once");
	CHECK(count_of(s, "float4 generate(") == 0, "default generate not inserted");
	free(s);
}

static void user_stage_not_duplicated(void)
{
	rc_patch_info info;
	char *s = rc_patch_assemble("float4 generate(float2 uv) { return 0; }\n"
				    "float4 feedback(float2 uv) { return 0; }\n"
				    "float4 rc_output(float2 uv) { return 0; }\n",
				    &parts, &info);
	CHECK(s != NULL, "assemble");
	if (!s)
		return;
	CHECK(info.has_generate && info.has_feedback && info.has_output, "all detected");
	CHECK(count_of(s, "float4 feedback(") == 1, "feedback once");
	CHECK(count_of(s, "float4 rc_output(") == 1, "output once");
	CHECK(count_of(s, "float4 generate(") == 1, "generate once");
	free(s);
}

static void commented_stage_ignored(void)
{
	rc_patch_info info;
	char *s = rc_patch_assemble("// vec4 output(vec2 uv) {}\n/* vec4 feedback(vec2 uv) {} */\n", &parts, &info);
	CHECK(s != NULL, "assemble");
	if (!s)
		return;
	CHECK(info.has_output == 0 && info.has_feedback == 0, "comments ignored");
	free(s);
}

static void user_line0_correct(void)
{
	rc_patch_info info;
	const char *user = "// first user line\nvec4 generate(vec2 uv) { return vec4(0.0); }\n";
	char *s = rc_patch_assemble(user, &parts, &info);
	CHECK(s != NULL, "assemble");
	if (!s)
		return;
	const char *p = s;
	for (int l = 1; l < info.user_line0; l++) {
		p = strchr(p, '\n');
		CHECK(p != NULL, "line exists");
		if (!p) {
			free(s);
			return;
		}
		p++;
	}
	CHECK(strncmp(p, "// first user line\n", 19) == 0, "line %d is user line 1", info.user_line0);
	CHECK(info.user_lines == 2, "user_lines %d", info.user_lines);
	free(s);
}

static void techniques_present(void)
{
	rc_patch_info info;
	char *s = rc_patch_assemble("", &parts, &info);
	CHECK(s != NULL, "assemble");
	if (!s)
		return;
	CHECK(strstr(s, "technique Generate") && strstr(s, "technique Feedback") && strstr(s, "technique Output"),
	      "techniques");
	free(s);
}

static void map_error_user(void)
{
	rc_patch_info info = {1, 1, 1, 120, 10};
	char *m = rc_patch_map_error(&info, "patch (122, 5): Unexpected token");
	CHECK(m && strstr(m, "line 3, col 5: Unexpected token"), "got [%s]", m ? m : "(null)");
	free(m);
}

static void map_error_past_user(void)
{
	rc_patch_info info = {1, 1, 1, 120, 10};
	char *m = rc_patch_map_error(&info, "patch (130, 2): y");
	CHECK(m && strstr(m, "internal line 130: y"), "got [%s]", m ? m : "(null)");
	free(m);
	m = rc_patch_map_error(&info, "patch (129, 2): y");
	CHECK(m && strstr(m, "line 10, col 2: y"), "got [%s]", m ? m : "(null)");
	free(m);
}

static void shim_output_detected(void)
{
	rc_patch_info info;
	char *s = rc_patch_assemble("vec4 output(vec2 uv) { return vec4(1.0); }\n", &parts, &info);
	CHECK(s != NULL, "assemble");
	if (!s)
		return;
	CHECK(info.has_output == 1, "has_output");
	CHECK(count_of(s, "float4 rc_output(") + count_of(s, "vec4 rc_output(") == 1, "rc_output defined exactly once");
	free(s);
}

static void map_error_internal(void)
{
	rc_patch_info info = {1, 1, 1, 120, 10};
	char *m = rc_patch_map_error(&info, "patch (10, 1): x");
	CHECK(m && strstr(m, "internal line 10: x"), "got [%s]", m ? m : "(null)");
	free(m);
	m = rc_patch_map_error(&info, "something else entirely");
	CHECK(m && strcmp(m, "something else entirely") == 0, "passthrough [%s]", m ? m : "(null)");
	free(m);
}

/* OBS's effect parser skips past the current ';' when a vector initializer is malformed (`vec3 x = ;`) and,
   finding no later top-level ';', silently drops the rest of the effect. A second ';' after each top-level
   statement of user code keeps such errors on their own line. */
static void top_level_semicolons_doubled(void)
{
	rc_patch_info info;
	const char *code = "uniform float a = 1.0; // keep; this\n"
			   "/* block; */ vec3 x = ;\n"
			   "float f(float v) { for (int i = 0; i < 2; i++) { v += 1.0; } return v; }\n"
			   "struct S { float q; };\n";
	char *s = rc_patch_assemble(code, &parts, &info);
	CHECK(s != NULL, "assemble");
	if (!s)
		return;
	CHECK(strstr(s, "uniform float a;; // keep; this\n") != NULL, "uniform statement guarded (shim drops the initializer), comment untouched");
	CHECK(strstr(s, "/* block; */ float3 x = ;;\n") || strstr(s, "/* block; */ vec3 x = ;;\n"), "block comment untouched");
	CHECK(strstr(s, "for (int i = 0; i < 2; i++) { v += 1.0; } return v; }\n") != NULL, "function body untouched");
	CHECK(strstr(s, "struct S { float q; };;\n") != NULL, "struct terminator guarded");
	CHECK(info.user_lines == 4, "line count kept (%d)", info.user_lines);
	free(s);
}

/* no declarations: exactly prelude + user code + default stages + passes, as before simulations */
static void no_sim_unchanged(void)
{
	rc_patch_info info;
	const char *user = "float4 generate(float2 uv) { return float4(uv, 0.0, 1.0); }\n";
	char *s = rc_patch_assemble(user, &parts, &info);
	CHECK(s != NULL, "assemble");
	if (!s)
		return;
	rc_buf want;
	rc_buf_init(&want);
	rc_buf_append(&want, parts.prelude);
	rc_buf_append(&want, user);
	rc_buf_append(&want, parts.def_feedback);
	rc_buf_append(&want, parts.def_output);
	rc_buf_append(&want, parts.passes);
	CHECK(!strcmp(s, want.s), "byte-identical to prelude + user + defaults + passes");
	CHECK(info.sim.nstates == 0 && !info.sim_failed, "no sim");
	CHECK(!strstr(s, "rcState") && !strstr(s, "technique Step"), "nothing generated");
	rc_buf_free(&want);
	free(s);
}

static const char *sim_code = "// @state velocity 0.5\n"
			      "// @state agents 64x64 full wrap\n"
			      "// @state trail 0.5\n"
			      "// @step advect -> velocity x3\n"
			      "// @step move -> agents\n"
			      "// @scatter deposit agents -> trail accumulate\n"
			      "vec4 advect(vec2 uv) { return velocity(uv) + agentsAt(uv * agentsSize) + vec4(iStep, iSeed, 0.0, 0.0); }\n"
			      "vec4 move(vec2 uv) { return agents(uv); }\n"
			      "Splat deposit(vec2 uv) { Splat s; s.pos = agents(uv).xy; s.color = vec4(1.0); return s; }\n"
			      "vec4 output(vec2 uv) { return trail(uv) + velocity(uv); }\n";

static void sim_generated(void)
{
	rc_patch_info info;
	char *s = rc_patch_assemble(sim_code, &parts, &info);
	CHECK(s != NULL, "assemble");
	if (!s)
		return;
	CHECK(info.sim.nstates == 3 && info.sim.nsteps == 3, "decl %d %d", info.sim.nstates, info.sim.nsteps);
	CHECK(count_of(s, "uniform texture2d rcState") == 3, "three state textures");
	CHECK(strstr(s, "uniform float2 velocityTexel;") && strstr(s, "uniform float2 agentsSize;"), "size uniforms");
	CHECK(strstr(s, "float4 velocity(float2 uv)") && strstr(s, "float4 trailAt(float2 px)"), "helpers");
	CHECK(strstr(s, "rcState1.SampleLevel(rcSimWrap") && strstr(s, "rcState0.SampleLevel(rcSampler"), "samplers");
	CHECK(count_of(s, "struct Splat") == 1, "Splat once");
	CHECK(strstr(s, "float4 agentsRebin(float2 uv)") && !strstr(s, "trailRebin") && !strstr(s, "velocityRebin"),
	      "Rebin for the agent table only");
	CHECK(strstr(s, "technique Step0") && strstr(s, "technique Step1") && strstr(s, "technique Step2") &&
		      !strstr(s, "technique Step3"),
	      "step techniques");
	CHECK(strstr(s, "return advect(v_in.uv);") != NULL, "gather calls the step");
	CHECK(strstr(s, "Splat rcS = deposit(") && strstr(s, "float4 rcSum = trailAt(rcPx);"), "scatter accumulates");
	/* the helpers come before the user code, the steps after the passes; user line 1 still maps */
	const char *helpers = strstr(s, "float4 velocity(float2 uv)"), *user = strstr(s, "vec4 advect(") ? strstr(s, "vec4 advect(") : strstr(s, "float4 advect(");
	const char *passes = strstr(s, "technique Output"), *steps = strstr(s, "technique Step0");
	CHECK(helpers && user && passes && steps && helpers < user && passes < steps, "order");
	const char *p = s;
	for (int l = 1; l < info.user_line0 && p; l++) {
		p = strchr(p, '\n');
		if (p)
			p++;
	}
	CHECK(p && !strncmp(p, "// @state velocity 0.5", 22), "user line 1 at user_line0");
	CHECK(info.user_lines == 10, "user lines %d", info.user_lines);
	free(s);
}

static void sim_error(void)
{
	rc_patch_info info;
	char *s = rc_patch_assemble("// @state a 0.5\n// @step nope -> a\n", &parts, &info);
	CHECK(s == NULL && info.sim_failed, "a bad declaration fails assembly");
	CHECK(!strncmp(info.sim.error, "line 2: ", 8), "error [%s]", info.sim.error);
	free(s);
}

int main(void)
{
	load_parts();
	defaults_inserted();
	user_stage_not_duplicated();
	commented_stage_ignored();
	user_line0_correct();
	techniques_present();
	map_error_user();
	map_error_past_user();
	shim_output_detected();
	map_error_internal();
	top_level_semicolons_doubled();
	no_sim_unchanged();
	sim_generated();
	sim_error();
	if (fails)
		printf("%d failures\n", fails);
	else
		printf("patch: ok\n");
	return fails != 0;
}
