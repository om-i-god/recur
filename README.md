# Recur

A GPU video-feedback instrument for OBS, in the spirit of Hydra and live GLSL. Recur is a native OBS
source that generates its own imagery, folds it back through itself once per frame, and lets you play
the result with sliders, eight macros and editable patch code. It can also pull any other OBS source
into the loop, listen to an OBS audio source so the picture moves with the music, and run living
simulations (fluids, slime moulds, flocks, crystals, eroding mountains) that keep their own state.

![Recur's 93 patches at their defaults, plus the thirteen input-processing patches fed a test picture](docs/contact.png)

*Every patch at its default preset; the bottom rows run the input-processing patches on a test picture.*

## Install (macOS)

```sh
sh tools/install.sh
```

The script fetches the OBS headers on first run, builds the plugin and copies `recur.plugin` to
`~/Library/Application Support/obs-studio/plugins`. Restart OBS, then **Sources > + > Recur**, and
the dock opens by itself the first time (afterwards from **Docks > Recur**).

## Install (Windows x64)

Download `recur-windows-x64.zip` from the [latest release](https://github.com/om-i-god/recur/releases/latest), unzip it,
and run `install.ps1` in an administrator PowerShell. With the GitHub CLI that is:

```powershell
gh release download -R om-i-god/recur -p recur-windows-x64.zip
Expand-Archive recur-windows-x64.zip -DestinationPath recur-windows-x64
cd recur-windows-x64
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

It copies `recur\` (the plugin and its patches and presets) into
`C:\ProgramData\obs-studio\plugins\recur`. Restart OBS, then **Sources > + > Recur**; the dock opens
by itself the first time (afterwards from **Docks > Recur**). The build targets OBS 33 and uses the
Qt that OBS ships.

## How it works

Every frame runs three stages on the GPU:

1. **generate** draws the patch's own imagery.
2. **feedback** combines the previous frame, the generated imagery and the optional input source.
3. **output** grades the result for display.

A simulation patch also runs its own steps before generate, updating the state buffers it declares
(see [Simulation patches](#simulation-patches)). There is exactly one feedback step per frame. Time-based amounts use the frame delta, so the look is
the same at any frame rate. Feedback buffers are 16-bit float for smooth, band-free trails. If a code
edit fails to compile, the last good shader keeps rendering and the error is shown in the code editor
and the source's properties. Edits compile once the code has rested for a moment, so typing stays smooth. Saved code
that does not compile when OBS starts keeps its text and error, and the chosen bundled patch renders
until it is fixed.

## The Recur dock

The dock is a pixel-art handheld, and it is where Recur is played. It follows the Recur source
selected in the current scene. The first time a Recur source exists the dock opens by itself; after
that, open it from **Docks > Recur**, or press **Open the Recur panel** at the top of the source's
Properties.

![The Recur dock: the FDBK, MACRO, PATCH, MOD, PAD and SETUP pages](docs/dock.png)

**Pages.** The screen has six pages, named in the tab strip: **FDBK** (the core knobs: Zoom,
Rotate, Decay, Hue Shift, Saturation, Input Mix, Brightness), **MACRO** (the eight macro knobs,
labelled with what each drives in the current patch), **PATCH** (the current patch's own controls,
grouped by its `@group`s), **MOD** (the four LFOs, the tempo and TAP, and the audio meters), **PAD**
(the game controller, live; see below) and **SETUP** (source, input, audio source, glide and the audio knobs). A knob the current patch never reads is dimmed.

**Buttons.**

| Button | Key | Does |
| --- | --- | --- |
| D-pad ◀ ▶ | Left / Right | previous / next style: a whole new look each press |
| D-pad ▲ ▼ | Up / Down | previous / next page |
| A | X | save into the selected user preset (on a shipped preset: save as); on SETUP, open the source list |
| B | Z | revert every knob to the preset |
| START | Return | save as, under a name you choose (asks before replacing one) |
| SELECT | Backspace | open the code editor (in the preset menu: delete the current user preset) |

**Knobs.** Drag up or down to turn a knob; hold **Shift** for fine control. The scroll wheel nudges
one step per notch, and **double-click** puts a knob back to the selected preset's value. The value
takes the label's place while you turn. Toggles are switches, colours are swatches that open a colour
picker, and integer controls snap.

**Styles and presets.** Each patch is a style, and ◀ ▶ step from one style to the next, so every
press is a completely different look. A style comes back the way you last left it: the preset you last
picked there, else its default. The variations of a style (its shipped presets and yours) are its own
knobs at other settings, so you can reach them by turning the knobs, or pick one from the preset menu.

The name bar shows the current preset, with a dot after it once a knob has moved it.
Click the name bar for the preset menu, which has a section per style, in ◀ ▶ order: the style's
shipped presets, then yours. In the menu, ▲ ▼ move, A (or **Return**) picks and B (or **Escape**) closes. With the current user preset highlighted,
**SELECT** or **Delete** removes it after a confirm (A deletes, B backs out); on another of your
presets, **SELECT** picks it and leaves the menu open.

**Code editor.** **SELECT** (or **Backspace**) opens the current patch's code in its own window,
titled with the preset's name, in the screen's greens with line numbers and GLSL highlighting.
Edits recompile live a moment after you stop typing. If the code does not compile, the error shows
under the code and its line is marked in the margin (click the error to jump there), while the last
good shader keeps running. **Revert**, **Save** and **Save as** do what B, A and START do;
**Cmd+S** (Ctrl+S) saves, **Cmd+/** (Ctrl+/) comments or uncomments the selected lines, Tab inserts
a tab and Return keeps the line's indentation. The editor follows the source: a preset change or a
revert shows the new code at once, and switching sources shows that source's code.

**MOD.** Four LFOs move knobs by themselves. Each row is one LFO:

- the **shape** cell (SIN, TRI, SAW, SQR, RND; click for the next; RND glides to a new random level
  each cycle),
- the **rate** dial: drag up or down (Shift for fine), scroll, or double-click to reset. A free LFO
  runs at 0.01 to 10 Hz; a synced one shows a length instead (8 BARS down to 1/16),
- **S** syncs the LFO to the tempo, so synced LFOs stay in step with each other and with the music,
- a small **scope** of the wave with a dot where the LFO is now; **Shift-drag** it sideways to shift
  the LFO's phase,
- what the LFO moves, with each amount in percent (`ZOOM +30`, `M3 +80`; `+2 MORE` when there are
  more than two). Click a line to go to that knob.

Along the bottom, **BPM** sets the tempo for synced LFOs (drag, scroll, double-click for 120), and
**TAP** sets it from your taps: tap along with the beat and the tempo follows (the average of the last
four taps; a pause over two seconds starts afresh). The last tap also becomes beat 1 of a bar, so
bar-long LFOs line up with the music. The lamp beside TAP blinks on each beat.

Between BPM and TAP, four meters **L M H F** show what Recur hears right now: LOW, MID, HIGH and FLOW
(see [Audio](#audio)). Their frames are dim while the audio source is not heard from (none picked, or
not there). The dock refreshes faster while sound moves the meters or an audio-routed knob on screen,
and goes quiet again in silence.

**Routing a knob.** Right-click any knob on FDBK, MACRO or PATCH to route a source to it. The screen
shows eight source cells, the LFOs **1 2 3 4** and the audio sources **LOW MID HIGH FLOW** (solid when
that source already moves the knob), an **AMOUNT** knob for the selected source from -100 % to +100 %
(how far the source swings the knob, as a share of half its range), and **CLEAR** (removes all
eight). In the popup, ◀ ▶ walk the eight sources, ▲ ▼ change the amount by 10 %, SELECT clears, and
A, B or **Escape** closes. A knob can take several sources at once; their amounts add (up to 24
routes in all). A routed knob shows a tag in its corner (the LFO's number, **L M H F** for an audio
source, or **+** for several) and a second tick on its dial that follows where the sources move it; its
own pointer stays where you set it. Routes and LFO settings save with presets and the scene, and a
preset change fades routes in and out over the glide. Toggles and colours take no routes.

**SETUP.** **Source** picks which Recur source the dock plays (the list holds every Recur source),
**Input** picks the source or scene fed into the loop, **Audio** picks the OBS source Recur listens
to (every source with sound, or *(none)*), and **GLIDE** sets the morph time in seconds. Below,
**SENS** (sensitivity) and **BASS**, **MID**, **HIGH** set how strongly Recur hears the audio and each
band, 0 to 2 (1 is as it comes in; double-click for 1). These are the same settings as the Audio group
in the source's Properties and, like the input, never change with a preset.
The readout at the top right of the bezel is the source's own render time per frame, averaged over
the last second (CPU-side time on macOS, where GPU timers are not available; GPU time where they
are). The power LED blinks while that time is over 8 ms. While OBS has missed render frames in the
last few seconds it blinks too, and the readout shows **DROP**. Either way, try a lighter preset, a
lower resolution or fewer sources.

Everything the dock sets is a setting of the source, so it saves with the scene collection.

## Game controller

A game controller plays Recur like an instrument: the sticks bend the picture the way a whammy bar
bends a note, and the buttons freeze, flash, smear and step through looks. Any controller SDL
supports works, such as the 8BitDo SN30 Pro, over Bluetooth or USB, on macOS and Windows. Nothing
is drawn on the output; the dock shows what the controller does.

| Control | Does |
| --- | --- |
| Left stick ↕ | bends **Zoom** (push up to fly in) |
| Left stick ↔ | bends **Rotate** (right turns clockwise) |
| Right stick ↕ / ↔ | bends the current **macro pair**: ↕ the first of the pair, ↔ the second |
| D-pad ▲ ▼ | picks the right stick's macro pair: 1-2, 3-4, 5-6, 7-8 (▼ next, ▲ previous, wrapping) |
| D-pad ◀ ▶ | previous / next **style** (patch), landing on the preset you last picked there, else its default (glides) |
| L / R | previous / next **variation** of the current style: its presets in turn (glides) |
| L2 (hold) | **SMEAR**: Decay leans toward long trails while held |
| R2 (hold) | **FLASH**: Brightness lifts while held |
| X (top face button) | **FREEZE** on / off: the picture holds still |
| A (right face button) | **tap tempo**, like the dock's TAP |
| B (bottom face button) | **revert** to the preset, like the dock's B |
| Y (left face button) | **hue kick**: a quarter turn of hue that eases back over about a second |
| SELECT | **shuffle**: the macros the patch uses glide to random values over a second |
| START | **keep all**: both sticks' bends become the knobs' values |
| SELECT + START together | hand the controller to **Text Animation** and back (see below) |
| Stick click (L3 / R3) | **keep**: that stick's bend becomes the knobs' values |

The face buttons go by position, named as on an SN30 Pro; on a pad with other labels, X is the top
button, A the right, B the bottom and Y the left.

SELECT and START do their own jobs when you let go of them, so pressing both together never
shuffles or keeps.

**Bend, spring back, click to keep.** Pushing a stick bends its knobs away from where they are set,
by up to half their range either way, with fine control near the centre. Let go and the bend glides
home in about a quarter of a second, so a nudge never changes the look by itself. To keep a bend,
click the stick (or press START for both) while you hold it: the bent value becomes the knob's own
value, like turning it in the dock (the preset shows edited), and the stick bends again from there
once it is back in the centre. Bends add on top of the LFOs and never save into presets; a preset
change clears them, and so does a controller going to sleep (they glide home).

**Freeze, smear, flash, kick, shuffle.** FREEZE stops the feedback loop and the generator on the frame
it holds; the output stage keeps playing, so FLASH, Saturation, the hue kick, bends and LFOs still move
the held picture. Press X again, or change preset, to let it run. SMEAR and FLASH fade in and out as
you press and release. The hue kick adds up when you press Y again before it settles. SHUFFLE is an
edit like turning the knobs: B or revert takes it back.

**Which source it plays.** In Studio Mode, the Recur source in the **program** scene (the selected one,
else the first): what the audience sees. The dock keeps following the preview. Otherwise the source
the dock follows, so picking another one on SETUP moves the controller too. It works with the dock
closed. With several controllers connected, the first one plays; the next takes over when it
disconnects.

**The PAD page.** The dock's PAD page draws the whole controller and moves with it: the stick dots
follow the sticks, the triggers fill as they are pulled, and every button lights while it is held. Each
control is labelled with what it does (the face buttons read TAP, REV, FRZ and HUE; the right stick
names the two macros it bends right now), and the bottom line spells out the last control touched.
FRZ stays lit while the picture is frozen. The page also plays without a controller: click a button
to press it, drag a stick to bend (it springs back when you let go, and a click without dragging is
the stick's click, keep), and hold the mouse on L2 or R2 for SMEAR or FLASH. Hover any control for a
longer description. It redraws only while it is shown and something on it moved.

**Playing Text Animation.** With the [Text Animation](https://github.com/om-i-god/text-animation)
plugin installed, press SELECT + START together and the same controller plays the Text Animation
source on air: the one in the program scene, else the first one showing. Press them together again to
come back to Recur. While it plays the text, Recur's bends glide home and its picture carries on by
itself, and **TEXT** shows beside the pad in the dock's strip. The PAD page relabels every control and
its bottom line says what each does.

| Control | Does to Text Animation |
| --- | --- |
| D-pad ◀ ▶ | previous / next **style** (Auto is one of them) |
| D-pad ▲ ▼ | previous / next **preset**, going on from the last one picked |
| L / R | previous / next **phrase** of the lineup |
| A | **drop now**: a flash and the phrase decoded big |
| B | **hide** the text (it fades out whole), again to bring it back |
| X | **hold**: the motion eases to a stop, again to let it go |
| Y | the colours glide a **quarter turn** round the hue circle, and stay |
| Left stick ↔ / ↕ | turns the figure by hand / tilts it (the tilt glides home) |
| Right stick ↔ / ↕ | turns the colours / twists the figure (both glide home) |
| L2 (hold) | **echo**: colour-cycling trails swell in, and fade when you let go |
| R2 (hold) | **flash**: the letters glow brighter while held |
| SELECT | another **style**, picked at random |
| START | **Auto** on, again to go back to the style it left |
| Stick click (L3 / R3) | **back to the look**: hold off, text shown, colours home |

Hide and hold stay as you left them when you hand the controller back, so you can hide the text and
go back to playing Recur. Disconnecting the controller always hands it back to Recur.

**In the dock.** A small pad shows in the bezel strip while a controller is connected, lit while it
bends something. The readout shows **FRZ** while the picture is frozen (DROP and an over-budget time
still take its place). On MACRO, the right stick's pair is tagged in the corner (↕ the first, ↔ the
second), and a bent knob shows a second tick on its dial where the bend takes it, as an LFO's does.

**Connecting a controller.** Over USB, plug it in. Over Bluetooth, put the controller in pairing mode
(on many pads, hold the pair button until the lights flash quickly) and add it in **System Settings >
Bluetooth** on macOS or **Settings > Bluetooth & devices > Add device** on Windows. Pads with several
modes, picked by the button held with START when switching on, work in the modes SDL knows them in
(Switch and X-input among them); X-input is the usual pick on Windows. Recur notices a controller within half a second of
it connecting, and the OBS log says `[recur] controller connected: <name>`. A controller that goes to
sleep reconnects when you wake it.

**Checking a controller.** If a controller seems to do nothing:

1. Quit OBS, then run `pad_probe` (see [Build and test](#build-and-test)). It should list the pad by
   name with a mapping; push each stick and press each button and check the events it prints.
2. If the pad is not listed, pair it again, try a cable, or try another of its modes.
3. Open OBS with a Recur source in the current scene and look for `[recur] controller connected` in the
   log (**Help > Log Files > View Current Log**) and the pad in the dock's bezel strip.
4. Push the left stick up: Zoom bends and springs back. Click the stick while pushing: Zoom keeps
   the new value. Press X: FRZ shows and the picture holds; X again lets it go.
5. In Studio Mode, check the controller plays the program scene's source, not the preview's.

## Presets

A preset is a whole look: a patch plus every knob, macro and patch-control value. Recur ships 397 of
them, at least four per patch, and every patch's defaults are its first preset. Many of them move
on their own: their LFO routes are part of the preset (see the MOD page).

Every patch except the nine free-running simulations (`smoke`, `physarum`, `lenia`, `turing`, `erosion`,
`snowflake`, `murmuration`, `liquefy`, `wake`) also has a **Live** preset (`<patch>-live`, tagged `live`): the patch's default look with
audio routes chosen for it, so it plays along with the music: pick it from the preset menu, or step to it with the controller's L / R. The kick (LOW) pulses
something bold, such as Zoom, a glow or a size; the snare (MID) bends the structure, such as a twist,
a fold or a refraction; the hats (HIGH) catch the detail, such as sparkle, glint or grain; and the
overall energy (FLOW) leans a slow control, such as trail length or how fast the colours turn. In
silence a Live preset looks exactly like the patch's default. See [Audio](#audio) for picking what
Recur listens to.

- **Shipped presets** come inside the plugin (`data/presets/` in this repository).
- **Your presets** are saved as JSON files in OBS's plugin config folder, on macOS
  `~/Library/Application Support/obs-studio/plugin_config/recur/presets`, on Windows
  `%APPDATA%\obs-studio\plugin_config\recur\presets`. They survive restarts and
  plugin updates. A user preset made from edited patch code carries its code with it.

**Morph.** Picking a preset glides to it over the **GLIDE** time on the dock's SETUP page (2 s by default, 0 for instant).
Within one patch, knobs and colours glide and switches and integer controls flip halfway through. A
preset on another patch crossfades from the last frame of the old patch into the new one, which
starts from a fresh feedback buffer. Stepping through presets mid-glide carries on smoothly from
wherever the glide has got to.

## The patches

| Patch | What it looks like |
|-------|--------------------|
| `default` | The classic video-feedback infinity mirror: a bold frame repeating inward as a twisting rainbow tunnel, with orbs spiralling down it. |
| `kali` | A kaleidoscopic IFS fractal: glowing filaments on black, pulled outward in a rainbow tunnel. |
| `warp` | Domain-warped noise drawn as bright marbled bands, bleeding and flowing like ink in water. |
| `mirror` | A kaleidoscope for the input: mirrored wedges spun and drawn in toward the centre; drifting colour orbs with no input. |
| `reaction` | Gray-Scott reaction-diffusion growing coral, fingerprints, mazes or dividing spots in glossy hot colour. |
| `marble` | Marbled paper: four bold inks combed and swirled, split by bright flowing veins. |
| `truchet` | A hex Truchet tiling of glossy tubes linked into endless loops that keep unzipping and re-linking. |
| `cells` | Stained-glass Voronoi panes that melt downward in drips, then re-form. |
| `plasma` | Old-school plasma in hard saturated bands, laced with swimming moiré fringes. |
| `tunnel` | A flight down a twisting tiled neon tunnel toward a hot coloured core. |
| `flame` | A fractal flame: curling arms of glowing smoke built up from three drifting maps. |
| `julia` | An escape-time Julia set melting between dragons, spirals and dust, with orbit-trapped glowing tendrils. |
| `datamosh` | The broken-codec smear: blocks drag their old pixels along, tearing into rainbow fringes. Processes the input. |
| `slitscan` | A slit-scan time smear: one line of the picture stamped over and over, stretching into stripes. Processes the input. |
| `pixelsort` | Glitch-art pixel sorting, shimmering in streaks wherever brightness falls in a band. Processes the input. |
| `crt` | An old tube television: scanlines, aperture grille, colour bleed, bloom and a slipping vertical hold. Processes the input. |
| `ink` | Vivid dyes blooming in coloured water, the clouds mixing where they overlap. |
| `hyperspace` | The jump to lightspeed: stars stretching into long coloured streaks out of a drifting vanishing point. |
| `chrome` | A pool of liquid mercury mirroring a vivid chrome studio. |
| `mandala` | A breathing radial ornament of petal rings on a sunburst ground. |
| `aurora` | Rippling curtains of the northern lights over a starfield, a dark ridge and a lake. |
| `caustics` | A sunny pool floor: turquoise tiles under a swimming web of bright caustic light. |
| `lightning` | A night storm over mountains: billowing clouds lit from within, rain curtains, and branching bolts that flood the deck with light and flash in a flooded field below. |
| `dunes` | Ranks of wind-carved dunes under a low sun, sand streaming off the crests. |
| `harmonograph` | A neon pendulum pen drawing looping figures that spiral inward as the swing dies. |
| `edgeglow` | Every edge of the picture traced in neon, streaming off into rainbow outlines. Processes the input. |
| `vector` | Wireframe solids tumbling on a glowing vector display, with phosphor trails. |
| `lattice` | A raymarched flight through an endless lattice of coloured girders. |
| `hyperbolic` | A turning hyperbolic tiling in the Poincaré disk, each ring of tiles a new colour. |
| `moire` | Ring and line gratings beating against each other into rainbow moiré fans. |
| `dither` | A chunky pixel landscape in a limited palette, shaded with an ordered dither. |
| `lavalamp` | Glossy wax blobs rising, merging and pinching apart in a glowing lamp. |
| `galaxy` | A spiral galaxy turning in a coloured nebula, with dust lanes and star-birth knots. |
| `topo` | A living topographic map: drifting terrain in bold contour bands. |
| `circuit` | A circuit board routing itself: copper traces laid across the board, pulses racing along them. |
| `waves` | A ripple tank: drops and dippers send out waves that cross into interference fringes. |
| `thermal` | The picture through a thermal camera, in an ironbow palette with rising heat. Processes the input. |
| `life` | A cellular automaton of glowing cells, coloured by age, that never dies out. |
| `fireworks` | Rockets bursting into shells of sparks that fall under gravity, leaving trails. |
| `bokeh` | A night city thrown out of focus: big discs of coloured light drifting and breathing. |
| `horizon` | A neon grid scrolling toward a huge banded sun behind a mountain ridge. |
| `frost` | Six-armed ice crystals growing in dendrites across a sunset window. |
| `shatter` | The picture breaking like a pane of glass, its shards slipping and refracting. Processes the input. |
| `ribbons` | Satin ribbons twisting and folding through space, flipping between their two colours. |
| `halftone` | The picture printed on a risograph: misregistered spot-colour dot screens. Processes the input. |
| `ascii` | The picture as bright text-mode characters, coloured by the picture. Processes the input. |
| `rain` | The picture through a rainy window: fogged glass, beads and running drops. Processes the input. |
| `turing` | Multi-scale Turing patterns (McCabe): five activator/inhibitor scales at once grow cells within cells within cells, each scale painting where it wins in its own bold colour. |
| `lenia` | A continuous cellular automaton (Lenia): soft glowing creatures that glide, wheel, split and die, from five of Chan's species; empty regions hatch newcomers. |
| `erosion` | A mountain range rained on and carved by water in real time: rivers cut valleys, fill lakes and build deltas, uplift keeps the land from wearing flat; kicks burst storms. |
| `snowflake` | Snow crystals grown on a hexagonal lattice (Reiter's model): plates, stars or ferns, one big or several, rendered as refracting prismatic glass; they melt and regrow; kicks puff vapour. |
| `physarum` | A slime mould of tens of thousands of agents in three species, sniffing and following their own trails into glowing veined networks that braid, compete and rewire between drifting food. |
| `murmuration` | A starling flock at dusk, seen as a thin sheet of birds turning in the air: ribbons, teardrops and funnels that pinch into near-black bands where the sheet turns edge-on and thin to a grey haze where it faces you, with turn waves rippling through, over dark hills against a burning sky; a falcon stoops on snares and tears the flock open. |
| `smoke` | A real fluid smoke tank: wandering emitters breathe hot coloured smoke that rises, rolls into vortices and folds its colours together; kicks puff each emitter. The left stick stirs it. |
| `liquefy` | The input poured into a fluid as its dye: the picture slumps into drips, curls and pools under its own weight while the live input keeps flowing back in. Processes the input. |
| `wake` | Motion in the input pushes a fluid: wave a hand and coloured smoke curls off behind it, coloured by the direction it was pushed. Processes the input. |
| `stainedglass` | Three pointed cathedral windows of jewel glass in bevelled lead, with rosette medallions and pearl borders; a moving sun and drifting clouds make the panes blaze and dim while light shafts stream into the room. |
| `oilslick` | An oil film spreading over dark wet asphalt at night in the true thin-film colour sequence (silver, gold, magenta, peacock blue, green), flowing and folding into marbled bands under street-light reflections. |
| `ferrofluid` | A studio shot of glossy black magnetic liquid rising into a crown of sharp spikes that ripple, pulse and lean as the field swings, under crisp coloured rim lights on a vivid backdrop. |
| `guilloche` | Engraved banknote line-work: a great rosette of interlaced line families with two medallions and borders over a wavy security ground, in luminous iris or two-tone foil inks; the bands turn, breathe and morph. |
| `cymatics` | A vibrating plate from above: sand hops off the moving parts and heaps into thick bright ridges along the still lines of symmetric figures; every few seconds the mode changes and the sand streams into the new figure. |
| `paperlayers` | A cut-paper diorama landscape: a paper sun or moon, peaks, ranges, pine ridges and a grass fringe, each sheet a bold colour with fibre texture, lit cut edges and soft shadows, sliding past in parallax. |
| `soapfilm` | Big soap bubbles drifting over a glowing backdrop, their skins swirling with thin-film colour, drained to black film at the top, with crisp rims, window reflections and refraction. |
| `neonsign` | A neon emblem on a night brick wall (a sunrise over waves, a palm and moon, or an eye), white-hot tubes with coloured glow spilling over the bricks; the gas buzzes and the accent stutters back on. |
| `plankton` | A night sea from above whose bioluminescent plankton light up wherever the water is stirred: waves break in ragged glowing lace and manta rays glide through, seen only by the light they stir. |
| `silk` | Huge slow folds of shot satin filling the frame, rippling in a gentle wind, a clean sheen along each fold and the two-tone colour turning as the folds tilt. |
| `nebula` | A slow flight through a vast emission nebula: dark dust pillars with gold-lit rims part around you onto magenta and teal gas and a blazing young star cluster. |
| `supernova` | A supernova remnant: a limb-bright shell of fine filaments, oxygen-teal inside to red at the rim, round a pulsing white core; shock waves roll out and set the filaments blazing. |
| `clouds` | Flying over a sea of cumulus at sunset: gold-lit heads with violet bellies roll away to a hazy horizon under a magenta-to-gold sky and a low sun. |
| `glowforest` | A bioluminescent forest floor at night: clusters of glowing cyan, green and violet mushrooms lit from inside, pulses running along mycelium threads, spores drifting up between dark trunks. |
| `coral` | A sunlit reef: a brain coral, staghorn thickets, soft corals and a swaying sea fan in front of a reef fading into blue haze, schools of fish turning together under fanning sun shafts. |
| `jellyfish` | Translucent glowing jellyfish drifting through deep blue water at three depths: pulsing scalloped bells with rim lights and iridescent comb rows, long rippling tentacles. |
| `kinetic` | A gallery kinetic sculpture: hundreds of polished brass discs on fine wires rise and fall in travelling waves, tilting so gel-lit reflections sweep across the field. |
| `discoball` | A big tiled mirror ball spinning in a hazy club: gel spots glint off its tiles, hundreds of flecks sweep the walls and floor and thin beams cross the smoke. |
| `lasers` | A laser show in haze: razor-sharp fans open and sweep, scanners flick, blades fuse into light sheets and a beam tunnel turns, over a crowd with raised hands. |
| `glassmarbles` | A macro shot of glass cat's-eye marbles rolling on a glossy table: refraction, softbox highlights, tinted shadows with caustic hot spots, shallow depth of field. |
| `geode` | A cut geode on velvet: vivid agate bands round a cavity of faceted amethyst points that flash and twinkle as a light orbits over the face. |
| `lavaflow` | A pahoehoe lava field at night: dark glassy crust plates torn by glowing seams, cracks opening and healing, ropy breakouts oozing forward, heat shimmer and embers. |
| `origami` | A flock of folded paper cranes in vermilion, gold, rose and teal paper, every facet lit at its own angle, drifting, banking and flapping through a blue sky; near cranes pass large and soft. |
| `feathers` | A peacock's train in full display: tiers of eye-spot feathers built of fine barbs, the iridescence and a sheen sliding across the fan as it sways in a breeze. |
| `lanterns` | Hundreds of glowing paper sky lanterns rising at every depth over still water at dusk, under a blue-violet sky with a last band of sunset, mirrored as trembling golden streaks. |
| `mandelbulb` | The power-8 Mandelbulb as a glowing fractal planet: the camera orbits and drifts in, orbit traps paint the surface violet, teal, magenta and gold, crevices sink into occlusion and glow, a hot rim against a dim nebula, the bulb slowly breathing. |
| `mandelbox` | A slow flight inside a Mandelbox: vaulted halls, sphere-cut arches and lattices of cubes at every scale, lit by a lantern ahead, glowing seams along the folds and walls receding into coloured fog. |
| `menger` | An endless descent down a Menger sponge shaft: walls receding in perspective, side tunnels at every level, vast cross-shaped halls passing by, raking light and holes coloured by level, looped so it never ends. |
| `apollonian` | A drift through an endless 3D Apollonian sphere packing: spheres nest in the gaps between spheres forever, each lit like a nacre pearl, melting into a coloured haze. |
| `quatjulia` | An organic cubic quaternion Julia set seen through a slowly turning 4D section: swirling lobes and windows in two-tone liquid metal inside a soft halo, morphing as its constant glides. |
| `gyroid` | A turning gyroid ball sculpture: thin interlocking walls in iridescent thin-film metal on a studio backdrop, morphing from Schwarz P through the gyroid to Schwarz D. |
| `fractalflame` | An Electric-Sheep fractal flame: silky glowing filaments and veils that curl into petals and swallowtails, log-density tone-mapped so the thickest threads burn white-hot, slowly morphing sheet into sheet. |
| `attractor` | Strange attractors traced in light: hair-thin threads pile up into the Lorenz butterfly, then Aizawa, Thomas and Halvorsen, turning in 3D with depth haze, the points streaming one by one into the next shape. |
| `kleinian` | An Indra's Pearls plate: chains of iridescent glass pearls wind into double spirals of white lace, each large pearl mirroring the plate around it, the view drifting round the spiral as it tightens and loosens. |
| `hopf` | The Hopf fibration: nested tori of interlocking glass fibres, each pair linked once, coloured round the rainbow by their base point as the base sphere turns. |
| `tesseract` | 4D polytopes turning in 4D as luminous glass: thin rods, white-hot vertices and fresnel glass cells, the outer cell warm and the inner cool, morphing tesseract → 24-cell → 16-cell with depth of field. |
| `quasicrystal` | Quasicrystal interference: N plane waves folded into a glowing lace over indigo enamel, star rosettes blooming from the centre and never repeating. |

Every patch looks complete without an input. **Input Mix** brings an input into any patch in that
patch's own way, as its header comment describes (shown through the fringes in `plasma`, sowing growth
in `reaction`, and so on); in `mirror` it mixes the kaleidoscoped input into the trails. `datamosh`,
`slitscan`, `pixelsort`, `crt`, `edgeglow`, `thermal`, `shatter`, `halftone`, `ascii`, `rain`,
`liquefy` and `wake` process the input itself: their **Input Feed** control (1 by default) puts the picked
input into the effect at once, and **Input Mix** lays the clean, unprocessed input back over the
result (in the newer ones on a square-law curve, so halfway brings back a quarter of the clean
picture; in `edgeglow` and `rain` it comes up underneath the lines and drops).

A few patches temper the core Zoom and Rotate so their structure holds together, and give you a
control for how much: **Zoom Pull** in `marble`, `cells`, `flame` and `datamosh`, **Core Drift
Amount** in `reaction`, and **Spread** in `ink`.

## Properties

The source's Properties set it up; the knobs and the glide time live in the dock. **Open the Recur panel** at the top shows the dock.

**Preset** chooses the look.

**Input source** pulls any OBS source or scene (camera, capture, media, a whole scene) into the loop.
A renamed input stays bound under its new name. If the input is removed, Recur keeps rendering
without it and picks it up again when a source with that name appears. A scene that contains this
Recur source is not used as its input.

**Resolution** sets the internal render size, independent of the source's size on the canvas: 540p,
720p, 1080p, match canvas, or custom (up to 4096 on each side). 720p is the default, and every patch
is built to render within 8 ms per frame there; lighter patches also run well at 1080p.

**Transparency** is an optional output mode: tick *Transparent dark areas* and set *Threshold* and
*Softness* to turn dark areas transparent, so the source can be keyed over other scenes. Output is
opaque by default.

**Audio** chooses the OBS audio source Recur listens to (*Desktop Audio* by default) and its
**Sensitivity**, **Bass**, **Mid** and **High** gains (0 to 2, 1 is neutral). These belong to the
source, like the input: presets never change them. See [Audio](#audio).

**Code** holds the current patch's code, live-editable. Compile errors show under it while the last
good shader keeps rendering.

## Audio

Recur listens to one OBS audio source, picked by name under **Audio** in the source's Properties
(*Desktop Audio* by default; any source that carries sound works: a mic, a media source, an
application capture). A renamed audio source stays heard under its new name; if it is removed, the
audio values glide down to rest, and Recur hooks it again when a source with that name appears. The
analyser auto-gains everything to 0..1, so a quiet mix and a loud one move the picture alike;
**Sensitivity** lifts or lowers the whole response and **Bass / Mid / High** weight the three regions
and their drums.

**In patches**, the audio arrives as uniforms. All of them rest at 0 with no sound, so a patch looks
the same in silence as without audio at all.

| Uniform | What it is |
|---------|------------|
| `iLevel` | overall loudness, 0 to 1 |
| `iBass iMid iHigh` | 60–250 Hz, 800 Hz–2.5 kHz and 2.5–8 kHz energy, 0 to 1, smoothed |
| `iOnset` | transient strength: jumps on any hit, fades over about 0.15 s |
| `iKick iSnare iHat` | drum hit envelopes, 0 to 1: jump on the hit (by its strength) and fade over about 0.15, 0.14 and 0.07 s |
| `iFlow` | smooth overall energy, 0 to 1: rises over about 0.3 s, settles over a second or two, never steps |
| `iAudio` | 0 to 1, eases to 1 while sound is present and back to 0 after a couple of seconds of silence |

Use `iKick`/`iSnare`/`iHat` to fire things (a puff, a flash, a pebble) and `iFlow`, `iLevel` or the
bands for motion that follows the music.

**Routing audio to knobs.** Beside LFO 1–4, four audio sources route to any knob with an amount, as an
LFO does (`mod.low.<knob>`, `mod.mid.<knob>`, `mod.high.<knob>`, `mod.flow.<knob>` in a preset's
values):

- **LOW**: the kick envelope, or the bass held under it (the larger of the two),
- **MID**: the snare/clap envelope, or the mids,
- **HIGH**: the hi-hat envelope, or the highs,
- **FLOW**: the overall energy (`iFlow`).

LOW, MID and HIGH rise over about 25 ms on a hit rather than jumping, so a routed knob glides up and
falls back with the drum. Audio sources run 0 to 1, so a positive amount pushes the knob up on each hit and lets it fall back;
a negative amount dips it. Amounts add with any LFOs on the same knob and the result stays in the
knob's range. Audio motion never changes the knob's own setting, and audio routes save with presets
and scenes like LFO routes (up to 24 routes act at once). With no sound every audio source is 0, so a
routed knob rests where it is set.

## Writing patches

A patch is one GLSL-style file. Define any of the three stage functions; missing ones fall back to
the defaults.

```glsl
// @group Feedback
uniform float swirl = 0.0; // @range -0.05 0.05 @macro 1 @label "Swirl"

vec4 generate(vec2 uv) { ... }   // the patch's own imagery
vec4 feedback(vec2 uv) {         // combine prev, gen and input
    vec2 p = rot(uv - 0.5, rotate + swirl) / zoom + 0.5;
    return vec4(max(prev(p).rgb * decay, gen(uv).rgb), 1.0);
}
vec4 output(vec2 uv) { ... }     // grade, tonemap, vignette
```

Use the core uniforms (`zoom`, `rotate`, `decay`, ...) in your own `feedback` and `output` so the
core knobs mean the same thing in every patch. The 20 bundled patches in `data/patches/` are worked
examples, each with a header comment describing its stages, core controls and macros.

Declare at least four `@macro` uniforms so the dock's macro knobs have something to play. Set each
macro-bound uniform's default to the midpoint of its `@range`: a macro knob starts at 0.5, which maps
to the middle of the range, so the patch's look at its defaults is the look of its first preset.

### Built-ins

| Name | What it is |
|------|------------|
| `zoom rotate decay hueShift saturation inputMix brightness` | core controls |
| `macro1` ... `macro8` | macro values, 0 to 1 |
| `iTime iDelta iResolution iFrame` | time in seconds, frame delta, render size, frame count |
| `iHuePhase` | Hue Shift accumulated over time, in turns (0 to 1): add it to a palette hue so the knob sets how fast colours turn |
| `lfo1` ... `lfo4` | the four LFOs' outputs, -1 to 1 (the MOD page sets their shape and rate) |
| `iLevel iBass iMid iHigh iOnset iKick iSnare iHat iFlow iAudio` | what Recur hears, 0 to 1 (see [Audio](#audio)) |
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

### Simulation patches

A patch can keep simulation state of its own: up to four **state buffers** and up to twelve **steps**
that update them before Generate, so a patch can hold a fluid, a chemistry or a crowd of agents rather
than only last frame's picture. Declarations are line comments, anywhere in the file:

| Declaration | What it does |
|-------------|--------------|
| `// @state <name> <size> [full] [wrap]` | a buffer: `<size>` is a scale of the render size (`0.25` to `1`) or a fixed `WxH` (each side up to 1024); half floats unless `full` (32-bit, for positions and counters); `wrap` makes its edges wrap around |
| `// @step <fn> -> <state> [xN]` | runs `vec4 <fn>(vec2 uv)` for every texel of `<state>`; the result becomes that texel. Reading `<state>` inside gives its previous value. `xN` repeats it N times per tick (pressure solves, substeps), with `iStep` counting 0 to N-1 |
| `// @scatter <fn> <agents> -> <state> [accumulate]` | every texel of `<agents>` is an agent; `Splat <fn>(vec2 uv)` says where it lands (`pos`, 0 to 1) and what it adds there (`color`). `<state>` becomes the sum of what landed in each texel, on a cleared buffer or, with `accumulate`, on top of what it held |

Each state `<name>` can be read from every stage and step: `<name>(uv)` samples it, `<name>At(px)` reads
the exact texel at pixel `px` of the buffer, `<name>Size` is its size in texels and `<name>Texel` is
1 / size. `iSeed` (0 to 1) is new each time the patch starts, for seeding. Buffers start at zero.

Steps run in order once per tick. A tick is 1/60 s of time (`iDelta` in a step), and a slow frame runs
up to two ticks, so a simulation keeps its speed at any frame rate. A tick runs at most 64 draws (a
repeated step counts each repeat). Freeze holds the simulation with the picture; a new patch or a new
render size starts it from empty buffers; presets and morphs of the same patch keep it running, so a
glide steers a living simulation. Editing the declarations in the code editor rebuilds the buffers, and
a mistake in one is reported on its line like any other error.

```glsl
// @state heat 0.5
// @step diffuse -> heat x4
vec4 diffuse(vec2 uv) {
    vec2 t = heatTexel;
    vec4 n = heat(uv + vec2(t.x, 0.0)) + heat(uv - vec2(t.x, 0.0))
           + heat(uv + vec2(0.0, t.y)) + heat(uv - vec2(0.0, t.y));
    vec2 spot = vec2(0.5 + 0.3 * sin(iTime * 1.3), 0.5 + 0.3 * cos(iTime * 0.7));
    float flame = smoothstep(0.03, 0.0, length(uv - spot));
    return vec4(n.rgb * 0.2475 + flame, 1.0);
}
vec4 output(vec2 uv) {
    float h = heat(uv).r;
    return vec4(palette(h * 0.5 + iTime * 0.05) * min(h, 1.0), 1.0);
}
```

Agents live in a table that covers the whole picture: table texel `b` is a bin, and its agent must stay
within one texel of it. Agent tables get `<name>Rebin(uv)`: after a step that moves agents (by less than a
texel per tick), a step returning `<name>Rebin(uv)` hands each agent on to the texel it has moved into.
It reads agents as `.xy` = position (0 to 1, wrapping) and `.w` above 0 = alive; when two agents
arrive in one texel the first keeps it, so respawn agents into empty texels (`.w` = 0) to keep the
crowd full.

```glsl
// @state agents 160x90 full wrap
// @state trail 0.5 wrap
// @step move -> agents
// @step rebin -> agents
// @scatter deposit agents -> trail accumulate
// @step fade -> trail
vec4 move(vec2 uv) {
    vec4 a = agents(uv);
    if (a.w <= 0.0) // empty texel: an agent is born here, heading somewhere random
        return vec4(uv, noise(uv * 300.0 + iSeed * 50.0) * 6.2832, 1.0);
    vec2 dir = vec2(cos(a.z), sin(a.z));
    return vec4(fract(a.xy + dir * agentsTexel * 0.5), a.z + 0.05 * (noise(a.xy * 9.0) - 0.5), 1.0);
}
vec4 rebin(vec2 uv) { return agentsRebin(uv); }
Splat deposit(vec2 uv) {
    vec4 a = agents(uv);
    Splat s;
    s.pos = a.xy;
    s.color = vec4(palette(a.z * 0.16), 1.0) * 0.2 * a.w;
    return s;
}
vec4 fade(vec2 uv) { return trail(uv) * 0.97; }
vec4 output(vec2 uv) { return vec4(trail(uv).rgb, 1.0); }
```

## Build and test

```sh
sh tools/fetch-deps.sh                      # OBS, obs-frontend-api and Qt headers; builds SDL3 into deps/sdl3
cmake -S . -B build && cmake --build build
build/pad_probe --seconds 10                # which game controllers SDL sees, and their buttons and sticks
ctest --test-dir build                      # core unit tests and the offscreen dock preview
build/recur_host_test build/recur.plugin out/host   # renders every patch and preset headlessly to out/host/*.ppm
sh tools/contact.sh out/host docs/contact.png        # the contact sheet above, from those snaps
```

The build stops with an error when the dock's Qt or obs-frontend-api headers are missing: the dock
holds the knobs, so run `tools/fetch-deps.sh` first. `-DRECUR_BUILD_DOCK=OFF` builds the plugin
without the dock. `RECUR_NO_BUDGET=1 build/recur_host_test ...` skips the 8 ms frame-time check, for a
machine where OBS or another GPU-heavy app is running. `RECUR_PATCH_ONLY=aurora,rain build/recur_host_test
build/recur.plugin out/host all_patches` checks just those patches (with the test picture too, for input
patches), and `RECUR_INPUT_MIX=0` sets the Input Mix of those input runs (0.5 by default). New patch or
preset files reach the built plugin after re-running `cmake -S . -B build`. The `sim_engine` case runs the
simulation fixtures in `tools/sim_fixtures/`; `RECUR_SIM_DT=<seconds>` gives every source created while it
is set a fixed frame time (how the case checks tick rates at 60, 30 and 10 fps). The `sim_stability` case
finds every simulation patch (one with a `// @state` line; `RECUR_PATCH_ONLY` limits it) and runs each for
600 frames at a fixed 1/30 s with the synthetic `kick120` audio feed playing, three times: every macro at its
minimum, every macro at its maximum, and the defaults with LFO 1 routed fully to Zoom and Rotate. Patches
that call `input()` get the test picture as their input. Each run passes when its last frames hold no NaN or
infinity (read back in full float) and are neither all black nor all white, the picture is not uniform (luma
standard deviation above 0.02) and frames 10 apart still differ; the last frame is snapped to
`stab_<id>_<min|max|lfo>.ppm`. `RECUR_STAB_FRAMES=n` runs n frames instead of 600 (CI's software GPU runs 40).
`RECUR_PRESET_ONLY=-live build/recur_host_test build/recur.plugin out/host presets_apply` applies just the
Live presets; the `live_presets` case plays each one a synthetic 120 BPM drum pattern and checks it
moves with it and matches the default look in silence (snaps in `out/host/live_*.ppm`).

The game controller comes from SDL3 (a pinned 3.2 release), which `tools/fetch-deps.sh` fetches and
builds once into `deps/sdl3` as a static library with only its joystick and gamepad parts. It is
linked into the plugin, so there is nothing extra to install. `pad_probe` (built beside the plugin)
prints the SDL version, each connected pad's name, type, GUID and mapping, then its button and axis
events, following pads as they connect and disconnect; `--seconds N` sets how long it listens (30 by
default). `-DRECUR_GAMEPAD=OFF`, or a build without `deps/sdl3`, builds everything else without the
controller.

### Building on Windows

Windows builds use MSVC (Visual Studio 2022, x64) against an installed OBS 33 and the obs-deps Qt
that matches it. From a Developer PowerShell, with Git Bash on the path:

```powershell
sh tools/fetch-deps.sh    # OBS headers (with w32-pthreads) and simde
# Qt 6 headers + import libraries: windows-deps-qt6-2026-06-25-x64.zip from github.com/obsproject/obs-deps
# releases, unzipped to deps\qt6-win (QT_DIR is the folder holding include\ and lib\)
$bin = "C:\Program Files\obs-studio\bin\64bit"
tools/make-obs-lib.ps1 -Dll "$bin\obs.dll" -Out deps\obs.lib
tools/make-obs-lib.ps1 -Dll "$bin\obs-frontend-api.dll" -Out deps\obs-frontend-api.lib -Library obs-frontend-api
tools/make-obs-lib.ps1 -Dll "$bin\w32-pthreads.dll" -Out deps\w32-pthreads.lib -Library w32-pthreads
# SDL3 for the game controller, static (the SDL_TAG and flags in .github/workflows/build.yml)
git clone --depth 1 --branch release-3.2.30 https://github.com/libsdl-org/SDL.git deps\SDL3-src
cmake -S deps\SDL3-src -B deps\SDL3-build -G "Visual Studio 17 2022" -A x64 -DCMAKE_INSTALL_PREFIX="$PWD\deps\sdl3" `
  -DSDL_VIDEO=OFF -DSDL_AUDIO=OFF -DSDL_RENDER=OFF -DSDL_GPU=OFF -DSDL_CAMERA=OFF -DSDL_HAPTIC=OFF `
  -DSDL_SENSOR=OFF -DSDL_POWER=OFF -DSDL_DIALOG=OFF -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_SHARED=OFF -DSDL_STATIC=ON
cmake --build deps\SDL3-build --config Release
cmake --install deps\SDL3-build --config Release
cmake -S . -B build -G "Visual Studio 17 2022" -A x64 -DOBS_LIB="$PWD\deps\obs.lib" `
  -DPTHREADS_LIB="$PWD\deps\w32-pthreads.lib" -DFRONTEND_LIB="$PWD\deps\obs-frontend-api.lib" `
  -DQT_DIR="$PWD\deps\qt6-win" -DSDL3_DIR="$PWD\deps\sdl3\cmake"
cmake --build build --config Release
ctest --test-dir build -C Release   # core unit tests
build\Release\pad_probe.exe         # which game controllers SDL sees
.\tools\install.ps1                  # installs build\stage\recur (administrator PowerShell)
```

`build\stage\recur` is the installable folder (`recur.dll` and `data\`). The host test and the
offscreen Qt tools load OBS's own dlls, so they run from OBS's `bin\64bit` folder; set `OBS_ROOT` to the
OBS folder and `RECUR_DATA` to `build\stage\recur\data` for the host test, as
`.github/workflows/build.yml` does. CI builds every push and pull request on Windows, renders every
patch and preset under Direct3D 11, and uploads the zip and the rendered frames.

## Roadmap

Coming next: MIDI learn.
