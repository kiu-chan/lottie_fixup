## 1.3.0

- **Requires `lottie` 3.8.2, so Flutter 3.47 / Dart 3.13 or later.**
  `lottie` 3.7 orients auto-oriented layers itself instead of spinning them,
  and no longer crashes on a property's single keyframe without an end
  value. `bakeAutoOrient` still runs: `lottie` only approximates the
  heading from a frame either side, and drops it while the layer stands
  still, so a layer pausing mid-path snapped back to its unrotated angle.
  A keyframe whose next keyframe has no value to lend still crashes
  `lottie` and is still held.
- **Fixed `fix` breaking files that played before it ran:**
  - Baking a loop expression (`loopOut()`, `loopIn()` and their duration
    variants) on a file from Bodymovin before 5.5, whose keyframes carry
    their own end value `e` and whose last keyframe is only a time, wrote
    keyframes with no value or `"s": null`. A file that played, just
    without looping, crashed once fixed, including through
    `fixupLottieDecoder`. These keyframes are now read the way `lottie`
    reads them, and `'offset'`/`'continue'` now bake on them too.
  - An expression made only of a reference to another layer's position
    with separated dimensions (`thisComp.layer('Null').transform.position`)
    was baked as `{"a": null, "k": null}`, which crashed `lottie`. That
    position is now sampled.
  - Removing the layer effects `lottie` ignores also removed those an
    expression `fix` couldn't bake still reads: a rig's controls
    (RubberHose, Limber, Elastic Controller, Joystick 'n Sliders), an icon
    set's colors. `lottie` runs no expression, but lottie-web does, and it
    draws nothing at all once one can't find its effect. Such an effect
    now stays — named in `effect('Name')`, or after the layer's Effects
    group (`('ADBE Effect Parade')`, or `(4)` as RubberHose reads it), by
    name or match name; every effect stays once one is read another way —
    listed in the new `EffectStripResult.keptEffectNames`, and by the CLI.
    One that mustn't be drawn (disabled, or a Fill or Tint already baked
    into the colors) stays as a disabled group of its values, which no
    player draws (`effectsKeptAsValues`). On 170 public Lottie files from
    GitHub, 38 were affected: 24 drew nothing in lottie-web once fixed, and
    the rest lost motion. All 38 draw again, 22 exactly as their originals
    do, and `lottie` draws them as before.
- **Bakes expressions as Bodymovin exports them.** Bodymovin rewrites
  `+ - * / %` into `$bm_sum`/`$bm_sub`/`$bm_mul`/`$bm_div`/`$bm_mod`,
  a minus sign into `$bm_neg`, `instanceof Array` into
  `$bm_isInstanceOfArray`, and a bare `position`/`scale`/`anchorPoint`/
  `rotation` into `$bm_transform.<property>`. None of these were
  understood, so any exported expression doing arithmetic (`time * 140`,
  exported as `$bm_mul(time, 140)`) was reported unsupported, and its
  property stayed frozen. Arithmetic on arrays now also follows After
  Effects: a number added to or subtracted from an array changes only its
  first element (it used to change every element), arrays of different
  lengths combine element by element, and `%` keeps the dividend's sign.
  Three statements Bodymovin writes are now read too: the one
  `var a, b, c;` it declares an expression's variables in, the chained
  `$bm_rt = $bm_rt = wiggle(4, 4);` it writes when it converts an
  expression it had already converted, and an empty `;` it leaves in a
  block.
- **Bakes expressions that read a shape layer's contents.**
  `content('Shape 1').content('Stroke 1').strokeWidth`, on the layer
  itself, another (`thisComp.layer('Color CTRL').content(...)`) or its
  `parent`, was reported unsupported, and the property kept whatever value
  the file held for it: a fill linked to a color control layer showed its
  stale color, a shape linked to another kept its own path. Every shape
  item's properties are now read (fill, stroke, gradient, rectangle,
  ellipse, star, path, trim paths, repeater, round corners, offset paths,
  pucker & bloat, twist, zig zag), a group's and a repeater's `transform`
  too, with items picked by name, match name or index, by their After
  Effects names (`content('Shape 1')('Transform')('Position')`), or by a
  name built from a string (`content('p' + i)`). A reference that is the
  whole expression is copied exactly, keyframes and easing included, and a
  path onto a path. One reading the very property it is on keeps that
  property's keyframes, as After Effects reads a property's own value. On
  170 public Lottie files from GitHub, the expressions reading shapes left
  unbaked went from 691 to 140: what remains uses `comp()`,
  `thisProperty`, `toComp()`, `createPath()` or loops. Seven of them,
  fixed, draw in lottie-web as the originals do with their expressions
  running.
- **Baked keyframes play in lottie-web, and jump where the value does.**
  The keyframes `fix` samples frame by frame (a baked expression, a
  `wiggle()` on a path, auto-orient) carried no easing (`o`/`i`). `lottie`
  reads that as linear, but lottie-web stops drawing the whole animation at
  such a keyframe. They now carry linear easing. A value that holds
  until the next frame and changes there, read from a property with hold
  keyframes or posterized with `posterizeTime()`, is now baked as a hold
  keyframe instead of ramping between the two frames, which showed
  wherever a player draws between frames (lottie-web, or `lottie` with
  `FrameRate.max`).
- **Baked expressions keep only the keyframes they need.** An expression
  was baked into a keyframe for every frame: `time * 140` into hundreds of
  them, and so was one giving the same value throughout (`$bm_rt = -90;`,
  a control's value times a constant). A sampled keyframe now goes when a
  straight line between the ones kept around it gives its value, so a
  steady motion keeps one keyframe at each end and a `wiggle()` one at
  each of its knots; a hold that keeps the value before it starts where
  that value does, and a value that never changes is written as a static
  one. A color keeps a keyframe a frame while it changes: `lottie` blends
  two keyframes' colors in linear light, not along the straight line the
  expression and lottie-web follow. Every value, at a frame or between
  two, stays the same, rounding aside, and both players draw every frame
  as before. On 170 public Lottie files from GitHub, the 86,865 keyframes
  baked into the properties this changes went down to 7,819, and the
  fixed files from 16.7 MB to 11.9 MB: one the bake had grown from
  297 KB to 1.7 MB is 275 KB.
- **Samples the value an expression builds on the way After Effects plays
  it**: an expression's `value` on a keyframed property, and another
  layer's property it reads, now follow hold keyframes, bezier easing (per
  dimension when each has its own), the spatial path of a position, legacy
  keyframes and separated dimensions. They were interpolated linearly
  between keyframes, which lost the easing of the original motion.
- **A baked `'pingpong'` loop plays a hold keyframe backward correctly**:
  running back through a hold, the value now goes to the held one right
  after the turn, instead of sliding toward it.
- **`fixupLottieDecoder` reads `.lottie` and `.tgs` files.** It replaces
  `lottie`'s own decoder, which reads dotLottie and zip archives, but only
  read plain JSON, so a dotLottie crashed with it. It now fixes the
  animation inside a dotLottie or zip archive, whose images and fonts still
  load from the archive, and inside a gzipped Telegram sticker. If fixing
  fails, the animation loads as `lottie` alone would load it, and the error
  is printed in debug builds. Adds a dependency on `archive`, which
  `lottie` already depends on.
- **Shows the images of a dotLottie 2.** A dotLottie 2 keeps an
  animation's images in the archive's `i/` folder and leaves their `u`
  folder empty, so `lottie` looked for them at the archive's root, found
  nothing and left the image layers blank. `fixupLottieDecoder` now points
  each image `lottie` can't find at its file in the archive, found the way
  dotLottie's own player finds it. The CLI reports these images with
  `diagnose` and points them with `fix`, in the archive it writes back, so
  the fixed file shows its images in `lottie` without the decoder.
- **The CLI reads `.lottie` and `.tgs` files too.** `diagnose` and `fix`
  take a dotLottie (or any zip) archive, report on and fix every animation
  in it, each named by its path in the archive, and write the archive back
  with its other files as they were: images, fonts, audio, themes, state
  machines. A Telegram sticker is written back gzipped. A file with nothing
  to fix isn't rewritten. A file the CLI can't read (not JSON, a broken
  archive, an archive with no animation) is reported and skipped, with exit
  code 1, where the CLI used to stop with a stack trace. An expression it
  leaves is printed on one line.
- **Fixed many more crashes on malformed files**, each confirmed by loading
  the file with `lottie` 3.8.2, all in `sanitizeCrashingLayers` (and so
  `fix`, `fixupLottieDecoder` and the CLI):
  - Shape items `lottie` can't parse are removed, counted in
    `malformedShapeContentRemoved`: a rectangle or ellipse without position
    or size, a polystar without points, position or outer radius (or a star
    without inner radius), a path without shape or vertices, Round Corners
    without radius, Trim Paths without start or end, a Repeater without
    copies or transform, Merge Paths without mode, a fill without color, a
    gradient too short for one color stop, and a shape entry that isn't an
    object or has no type. A required field set to `null` now counts as
    missing, gradient and stroke fields included.
  - Fields with a neutral After Effects default are filled in instead,
    counted in the new `shapeContentFieldsPatched`: rectangle roundness,
    polystar rotation and roundness, Trim Paths and Repeater offset (`0`),
    a Repeater's start/end opacity (`100`); an unknown Trim Paths mode is
    cleared.
  - New `shapePathsRepaired`: a path's or mask's missing or short tangent
    lists are padded with straight segments (a `RangeError`, or `Shape data
    was missing information.`). A mask path with no vertices is removed.
  - New `gradientColorCountsFixed`: a gradient asking for more color stops
    than it holds, or for none, is lowered to what it holds (a
    `RangeError`).
  - New `splitPositionsFixed`: a separated-dimensions position with only
    one of `x`/`y` gets a `0` for the other; a transform's position with
    neither is removed.
  - New `numericStringValuesFixed`: numbers written as strings
    (`"k": "100"`, `["50", "50"]`) become numbers.
  - New `parentCyclesBroken`: a layer parented to itself — including a
    layer with no `ind` and `"parent": 0` — or a loop of parents made
    `lottie` hang forever, until it ran out of memory. The link closing the
    loop is removed.
  - New `precompCycleLayersRemoved`: a precomp layer leading back into a
    precomp that contains it (a stack overflow) is removed.
  - New `malformedVersionFixed`: a Bodymovin version `lottie` can't parse
    (`"5.7"`, `"5.7.0-beta"`) is padded to three parts or removed.
  - New `tooSmallMovesSnapped`: a keyframed move along a motion path
    between two positions float32 can't tell apart (`[10, 20]` to
    `[10.00000001, 20]`) made `lottie` throw `Bad state: No element` while
    drawing (lottie-flutter issue #471). The end is snapped onto the start.
  - New `zeroRadiusPolygonsFixed`: a polygon with rounded corners whose
    outer radius is 0, always or at a keyframe (one growing from nothing),
    threw the same error. One that's always a point loses its roundness;
    one that reaches 0 at a keyframe gets a radius of 0.0001 there.
  - `fix` runs these two repairs once more after baking expressions, whose
    keyframes can end up just as degenerate.
  - A text layer whose document data has no keyframes is removed like one
    with no document data (`textLayersMissingDataRemoved`).
  - New `compositionSettingsProblems`, report-only: a frame rate missing or
    not above `0`, or a width/height missing or below `1`. `diagnose` counts
    them as issues.
  - A property that takes its value from a slot (`sid`) is left alone.
- **Reads every value the way `lottie` reads it.** `lottie`'s JSON reader
  throws on any value that isn't exactly the type it reads there, which a
  file written by a script or a tool other than After Effects easily isn't.
  `sanitizeCrashingLayers` now walks everything `lottie` 3.8.2 parses, and
  only that, and fixes each such value, every case confirmed by loading it
  with `lottie`:
  - New `mistypedValuesFixed`: `null` where a value goes (a JSON writer's
    NaN) is removed, and is `0` in a list of numbers, as lottie-web reads
    it; a `0`/`1` where a flag goes (`"hd": 1`, a path's `"c": 1`) becomes
    a boolean, and a boolean where a number goes (`"h": true`,
    `"ao": true`) a number; a fraction where a whole number goes is rounded
    for a quantity (text tracking `"tr": 12.5`, a solid's or image's size)
    and removed for a code (`"bm": 1.5`, a direction); a layer index that
    isn't whole is renumbered, its children's parent links with it; a
    matte or blend mode below 0 is removed, and a layer type below 0 makes
    a null layer, as lottie-web plays a type it doesn't know; an object or
    list of the wrong JSON type, or an easing handle `lottie` can't read,
    is removed.
  - New `malformedEntriesRemoved`: an entry that isn't an object in a list
    of layers, markers, fonts, glyphs, dashes, text animators, layer
    effects or keyframes, and a dash with no length.
  - New `keyframesWithoutStartValueFixed`: a keyframe with no value takes
    the one its previous keyframe ends on (legacy `e`), or is dropped.
  - New `componentCountsFixed`: a color with fewer than 3 or more than 4
    numbers, a scale or point with 1, a single number written as more
    (`"k": [100, 100]` for an opacity), a text box with other than 2.
  - New `glyphShapesGrouped`: a glyph shape outside a group, which
    `lottie` casts to one, is put in one.
  - **`propertiesWithEmptyKeyframes` is now fixed, not only reported**: an
    animated value with no keyframes or value `lottie` can read is
    removed, so `lottie` uses its default; one it can't do without takes
    its shape item, mask or text layer with it. A slot left without a value
    is removed. The CLI no longer prints these as "may still crash".
  - A precomp layer naming an image asset is removed like one naming
    nothing (`precompLayersWithBadRefRemoved`), an asset entry that isn't
    an object like one with no id (`assetsMissingIdRemoved`), a gradient's
    opacity stops ending in half a stop lose the half
    (`gradientColorCountsFixed`), a path's tangent that isn't a point
    becomes a straight one (`shapePathsRepaired`), and a glyph's shapes
    are checked like a layer's (`malformedShapeContentRemoved`).
  - Fixed: a precomp layer whose `refId` was a number was removed as
    unresolvable, though `lottie` reads a numeric id and reference as the
    same string and plays it. Numeric ids and references now become those
    strings.
- **Draws a file whose keys were reordered**, new `keysReordered`:
  `lottie` skips every key before a shape item's `ty`, so a file whose
  keys were sorted — stored in a PostgreSQL `jsonb` column, or written with
  `sort_keys` — loaded but drew nothing. A shape's type, a gradient's stop
  count, a Gaussian Blur's or Drop Shadow's type and their values' types
  and names are put back before what `lottie` reads with them. Slots go
  first when a property takes its value from its slot alone: `lottie`
  threw on such a property when the slots came after it, as they usually
  do. Bodymovin's own order, a path's `ind` or a direction before `ty`, is
  left as it is.
- **Restores files saved after lottie-web played them**, new
  `lottieWebLayersRestored`: lottie-web makes the tangents of every path
  and mask absolute in the animation it plays, and LottieFiles saves that
  when you download an animation after changing its color palette
  (lottie-flutter issue #359). lottie-web plays such a file, but `lottie`
  drew every curve wrong, shapes ballooning into blobs. Each layer
  lottie-web marked `"completed": true`, and in a document it marked
  `"__complete": true` each glyph, gets relative tangents back, and the
  marks and the precomp copies lottie-web added are removed.
- **Draws track mattes the way After Effects does**, in the new
  `fixTrackMattes`, which `fix` runs after the expression passes; its
  result is `FixResult.mattes`, and `diagnose` reports it in
  `Diagnosis.mattes`:
  - New `mattesRelinked`: After Effects 2023 and later let any layer be a
    track matte, named on the matted layer by its index (`tp`). `lottie`
    only looks right above the matted layer, so it matted it with whatever
    layer sat there and drew the real matte layer as a layer of its own
    (lottie-flutter issue #418). A copy of the named layer is put right
    above the matted one. A layer naming a layer that doesn't exist loses
    its matte, as in lottie-web.
  - New `lumaMattesConverted`: `lottie` can't draw a luma matte (`tt` 3 or
    4): it drew the matted layer whole and the matte layer over it. A luma
    matte whose brightness is its alpha becomes an alpha matte: one of
    white and black, any black below any white (the black made
    transparent), a precomp of white layers, a null layer, or a single gray
    fill, gradient or solid (the gray made its opacity; a solid becomes a
    shape layer for it, see `translucentSolidsConverted`). Any other is
    left as it is and counted in `lumaMattesLeft`, which `diagnose`
    reports.
  - New `matteLayersHidden`: a matte layer (`td`) no layer uses, which
    lottie-web never draws, is hidden.
- **Draws colors, solids, drop shadows and text `lottie` misread**, in
  `sanitizeCrashingLayers`:
  - New `outOfRangeColorsFixed`: `lottie` read a fill's or stroke's color
    with a channel above 1 as 0 to 255, so a 0 to 1 color After Effects
    let run over (`[1.2, 0.5, 0.1]`, or `1.0000001` from a script) came
    out near black, and it wrapped a negative channel, or a gradient's or
    text's channel above 1, around. Each is clamped into range, as
    lottie-web does. A color of whole numbers, which `lottie` reads as 0 to
    255, is left as it is.
  - New `dropShadowNamesFixed`: After Effects exports a Drop Shadow's
    value names in its own language, and `lottie` finds the values by
    their English names only, so an export from a German or French After
    Effects drew no shadow. They're named by position, which is how
    lottie-web reads them.
  - New `missingFontsDeclared`: a text layer whose font the file doesn't
    declare in `fonts.list` drew nothing, where lottie-web falls back to
    the first declared font. The missing font is declared as a copy of
    that font; in a file that declares none, with its own name as its
    family, which Flutter draws in the app's font of that name or its
    default one.
  - New `translucentSolidsConverted`: `lottie` applies a solid layer's
    opacity twice, once with the layer and again as it paints the solid,
    so a solid at 50% drew at 25%, at 75% at 56%. A solid whose opacity is
    partial at any time becomes a shape layer filling the same rectangle
    in the same color, which `lottie` fades once, as After Effects and
    lottie-web fade the solid; it keeps its transform, masks, matte,
    parent and timing, and `lottie` now also draws a Gaussian Blur or Drop
    Shadow on it, which it skipped on a solid. `fix` converts again a solid
    its other passes leave at a partial opacity. A `ValueDelegate` that
    sets such a solid's color now needs the keypath of its fill,
    `['<layer>', 'Solid Color']`.
  - A solid color that isn't hex after its `#` (`"#zzzzzz"`) crashed
    `lottie`; it's made black, as lottie-web paints it, and counted in
    `mistypedValuesFixed`. A three-digit one (`"#f00"`), which `lottie`
    painted white, is written out in six.
- **Bakes more expressions**: effect controls
  (`effect('Slider Control')('Slider')`, picked by name, match name or
  index, with `.param()` too, on the layer itself or on
  `thisComp.layer(...)`), `index`, `inPoint`/`outPoint`,
  `thisComp.width`/`height`/`duration`/`frameDuration`/`numLayers`,
  `length()`, `normalize()`, `degreesToRadians()`, `radiansToDegrees()`
  and `Math.random()`, baked like `random()`. An expression that is only
  an effect control, on a property of the same size, gets the control's
  keyframes and easing as they are; a control with an expression of its
  own is baked first. `thisComp.duration` is known in the root composition
  only, and a precomp's `thisComp.width`/`height` when every layer placing
  it places it at the same size. A one-dimensional property an expression
  reads (a rotation, an opacity, a slider) is now a number, as in After
  Effects, so comparing it (`> 90`) bakes; it used to be reported
  unsupported.
- **Draws the Fill and Tint effects**, in the new `bakeColorEffects`,
  which `fix` runs before it removes the effects `lottie` ignores; its
  result is `FixResult.colorEffects`, and `diagnose` reports it in
  `Diagnosis.colorEffects`. `lottie` skips both effects, so a layer kept
  the colors it had before them, where lottie-web draws them. A Fill's
  color now becomes that of the layer's fills, strokes and gradient color
  stops, a solid's color (a shape layer's, under a Fill at partial opacity
  or with an animated color) or a text's colors, and its opacity
  multiplies the layer's (which `lottie` applies to overlapping shapes one
  by one, as any layer opacity, unless `enableApplyingOpacityToLayers` is
  set); a Tint maps them between its two colors. An effect on a precomp layer recolors
  every layer the precomp shows, in a copy of the precomp when another
  layer shows it too, and the drop shadows they cast.
  An effect is baked only when the colors come out as After Effects draws
  them; the others are listed in `skippedEffects` and removed as before,
  unless an expression left in the file reads them: a
  Fill that fills a mask, a Tint over colors that aren't gray (After
  Effects, lottie-web and Skia each weigh red, green and blue differently
  into the brightness it maps) or with animated values, an effect after
  another one `lottie` can't draw, an image, and a few rarer cases.
- **`stripUnsupportedEffects` removes a disabled Gaussian Blur or Drop
  Shadow** (`"en": 0`, which Bodymovin writes when it exports hidden data):
  After Effects doesn't draw it, but `lottie` did. One an expression left
  in the file reads stays as a disabled group of its values.
- All new `SanitizeResult` and `EffectStripResult` fields have defaults,
  so existing constructor calls keep compiling, as do `FixResult` and
  `Diagnosis` without `mattes` or `colorEffects`. The CLI reports each of
  them.
- `closeTimeRemapGaps` reads a time remap's last value in legacy keyframes,
  where it's only the previous keyframe's `e`.
- `fix` threw on a file without an end frame (`op`).
  `compositionSettingsProblems` now reports an end frame missing or not
  after the start frame (`ip`), on which `lottie` fails an assertion.
- The example app imports `package:material_ui`, which replaces
  `package:flutter/material.dart`, deprecated since Flutter 3.47, and the
  package is linted with `flutter_lints` 6.

## 1.2.2

- **Fixed the last pass of a baked `loopOut('pingpong')` ending on the
  wrong value**: the keyframe that closes the baked loop took its value
  from the pass after the last one written, which runs the other way. So
  the final pass ended where it started instead of swinging back — with a
  two-keyframe swing it simply held still — and an animation played on a
  loop jumped back each time it restarted. The closing keyframe now ends
  the last pass written, as `loopOut('offset')` already did. Also applies
  to `loopOutDuration('pingpong', …)`; `'cycle'` and `loopIn` were not
  affected.

## 1.2.1

- **Fixed a part blinking out once per loop**: a layer inside a
  time-remapped precomp (a walk cycle, a wing beat...) that starts a frame
  late or ends a frame early — `"ip": 1` while the remap jumps back to
  frame 0 — is invisible for that frame of every cycle, so a limb vanishes
  and reappears each loop. The new `closeTimeRemapGaps` pass, run last by
  `fix`, moves such a layer's `ip`/`op` to cover the whole remapped range;
  its keyframes are untouched, so it holds its first or last value in the
  frame it gains. A layer counts as spanning the cycle when it lasts as long
  as the remapped range, give or take a frame, so short-lived parts like a
  blink are left alone. A gap wider than one frame could be deliberate and
  is reported instead. Only precomps played exclusively through an animated
  time remap are touched. New `FixResult.timeRemapGaps` and
  `Diagnosis.timeRemapGaps`, both with defaults, so existing constructor
  calls keep compiling.

## 1.2.0

- **Fixed a real crash**: an animated property left with a keyframe that
  has no `e` and nothing to borrow one from — typically a single keyframe,
  the leftover of deleting all but one keyframe in After Effects without
  removing the stopwatch — makes `lottie` throw `Missing values for
  keyframe.` the first time it draws that property. That happens when the
  layer comes into view, not when the file is parsed, so it only shows up
  partway through playback. `sanitizeCrashingLayers` (and so `fix`,
  `fixupLottieDecoder` and the CLI) now resolves end values the way
  `lottie` does and turns any keyframe still left without one into a hold
  keyframe (`"h": 1`), which is what After Effects shows for it. Counted in
  the new `SanitizeResult.keyframesWithoutEndValueFixed`, reported by
  `diagnose`.
- **New `stripUnsupportedEffects` pass**, run last by `fix`: removes layer
  effects (`ef`) `lottie` never renders — Expression Controls such as
  Slider/Angle/Checkbox Control, and effects like Brightness & Contrast or
  Tint — so the composition loads without "Lottie doesn't support layer
  effects" in its `warnings`. Gaussian Blur and Drop Shadow, the two effects
  `lottie` does render, are kept. A layer left with an empty `ef` list loses
  the key too, since `lottie` warns about the key itself. New
  `FixResult.effects` and `Diagnosis.effects`, both with defaults, so
  existing constructor calls keep compiling.

## 1.1.1

- Fixed the README's CLI instructions: `dart pub global activate
  lottie_fixup` installs, but running it then fails with "requires the
  Flutter SDK, which is unsupported for global executables", since the
  package depends on the Flutter SDK (for `fixupLottieDecoder`). The README
  now adds `lottie_fixup` to `dev_dependencies` and runs the CLI with
  `dart run lottie_fixup`.

## 1.1.0

- **Fixed a real rendering bug**: a layer using After Effects' Auto-Orient
  ("Orient Along Path", `"ao": 1`) spins round and round in `lottie` instead
  of banking along its motion path. `lottie` (still as of 3.5.1) converts the
  direction of travel to degrees, then passes that to `Matrix4.rotateZ`,
  which takes radians — so a layer that should bank 60° along a curved path
  is drawn turning 60 radians, nearly 10 full spins, with an extra jolt
  wherever its heading crosses ±180°. It also ignores the layer's own
  rotation while auto-orient is on. The new `bakeAutoOrient` pass, run last
  by `fix` (and so by `fixupLottieDecoder` and the CLI), works out the
  orientation After Effects shows — the motion path's tangent at the layer's
  position along it, honoring each segment's easing, or the actual velocity
  for a position with separated dimensions — adds the layer's own rotation,
  writes the sum as rotation keyframes (one per frame, thinned wherever a
  straight line already fits within 0.01°, with a near-instant snap at a
  sharp corner in the path), and turns `ao` off. While the layer pauses, or
  its position jumps (like the seam of a baked `'cycle'` loop), it keeps
  facing its last heading. A layer that never moves just has `ao` turned
  off, keeping its own rotation.
- 3D layers (`"ddd": 1`, which After Effects orients in 3D) and layers whose
  position or rotation still carries an expression nothing could bake are
  left as-is and reported instead: `AutoOrientBakeResult.skippedLayers`,
  `Diagnosis.skippedAutoOrientLayers`, and a `! skipped auto-orient` line
  from the CLI.
- New `FixResult.autoOrient` and `Diagnosis.autoOrientLayersToBake`/
  `skippedAutoOrientLayers`, all with defaults, so existing constructor
  calls keep compiling.

## 1.0.1

- Shortened pubspec description.

## 1.0.0

- **Fixed a real crash risk**: `bakePropertyExpressions` only ever caught its
  own `ExpressionEvalError` around parsing and per-frame sampling, so
  anything else — a malformed numeric literal in an expression (the
  tokenizer accepted e.g. `1.2.3` as one token, then `num.parse` threw a
  `FormatException`), or a cross-layer/`.valueAtTime()` reference into a
  layer whose property was shaped unexpectedly (a plain `TypeError` from an
  invalid cast) — propagated all the way up through `fix`/
  `fixupLottieDecoder` uncaught, crashing the whole file's processing (and
  the widget) over a single bad expression instead of leaving just that one
  property unsupported. Both bake paths (`_tryBakeNumeric`,
  `_tryBakeShapePath`) now catch broadly at that boundary, so one malformed
  expression or malformed referenced property never takes down every other,
  unrelated, otherwise-fine property in the same document.
- **Fixed a real correctness bug**: a division that lands on exactly zero at
  a sampled frame (e.g. `1 / (time - 1)`) silently produced `Infinity`/`NaN`
  — Dart's arithmetic doesn't throw on this — which then crashed
  `jsonEncode` later, at serialization time, with a much less useful error
  pointing nowhere near the actual expression. Non-finite results are now
  rejected where a value is finalized into a keyframe, so the property is
  reported unsupported instead — except where the non-finite value was only
  ever an intermediate step already handled by `clamp()` (e.g. `clamp(1 / x,
  -100, 100)`), which still bakes correctly.
- **Fixed a real correctness bug**: a `wiggle()`-only knot cache was shared
  across *every* `wiggle()` call in an expression, keyed only by knot index
  — so a layered "octave noise" rig like `wiggle(1, 50) + wiggle(5, 10)` (a
  common After Effects technique) had its second call silently read back
  the first call's cached knot whenever their indices happened to coincide,
  producing incorrect, correlated motion instead of two independent noise
  signals. Each `wiggle()` call site now gets its own independent knot
  cache.
- **Fixed a real correctness bug**: `bakePropertyExpressions` walked and
  baked layers/properties top-down in document order, so a cross-layer
  reference (or, as of this release, a same-layer `thisLayer`/`transform`
  reference — see below) to a property that itself had its own not-yet-baked
  expression copied or sampled that property's stale pre-expression value
  whenever the source happened to appear later in the walk — common, since
  layer array order has no relationship to pickwhip direction. Once copied,
  it was never revisited even after the source was correctly baked moments
  later. Property baking is now dependency-ordered: baking a property first
  recursively bakes any not-yet-baked property it references (anywhere in
  its expression, not just a bare reference), regardless of where either one
  sits in the document. A genuine reference cycle (already undefined
  behavior in After Effects itself) bakes against the cycle-closing
  property's current state rather than recursing forever.
- `bakePropertyExpressions`/cross-layer references: `skew`/`skewAxis` are
  now recognized transform properties (alongside `position`/`rotation`/
  `scale`/`opacity`/`anchorPoint`), so
  `thisComp.layer('Name').transform.skew` no longer reports "unknown
  transform property".
- New same-layer reference support: `thisLayer.transform.<prop>` and bare
  `transform.<prop>` (sugar for the same thing) now resolve to the
  expression's own layer, reusing the same cross-layer machinery —
  `.valueAtTime()`, dense sampling when combined with other math, and exact
  keyframe copying for a bare reference all work identically to a
  `thisComp.layer(...)` reference. This is exact, not an approximation (like
  the pre-existing cross-layer support it reuses), so it isn't gated by
  `BakeOptions`.
- **New: structural crash detection and repair**, extending
  `sanitizeCrashingLayers` beyond audio layers/empty precomps to six more
  crash-causing JSON shapes — each grounded in a specific, confirmed
  non-null-assertion or unassigned-`late`-field crash in the `lottie`
  package's own parser/model source, the same standard the audio-layer fix
  was already held to:
  - A precomp layer (`ty: 0`) whose `refId` doesn't resolve to any asset
    (missing, non-string, or no match) is removed —
    `composition.getPrecomps(refId)!` throws building the render tree
    otherwise. Unlike a dangling `refId` this package's own pruning might
    create (already guarded against separately), this can be present in
    the input file itself.
  - A text layer (`ty: 5`) missing `t`/`t.d` is removed — `lottie`'s text
    layer unconditionally null-checks it while being built.
  - An asset entry with no usable `id` (missing, `null`, a bool, an array,
    or an object — a number is fine, `lottie` coerces it) is removed —
    such an asset can never legitimately be referenced, and `lottie`'s own
    asset parser crashes reading its `id`.
  - A `masksProperties` entry missing `mode`, `pt`, or `o` is removed —
    each is read into a variable with no fallback, so `lottie` crashes
    building the mask itself, not just when it's later applied.
  - A gradient-fill/gradient-stroke/solid-stroke shape-content item
    (`gf`/`gs`/`st`) missing a required companion field (gradient
    colors/start/end point, or stroke color/width) is removed, recursing
    through shape groups. `lottie`'s own source confirms this really
    happens in the wild: a code comment there specifically calls out
    Telegram's Lottie export omitting the sibling opacity field in these
    same objects.
  - An out-of-range `lc`/`lj` (line cap/join, valid range `1..3`) on a
    `gs`/`st` item is cleared — just that one field, leaving the rest of
    the stroke intact — instead of indexing `lottie`'s internal enum list
    out of bounds.
  - New, diagnostic-only (matching the existing `layersMissingTransform`
    treatment — reported, not altered, since there's no principled safe
    default for an arbitrary property): any animatable-value-shaped object
    (`{"a":..,"k":..}`, or a gradient's `{"p":..,"k":..}`) found with a
    missing or empty `k` is reported via the new
    `SanitizeResult.propertiesWithEmptyKeyframes` — `lottie` crashes
    indexing the last element of an empty keyframe list, and this is the
    broadest-blast-radius issue found (it can occur on essentially any
    animatable property anywhere in the file).
  - `SanitizeResult`'s new fields are all optional/defaulted, keeping the
    door open for a caller to construct one directly (e.g. in a test)
    without naming every field.
- `diagnose`/`Diagnosis`: gains a new `sanitize` field (a `SanitizeResult`)
  surfacing all of the above, plus the pre-existing
  `layersMissingTransform` diagnostic, which `Diagnosis` never exposed
  before. Computed on its own fresh decode, independent of the
  loop/property-expression bake passes, so a structurally-broken layer
  being removed there never changes what
  `loopExpressionsToBake`/`propertyExpressionsToBake`/
  `unsupportedExpressions` report for the same document.
- CLI: `diagnose` and `fix` both report all of the above; `fix` now prints
  its diagnostic-only warnings (missing transform, empty keyframes) even
  on a file where nothing else needed fixing, rather than only printing
  `nothing to fix.` and silently dropping them.

## 0.3.0

- **Fixed a real correctness bug**: `bakePropertyExpressions` used to only
  ever look at an expression's *last* statement, silently discarding any
  statement before it — so `posterizeTime(6); $bm_rt = wiggle(3, 30);` baked
  "successfully" but with `posterizeTime` dropped entirely, producing smooth
  per-frame interpolation instead of a 6-updates-per-second stepped hold.
  Fixed by replacing the single-expression extractor with a real statement
  interpreter that runs the whole expression body in order.
- The expression evaluator now understands a much larger, still-deliberately
  small subset of AE expression syntax as part of that rewrite:
  - `if`/`else` (with `<`, `>`, `<=`, `>=`, `==`, `!=`, `&&`, `||`, `!`, and
    `? :`), and local `var` bindings — e.g. branching a property's value by
    `time`, or a two-step computation like `var s = ...; $bm_rt = [s, s, 100];`.
  - `.valueAtTime(t)` on a cross-layer transform reference, for
    delayed/trailing "follow" rigs.
  - The `Math.*` namespace (`Math.sin`, `Math.cos`, `Math.abs`, `Math.sqrt`,
    `Math.pow`, `Math.max`/`Math.min`, `Math.PI`, etc.), not just bare `PI`.
  - `linear()`/`ease()`/`easeIn()`/`easeOut()` interpolation helpers and
    `clamp()`.
  - `add()`/`sub()`/`mul()`/`div()` vector math and the `value` identifier
    (the property's own pre-expression value), plus array literals
    (`[a, b, c]`) as a standalone expression, not just index access.
  - `posterizeTime(fps)` actually posterizes (quantizes) `time` for the rest
    of the expression's evaluation instead of being a no-op; `seedRandom()`
    is now recognized (a no-op, since this package's seeding is already
    deterministic and independent of it) instead of making the whole
    expression unsupported.
- `bakePropertyExpressions` now also bakes a supported expression on a
  property that's *already* keyframed (previously only never-keyframed
  properties were eligible; an expression on real keyframes was always
  reported as unsupported). The original keyframe curve — linearly sampled,
  per frame — becomes the `value`/`wiggle()` base, matching how After
  Effects itself evaluates an expression layered on top of real keyframes.
- `bakePropertyExpressions`: a `wiggle(freq, amp)`-only expression on a shape
  path (`ty: "sh"`'s `ks`) is now baked too, wiggling each vertex
  independently (own seed, own knots) and leaving `i`/`o` tangent handles
  and `c` untouched. Any other expression on a path remains unsupported —
  arithmetic directly on a path value isn't something After Effects supports
  either.
- New `BakeOptions`, for opting out of the specific parts of expression
  baking above that are an approximation or a judgment call rather than an
  exact match to After Effects (`random()`/`wiggle()`, baking on an
  already-keyframed property, shape-path `wiggle()`, `ease()`/`easeIn()`/
  `easeOut()`) — every option defaults to `true` (bake everything, today's
  behavior), so this is purely additive. Threaded through `fix`, `diagnose`,
  the new `fixupLottieDecoderWithOptions` (`fixupLottieDecoder` keeps its
  no-argument default-options signature), and new CLI flags
  (`--no-random-wiggle`, `--no-keyframed-properties`,
  `--no-shape-path-wiggle`, `--no-approximate-easing`).

## 0.2.0

- `bakeLoopExpressions`: `loopIn('pingpong')` is now baked too, mirroring
  the segment backward from the first keyframe the same way
  `loopOut('pingpong')` already mirrors it forward — previously reported as
  unsupported.
- `bakeLoopExpressions`: the duration-based `loopOutDuration(type,
  durationSeconds)`/`loopInDuration(type, durationSeconds)` variants are now
  baked in `'cycle'`/`'pingpong'` mode, by repeating a fixed-length span of
  time (rather than the whole keyframed segment) ending/starting at the
  boundary keyframe, holding flat wherever that span reaches past the
  actually-keyframed range. A duration shorter than the keyframed segment
  itself isn't supported (would need interpolating a cut point mid-segment)
  and is reported instead.
- Fixed a latent crash in the `'pingpong'` mirroring helper when a keyframe
  had no `i`/`o` easing recorded at all (falls back to linear instead of a
  null-cast error).
- New `bakePropertyExpressions` (exported from `core.dart`), run by `fix`
  after `bakeLoopExpressions`: bakes expressions on a property that was
  never manually keyframed (`"a": 0`) that aren't a loop call —
  `time`-based motion (e.g. `time * 180` for continuous rotation),
  cross-layer links (`thisComp.layer('Name').transform.position`, copied
  exactly when that's the whole expression, otherwise sampled alongside
  other arithmetic), and `random()`/`wiggle()` (a seeded, deterministic
  approximation — After Effects' own noise/PRNG isn't reproducible
  bit-for-bit, but this is reproducible across builds and beats a frozen
  property).
- `Diagnosis` (breaking): adds `propertyExpressionsToBake`, and
  `unsupportedExpressions` now reflects what's left after *both* bake passes
  run (previously only `bakeLoopExpressions`'), so it no longer lists
  expressions `bakePropertyExpressions` can actually handle.
- `FixResult` (breaking): adds `propertyBake` (a `PropertyBakeResult`).
- CLI: reports unbaked/baked property expressions alongside loop
  expressions.

## 0.1.1

- `bakeLoopExpressions` (fix): expressions on a scalar property that was
  never manually keyframed (`"a": 0`, e.g. rotation or opacity with a
  `random()`/`loopOut()` expression but no keyframes) are no longer silently
  invisible to both `diagnose` and `fix`. The detection only checked
  `k is List`, which holds for a keyframe array (`"a": 1`) but also — wrongly
  — for a non-animated multi-dimensional property's raw `[x, y, z]` value; a
  non-animated scalar property's raw `k` (a plain number) failed the check
  and skipped detection entirely, rather than being reported via
  `skippedExpressions` like every other unsupported case. Detection now
  checks that `k` is actually a list of keyframe objects, which also
  prevents attempting to bake a `loopOut`/`loopIn` call found on a
  non-animated multi-dimensional property (previously would have crashed
  doing keyframe arithmetic on raw numbers).
- `bakeLoopExpressions`: `loopIn('cycle')` is now detected and baked (tiling
  the segment backward from its first keyframe down to `doc['ip']`) —
  previously only `loopOut` was recognized at all, so a property using
  `loopIn` alone was silently left frozen with no warning.
- `bakeLoopExpressions`: loop mode is now parsed precisely instead of
  guessed from `expr.contains('pingpong')`, so a mode other than `'cycle'`/
  `'pingpong'` is never silently mis-baked as `'cycle'` again.
- `bakeLoopExpressions`: `'offset'` and `'continue'` are now baked too, for
  both `loopOut` and `loopIn`, on any property whose keyframe values are
  plain numbers (position, scale, rotation, opacity...). `'offset'` repeats
  the segment shape but shifts each repetition's values by `last - first`,
  so the property keeps trending instead of snapping back to the start.
  `'continue'` doesn't repeat keyframes at all — it extrapolates a single
  straight segment past the boundary keyframe at that segment's own rate of
  change. Left untouched and reported via `skippedExpressions` when the
  property's values aren't plain numbers (e.g. a shape path), same as
  `loopIn('pingpong')` (not yet supported) and an expression that calls both
  `loopIn` and `loopOut` on the same property.
- `Diagnosis` (breaking): `loopOutOccurrences` (a raw substring count over
  the file) is replaced by `loopExpressionsToBake` and `unsupportedExpressions`,
  computed with the same detection logic as `bakeLoopExpressions` — so
  `diagnose` now agrees with `fix` about what will and won't be baked, and
  also surfaces expressions other than `loopOut`.
- CLI `diagnose`: reports unsupported expressions in addition to the
  bakeable-expression count.

## 0.1.0

- Initial release.
- `sanitizeCrashingLayers`: removes audio layers (`ty: 6`) that crash the `lottie` Flutter package's layer parser, drops empty precomps, and prunes assets left unreferenced by that.
- `bakeLoopExpressions`: bakes `loopOut('pingpong')` / `loopOut('cycle')` expressions into real keyframes, since `lottie` does not execute expressions.
- `diagnose`: read-only report of the same issues, without modifying the file.
- `fix`: runs both fixes together.
- CLI: `dart run lottie_fixup diagnose|fix <file...>`.
- `fixupLottieDecoder`: a `LottieDecoder` for the `lottie` package that runs `fix` on the bytes before parsing, fixing raw exports at load time with no build step. Requires the Flutter SDK.
