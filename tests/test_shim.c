/* rc_shim tests: GLSL -> OBS effect rewrites. */
#include "check.h"
#include "core/rc_shim.h"
#include <string.h>

static void expect(const char *in, const char *want)
{
	char *out = rc_shim_translate(in);
	CHECK(out && strcmp(out, want) == 0, "in [%s] want [%s] got [%s]", in, want, out ? out : "(null)");
	free(out);
}

static void splat(void) { expect("vec3 c = vec3(1.0);", "vec3 c = ((1.0) * float3(1.0, 1.0, 1.0));"); }

/* single-arg vecN(...) is a scalar splat only: the shim has no types, so a vector argument (truncation)
 * becomes a vector multiply, a type error on GL. Truncation is written as a swizzle (v4.xyz). */
static void vector_arg_pinned(void)
{
	expect("vec3(v4)", "((v4) * float3(1.0, 1.0, 1.0))");
	expect("vec3(v4.xyz)", "((v4.xyz) * float3(1.0, 1.0, 1.0))");
}

static void multi_arg_untouched(void) { expect("vec3(1.0, 0.0, a)", "vec3(1.0, 0.0, a)"); }

static void nested_args(void)
{
	expect("vec2(sin(t * 2.0))", "((sin(t * 2.0)) * float2(1.0, 1.0))");
	expect("vec3(f(a, b))", "((f(a, b)) * float3(1.0, 1.0, 1.0))");
	expect("vec3(length(vec2(x)))", "((length(((x) * float2(1.0, 1.0)))) * float3(1.0, 1.0, 1.0))");
	expect("vec2(a[i], b)", "vec2(a[i], b)");
}

static void atan2_rewrite(void)
{
	expect("atan(p.y, p.x)", "atan2(p.y, p.x)");
	expect("atan(x)", "atan(x)");
	expect("atan(f(a, b))", "atan(f(a, b))");
	expect("atan(f(a, b), c)", "atan2(f(a, b), c)");
}

static void mod_rewrite(void)
{
	expect("mod(a, 2.0)", "rc_mod(a, 2.0)");
	expect("model(x)", "model(x)");
}

static void uniform_init_stripped(void)
{
	expect("uniform float a = 0.3; // @range 0 1", "uniform float a; // @range 0 1");
	expect("uniform vec3 t = vec3(1,0,0); // @color", "uniform float3 t; // @color");
	expect("uniform float b;", "uniform float b;");
}

static void comments_untouched(void)
{
	expect("// vec3(1.0)\n", "// vec3(1.0)\n");
	expect("/* mod(a,b) */ x", "/* mod(a,b) */ x");
	expect("s = \"mod(a) vec3(1)\";", "s = \"mod(a) vec3(1)\";");
}

static void reserved_renamed(void)
{
	expect("vec4 output(vec2 uv) { return input(uv); }", "vec4 rc_output(vec2 uv) { return rc_input(uv); }");
	expect("inputMix my_output output2", "inputMix my_output output2");
	expect("// input output\n", "// input output\n");
}

static void line_count_preserved(void)
{
	rc_buf b;
	rc_buf_init(&b);
	for (int i = 0; i < 40; i++) {
		if (i % 7 == 0)
			rc_buf_append(&b, "/* block\n comment vec3(1.0)\n mod(a,b) */\n");
		else if (i % 5 == 0)
			rc_buf_append(&b, "vec3 c = vec3(sin(t),\n 1.0);\n");
		else if (i % 3 == 0)
			rc_buf_append(&b, "uniform float u = \n 0.5; // @range 0 1\n");
		else
			rc_buf_append(&b, "float x = mod(atan(y, x), 2.0);\n");
	}
	char *out = rc_shim_translate(b.s);
	CHECK(out && rc_count_lines(b.s) == rc_count_lines(out), "lines %d vs %d", rc_count_lines(b.s),
	      out ? rc_count_lines(out) : -1);
	free(out);
	rc_buf_free(&b);
}

int main(void)
{
	splat();
	vector_arg_pinned();
	multi_arg_untouched();
	nested_args();
	atan2_rewrite();
	mod_rewrite();
	uniform_init_stripped();
	comments_untouched();
	reserved_renamed();
	line_count_preserved();
	if (!fails)
		printf("ok\n");
	return fails ? 1 : 0;
}
