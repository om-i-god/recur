/* rc_annot: parses `uniform ... // @annotations` lines of patch code into control descriptors. */
#pragma once

typedef enum { RC_U_FLOAT, RC_U_INT, RC_U_BOOL, RC_U_COLOR } rc_utype;
#define RC_MAX_UNIFORMS 32
typedef struct {
	char name[32], label[48], group[32];
	rc_utype type;
	float def[3]; /* COLOR uses 3, others def[0] (BOOL: 0/1) */
	float min, max, step;
	int macro; /* 0 none, 1..8 */
	int line;  /* 1-based line in user code */
} rc_uniform;
typedef struct {
	rc_uniform u[RC_MAX_UNIFORMS];
	int count;
	char error[256];
} rc_uniform_list;

/* 0 ok; -1 error, out->error = "line N: msg" */
int rc_annot_parse(const char *code, rc_uniform_list *out);
int rc_is_builtin_name(const char *name);
