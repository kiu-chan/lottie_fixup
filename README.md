# lottie_fixup

Fixes Lottie/Bodymovin exports that crash, hang, freeze or misrender in the
[`lottie`](https://pub.dev/packages/lottie) Flutter package: malformed
layers/assets/masks/shape content/paths/gradients/keyframes, values of a
type, size or key order `lottie` can't read, files saved after lottie-web
played them (LottieFiles downloads with a changed color palette), parent and
precomp loops, expressions that `lottie` doesn't execute
(`loopOut()`/`loopIn()`, `wiggle()`, `random()`, `time`-based motion,
cross-layer links, effect controls), auto-orient it only approximates,
Fill and Tint effects it doesn't draw, layer effects it ignores, layers
that blink out once per time-remapped loop, track mattes it pairs or draws
wrong (After Effects 2023 mattes, luma mattes), and colors, drop shadows
and text it misreads.

## Features

- **Stops structural crashes** — a range of JSON shapes the schema allows
  but `lottie`'s own parser/render-tree builder doesn't defensively guard
  against, each grounded in a specific non-null-assertion, unassigned-field
  or out-of-range crash confirmed by loading it with `lottie` itself:
  - **Removed**, as the one broken piece: audio layers (`"ty": 6`, which
    ship without the transform block `lottie` expects — `Null check
    operator used on a null value`), a precomp layer (`"ty": 0`) whose
    `refId` doesn't resolve to a precomp, a text layer (`"ty": 5`) without
    document data (or whose document data has no keyframes), an asset with
    no usable `id`, a malformed `masksProperties` entry, and a shape item
    missing a field `lottie` has no fallback for — a rectangle's or
    ellipse's position/size, a polystar's points/position/outer radius (a
    star's inner radius), a path's shape or vertices, a Round Corners
    radius, a Trim Paths start/end, a Repeater's copies/transform, a Merge
    Paths mode, a fill's or stroke's color, a gradient's colors/start/end —
    or a shape entry that isn't an object or has no type, which derails
    `lottie`'s parser for the rest of the file. `lottie`'s own source
    confirms non-After-Effects tools like Telegram's Lottie export ship such
    shapes.
  - **Patched in place**, where a neutral value exists: a missing rectangle
    roundness, polystar rotation/roundness, Trim Paths or Repeater offset
    becomes `0`, a Repeater's missing start/end opacity `100`; an
    out-of-range Trim Paths mode or stroke line-cap/line-join is cleared; a
    path's missing or short tangent lists are padded with straight
    segments; a gradient asking for more color stops than it holds is
    lowered to what it holds; a separated-dimensions position missing an
    axis gets a `0` one; numbers written as strings (`"k": "100"`) become
    numbers; a malformed Bodymovin version (`"v": "5.7"`) is padded or
    dropped; a move between two positions too close for `lottie` to
    measure (`Bad state: No element`, lottie-flutter issue #471) holds
    still instead; and a rounded polygon whose radius is 0 gets one it can
    draw. These last two are checked again after expressions are baked.
  - **Loops broken**: a layer parented to itself or a loop of parents
    (`lottie` walks the chain forever — the app hangs until it runs out of
    memory) loses the link closing the loop, and a precomp layer leading
    back into a precomp that contains it (a stack overflow) is removed.
  - **Read the way `lottie` reads them**: `lottie`'s JSON reader throws on
    any value that isn't the type it reads, so each becomes one it can
    read, or goes so `lottie` uses its default — `null` (a JSON writer's
    NaN), a `0`/`1` where a flag goes (`"hd": 1`) or a boolean where a
    number goes (`"h": true`), a fraction where a whole number goes (text
    tracking `"tr": 12.5` is rounded, a layer index renumbered along with
    its children's parent links), a layer type, matte or blend mode below
    0, and an entry that isn't an object in a list of layers, markers,
    fonts, glyphs, dashes or keyframes. A color with 2 or 5 numbers, a
    scale with 1 and other values of a size `lottie` can't read are padded
    or cut to one it can. A keyframe with no value takes the one the
    previous keyframe ends on, or goes; an animated value with no keyframes
    or value at all goes, so `lottie` uses its default
    (`SanitizeResult.propertiesWithEmptyKeyframes` lists them). A glyph
    shape outside a group is put in one, and a gradient's opacity stops
    ending in half a stop lose the half.
  - **Reported**, with no safe default: a missing or non-positive frame
    rate or size (`SanitizeResult.compositionSettingsProblems`).
- **Draws a file whose keys were reordered** — `lottie` reads some keys
  only after others: it skips everything before a shape's `ty`, reads a
  gradient's colors with the stop count before them, and a blur or drop
  shadow with its type and names first. A file whose keys were sorted —
  stored in a PostgreSQL `jsonb` column, written with `sort_keys` — loads
  but draws nothing. Those keys are put back first. The slots a property
  takes its value from alone go first too, which `lottie` otherwise reads
  too late.
- **Restores files saved after lottie-web played them** — lottie-web
  makes every path's tangents absolute in the animation it plays, and a
  page saving that object again saves them so: LottieFiles does when you
  download an animation after changing its color palette (lottie-flutter
  issue #359). lottie-web plays it fine; `lottie` draws each curve wrong,
  shapes ballooning into blobs. Every layer lottie-web marked completed
  gets relative tangents back.
- **Draws track mattes the way After Effects does** — After Effects 2023
  lets any layer be a track matte, naming it by its index (`tp`), but
  `lottie` only looks right above the matted layer: it mattes the layer
  with whatever sits there and draws the real matte layer in plain sight
  (lottie-flutter issue #418). A copy of the named layer goes right above.
  `lottie` can't draw a luma matte at all — it draws the matte layer over
  the matted one — so a luma matte whose brightness is its alpha (white,
  black below any white, one gray fill, gradient or solid) becomes an
  alpha matte, and any other is reported. A matte layer no layer uses,
  which lottie-web never draws, is hidden.
- **Draws colors, solids, drop shadows and text `lottie` misreads** — a color
  channel above 1, which After Effects lets a color run to, makes `lottie`
  read the whole color as 0–255, near black, and a negative channel wraps
  around: each is clamped, as lottie-web does. A Drop Shadow exported from
  After Effects in another language draws no shadow, since `lottie` finds
  its values by their English names: they're renamed. Text whose font the
  file doesn't declare draws nothing: the font is declared, as the first
  declared font, which lottie-web falls back to. A solid layer at partial
  opacity draws too faint, 50% as 25%, since `lottie` applies a solid's
  opacity twice: it becomes a shape layer filling the same rectangle,
  which `lottie` fades once. A solid color that isn't hex (`#zzzzzz`),
  which crashes `lottie`, is made black, as lottie-web paints it.
- **Stops mid-playback `Missing values for keyframe.` crashes** — an
  animated property left with a keyframe that has no end value and nothing
  to borrow one from (its next keyframe has no value either) throws the
  first time `lottie` draws it, i.e. only once its layer comes into view.
  Such a keyframe becomes a hold keyframe, keeping its value, as in After
  Effects.
- **Bakes `loopOut()`/`loopIn()` expressions** into real keyframes, so
  looping animations don't freeze after their first cycle (`lottie` doesn't
  execute expressions), from current and pre-5.5 Bodymovin exports alike. All four After Effects loop modes are supported in
  both directions — `'cycle'`, `'pingpong'`, `'offset'`, `'continue'` — the
  latter two on any numeric property (position, scale, rotation, opacity...)
  — plus the duration-based `loopOutDuration()`/`loopInDuration()` variants
  in `'cycle'`/`'pingpong'` mode.
- **Bakes other expressions**, written by hand or the way Bodymovin
  exports them (`$bm_mul(time, 180)`), on a never-animated property *or*
  one that's already keyframed (the expression's result is authoritative,
  same as After Effects — the original curve, easing and holds included, is
  only available through `value`/`valueAtTime()`): continuous `time`-based
  motion (e.g. `time * 180` for constant rotation), `if`/`else` branching with comparisons/booleans, local
  `var` bindings (`var a, b = 2;` included) and chained assignments
  (`a = b = 0`), cross-layer links
  (`thisComp.layer('Name').transform.position`, across all transform
  properties including `skew`/`skewAxis`, copied exactly when that's the
  whole expression on a never-animated property, sampled when combined with
  other math or via `.valueAtTime(t)`) and the same-layer equivalent
  (`thisLayer.transform.position`, or bare `transform.position`), effect
  controls (`effect('Slider Control')('Slider')`, on the layer itself or
  another, copied exactly when that's the whole expression), the
  properties of a shape layer's contents
  (`thisComp.layer('Color CTRL').content('Color A').content('Fill 1').color`,
  a group's `transform`, a path, on the layer itself, another or its
  `parent`, picked by name, index or their After Effects names, copied
  exactly when that's the whole expression), the layer's
  `index`/`inPoint`/`outPoint`, `thisComp.width`/`height`/`duration`/
  `frameDuration`/`numLayers`, the `Math.*` namespace,
  `linear()`/`ease()`/`easeIn()`/`easeOut()`/`clamp()`,
  `add()`/`sub()`/`mul()`/`div()`/`value`, `length()`/`normalize()`,
  `degreesToRadians()`/`radiansToDegrees()`, `posterizeTime()`, and
  `random()`/`Math.random()`/`wiggle()` (a deterministic, seeded approximation — After
  Effects' own noise/PRNG can't be reproduced bit-for-bit, but this is
  reproducible across builds and beats a frozen property). A `wiggle()`-only
  expression on a shape path wiggles each vertex independently. An
  expression is sampled once a frame, then written as only the keyframes
  that play those samples back: one wherever the value changes speed, with
  the linear easing every player reads (for a color, every frame it
  changes, since `lottie` blends colors in linear light), a hold keyframe
  where it jumps, and a static value when it never changes.
- **Bakes auto-orient exactly** — `lottie` orients an auto-oriented layer
  (`"ao": 1`) from where it is a frame before and after, so it only
  approximates the motion path's tangent, and a layer that pauses mid-path
  snaps back to its unrotated angle until it moves again (before `lottie`
  3.7, such a layer spun round and round instead). This bakes the
  orientation After Effects shows — the motion path's tangent, honoring
  each segment's easing, plus the layer's own rotation — into plain
  rotation keyframes and turns auto-orient off, so the file plays the same
  in any player.
- **Draws the Fill and Tint effects** — `lottie` skips both, so a layer
  keeps the colors it had before them, where lottie-web draws them. A
  Fill's color becomes that of the layer's fills, strokes and gradient
  stops (or of a solid, a text, or every layer of a precomp), and its
  opacity multiplies the layer's (which `lottie` applies shape by shape,
  unless `enableApplyingOpacityToLayers` is on); a Tint maps those colors
  between its two. Only where that draws exactly what After Effects does:
  any other is reported.
- **Removes layer effects `lottie` ignores** — Expression Controls
  (Slider/Angle/Checkbox Control...) and effects it can't draw (Brightness &
  Contrast, Stroke...) — which otherwise put "Lottie doesn't support layer
  effects" in the composition's `warnings`. Gaussian Blur and Drop Shadow,
  which `lottie` does render, are kept, unless disabled: After Effects
  doesn't draw a disabled effect, but `lottie` does. An effect that an
  expression left unbaked still reads stays too: lottie-web runs that
  expression, and draws nothing at all once it can't find the effect. One
  that mustn't be drawn — disabled, or a Fill or Tint already baked into
  the colors — stays as a disabled group of its values, which no player
  draws.
- **Stops parts blinking out once per loop** — in a precomp cycled by a
  time remap (a walk cycle, say), a layer meant to span the whole cycle but
  starting a frame late or ending a frame early vanishes for that frame of
  every loop. Its in/out point is moved to cover the whole remapped range,
  keeping its keyframes.
- **Prunes empty precomps** and now-unreferenced assets left behind by the
  fixes above.
- Use it **at load time** (drop-in decoder, no build step) or **ahead of
  time** (CLI, zero runtime cost).

## Getting started

Requires Flutter 3.47 or later (`lottie` 3.8). Add the dependency:

```yaml
dependencies:
  lottie_fixup: ^1.3.0
```

Only using the [CLI](#ahead-of-time--cli)? Add it under `dev_dependencies`
instead, so it stays out of your app:

```bash
flutter pub add --dev lottie_fixup
```

## Usage

### At load time — no build step

Drop `fixupLottieDecoder` into any `lottie` loading API that takes a
`decoder`:

```dart
import 'package:lottie/lottie.dart';
import 'package:lottie_fixup/lottie_fixup.dart';

Lottie.asset('assets/character.json', decoder: fixupLottieDecoder)
```

It reads plain JSON, dotLottie (`.lottie`) archives, whose images and fonts
still load from the archive (a dotLottie 2's images too, which `lottie`
alone leaves blank), and Telegram stickers (`.tgs`). Safe to apply
unconditionally, even to files already fixed ahead of time — `fix` is a
no-op when there's nothing left to do — and if fixing a file ever fails, it
loads as `lottie` alone would load it. This adds a JSON
decode/walk/re-encode once per composition load, not per frame. For larger
files, pass `backgroundLoading: true` to move that work off the UI isolate:

```dart
Lottie.asset(
  'assets/character.json',
  decoder: fixupLottieDecoder,
  backgroundLoading: true,
)
```

### Ahead of time — CLI

For an animation that ships in every build and never changes, fix it once
and skip the runtime cost entirely. Run the CLI with `dart run` from a
Flutter project that has `lottie_fixup` in its `dependencies` or
`dev_dependencies`:

```bash
dart run lottie_fixup diagnose assets/animations/*.json   # report only, no changes
dart run lottie_fixup fix assets/animations/*.json        # fix in place
```

It takes `.json`, `.lottie` and `.tgs` files alike. In a dotLottie archive
it fixes every animation, points each image `lottie` can't find (a
dotLottie 2 keeps them in its `i/` folder) at its file, and writes the
archive back with its other files (images, fonts, themes, state machines)
as they were; a Telegram sticker is written back gzipped. A file it can't read is reported, the others are
still fixed, and the exit code is 1.

It can't be installed with `dart pub global activate`: the package depends on
the Flutter SDK (for `fixupLottieDecoder`), and pub doesn't run global
executables from such packages.

### Library

```dart
import 'dart:convert';
import 'dart:io';
import 'package:lottie_fixup/lottie_fixup.dart';

final file = File('animation.json');
final doc = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

final result = fix(doc); // mutates doc in place
if (result.changed) {
  file.writeAsStringSync(jsonEncode(doc));
}
```

## Configuration: opting out of approximations

A few parts of expression baking are an approximation or a judgment call
rather than an exact match to what After Effects would render — see
[Features](#features) above. `BakeOptions` lets you turn any of them off
individually; every option defaults to `true` (bake everything), and turning
one off only ever makes baking *more conservative* — the affected
expressions are reported as unsupported instead of altered:

| Option | Default | Turn off to... |
| --- | --- | --- |
| `bakeRandomAndWiggle` | `true` | Leave `random()`/`wiggle()` unbaked (also disables `bakeShapePathWiggle`). |
| `bakeOnKeyframedProperties` | `true` | Only bake never-keyframed (`"a": 0`) properties, matching versions before 0.3.0. |
| `bakeShapePathWiggle` | `true` | Leave `wiggle()` on a shape path unbaked. |
| `bakeApproximateEasing` | `true` | Leave `ease()`/`easeIn()`/`easeOut()` unbaked (`linear()` is unaffected — it's an exact formula, not an approximation). |

It plugs into every entry point:

```dart
const options = BakeOptions(bakeOnKeyframedProperties: false);

// Library
fix(doc, options: options);
diagnose(rawJson, doc, options: options); // pass the same options you'll fix() with

// At load time
Lottie.asset(
  'assets/character.json',
  decoder: fixupLottieDecoderWithOptions(options),
)
```

```bash
# CLI
dart run lottie_fixup fix --no-keyframed-properties assets/animations/*.json
```

## What this does *not* fix

- Expressions this package's small evaluator doesn't understand are reported
  (`diagnose`, or `FixResult.propertyBake.skippedExpressions`) but left
  untouched, notably: a reference into a comp more than one
  `thisComp.layer(...)` hop away; an effect control picked by a name or
  index computed at run time, or a Layer Control; `for`/`while` loops or
  user-defined functions (no such grammar exists); text-layer/`sourceText`
  animator expressions; comp `marker.*` references; `timeToFrames()`/
  `framesToTime()`; the vector-math helpers `cross()`/`dot()`; `lookAt()`;
  and `thisComp.duration` inside a precomp, whose duration a Lottie file
  doesn't keep.
- A luma matte is turned into an alpha matte only where that draws exactly
  the same (`FixResult.mattes.lumaMattesLeft` counts the others): a matte
  of colors, of grays drawn over each other, of an image or of text keeps
  `lottie` drawing the matte layer over the matted one. `lottie` can't draw
  a matte layer's own matte either.
- A Fill or Tint is baked only where recoloring draws exactly what After
  Effects does (`FixResult.colorEffects.skippedEffects` lists the others):
  not a Fill that fills a mask; a Tint over colors that aren't gray, whose
  brightness After Effects, lottie-web and Skia each weigh differently, or
  one with animated values; an effect after another effect `lottie` can't
  draw; or one on an image layer.
- `'offset'`/`'continue'` on a non-numeric value (a shape path, for example,
  rather than position/scale/rotation/opacity) is reported rather than
  baked, since those modes work by doing arithmetic directly on the value.
- A non-`wiggle()` expression on a shape path (arithmetic directly on a path
  value) is reported rather than baked — After Effects doesn't support that
  either.
- A duration variant (`loopOutDuration`/`loopInDuration`) whose duration is
  *shorter* than the keyframed segment itself is reported rather than baked
  — that would need interpolating a cut point in the middle of the real
  animation, which isn't implemented.
- A property that calls both `loopIn` and `loopOut` (a manual "loop both
  ways" expression) is reported rather than guessed at.
- `random()`/`wiggle()` are baked as a *plausible approximation*, not a
  bit-exact match to After Effects — see Features above.
- A layer missing `ks` for a reason other than being an audio layer is
  flagged (`SanitizeResult.layersMissingTransform`) rather than silently
  removed, since that could be a real authoring mistake worth checking by
  hand.
- A frame rate (`fr`) missing or not above `0`, an end frame (`op`) missing
  or not after the start frame (`ip`), or a width/height (`w`/`h`) missing
  or below `1`, is reported (`SanitizeResult.compositionSettingsProblems`)
  rather than guessed at.
- Auto-orient on a 3D layer (`"ddd": 1`), which After Effects orients in 3D,
  or on a layer whose position/rotation still has an expression this package
  couldn't bake, is reported (`FixResult.autoOrient.skippedLayers`) rather
  than baked.
- In a time-remapped precomp, a layer that spans the cycle but misses more
  than one frame of it is reported (`FixResult.timeRemapGaps.skippedLayers`)
  rather than extended, since a part appearing partway through the cycle
  could be deliberate.

## Additional information

If this package saved you a debugging session, consider buying me a coffee.

[![ko-fi](https://storage.ko-fi.com/cdn/kofi5.png?v=6)](https://ko-fi.com/monlycute)
