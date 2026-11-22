# Recur

A GPU video-feedback instrument for OBS, in the spirit of Hydra and live GLSL. Recur is a native OBS
source that generates its own imagery, folds it back through itself once per frame, and lets you play
the result with sliders, eight macros and editable patch code. It can also pull any other OBS source
into the loop.

![Recur patches: default, kali, warp, mirror, mirror with an input source](docs/contact.png)

*Top row: default, kali, warp. Bottom row: mirror (generated), mirror (with an input source).*

## Install (macOS)

```sh
sh tools/install.sh
```

The script fetches the OBS headers on first run, builds the plugin and copies `recur.plugin` to
`~/Library/Application Support/obs-studio/plugins`. Restart OBS, then **Sources > + > Recur**.

## How it works

Every frame runs three stages on the GPU:

1. **generate** draws the patch's own imagery.
2. **feedback** combines the previous frame, the generated imagery and the optional input source.
3. **output** grades the result for display.

There is exactly one feedback step per frame. Time-based amounts use the frame delta, so the look is
the same at any frame rate. Feedback buffers are 16-bit float for smooth, band-free trails. If a code
edit fails to compile, the last good shader keeps rendering and the error is shown in the source's
properties. Edits compile once the code has rested for a moment, so typing stays smooth. Saved code
that does not compile when OBS starts keeps its text and error, and the chosen bundled patch renders
until it is fixed.

## Controls

**Patch** picks one of the bundled patches: `default`, `kali`, `warp`, `mirror`. Picking a patch loads
its code into the **Code** box.

**Core controls** are the same in every patch:

| Group    | Controls                             |
|----------|--------------------------------------|
| Feedback | Zoom, Rotate, Decay                  |
| Colour   | Hue Shift, Saturation                |
| Source   | Input Mix                            |
| Output   | Brightness                           |
| Macros   | Macro 1 to Macro 8 (0 to 1)          |

**Macros** are mapped by each patch onto its most expressive parameters. The kali, warp and mirror
patches list their macros in the header comment, and a macro can drive several uniforms.

**Patch controls** appear below the core controls, one group per `@group`, generated from the
annotated uniforms in the patch code.

**Input source** pulls any OBS source or scene (camera, capture, media, a whole scene) into the loop.
**Input Mix** sets how strongly it replaces the trails. A renamed input stays bound under its new
name. If the input is removed, Recur keeps rendering without it and picks it up again when a source
with that name appears. A scene that contains this Recur source is not used as its input.

**Resolution** sets the internal render size, independent of the source's size on the canvas: 540p,
720p, 1080p, match canvas, or custom (up to 4096 on each side). 720p is the default. Use 1080p for lighter patches (the default
patch is the lightest); heavier ones such as warp are happiest at 720p or 540p.

**Transparency** is an optional output mode: tick *Transparent dark areas* and set *Threshold* and
*Softness* to turn dark areas transparent, so the source can be keyed over other scenes. Output is opaque by default.

## Writing patches

A patch is one GLSL-style file. Define any of the three stage functions; missing ones fall back to
the defaults.

```glsl
// @group Feedback
uniform float swirl = 0.01; // @range -0.05 0.05 @macro 1 @label "Swirl"

vec4 generate(vec2 uv) { ... }   // the patch's own imagery
vec4 feedback(vec2 uv) {         // combine prev, gen and input
    vec2 p = rot(uv - 0.5, rotate + swirl) / zoom + 0.5;
    return vec4(max(prev(p).rgb * decay, gen(uv).rgb), 1.0);
}
vec4 output(vec2 uv) { ... }     // grade, tonemap, vignette
```

Use the core uniforms (`zoom`, `rotate`, `decay`, ...) in your own `feedback` and `output` so the
core knobs mean the same thing in every patch. The four bundled patches in `data/patches/` are worked
examples.

### Built-ins

| Name | What it is |
|------|------------|
| `zoom rotate decay hueShift saturation inputMix brightness` | core controls |
| `macro1` ... `macro8` | macro values, 0 to 1 |
| `iTime iDelta iResolution iFrame` | time in seconds, frame delta, render size, frame count |
| `iLevel iBass iMid iHigh iOnset lfo1` ... `lfo4` | audio and LFO values (0 until the modulation update) |
| `prev(uv) gen(uv) input(uv)` | previous frame, generated imagery, input source |

Helpers provided by Recur: `rot`, `luma`, `hsv2rgb`, `rgb2hsv`, `hue_rotate`, `noise`, `palette`.
These names, the stage names `prev gen input output`, and the built-in uniform names above are
provided by Recur and reserved (a uniform with one of these names is reported as a built-in); use your
own names for your own functions and uniforms, and avoid names starting with `rc` or `rc_`, which the
prelude reserves.

### Annotations

Each `uniform` of type `float`, `int` or `bool`, or a `vec3` marked `@color`, becomes a control, in
declaration order. The trailing `//` comment carries its annotations. Other uniform types (`vec2`,
`vec4`, ...) and a `vec3` without `@color` are reported as errors; use plain constants or `float`
uniforms for those values.

| Annotation | Meaning |
|------------|---------|
| `@range min max` | slider range |
| `@step n` | slider step |
| `@label "Text"` | display name |
| `@macro n` | macro n (1 to 8) drives this uniform across its range |
| `@color` | a `vec3` uniform shown as a colour picker |
| `@toggle` | on/off control for a `float` uniform |
| `@int` | integer slider for a `float` uniform |
| `// @group Name` | on its own line: following controls go in this group (controls start in `Patch`) |

A uniform with no `@range` gets a default range around its initial value (floats: `min(0, 2*default)` to
`max(1, 2*default)`; ints 0 to 10; bool and colour 0 to 1).

### GLSL notes

Patches are written in GLSL style and translated for OBS, so `vec2/3/4`, `mat2/3/4`, `mix`, `fract`,
`inversesqrt`, `dFdx`, `dFdy` and `input()`/`output()` work as you expect. To keep translation exact:

- To shorten a vector, use a swizzle: `v4.xyz`, `v3.xy`.
- `vec3(x)` with a single value fills every component with that scalar.
- Multiply a matrix and a vector with `mul(m, v)`.
- `generate`, `feedback` and `output` take a `uv` in 0 to 1 and return a `vec4`.

## Build and test

```sh
sh tools/fetch-deps.sh                      # OBS headers
cmake -S . -B build && cmake --build build
ctest --test-dir build                      # core unit tests
build/recur_host_test build/recur.plugin out/host   # renders every patch headlessly to out/host/*.ppm
```

## Roadmap

Coming next: a dock with a live code editor, modulation (LFOs, audio reactivity, MIDI learn), and
presets with morphing between them.
