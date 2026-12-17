import 'bake_auto_orient.dart';
import 'bake_color_effects.dart';
import 'bake_loop_expressions.dart';
import 'bake_options.dart';
import 'bake_property_expressions.dart';
import 'close_time_remap_gaps.dart';
import 'sanitize_crashing_layers.dart';
import 'strip_unsupported_effects.dart';
import 'track_mattes.dart';

/// Combined result of running all fixes on a document.
class FixResult {
  const FixResult({
    required this.sanitize,
    required this.bake,
    required this.propertyBake,
    this.autoOrient = const AutoOrientBakeResult(
      layersBaked: 0,
      skippedLayers: [],
    ),
    this.colorEffects = const ColorEffectBakeResult(),
    this.effects = const EffectStripResult(
      effectsRemoved: 0,
      layersCleared: 0,
      effectNames: [],
    ),
    this.timeRemapGaps = const TimeRemapGapResult(
      layersExtended: 0,
      skippedLayers: [],
    ),
    this.mattes = const TrackMatteResult(),
  });

  final SanitizeResult sanitize;
  final BakeResult bake;
  final PropertyBakeResult propertyBake;
  final AutoOrientBakeResult autoOrient;
  final ColorEffectBakeResult colorEffects;
  final EffectStripResult effects;
  final TimeRemapGapResult timeRemapGaps;
  final TrackMatteResult mattes;

  bool get changed =>
      sanitize.changed ||
      bake.changed ||
      propertyBake.changed ||
      autoOrient.changed ||
      colorEffects.changed ||
      effects.changed ||
      timeRemapGaps.changed ||
      mattes.changed;
}

/// Runs every fix on [doc] in place: restores the paths of a file saved
/// after lottie-web played it, makes every value `lottie` reads one of the
/// type, size and key order it reads, strips crashing/dead layers and prunes
/// assets left unreferenced by that, bakes any `loopOut`/`loopIn` expression
/// into real keyframes, then bakes any remaining supported expression on a
/// never-keyframed or already-keyframed property, bakes auto-orient into
/// plain rotation keyframes — after the expression passes, so a layer is
/// oriented along the position they just baked — bakes the Fill and Tint
/// effects into the colors they change, removes the layer effects `lottie`
/// ignores but those an expression it couldn't bake still reads, and
/// finally extends layers that miss a frame at either end of their
/// precomp's time-remapped cycle, once a looping time remap is real
/// keyframes, and rewrites track mattes into the form `lottie` draws — a
/// copy of the matte layer an After Effects 2023 file names, an alpha
/// matte for a luma one — with the values the bakes left. Last, it repairs
/// any keyframes the bakes left that `lottie` couldn't draw (see
/// [SanitizeResult.tooSmallMovesSnapped]), and turns a solid they left at
/// a partial opacity into a shape layer (see
/// [SanitizeResult.translucentSolidsConverted]). Safe to call repeatedly.
///
/// [options] toggles the parts of the property-expression pass that are
/// approximations or judgment calls rather than an exact match to After
/// Effects — see [BakeOptions] for what each one changes.
FixResult fix(
  Map<String, dynamic> doc, {
  BakeOptions options = const BakeOptions(),
}) {
  final sanitize = sanitizeCrashingLayers(doc);
  final bake = bakeLoopExpressions(doc);
  final propertyBake = bakePropertyExpressions(doc, options: options);
  final autoOrient = bakeAutoOrient(doc);
  final colorEffects = bakeColorEffects(doc);
  final effects = stripUnsupportedEffects(doc);
  final timeRemapGaps = closeTimeRemapGaps(doc);
  final mattes = fixTrackMattes(doc);
  return FixResult(
    // Baked keyframes can hold the same drawing crashes sanitize repairs in
    // the input, and the passes can leave a solid at a partial opacity, so
    // those repairs run once more on the result.
    sanitize: repairAfterFixes(sanitize, doc),
    bake: bake,
    propertyBake: propertyBake,
    autoOrient: autoOrient,
    colorEffects: colorEffects,
    effects: effects,
    timeRemapGaps: timeRemapGaps,
    mattes: mattes,
  );
}
