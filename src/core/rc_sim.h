/* rc_sim: simulation declarations of a patch — state buffers and the steps that run on them.
 *
 * A patch keeps simulation state by declaring it in line comments (anywhere in the code, one per line):
 *
 *   // @state <name> <size> [full] [wrap]
 *        A state buffer (up to 4). <size> is a scale of the output, 0.25..1 (e.g. 0.5), or a fixed WxH
 *        (each side 1..1024, e.g. 256x256: agent tables, tiny accumulators). Half floats (RGBA16F) unless
 *        `full` (RGBA32F: positions, counters). `wrap` makes its sampling helpers wrap around the edges
 *        (a toroidal world) instead of clamping. All four channels are kept between ticks; buffers start
 *        at 0 (transparent black).
 *   // @step <fn> -> <state> [xN]
 *        A gather step: `vec4 <fn>(vec2 uv)` runs once per texel of <state> and its result becomes that
 *        texel. Inside it, <state> reads its previous value (the buffer ping-pongs); every other state
 *        reads what it holds now, as do prev(), gen() and input(). `xN` (1..64) repeats the step N times
 *        per tick (Jacobi solves, substeps); iStep is the repeat index 0..N-1.
 *   // @scatter <fn> <source> -> <target> [accumulate]
 *        A splat step for agents and particles: every texel of <source> (an agent table) is one agent.
 *        `Splat <fn>(vec2 uv)` reads the agent at uv (its table texel) and returns where it lands
 *        (`pos`, 0..1 over the target, wrapped with frac) and what it adds there (`color`). Each texel of
 *        <target> becomes the sum of the colours of the agents that land in it, on top of its previous
 *        value with `accumulate`, else on a cleared buffer.
 *        Agents are binned: the table covers the whole picture, so table texel b is a bin, and the agent
 *        in b must land within one texel of b (in table texels). Each target texel gathers the 3x3 table
 *        texels around its own bin, so a splat costs 9 agent reads per target texel whatever the agent
 *        count, and looks the same on every backend (libobs 33's D3D11 binds textures to the pixel stage
 *        only, so agents cannot be read in a vertex shader there). The table should be no larger than its
 *        target (bins at least a texel of the target).
 *        Agent tables get one more helper, `float4 <name>Rebin(float2 uv)`, for a step that runs after
 *        the agents move (`// @step rebin -> agents` with `vec4 rebin(vec2 uv) { return agentsRebin(uv); }`):
 *        it returns the agent that now belongs in texel uv, taking the agent convention .xy = position
 *        (0..1 over the picture, wrapped with frac) and .w > 0 = alive (0 = an empty texel). The texel's
 *        own agent stays if it is still inside; otherwise the first neighbour (from a start that varies per texel and tick) whose
 *        agent moved in takes the texel, so agents that collide merge into one and an empty texel returns
 *        0. A patch keeps its population by respawning into empty texels.
 *
 * Steps run in declaration order once per simulation tick, before Generate: ticks are a fixed 1/60 s of
 * the source's time, at most 2 per rendered frame (a slow frame catches up, a long stall is dropped),
 * so a simulation runs at the same speed at any frame rate. Freeze stops the ticks.
 *
 * Generated for each state <name> (callable from every stage, including the vertex-free steps):
 *   float4 <name>(float2 uv)    linear sample at uv (clamped, or wrapped with `wrap`)
 *   float4 <name>At(float2 px)  the exact texel at integer pixel px of the buffer (clamped / wrapped)
 *   float2 <name>Size           the buffer's size in texels
 *   float2 <name>Texel          1 / <name>Size
 * and, when any step scatters, `struct Splat { float2 pos; float4 color; };` (plus <name>Rebin, above).
 * Engine uniforms: iStep (repeat index in a step, else 0), iSeed (0..1, new at every fresh start). In
 * steps iDelta is the tick (1/60 s) and iTime the tick's own time.
 *
 * Limits: 4 states, 12 steps, 64 draws per tick (a step counts its repeats, a scatter counts 1). */
#pragma once
#include "rc_str.h"

#define RC_SIM_MAX_STATES 4
#define RC_SIM_MAX_STEPS 12
#define RC_SIM_MAX_DRAWS 64
#define RC_SIM_MAX_FIXED 1024

typedef struct {
	char name[32];
	float scale;          /* 0.25..1 of the output, 0 when fixed */
	int fixed_w, fixed_h; /* fixed size, 0 when scaled */
	int full;             /* RGBA32F */
	int wrap;             /* helpers wrap instead of clamp */
	int line;             /* 1-based line of the declaration in user code */
} rc_sim_state;

typedef struct {
	char fn[32];
	int target;     /* state index written */
	int repeat;     /* draws per tick (scatter: 1) */
	int scatter;    /* 1 = @scatter */
	int source;     /* scatter: the agent table's state index, else -1 */
	int accumulate; /* scatter: add onto the previous target instead of a cleared one */
	int line;
} rc_sim_step;

typedef struct {
	rc_sim_state s[RC_SIM_MAX_STATES];
	int nstates;
	rc_sim_step st[RC_SIM_MAX_STEPS];
	int nsteps;
	char error[256];
} rc_sim_decl;

/* Parses the declarations of `code` (user patch code). 0 ok (nstates == 0 when there are none);
 * -1 with out->error = "line N: msg" (N a 1-based user line). */
int rc_sim_parse(const char *code, rc_sim_decl *out);

/* Appends the generated state declarations and helpers (placed before the user code) and the step
   techniques Step0..Step<nsteps-1> (placed after the passes). Nothing when d has no states. */
void rc_sim_emit_states(const rc_sim_decl *d, rc_buf *b);
void rc_sim_emit_steps(const rc_sim_decl *d, rc_buf *b);

/* draws one tick runs */
int rc_sim_draws(const rc_sim_decl *d);

/* the size of state i at an output of w x h */
void rc_sim_state_size(const rc_sim_state *s, int w, int h, int *sw, int *sh);
