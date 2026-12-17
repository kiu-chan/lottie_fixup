/// Strips or patches pieces of a Lottie document shaped in a way that
/// crashes the `lottie` Flutter package's parser or render-tree builder —
/// layers, assets, masks, and shape content the JSON schema allows but
/// `lottie`'s own code doesn't defensively guard — and prunes assets that
/// become unreferenced as a result.
///
/// Every check here is grounded in a specific, confirmed crash in the
/// `lottie` package's source: a non-null assertion (`!`) or an unassigned
/// `late` field reached by a plausible-if-unusual JSON shape (a hand-edited
/// or non-After-Effects-authored file, not just a normal Bodymovin export).
/// This is a different concern from unexecuted expressions
/// (`bakeLoopExpressions`/`bakePropertyExpressions`), which `lottie` parses
/// fine but never evaluates.
library;

import 'dart:math' show min;
import 'dart:typed_data' show Float32List;

import 'lottie_web_data.dart';
import 'normalize_document.dart';
import 'solid_layers.dart';

/// Lottie layer type for audio layers (`"ty": 6`).
const int audioLayerType = 6;

/// Lottie layer type for precomp layers (`"ty": 0`).
const int _precompLayerType = 0;

/// Lottie layer type for text layers (`"ty": 5`).
const int _textLayerType = 5;

/// Result of one [sanitizeCrashingLayers] call.
class SanitizeResult {
  const SanitizeResult({
    required this.audioLayersRemoved,
    required this.emptyPrecompsRemoved,
    required this.unreferencedAssetsRemoved,
    required this.layersMissingTransform,
    this.precompLayersWithBadRefRemoved = 0,
    this.textLayersMissingDataRemoved = 0,
    this.assetsMissingIdRemoved = 0,
    this.maskEntriesRemoved = 0,
    this.malformedShapeContentRemoved = 0,
    this.invalidStrokeCapsOrJoinsFixed = 0,
    this.keyframesWithoutEndValueFixed = 0,
    this.propertiesWithEmptyKeyframes = const [],
    this.shapeContentFieldsPatched = 0,
    this.shapePathsRepaired = 0,
    this.gradientColorCountsFixed = 0,
    this.splitPositionsFixed = 0,
    this.numericStringValuesFixed = 0,
    this.parentCyclesBroken = 0,
    this.precompCycleLayersRemoved = 0,
    this.malformedVersionFixed = 0,
    this.compositionSettingsProblems = const [],
    this.tooSmallMovesSnapped = 0,
    this.zeroRadiusPolygonsFixed = 0,
    this.mistypedValuesFixed = 0,
    this.malformedEntriesRemoved = 0,
    this.keyframesWithoutStartValueFixed = 0,
    this.componentCountsFixed = 0,
    this.keysReordered = 0,
    this.glyphShapesGrouped = 0,
    this.lottieWebLayersRestored = 0,
    this.outOfRangeColorsFixed = 0,
    this.dropShadowNamesFixed = 0,
    this.missingFontsDeclared = 0,
    this.translucentSolidsConverted = 0,
  });

  /// Audio layers (`ty: 6`) removed. These ship without a transform block
  /// (`ks`); the `lottie` package's layer parser does a non-null assertion
  /// on it and throws `Null check operator used on a null value`, replacing
  /// the whole widget with a red error screen.
  final int audioLayersRemoved;

  /// Precomp assets with an empty `layers` list — after audio layers were
  /// stripped out of them, or already empty on input — that were also
  /// unreferenced, so safe to drop. An empty precomp still `refId`'d by a
  /// layer is *not* counted here: it's kept, since removing it would leave
  /// that layer's `refId` dangling (see [unreferencedAssetsRemoved]).
  final int emptyPrecompsRemoved;

  /// Assets no longer reachable from the root layers (or from a still
  /// reachable precomp) via `refId`, once crashing layers were stripped.
  final int unreferencedAssetsRemoved;

  /// Diagnostics only, not auto-fixed: layers (of any type) still missing a
  /// `ks` transform block after the automatic cleanup above. Any such layer
  /// will crash the same way audio layers do; investigate by hand before
  /// shipping the file.
  final List<String> layersMissingTransform;

  /// Precomp layers (`ty: 0`) removed because their `refId` didn't resolve
  /// to any precomp — missing, not a string, no `assets[].id` matched, or
  /// the asset it names is an image (one with a file name `p`), which
  /// `lottie` keeps apart from precomps.
  /// `composition.getPrecomps(refId)!` throws building the render tree for
  /// exactly this shape. Unlike a `refId` this package's own asset pruning
  /// might otherwise dangle (already guarded against by only ever removing
  /// unreachable assets), this can be present in the input file itself —
  /// a hand-edited or merged file, for example.
  final int precompLayersWithBadRefRemoved;

  /// Text layers (`ty: 5`) removed because they're missing `t` or `t.d`
  /// (the document-data block), or because `t.d` has no keyframes (`k`
  /// missing, `null` or an empty list, with no slot to take them from):
  /// `lottie`'s text layer unconditionally null-checks the block while being
  /// constructed, and reads its last keyframe, so such a text layer crashes
  /// as soon as the composition is displayed.
  final int textLayersMissingDataRemoved;

  /// Asset entries removed because they aren't an object, or have no
  /// usable `id` — missing, `null`, a bool, an array, or an object (a
  /// number is fine; `lottie`'s own JSON reader turns it into a string with
  /// no error, and so does this package, see [mistypedValuesFixed]). Such
  /// an asset can never legitimately be referenced by any `refId`, and
  /// `lottie`'s parser crashes reading it while parsing the asset list —
  /// before any layer is even looked at.
  final int assetsMissingIdRemoved;

  /// Individual `masksProperties` entries removed for missing `mode`, `pt`,
  /// or `o`, or for a `pt` path with no vertex list (`v`). Each is read into
  /// a variable with no fallback, so a mask missing one crashes while the
  /// *mask* is being built — not just later, when it would actually be
  /// applied.
  final int maskEntriesRemoved;

  /// Individual shape-content items removed because `lottie` can't parse
  /// them: an entry that isn't an object or has no usable `ty` (which
  /// derails the parser for the rest of the file), or an item missing a
  /// field it has no fallback for — a rectangle's or ellipse's position/
  /// size, a polystar's points/position/outer radius (and a star's inner
  /// radius), a path's shape (or a shape with no vertex list), a Round
  /// Corners radius, a Trim Paths start/end, a Repeater's copies/transform,
  /// a Merge Paths mode, a fill's color, a gradient's colors/start/end point
  /// (or a color list too short for even one stop), or a stroke's color/
  /// width. A field set to `null` counts as missing. `lottie`'s own source
  /// confirms this is a real shape a non-After-Effects Lottie producer
  /// ships: a code comment there specifically calls out Telegram omitting
  /// the sibling opacity field in these same objects. A field with a
  /// neutral After Effects default is filled in instead — see
  /// [shapeContentFieldsPatched]. A glyph's shapes (a font character's
  /// `data.shapes`) are checked the same way.
  final int malformedShapeContentRemoved;

  /// Out-of-range `lc`/`lj` (line cap/line join) values cleared from
  /// `gs`/`st` content items, leaving the rest of that stroke untouched —
  /// the valid range is `1..3`; anything else indexes `lottie`'s internal
  /// enum list out of bounds. A missing `lc`/`lj` is already safe (an
  /// absent key never reaches this code at all); only a present-but-invalid
  /// value does.
  final int invalidStrokeCapsOrJoinsFixed;

  /// Animated properties with a keyframe `lottie` keeps but can never find
  /// an end value for, turned into a hold keyframe (`"h": 1`) so it holds
  /// its own start value. `lottie` takes a missing `e` from the next
  /// keyframe's `s`; when the next keyframe has no `s` to borrow either (or,
  /// before `lottie` 3.7, when there's no next keyframe at all — a property
  /// left with a single keyframe and no `e`) the end value stays
  /// `null`, and a number, point or color animation (rotation, a trim
  /// path's start/end, a fill color...) throws `Missing values for
  /// keyframe.` the first time the property is drawn — when its layer comes
  /// into view, not when the file is parsed. (Integer animations such as a
  /// layer's opacity fall back to the start value instead, but are held the
  /// same way for consistency.) Holding the start value is
  /// what After Effects shows for such a keyframe. Text-document keyframes
  /// (an object `s`) are left alone: a single `e`-less keyframe is their
  /// normal shape, and `lottie`'s text animation handles it.
  final int keyframesWithoutEndValueFixed;

  /// Animatable values `lottie` reads that have no value it can read, so it
  /// throws on them: a `k` missing, `null` or an empty list (`lottie`
  /// indexes the last keyframe of an empty list), only keyframes without a
  /// value (`"k": [{}]`, see [keyframesWithoutStartValueFixed]), a value
  /// of the wrong JSON type, or the property itself not an object. Each
  /// entry is `"<layer descriptor>: <dotted property path>"`, or
  /// `"slots: <id>.p"` for a slot's value.
  ///
  /// Since 1.3.0 these are fixed, not only reported: the property is
  /// removed, so `lottie` falls back to its default, as it does for one
  /// that's left out (a layer's opacity becomes 100%, a rotation 0); one it
  /// can't do without takes its shape item, mask or text layer with it,
  /// counted in [malformedShapeContentRemoved], [maskEntriesRemoved] or
  /// [textLayersMissingDataRemoved]. A slot left without a value is
  /// removed, so properties naming it keep their own. A property that
  /// takes its value from a slot keeps it.
  final List<String> propertiesWithEmptyKeyframes;

  /// Shape-content fields filled in or cleared, rather than the whole item
  /// removed, because they have a neutral value After Effects itself uses
  /// by default: a missing rectangle roundness, polystar rotation, outer
  /// roundness or (on a star) inner roundness, Trim Paths offset, or
  /// Repeater offset becomes `0`; a Repeater transform's missing start/end
  /// opacity becomes `100`; and a Trim Paths mode (`m`) other than `1`/`2`
  /// is cleared, falling back to "simultaneously". `lottie` reads each with
  /// no fallback, so leaving one out crashes the whole animation.
  final int shapeContentFieldsPatched;

  /// Shape paths (a path item's `ks`, a mask's `pt`) whose in/out tangent
  /// lists (`i`/`o`) were missing or shorter than the vertex list (`v`),
  /// padded with `[0, 0]` — a straight segment, which is what a vertex with
  /// no tangent is in After Effects — or held a tangent that isn't a
  /// point, which becomes `[0, 0]` too. `lottie` indexes the tangents by
  /// vertex and throws a `RangeError`, or `Shape data was missing
  /// information.` when a list is absent. A path with a vertex that isn't
  /// a point can't be drawn and goes with its item or mask.
  final int shapePathsRepaired;

  /// Gradients whose color-stop count (`g.p`) asked for more stops than
  /// their color list holds — or for none at all — lowered to what the
  /// shortest color list (static, or any keyframe's) actually has. `lottie`
  /// reads `p` stops of four numbers each and runs past the end of the list
  /// otherwise. Also counts gradients whose opacity stops, the pairs of
  /// numbers after the color stops, end with half a pair: `lottie` runs
  /// past its list of opacity stops reading it, so the dangling number is
  /// dropped.
  final int gradientColorCountsFixed;

  /// Separated-dimensions positions (`{"s": true, "x": .., "y": ..}`) given
  /// only one of `x`/`y` (or a non-object one), whose missing axis became a
  /// static `0`; or a transform's position with neither a value nor any
  /// axis, removed, as a transform without a position is valid. `lottie`
  /// null-checks both axes when there's no combined value (`k`).
  final int splitPositionsFixed;

  /// Animatable values whose value was a number written as a string —
  /// `"k": "100"`, `"k": ["50", "50"]`, or such a keyframe value — turned
  /// back into numbers. `lottie`'s parser doesn't accept a string there and
  /// throws while loading. Also counts number fields written as strings
  /// (`"ind": "1"`, `"ty": "4"`): `lottie` reads most of those, but this
  /// package's own checks look for numbers there.
  final int numericStringValuesFixed;

  /// Layers whose `parent` link was removed because following parents from
  /// it leads back to itself — a layer parented to itself (including a
  /// layer with no `ind` and `"parent": 0`, since `lottie` gives such a
  /// layer the index `0`) or a loop through several layers. `lottie` walks
  /// the parent chain until it ends, so a loop hangs the app forever while
  /// the list of parents grows until it runs out of memory.
  final int parentCyclesBroken;

  /// Precomp layers removed because they point (directly or through other
  /// precomps) back to a precomp that contains them, so building the render
  /// tree never ends and overflows the stack.
  final int precompCycleLayersRemoved;

  /// `1` when the root's Bodymovin version (`v`) was rewritten — padded to
  /// three parts (`"5.7"` becomes `"5.7.0"`) or removed when it isn't a
  /// dotted version at all — `0` otherwise. `lottie` parses exactly three
  /// integer parts with no fallback and throws on anything else.
  final int malformedVersionFixed;

  /// Diagnostics only, not auto-fixed: root settings `lottie` can't play
  /// with — a frame rate (`fr`) missing or not above `0`, an end frame
  /// (`op`) missing or not after the start frame (`ip`), or a width/height
  /// (`w`/`h`) missing or below `1`. In a debug build `lottie` fails an
  /// assertion on load; in release it draws nothing (a `NaN` size) or never
  /// advances. There's no value to infer one from, so each is reported
  /// instead, as `"<key>: <problem>"`.
  final List<String> compositionSettingsProblems;

  /// Keyframed moves along a motion path — a layer's, a shape group's, a
  /// Repeater's or a rectangle/ellipse/polystar position or anchor point —
  /// whose start and end positions differ, but by less than the float32
  /// precision Flutter draws paths with, so the path `lottie` measures to
  /// move along comes out empty and drawing throws `Bad state: No element`
  /// (lottie-flutter issue #471). The end becomes exactly the start, so the
  /// layer holds still for that keyframe, as it visibly does anyway. Also
  /// counts such moves left by expression baking, which `fix` repairs too.
  final int tooSmallMovesSnapped;

  /// Polygons (`"ty": "sr"`, `"sy": 2`) with rounded corners whose outer
  /// radius is exactly 0, always or at a keyframe (a polygon growing from
  /// nothing): `lottie` measures the last rounded corner of the polygon it
  /// builds, finds an empty path and throws `Bad state: No element`. A
  /// polygon that's always a point loses its roundness, drawing exactly
  /// what it did before; one that only reaches 0 at a keyframe gets a tiny
  /// radius there instead (0.0001), invisible except that a stroked one
  /// shows a dot of its stroke width in that frame.
  final int zeroRadiusPolygonsFixed;

  /// Values `lottie`'s parser can't read as the type it reads them as, each
  /// made one it can or removed so it falls back to its default: `null`
  /// where `lottie` reads a value (a JSON writer's NaN, or a field left
  /// empty), and in a list of numbers, where it becomes `0` as lottie-web
  /// reads it; a `0`/`1` where `lottie` reads a boolean (`"hd": 1`, a
  /// path's `"c": 1`) and a boolean where it reads a number (`"h": true`);
  /// a fraction where it reads a whole number, rounded for a quantity (text
  /// tracking `"tr": 12.5`, a solid's or image's size) and removed for a
  /// code that only means something whole (a blend mode, a direction); a
  /// layer index (`ind`) that isn't a whole number, renumbered along with
  /// the parent links to it; a matte or blend mode below 0, removed; a
  /// layer type below 0 or not a whole number, which becomes a null layer
  /// (`3`), as lottie-web plays a layer of a type it doesn't know; an
  /// object or list of the wrong JSON type (`"ks": 0`, `"shapes": {}`) or
  /// an easing handle `lottie` can't read, removed; a solid color that
  /// isn't hex after its `#` (`"#zzzzzz"`), made black as lottie-web paints
  /// it; and an asset id or reference written as a number, which becomes
  /// the string `lottie` reads it as, so this package's own checks find
  /// it. Each of the others throws while `lottie` parses the file. A
  /// three-digit solid color (`"#f00"`), which `lottie` paints white, is
  /// written out in six digits too.
  final int mistypedValuesFixed;

  /// Entries removed from a list `lottie` reads as objects because they
  /// aren't one (`null`, a number...): layers, markers, fonts, glyphs, a
  /// stroke's dashes, a text layer's animators, layer effects and their
  /// values, and a property's keyframes; plus a stroke's dash or gap with
  /// no length (`v`), which `lottie` null-checks. The parser throws on
  /// each. Masks, shape items and assets that aren't objects are counted
  /// in [maskEntriesRemoved], [malformedShapeContentRemoved] and
  /// [assetsMissingIdRemoved].
  final int malformedEntriesRemoved;

  /// Keyframes with no start value (`s`) that `lottie` would keep — not the
  /// last, which only ends the previous one — which throw `Missing values
  /// for keyframe.` (or a null check) once drawn: one whose previous
  /// keyframe has an end value (`e`, Bodymovin's legacy format) starts
  /// from it, since that's the value the animation reaches there; any other
  /// is dropped, as if it weren't there. A property left with no keyframe
  /// that has a value is removed, see [propertiesWithEmptyKeyframes]. Not
  /// to be confused with [keyframesWithoutEndValueFixed].
  final int keyframesWithoutStartValueFixed;

  /// Values with a number of components `lottie` can't read: a color with
  /// fewer than three numbers gets `0` for the missing channels, and one
  /// with more than four loses the extra; a point or scale written as one
  /// number gets a second (`0` for a point, the same one for a scale, as a
  /// uniform scale); a single number written as more (`"k": [100, 100]`
  /// for an opacity) keeps the first; a text box's position or size
  /// (`ps`/`sz`) keeps two numbers, or goes if it has fewer; a keyframe's
  /// path list keeps its first path; and an easing handle of a size or
  /// gradient point keeps two numbers per axis.
  final int componentCountsFixed;

  /// Objects whose keys were put in the order `lottie` needs to read them,
  /// since its parser acts on some keys as soon as it meets them: a shape
  /// item's type (`ty`), before which every key is skipped, so a file whose
  /// keys were sorted — stored as PostgreSQL `jsonb`, or written with
  /// `sort_keys` — draws nothing; a gradient's stop count (`p`), with which
  /// it reads its colors; a layer effect's type, which a Gaussian Blur or
  /// Drop Shadow is read from on; and a blur value's type and a drop
  /// shadow value's name, which tell what the value is. Not a crash: the
  /// file loads, but draws without these.
  final int keysReordered;

  /// Glyph shapes (a font character's `data.shapes`) that weren't in a
  /// group, wrapped in one: `lottie` casts every top-level shape of a glyph
  /// to a group and throws on any other. Each run of such shapes goes in
  /// one group, so a path keeps the fill drawn after it.
  final int glyphShapesGrouped;

  /// Layers and glyphs saved after lottie-web had changed them in place.
  /// When it loads an animation, lottie-web's data manager makes the
  /// tangents of every path and mask absolute instead of relative to their
  /// vertex, and a page or tool that saves that object again saves them
  /// that way — LottieFiles does when you download an animation after
  /// changing its color palette (lottie-flutter issue #359). lottie-web
  /// skips such a file, but `lottie` reads the tangents as relative again,
  /// so every curve comes out wrong. Each layer lottie-web marked
  /// `"completed": true` gets relative tangents back and loses the mark, a
  /// precomp layer also the copy of its precomp's layers lottie-web gave
  /// it; and in a document it marked `"__complete": true`, so do the
  /// glyphs it completed. Without the marks, lottie-web completes the file
  /// again when it plays it. Not a crash: the file loads, but draws wrong.
  final int lottieWebLayersRestored;

  /// Colors with a channel `lottie` reads out of range, moved into it.
  /// `lottie` reads a fill's, stroke's or text animator's color as 0 to 1
  /// unless a channel is above 1, and then as 0 to 255, so a 0 to 1 color
  /// After Effects let run over, such as `[1.2, 0.5, 0.1]`, comes out near
  /// black; lottie-web takes the nearest value in range, orange here. A
  /// color whose channels are all whole numbers is left as the 0 to 255
  /// color `lottie` reads it as. A gradient stop's or text's color
  /// `lottie` always reads as 0 to 1 and wraps around past either end
  /// (`1.2` as `0.2`), as it does a negative channel anywhere; each is
  /// clamped. Not a crash: the file loads, but draws the wrong colors.
  final int outOfRangeColorsFixed;

  /// Drop Shadows whose values were named the way `lottie` looks them up.
  /// After Effects exports the names in its own language (`Schattenfarbe`
  /// in German), and `lottie` draws the shadow only with the English ones;
  /// lottie-web reads the values by position, which they're named by.
  /// Not a crash: the file loads, but draws no shadow.
  final int dropShadowNamesFixed;

  /// Fonts a text layer names but the file doesn't declare in
  /// `fonts.list`, now declared: `lottie` draws nothing for a text layer
  /// whose font it can't find, while lottie-web falls back to the first
  /// font the file declares. Each is declared as a copy of that first font
  /// under the missing name; in a file that declares none, under its own
  /// name, which Flutter draws in its default font unless the app has a
  /// font family of that name. Not a crash: the file loads, but draws
  /// no text.
  final int missingFontsDeclared;

  /// Solid layers whose opacity is between 0 and 100% at some point, each
  /// turned into a shape layer filling the same rectangle in the same
  /// color. `lottie` applies a solid's opacity twice, so one at 50% drew at
  /// 25%, one at 75% at 56%; it fades a shape layer once, as After Effects
  /// and lottie-web fade the solid. The layer keeps its transform, masks,
  /// matte, parent and timing; as a shape layer, `lottie` also draws its
  /// Gaussian Blur or Drop Shadow, which it skipped on a solid. `fix`
  /// converts again the solids its other passes leave at a partial opacity,
  /// such as one whose opacity expression it baked; `bakeColorEffects` and
  /// `fixTrackMattes` convert the solids they fade themselves. Not a crash:
  /// the file loads, but draws the solid too faint.
  final int translucentSolidsConverted;

  bool get changed =>
      audioLayersRemoved > 0 ||
      emptyPrecompsRemoved > 0 ||
      unreferencedAssetsRemoved > 0 ||
      precompLayersWithBadRefRemoved > 0 ||
      textLayersMissingDataRemoved > 0 ||
      assetsMissingIdRemoved > 0 ||
      maskEntriesRemoved > 0 ||
      malformedShapeContentRemoved > 0 ||
      invalidStrokeCapsOrJoinsFixed > 0 ||
      keyframesWithoutEndValueFixed > 0 ||
      shapeContentFieldsPatched > 0 ||
      shapePathsRepaired > 0 ||
      gradientColorCountsFixed > 0 ||
      splitPositionsFixed > 0 ||
      numericStringValuesFixed > 0 ||
      parentCyclesBroken > 0 ||
      precompCycleLayersRemoved > 0 ||
      malformedVersionFixed > 0 ||
      tooSmallMovesSnapped > 0 ||
      zeroRadiusPolygonsFixed > 0 ||
      propertiesWithEmptyKeyframes.isNotEmpty ||
      mistypedValuesFixed > 0 ||
      malformedEntriesRemoved > 0 ||
      keyframesWithoutStartValueFixed > 0 ||
      componentCountsFixed > 0 ||
      keysReordered > 0 ||
      glyphShapesGrouped > 0 ||
      lottieWebLayersRestored > 0 ||
      outOfRangeColorsFixed > 0 ||
      dropShadowNamesFixed > 0 ||
      missingFontsDeclared > 0 ||
      translucentSolidsConverted > 0;
}

/// Removes crashing/dead layers, assets, masks, and shape content from
/// [doc] in place, and prunes assets left unreferenced by that removal.
SanitizeResult sanitizeCrashingLayers(Map<String, dynamic> doc) {
  // First, since everything below reads what they leave: lottie-web's
  // changes are undone before the paths it changed are looked at, then
  // every value `lottie` reads is made one of the type it reads it as —
  // ids included, so a numeric asset id or `refId` is a string from here.
  final lottieWebLayersRestored = restoreLottieWebData(doc);
  final normalized = normalizeDocument(doc);

  // Mutated in place throughout (rather than rebuilt and reassigned):
  // callers may pass a document with a more narrowly-typed nested list than
  // plain `List<dynamic>` (any `jsonDecode` output is fine, but a
  // hand-built Map literal, e.g. in tests, can infer a stricter generic
  // type), and assigning a freshly built `List<...>` back into e.g.
  // `doc['assets']` would then fail Dart's runtime covariant-generic check.
  final assets = (doc['assets'] as List?) ?? [];

  // The precomps a precomp layer can name: `lottie` files an asset with a
  // file name (`p`) as an image, apart from precomps, and reads an id as a
  // string.
  final precompIds = <String>{
    for (final a in assets)
      if (a is Map && a['id'] is String && !a.containsKey('p'))
        a['id'] as String,
  };
  final slotIds = _slotIds(doc);

  final malformedVersionFixed = _fixVersion(doc) ? 1 : 0;

  var audioRemoved = 0;
  var precompBadRefRemoved = 0;
  var textMissingDataRemoved = 0;
  void stripCrashingLayers(List<dynamic> layers) {
    layers.removeWhere((l) {
      if (l is! Map) return false;
      if (l['ty'] == audioLayerType) {
        audioRemoved++;
        return true;
      }
      if (l['ty'] == _precompLayerType) {
        final refId = l['refId'];
        if (refId is! String || !precompIds.contains(refId)) {
          precompBadRefRemoved++;
          return true;
        }
      }
      if (l['ty'] == _textLayerType && !_hasTextDocument(l['t'], slotIds)) {
        textMissingDataRemoved++;
        return true;
      }
      return false;
    });
  }

  _forEachLayerList(doc, assets, stripCrashingLayers);

  var assetsMissingIdRemoved = 0;
  assets.removeWhere((a) {
    if (a is! Map || (a['id'] is! String && a['id'] is! num)) {
      assetsMissingIdRemoved++;
      return true;
    }
    return false;
  });

  // Before pruning, so a precomp only reachable through the layer that
  // closed a loop goes with it.
  final precompCycleLayersRemoved = _removePrecompCycles(
    _layersOf(doc),
    assets,
  );

  // Only remove an asset once no layer refId's it anymore — even if it's
  // empty: a preComp layer may intentionally point to an empty precomp (an
  // AE-exported placeholder). Wrongly removing a still-referenced asset
  // leaves a dangling `refId`, causing `composition.getPrecomps(refId)!` to
  // crash while building the render tree — later, and quite different from
  // the audio layer's null-check error, so it doesn't surface at parse
  // time but only when actually rendering.
  final reachable = _reachableAssetIds(_layersOf(doc), assets);
  var emptyPrecompsRemoved = 0;
  var unreferencedRemoved = 0;
  assets.removeWhere((a) {
    if (a is! Map || a['id'] is! String || reachable.contains(a['id'])) {
      return false;
    }
    if (a['layers'] is List && (a['layers'] as List).isEmpty) {
      emptyPrecompsRemoved++;
    } else {
      unreferencedRemoved++;
    }
    return true;
  });

  // First of the per-property passes: every later one expects numbers where
  // `lottie` does. The values `lottie` reads were normalized already; this
  // also covers those only this package reads (an effect's values, which
  // expressions read).
  var numericStringValuesFixed = normalized.numericStringValuesFixed;
  _forEachLayerList(doc, assets, (layers) {
    for (final l in layers) {
      numericStringValuesFixed += _coerceNumericStrings(l);
    }
  });

  var maskEntriesRemoved = 0;
  var shapePathsRepaired = 0;
  _forEachLayerList(doc, assets, (layers) {
    for (final l in layers) {
      if (l is Map && l['masksProperties'] is List) {
        final masks = l['masksProperties'] as List;
        masks.removeWhere((m) {
          if (m is! Map ||
              m['mode'] == null ||
              m['pt'] == null ||
              m['o'] == null) {
            maskEntriesRemoved++;
            return true;
          }
          switch (_repairPathProperty(m['pt'], slotIds)) {
            case _Repair.unusable:
              maskEntriesRemoved++;
              return true;
            case _Repair.repaired:
              shapePathsRepaired++;
            case _Repair.untouched:
              break;
          }
          return false;
        });
      }
    }
  });

  var malformedShapeContentRemoved = 0;
  var invalidStrokeCapsOrJoinsFixed = 0;
  var shapeContentFieldsPatched = 0;
  var gradientColorCountsFixed = 0;
  var splitPositionsFixed = 0;

  /// Fixes a transform's separated-dimensions position in place; a
  /// transform without a position is valid, so an unusable one just goes.
  void fixTransformPosition(dynamic transform) {
    if (transform is Map &&
        _fixSplitPosition(transform, 'p', slotIds, optional: true) ==
            _Repair.repaired) {
      splitPositionsFixed++;
    }
  }

  void pruneShapeContent(List<dynamic> items) {
    items.removeWhere((item) {
      // `lottie` reads each entry as an object and its `ty` as a string
      // (a number is coerced); anything else leaves its JSON reader stuck
      // mid-object, failing the whole file.
      if (item is! Map || (item['ty'] is! String && item['ty'] is! num)) {
        malformedShapeContentRemoved++;
        return true;
      }
      // Groups are the only nesting shape in the schema; recurse into
      // their own items before deciding anything about the group itself.
      if (item['ty'] == 'gr' && item['it'] is List) {
        pruneShapeContent(item['it'] as List);
      }
      if (!_hasRequiredShapeContentFields(item)) {
        malformedShapeContentRemoved++;
        return true;
      }
      // The repairs below that can find an item beyond repair run before
      // anything is patched, so a removed item counts once, as removed.
      // An item has at most one of them: a position, a path or a gradient.
      final repair = switch (item['ty']) {
        'rc' ||
        'el' ||
        'sr' => _fixSplitPosition(item, 'p', slotIds, optional: false),
        'sh' => _repairPathProperty(item['ks'], slotIds),
        'gf' || 'gs' => _fixGradientColorCount(item),
        _ => _Repair.untouched,
      };
      if (repair == _Repair.unusable) {
        malformedShapeContentRemoved++;
        return true;
      }
      if (repair == _Repair.repaired) {
        switch (item['ty']) {
          case 'sh':
            shapePathsRepaired++;
          case 'gf' || 'gs':
            gradientColorCountsFixed++;
          default:
            splitPositionsFixed++;
        }
      }
      shapeContentFieldsPatched += _patchShapeContentDefaults(item);
      if (item['ty'] == 'tr') fixTransformPosition(item);
      if (item['ty'] == 'rp') fixTransformPosition(item['tr']);
      if (_clearInvalidCapOrJoin(item)) {
        invalidStrokeCapsOrJoinsFixed++;
      }
      return false;
    });
  }

  _forEachLayerList(doc, assets, (layers) {
    for (final l in layers) {
      if (l is! Map) continue;
      fixTransformPosition(l['ks']);
      if (l['shapes'] is List) {
        pruneShapeContent(l['shapes'] as List);
      }
    }
  });
  // A glyph's shapes are parsed like a shape layer's.
  for (final char in (doc['chars'] as List?) ?? const []) {
    if (char is! Map || char['data'] is! Map) continue;
    final shapes = (char['data'] as Map)['shapes'];
    if (shapes is List) pruneShapeContent(shapes);
  }

  var parentCyclesBroken = 0;
  _forEachLayerList(doc, assets, (layers) {
    parentCyclesBroken += _breakParentCycles(layers);
  });

  var keyframesWithoutEndValueFixed = 0;
  _forEachLayerList(doc, assets, (layers) {
    for (final l in layers) {
      if (l is Map) {
        keyframesWithoutEndValueFixed += _holdKeyframesWithoutEndValue(l);
      }
    }
  });

  final (tooSmallMovesSnapped, zeroRadiusPolygonsFixed) =
      _repairDegeneratePaths(doc, afterBaking: false);

  final missingTransform = <String>[];
  void scanMissingTransform(List<dynamic> layers, String where) {
    for (final l in layers) {
      if (l is Map && !l.containsKey('ks')) {
        missingTransform.add('$where: ty=${l['ty']} nm=${l['nm']}');
      }
    }
  }

  scanMissingTransform(_layersOf(doc), 'root');
  for (final asset in assets) {
    if (asset is Map && asset['layers'] is List) {
      scanMissingTransform(asset['layers'] as List, 'asset ${asset['id']}');
    }
  }

  final missingFontsDeclared = _declareMissingFonts(doc, assets);
  final translucentSolidsConverted = _convertTranslucentSolids(doc, assets);

  final start = doc['ip'] is num ? doc['ip'] as num : 0;
  final compositionSettingsProblems = <String>[
    if (doc['fr'] is! num || (doc['fr'] as num) <= 0)
      'fr: frame rate is ${doc['fr'] ?? 'missing'}, must be above 0',
    if (doc['op'] is! num || (doc['op'] as num) <= start)
      'op: end frame is ${doc['op'] ?? 'missing'}, must be after the start '
          'frame ip ($start)',
    for (final key in const ['w', 'h'])
      if (doc[key] is! num || (doc[key] as num).toInt() < 1)
        '$key: ${key == 'w' ? 'width' : 'height'} is '
            '${doc[key] ?? 'missing'}, must be at least 1',
  ];

  return SanitizeResult(
    audioLayersRemoved: audioRemoved,
    emptyPrecompsRemoved: emptyPrecompsRemoved,
    unreferencedAssetsRemoved: unreferencedRemoved,
    layersMissingTransform: missingTransform,
    precompLayersWithBadRefRemoved: precompBadRefRemoved,
    textLayersMissingDataRemoved: textMissingDataRemoved,
    assetsMissingIdRemoved: assetsMissingIdRemoved,
    maskEntriesRemoved: maskEntriesRemoved,
    malformedShapeContentRemoved: malformedShapeContentRemoved,
    invalidStrokeCapsOrJoinsFixed: invalidStrokeCapsOrJoinsFixed,
    keyframesWithoutEndValueFixed: keyframesWithoutEndValueFixed,
    propertiesWithEmptyKeyframes: normalized.propertiesWithEmptyKeyframes,
    shapeContentFieldsPatched: shapeContentFieldsPatched,
    shapePathsRepaired: shapePathsRepaired,
    gradientColorCountsFixed: gradientColorCountsFixed,
    splitPositionsFixed: splitPositionsFixed,
    numericStringValuesFixed: numericStringValuesFixed,
    parentCyclesBroken: parentCyclesBroken,
    precompCycleLayersRemoved: precompCycleLayersRemoved,
    malformedVersionFixed: malformedVersionFixed,
    compositionSettingsProblems: compositionSettingsProblems,
    tooSmallMovesSnapped: tooSmallMovesSnapped,
    zeroRadiusPolygonsFixed: zeroRadiusPolygonsFixed,
    mistypedValuesFixed: normalized.mistypedValuesFixed,
    malformedEntriesRemoved: normalized.malformedEntriesRemoved,
    keyframesWithoutStartValueFixed: normalized.keyframesWithoutStartValueFixed,
    componentCountsFixed: normalized.componentCountsFixed,
    keysReordered: normalized.keysReordered,
    glyphShapesGrouped: normalized.glyphShapesGrouped,
    lottieWebLayersRestored: lottieWebLayersRestored,
    outOfRangeColorsFixed: normalized.outOfRangeColorsFixed,
    dropShadowNamesFixed: normalized.dropShadowNamesFixed,
    missingFontsDeclared: missingFontsDeclared,
    translucentSolidsConverted: translucentSolidsConverted,
  );
}

/// Runs the repairs counted in [SanitizeResult.tooSmallMovesSnapped],
/// [SanitizeResult.zeroRadiusPolygonsFixed] and
/// [SanitizeResult.translucentSolidsConverted] on [doc] again — after
/// `fix`'s other passes, whose baked keyframes can turn out just as
/// degenerate, and which can leave a solid at a partial opacity — and
/// returns [result] with what they changed added. Used by `fix`.
SanitizeResult repairAfterFixes(
  SanitizeResult result,
  Map<String, dynamic> doc,
) {
  final (snapped, polygons) = _repairDegeneratePaths(doc, afterBaking: true);
  final assets = doc['assets'];
  final solids = _convertTranslucentSolids(
    doc,
    assets is List ? assets : const [],
  );
  if (snapped == 0 && polygons == 0 && solids == 0) return result;
  return SanitizeResult(
    audioLayersRemoved: result.audioLayersRemoved,
    emptyPrecompsRemoved: result.emptyPrecompsRemoved,
    unreferencedAssetsRemoved: result.unreferencedAssetsRemoved,
    layersMissingTransform: result.layersMissingTransform,
    precompLayersWithBadRefRemoved: result.precompLayersWithBadRefRemoved,
    textLayersMissingDataRemoved: result.textLayersMissingDataRemoved,
    assetsMissingIdRemoved: result.assetsMissingIdRemoved,
    maskEntriesRemoved: result.maskEntriesRemoved,
    malformedShapeContentRemoved: result.malformedShapeContentRemoved,
    invalidStrokeCapsOrJoinsFixed: result.invalidStrokeCapsOrJoinsFixed,
    keyframesWithoutEndValueFixed: result.keyframesWithoutEndValueFixed,
    propertiesWithEmptyKeyframes: result.propertiesWithEmptyKeyframes,
    shapeContentFieldsPatched: result.shapeContentFieldsPatched,
    shapePathsRepaired: result.shapePathsRepaired,
    gradientColorCountsFixed: result.gradientColorCountsFixed,
    splitPositionsFixed: result.splitPositionsFixed,
    numericStringValuesFixed: result.numericStringValuesFixed,
    parentCyclesBroken: result.parentCyclesBroken,
    precompCycleLayersRemoved: result.precompCycleLayersRemoved,
    malformedVersionFixed: result.malformedVersionFixed,
    compositionSettingsProblems: result.compositionSettingsProblems,
    tooSmallMovesSnapped: result.tooSmallMovesSnapped + snapped,
    zeroRadiusPolygonsFixed: result.zeroRadiusPolygonsFixed + polygons,
    mistypedValuesFixed: result.mistypedValuesFixed,
    malformedEntriesRemoved: result.malformedEntriesRemoved,
    keyframesWithoutStartValueFixed: result.keyframesWithoutStartValueFixed,
    componentCountsFixed: result.componentCountsFixed,
    keysReordered: result.keysReordered,
    glyphShapesGrouped: result.glyphShapesGrouped,
    lottieWebLayersRestored: result.lottieWebLayersRestored,
    outOfRangeColorsFixed: result.outOfRangeColorsFixed,
    dropShadowNamesFixed: result.dropShadowNamesFixed,
    missingFontsDeclared: result.missingFontsDeclared,
    translucentSolidsConverted: result.translucentSolidsConverted + solids,
  );
}

/// Turns every solid layer `lottie` draws too faint into a shape layer
/// that draws it right; see [SanitizeResult.translucentSolidsConverted].
/// Returns how many.
int _convertTranslucentSolids(Map<String, dynamic> doc, List<dynamic> assets) {
  var converted = 0;
  _forEachLayerList(doc, assets, (layers) {
    for (final layer in layers) {
      if (layer is Map &&
          isTranslucentSolid(layer) &&
          solidAsShapeLayer(layer)) {
        converted++;
      }
    }
  });
  return converted;
}

/// Repairs the keyframes that leave `lottie` measuring an empty path while
/// drawing: moves too small to measure, and rounded polygons with a zero
/// radius. Returns how many of each were repaired. [afterBaking] tells
/// whether an expression still on a property is one `lottie` will ignore
/// rather than one baking may yet turn into keyframes.
(int, int) _repairDegeneratePaths(
  Map<String, dynamic> doc, {
  required bool afterBaking,
}) {
  var moves = 0;
  var polygons = 0;

  /// A transform: a layer's `ks`, a group's `tr` or a Repeater's `tr`.
  void transform(dynamic ks) {
    if (ks is! Map) return;
    moves += _snapTooSmallMoves(ks['a']) + _snapTooSmallMoves(ks['p']);
  }

  void shapes(List<dynamic> items) {
    for (final item in items) {
      if (item is! Map) continue;
      switch (item['ty']) {
        case 'gr' when item['it'] is List:
          shapes(item['it'] as List);
        case 'tr':
          transform(item);
        case 'rp':
          transform(item['tr']);
        case 'rc' || 'el':
          moves += _snapTooSmallMoves(item['p']);
        case 'sr':
          moves += _snapTooSmallMoves(item['p']);
          if (_fixZeroRadiusPolygon(item, afterBaking: afterBaking)) {
            polygons++;
          }
      }
    }
  }

  _forEachLayerList(doc, (doc['assets'] as List?) ?? const [], (layers) {
    for (final layer in layers) {
      if (layer is! Map) continue;
      transform(layer['ks']);
      if (layer['shapes'] is List) shapes(layer['shapes'] as List);
    }
  });
  return (moves, polygons);
}

/// Float32 rounding, the precision Flutter's paths have.
final Float32List _float32 = Float32List(1);
double _toFloat32(num value) {
  _float32[0] = value.toDouble();
  return _float32[0];
}

/// [value] as an `[x, y, ...]` point, or null.
List<num>? _point(dynamic value) =>
    value is List && value.length >= 2 && value[0] is num && value[1] is num
    ? [value[0] as num, value[1] as num]
    : null;

/// Snaps every segment of the spatial property [prop] (a position or anchor
/// point) whose two ends differ, but by less than float32 precision, so the
/// end becomes exactly the start. Returns how many segments changed. See
/// [SanitizeResult.tooSmallMovesSnapped].
int _snapTooSmallMoves(dynamic prop) {
  // A position with separated dimensions animates each axis on its own and
  // never builds a path.
  if (prop is! Map || prop['s'] == true) return 0;
  final k = prop['k'];
  if (k is! List || k.length < 2) return 0;
  var snapped = 0;
  for (var i = 0; i < k.length - 1; i++) {
    final keyframe = k[i];
    final next = k[i + 1];
    if (keyframe is! Map || next is! Map || keyframe['h'] == 1) continue;
    // `lottie` ends a segment on its own `e` when it has one (Bodymovin's
    // legacy shape), otherwise on the next keyframe's `s`.
    final (owner, key) = keyframe['e'] != null ? (keyframe, 'e') : (next, 's');
    final from = _point(keyframe['s']);
    final to = _point(owner[key]);
    if (from == null || to == null) continue;
    // Equal ends make no path at all, so nothing to measure.
    if (from[0] == to[0] && from[1] == to[1]) continue;
    bool same(num a, num b) => _toFloat32(a) == _toFloat32(b);
    if (!same(from[0], to[0]) || !same(from[1], to[1])) continue;
    // `lottie` bends the path through the spatial handles when it has both
    // and either has a length; handles big enough to show keep it
    // measurable.
    final outHandle = _point(keyframe['to']);
    final inHandle = _point(keyframe['ti']);
    if (outHandle != null &&
        inHandle != null &&
        (!same(from[0] + outHandle[0], from[0]) ||
            !same(from[1] + outHandle[1], from[1]) ||
            !same(to[0] + inHandle[0], to[0]) ||
            !same(to[1] + inHandle[1], to[1]))) {
      continue;
    }
    owner[key] = [from[0], from[1], ...(owner[key] as List).skip(2)];
    snapped++;
  }
  return snapped;
}

/// Radius given to a rounded polygon at a keyframe where it's 0: far too
/// small to see, big enough for float32 to keep its corners apart.
const double _tinyPolygonRadius = 1e-4;

/// Makes a rounded polygon whose outer radius is exactly 0 — always, or at
/// a keyframe — drawable. Returns whether it changed. See
/// [SanitizeResult.zeroRadiusPolygonsFixed].
bool _fixZeroRadiusPolygon(Map item, {required bool afterBaking}) {
  if (item['sy'] != 2 || _isAlwaysZero(item['os'])) return false;
  final radius = item['or'];
  if (radius is! Map) return false;
  // An expression may still animate the radius: it's looked at again once
  // baked (see repairDegeneratePathsAgain).
  if (!afterBaking && radius['x'] is String) return false;
  final k = radius['k'];
  if (_isZero(k)) {
    // Always a point, so it shows nothing either way: without rounding,
    // `lottie` stops measuring it.
    item['os'] = <String, dynamic>{'a': 0, 'k': 0};
    return true;
  }
  if (k is! List) return false;
  var changed = false;
  for (final keyframe in k) {
    if (keyframe is! Map) continue;
    for (final key in const ['s', 'e']) {
      final value = keyframe[key];
      if (value is List && value.isNotEmpty && value.first == 0) {
        keyframe[key] = [_tinyPolygonRadius, ...value.skip(1)];
        changed = true;
      } else if (value == 0) {
        keyframe[key] = _tinyPolygonRadius;
        changed = true;
      }
    }
  }
  return changed;
}

/// Whether [k] is a static 0: `0` or `[0]`.
bool _isZero(dynamic k) =>
    k == 0 || (k is List && k.length == 1 && k.first == 0);

/// Whether the animatable value [prop] is 0 throughout (or missing).
bool _isAlwaysZero(dynamic prop) {
  if (prop is! Map) return true;
  final k = prop['k'];
  if (_isZero(k)) return true;
  if (k is! List || k.isEmpty || k.first is! Map) return false;
  return k.every(
    (keyframe) =>
        keyframe is Map &&
        [keyframe['s'], keyframe['e']].every((v) => v == null || _isZero(v)),
  );
}

/// Declares in `fonts.list` each font a text layer's document names (`f`)
/// that the file doesn't; see [SanitizeResult.missingFontsDeclared].
/// Returns how many it declared.
int _declareMissingFonts(Map<String, dynamic> doc, List<dynamic> assets) {
  final named = <String>{};
  void document(dynamic value) {
    if (value is Map && value['f'] is String) named.add(value['f'] as String);
  }

  _forEachLayerList(doc, assets, (layers) {
    for (final layer in layers) {
      if (layer is! Map || layer['ty'] != 5) continue;
      final text = layer['t'];
      final property = text is Map ? text['d'] : null;
      final value = property is Map ? property['k'] : null;
      if (value is List) {
        for (final keyframe in value) {
          if (keyframe is Map) document(keyframe['s']);
        }
      } else {
        document(value);
      }
    }
  });
  if (named.isEmpty) return 0;

  final Map<dynamic, dynamic> fonts;
  if (doc['fonts'] case final Map existing) {
    fonts = existing;
  } else {
    doc['fonts'] = fonts = <String, dynamic>{};
  }
  final List<dynamic> list;
  if (fonts['list'] case final List existing) {
    list = existing;
  } else {
    fonts['list'] = list = <dynamic>[];
  }
  final declared = {
    for (final font in list)
      if (font is Map) font['fName'],
  };
  final first = list.whereType<Map>().firstOrNull;
  var added = 0;
  for (final name in named) {
    if (declared.contains(name)) continue;
    list.add(
      first != null
          ? <String, dynamic>{..._copyJson(first) as Map, 'fName': name}
          : <String, dynamic>{
              'fName': name,
              'fFamily': name,
              'fStyle': 'Regular',
              'ascent': 75,
            },
    );
    added++;
  }
  return added;
}

/// A deep copy of a JSON value.
dynamic _copyJson(dynamic value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries) '${entry.key}': _copyJson(entry.value),
    };
  }
  if (value is List) return [for (final e in value) _copyJson(e)];
  return value;
}

List<dynamic> _layersOf(Map<String, dynamic> doc) =>
    (doc['layers'] as List?) ?? [];

/// Runs [action] once for the root `layers` array and once for every
/// precomp asset's own `layers` array — the same "root plus every precomp"
/// scope every per-layer pass in this file needs.
void _forEachLayerList(
  Map<String, dynamic> doc,
  List<dynamic> assets,
  void Function(List<dynamic> layers) action,
) {
  action(_layersOf(doc));
  for (final asset in assets) {
    if (asset is Map && asset['layers'] is List) {
      action(asset['layers'] as List);
    }
  }
}

Set<String> _collectRefIds(List<dynamic> layers) {
  final ids = <String>{};
  for (final l in layers) {
    if (l is Map && l['refId'] is String) ids.add(l['refId'] as String);
  }
  return ids;
}

/// Asset ids reachable by following `refId` from the root layers, then
/// transitively through the layers of every reachable precomp asset.
Set<String> _reachableAssetIds(List<dynamic> rootLayers, List<dynamic> assets) {
  final assetsById = <String, dynamic>{
    for (final a in assets)
      if (a is Map && a['id'] is String) a['id'] as String: a,
  };
  final reachable = <String>{};
  final queue = [..._collectRefIds(rootLayers)];
  while (queue.isNotEmpty) {
    final id = queue.removeLast();
    if (!reachable.add(id)) continue;
    final asset = assetsById[id];
    if (asset is Map && asset['layers'] is List) {
      queue.addAll(_collectRefIds(asset['layers'] as List));
    }
  }
  return reachable;
}

/// Whether a shape-content item has every field its own `ty` requires to
/// parse without crashing, other than those [_patchShapeContentDefaults]
/// fills in. Each is one `lottie`'s parser for that type reads with a
/// non-null assertion or into a `late` local; a key set to `null` fails the
/// same way as a missing one. Every other content type (including `gr`,
/// whose own nested items are checked separately, and `tr`, all of whose
/// fields are optional) is left alone.
bool _hasRequiredShapeContentFields(Map item) {
  bool has(String key) => item[key] != null;
  switch (item['ty']) {
    case 'gf':
      return _hasGradientColorField(item) && has('s') && has('e');
    case 'gs':
      return _hasGradientColorField(item) && has('s') && has('e') && has('w');
    case 'st':
      return has('c') && has('w');
    case 'fl':
      return has('c');
    case 'rc' || 'el':
      return has('p') && has('s');
    case 'sr':
      // Only a star (`sy` 1) draws an inner radius; a polygon never reads it.
      return has('pt') &&
          has('p') &&
          has('or') &&
          (item['sy'] != 1 || has('ir'));
    case 'sh':
      return has('ks');
    case 'rd':
      return has('r');
    case 'tm':
      return has('s') && has('e');
    case 'rp':
      return has('c') && item['tr'] is Map;
    case 'mm':
      return has('mm');
    default:
      return true;
  }
}

/// Fills in the shape-content fields `lottie` requires but that have a
/// neutral After Effects default, and clears an out-of-range Trim Paths
/// mode. Returns how many fields changed. See
/// [SanitizeResult.shapeContentFieldsPatched].
int _patchShapeContentDefaults(Map item) {
  var patched = 0;
  void fill(Map target, String key, num value) {
    if (target[key] == null) {
      target[key] = <String, dynamic>{'a': 0, 'k': value};
      patched++;
    }
  }

  switch (item['ty']) {
    case 'rc':
      fill(item, 'r', 0);
    case 'sr':
      fill(item, 'r', 0);
      fill(item, 'os', 0);
      if (item['sy'] == 1) fill(item, 'is', 0);
    case 'tm':
      fill(item, 'o', 0);
      // `lottie` knows modes 1 (simultaneously) and 2 (individually) and
      // throws on any other; with no `m` it uses the first.
      final m = item['m'];
      if ((m is num && m != 1 && m != 2) ||
          (m == null && item.containsKey('m'))) {
        item.remove('m');
        patched++;
      }
    case 'rp':
      fill(item, 'o', 0);
      // The Repeater's own transform is the only one whose start/end
      // opacity `lottie` reads unconditionally.
      final tr = item['tr'];
      if (tr is Map) {
        fill(tr, 'so', 100);
        fill(tr, 'eo', 100);
      }
  }
  return patched;
}

/// Whether a `gf`/`gs` item's gradient-color container (`g`) is present
/// with its own `k` — the two-level shape `lottie`'s gradient-color parser
/// needs to ever assign a non-null value.
bool _hasGradientColorField(Map item) {
  final g = item['g'];
  return g is Map && g['k'] != null;
}

/// The outcome of a repair that may find its target beyond repair.
enum _Repair { untouched, repaired, unusable }

/// Ids of the root `slots` `lottie` can read: a property carrying one of
/// them as `sid` takes its value from the slot instead of its own `k`.
Set<String> _slotIds(Map<String, dynamic> doc) {
  final slots = doc['slots'];
  if (slots is! Map) return const {};
  return {
    for (final entry in slots.entries)
      if (entry.key is String &&
          entry.value is Map &&
          (entry.value as Map)['p'] is Map)
        entry.key as String,
  };
}

/// Whether [property] takes its value from a slot `lottie` can resolve.
bool _resolvesSlot(Map property, Set<String> slotIds) {
  final sid = property['sid'];
  return sid is String && slotIds.contains(sid);
}

/// Whether a text layer's `t` holds document data `lottie` can build the
/// layer from: a `d` object with at least one keyframe, or a slot for it.
bool _hasTextDocument(dynamic t, Set<String> slotIds) {
  if (t is! Map) return false;
  final d = t['d'];
  if (d is! Map) return false;
  if (_resolvesSlot(d, slotIds)) return true;
  final k = d['k'];
  return k != null && !(k is List && k.isEmpty);
}

/// Makes the root's Bodymovin version (`v`) something `lottie` can parse —
/// at least three dot-separated integers — padding a shorter one with `0`
/// or removing one that isn't a dotted version at all (without `v`, `lottie`
/// skips its version check). Returns whether `v` changed.
bool _fixVersion(Map<String, dynamic> doc) {
  if (!doc.containsKey('v')) return false;
  final v = doc['v'];
  // `lottie` reads `v` as a string; its JSON reader turns a number into one.
  final text = v is String ? v : (v is num ? '$v' : null);
  if (text != null) {
    final parts = text.split('.');
    final numbers = parts.map(int.tryParse).toList();
    if (parts.length >= 3 && numbers.take(3).every((n) => n != null)) {
      return false;
    }
    if (numbers.every((n) => n != null)) {
      doc['v'] = [
        ...parts,
        for (var i = parts.length; i < 3; i++) '0',
      ].join('.');
      return true;
    }
  }
  doc.remove('v');
  return true;
}

/// Fixes the position at `owner[key]` when it's split into separate `x`/`y`
/// dimensions but one of them is missing (or isn't an object): the missing
/// axis becomes a static `0`. A position with neither a combined value
/// (`k`), nor any axis, nor a slot is removed when [optional] (a transform's
/// position), or reported [_Repair.unusable] otherwise (a shape's, which
/// `lottie` requires). A position that's absent or not an object is left
/// to the required-field checks. See [SanitizeResult.splitPositionsFixed].
_Repair _fixSplitPosition(
  Map owner,
  String key,
  Set<String> slotIds, {
  required bool optional,
}) {
  final position = owner[key];
  if (position is! Map ||
      position.containsKey('k') ||
      _resolvesSlot(position, slotIds)) {
    return _Repair.untouched;
  }
  if (position.containsKey('x') || position.containsKey('y')) {
    var repaired = false;
    for (final axis in const ['x', 'y']) {
      if (position[axis] is! Map) {
        position[axis] = <String, dynamic>{'a': 0, 'k': 0};
        repaired = true;
      }
    }
    return repaired ? _Repair.repaired : _Repair.untouched;
  }
  if (!optional) return _Repair.unusable;
  owner.remove(key);
  return _Repair.repaired;
}

/// Repairs every shape path in a path property (a path item's `ks` or a
/// mask's `pt`) — static, wrapped in a one-element list, or in any
/// keyframe's `s`/`e` — by padding its tangent lists to the length of its
/// vertex list. [_Repair.unusable] when one has no vertex list at all.
/// See [SanitizeResult.shapePathsRepaired].
_Repair _repairPathProperty(dynamic property, Set<String> slotIds) {
  if (property is! Map || _resolvesSlot(property, slotIds)) {
    return _Repair.untouched;
  }
  var result = _Repair.untouched;
  void repair(dynamic data) {
    if (data is! Map) return;
    final r = _repairPathData(data);
    if (r == _Repair.unusable) {
      result = _Repair.unusable;
    } else if (r == _Repair.repaired && result == _Repair.untouched) {
      result = _Repair.repaired;
    }
  }

  final k = property['k'];
  if (k is Map) {
    repair(k);
  } else if (k is List) {
    for (final entry in k) {
      if (entry is Map && entry.containsKey('t')) {
        // A keyframe: its values are wrapped in a one-element list.
        for (final value in [entry['s'], entry['e']]) {
          if (value is List) {
            value.forEach(repair);
          } else {
            repair(value);
          }
        }
      } else {
        repair(entry);
      }
    }
  }
  return result;
}

/// Pads one path's `i`/`o` tangent lists with `[0, 0]` up to the length of
/// its `v` vertex list, and makes a tangent that isn't a point `[0, 0]`.
/// [_Repair.unusable] when `v` isn't a list of points.
_Repair _repairPathData(Map data) {
  final vertices = data['v'];
  if (vertices is! List || vertices.any((v) => _point(v) == null)) {
    return _Repair.unusable;
  }
  var repaired = false;
  for (final key in const ['i', 'o']) {
    final tangents = data[key];
    if (tangents is List &&
        tangents.length >= vertices.length &&
        tangents.every((t) => _point(t) != null)) {
      continue;
    }
    data[key] = [
      if (tangents is List)
        for (final tangent in tangents)
          _point(tangent) != null ? tangent : <num>[0, 0],
      for (
        var i = tangents is List ? tangents.length : 0;
        i < vertices.length;
        i++
      )
        <num>[0, 0],
    ];
    repaired = true;
  }
  return repaired ? _Repair.repaired : _Repair.untouched;
}

/// Lowers a `gf`/`gs` item's color-stop count (`g.p`) to what its shortest
/// color list holds, when it asks for more — or for none. Each stop takes
/// four numbers (position, red, green, blue) at the start of the list; the
/// opacity stops after them take two each (position, opacity), so a list
/// ending in half of one loses that number. [_Repair.unusable] when a list
/// can't hold even one stop. See [SanitizeResult.gradientColorCountsFixed].
_Repair _fixGradientColorCount(Map item) {
  final g = item['g'] as Map;
  final property = g['k'];
  if (property is! Map) return _Repair.untouched;
  final k = property['k'];
  if (k is! List) return _Repair.untouched;
  // Each color list, with how to put a shortened one in its place.
  final lists = <(List<dynamic>, void Function(List<dynamic>))>[
    if (k.isNotEmpty && k.every((e) => e is num))
      (k, (list) => property['k'] = list)
    else
      for (final keyframe in k)
        if (keyframe is Map)
          for (final key in const ['s', 'e'])
            if (keyframe[key] is List)
              (keyframe[key] as List, (list) => keyframe[key] = list),
  ];
  if (lists.isEmpty) return _Repair.untouched;
  final maxStops = lists.map((entry) => entry.$1.length).reduce(min) ~/ 4;
  if (maxStops < 1) return _Repair.unusable;
  var repaired = false;
  final p = g['p'];
  // No `p` (or -1): `lottie` counts the stops from each list itself.
  if (p is num && p != -1 && (p < 1 || p > maxStops)) {
    g['p'] = maxStops;
    repaired = true;
  }
  final stops = g['p'];
  for (final (list, replace) in lists) {
    final colorStops = stops is num && stops != -1
        ? stops.toInt()
        : list.length ~/ 4;
    if ((list.length - colorStops * 4).isOdd) {
      replace(list.sublist(0, list.length - 1));
      repaired = true;
    }
  }
  return repaired ? _Repair.repaired : _Repair.untouched;
}

/// Turns numbers written as strings back into numbers in every animatable
/// value under [node]: a `k` that is one, a `k` list of them, or such a
/// keyframe `s`/`e`. Returns how many properties changed. See
/// [SanitizeResult.numericStringValuesFixed].
int _coerceNumericStrings(dynamic node) {
  var fixed = 0;
  if (node is Map) {
    if (node.containsKey('k') && _coerceAnimatableValue(node)) fixed++;
    for (final value in node.values) {
      fixed += _coerceNumericStrings(value);
    }
  } else if (node is List) {
    for (final value in node) {
      fixed += _coerceNumericStrings(value);
    }
  }
  return fixed;
}

bool _coerceAnimatableValue(Map property) {
  final k = property['k'];
  if (k is String) {
    final number = _parseNumber(k);
    if (number == null) return false;
    property['k'] = number;
    return true;
  }
  if (k is! List) return false;
  final numbers = _coerceNumberList(k);
  if (numbers != null) {
    property['k'] = numbers;
    return true;
  }
  var changed = false;
  for (final keyframe in k) {
    if (keyframe is! Map || !keyframe.containsKey('t')) continue;
    for (final key in const ['s', 'e']) {
      final value = keyframe[key];
      final numbers = value is List ? _coerceNumberList(value) : null;
      if (numbers != null) {
        keyframe[key] = numbers;
        changed = true;
      }
    }
  }
  return changed;
}

/// [list] as numbers when it's all numbers, some written as strings;
/// otherwise `null`. A new list, since [list] may only hold strings.
List<dynamic>? _coerceNumberList(List list) {
  if (!list.any((e) => e is String)) return null;
  if (!list.every(
    (e) => e is num || (e is String && _parseNumber(e) != null),
  )) {
    return null;
  }
  return [for (final e in list) e is String ? _parseNumber(e) : e];
}

/// A finite number spelled by [text], or `null` (JSON has no NaN/Infinity).
num? _parseNumber(String text) {
  final number = num.tryParse(text.trim());
  return number != null && number.isFinite ? number : null;
}

/// Removes every precomp layer that leads back into a precomp containing
/// it, so following `refId`s from the root always ends. Only precomps
/// reachable from the root are walked: `lottie` builds nothing else, and
/// the asset pruning that follows drops the rest. Returns how many layers
/// were removed. See [SanitizeResult.precompCycleLayersRemoved].
int _removePrecompCycles(List<dynamic> rootLayers, List<dynamic> assets) {
  final layersById = <String, List<dynamic>>{
    for (final a in assets)
      if (a is Map && a['id'] is String && a['layers'] is List)
        a['id'] as String: a['layers'] as List,
  };
  var removed = 0;
  final inProgress = <String>{};
  final done = <String>{};

  void visit(List<dynamic> layers) {
    layers.removeWhere((l) {
      if (l is! Map || l['ty'] != _precompLayerType) return false;
      final refId = l['refId'];
      if (refId is! String) return false;
      if (inProgress.contains(refId)) {
        removed++;
        return true;
      }
      final child = layersById[refId];
      if (child != null && !done.contains(refId)) {
        inProgress.add(refId);
        visit(child);
        inProgress.remove(refId);
        done.add(refId);
      }
      return false;
    });
  }

  visit(rootLayers);
  return removed;
}

/// Removes the `parent` link that closes each loop in one layer list's
/// parent chains. Mirrors how `lottie` links parents: walking the list
/// backward, it files every layer it builds (types 0-5) under its `ind`
/// (`0` when missing), so on a duplicate `ind` the first layer wins, then
/// looks each `parent` (`-1` when missing) up there. Returns how many links
/// were removed. See [SanitizeResult.parentCyclesBroken].
int _breakParentCycles(List<dynamic> layers) {
  int intOr(dynamic value, int fallback) =>
      value is num ? value.toInt() : fallback;

  final byInd = <int, Map>{};
  for (var i = layers.length - 1; i >= 0; i--) {
    final l = layers[i];
    if (l is! Map) continue;
    final ty = l['ty'];
    if (ty is! num || ty < 0 || ty > _textLayerType) continue;
    byInd[intOr(l['ind'], 0)] = l;
  }

  var broken = 0;
  final acyclic = Set<Map>.identity();
  // In list order, so of a loop's links the one met last goes.
  for (final start in layers) {
    if (start is! Map || !identical(byInd[intOr(start['ind'], 0)], start)) {
      continue;
    }
    final chain = <Map>[];
    Map? current = start;
    while (current != null && !acyclic.contains(current)) {
      if (chain.any((m) => identical(m, current))) {
        // The last layer walked is the one whose parent closes the loop.
        chain.last.remove('parent');
        broken++;
        break;
      }
      chain.add(current);
      current = byInd[intOr(current['parent'], -1)];
    }
    acyclic.addAll(chain);
  }
  return broken;
}

/// Clears an out-of-range `lc`/`lj` from a `gs`/`st` shape-content item (the
/// valid range is `1..3`), leaving the rest of the item untouched. Returns
/// whether anything was cleared.
bool _clearInvalidCapOrJoin(Map item) {
  if (item['ty'] != 'gs' && item['ty'] != 'st') return false;
  var fixed = false;
  final lc = item['lc'];
  if (lc is num && (lc < 1 || lc > 3)) {
    item.remove('lc');
    fixed = true;
  }
  final lj = item['lj'];
  if (lj is num && (lj < 1 || lj > 3)) {
    item.remove('lj');
    fixed = true;
  }
  return fixed;
}

/// Recursively finds every keyframe list under [node] (a `k` list whose
/// entries are `{"t": ..}` keyframe objects) and gives each keyframe that
/// `lottie` would keep without ever resolving an end value a `"h": 1`, so it
/// holds its own start value instead of throwing. Returns how many
/// properties were changed.
///
/// Mirrors `lottie`'s own resolution (`KeyframesParser.setEndFrames`): a
/// hold keyframe ends on its own start value; a missing `e` is borrowed from
/// the next keyframe's `s`; and a last keyframe that still has no end value
/// is dropped when there's an earlier one, since it only marks where the
/// previous segment ends. Whatever is left with an `s` but no end value is
/// exactly what crashes. A keyframe with no `s` at all has no value to hold,
/// so it's left as-is.
int _holdKeyframesWithoutEndValue(dynamic node) {
  var fixed = 0;
  if (node is Map) {
    final k = node['k'];
    if (k is List &&
        k.isNotEmpty &&
        k.first is Map &&
        (k.first as Map).containsKey('t') &&
        _holdUnresolvedEndValues(k)) {
      fixed++;
    }
    for (final value in node.values) {
      fixed += _holdKeyframesWithoutEndValue(value);
    }
  } else if (node is List) {
    for (final value in node) {
      fixed += _holdKeyframesWithoutEndValue(value);
    }
  }
  return fixed;
}

/// Marks every keyframe in [keyframes] that `lottie` can't resolve an end
/// value for as a hold keyframe. Returns whether any was marked.
bool _holdUnresolvedEndValues(List<dynamic> keyframes) {
  var changed = false;
  for (var i = 0; i < keyframes.length; i++) {
    final kf = keyframes[i];
    // Only a list-valued `s` (numbers, a color, a shape path) is interpolated
    // this way; an object `s` is a text document, see
    // SanitizeResult.keyframesWithoutEndValueFixed.
    if (kf is! Map || kf['s'] is! List || kf.containsKey('e')) continue;
    if (kf['h'] == 1) continue;
    final isLast = i == keyframes.length - 1;
    if (isLast && keyframes.length > 1) continue; // dropped by lottie
    if (!isLast) {
      final next = keyframes[i + 1];
      if (next is Map && next['s'] != null) continue; // borrowed by lottie
    }
    kf['h'] = 1;
    changed = true;
  }
  return changed;
}
