/// Read-only inspection of a Lottie document, without mutating it.
library;

import 'dart:convert';

import 'bake_auto_orient.dart';
import 'bake_color_effects.dart';
import 'bake_loop_expressions.dart';
import 'bake_options.dart';
import 'bake_property_expressions.dart';
import 'close_time_remap_gaps.dart';
import 'sanitize_crashing_layers.dart';
import 'strip_unsupported_effects.dart';
import 'track_mattes.dart';

/// Report of issues found in a Lottie document, without fixing anything.
class Diagnosis {
  const Diagnosis({
    required this.audioLayers,
    required this.emptyPrecomps,
    required this.loopExpressionsToBake,
    required this.propertyExpressionsToBake,
    required this.unsupportedExpressions,
    this.sanitize = const SanitizeResult(
      audioLayersRemoved: 0,
      emptyPrecompsRemoved: 0,
      unreferencedAssetsRemoved: 0,
      layersMissingTransform: [],
    ),
    this.autoOrientLayersToBake = 0,
    this.skippedAutoOrientLayers = const [],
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

  /// Audio layers (`ty: 6`) across the root and all precomp assets. These
  /// crash the `lottie` Flutter package's layer parser.
  final int audioLayers;

  /// Precomp assets with an empty `layers` list.
  final int emptyPrecomps;

  /// Animated properties with a `loopOut`/`loopIn`/`loopOutDuration`/
  /// `loopInDuration` expression that `fix` can bake into real keyframes.
  final int loopExpressionsToBake;

  /// Properties (never-keyframed or already-keyframed) with a non-loop
  /// expression that `fix` can bake — cross-layer links, `time`-based
  /// motion, `if`/`else`, `Math.*`, `random`/`wiggle`, etc. (see
  /// `bakePropertyExpressions`).
  final int propertyExpressionsToBake;

  /// Expressions found that `fix` will leave untouched: an unsupported loop
  /// mode/shape (e.g. a duration variant shorter than the keyframed
  /// segment, or an expression combining both `loopIn` and `loopOut`), a
  /// non-`wiggle()` expression on a shape path, or syntax this package's
  /// expression evaluator doesn't understand (nested comps, `lookAt()`,
  /// etc.).
  final List<String> unsupportedExpressions;

  /// Structural crash risks found by `sanitizeCrashingLayers` — layers,
  /// assets, masks, and shape content shaped in a way that crashes
  /// `lottie`'s parser or render-tree builder — beyond the audio-layer/
  /// empty-precomp counts already summarized in [audioLayers]/
  /// [emptyPrecomps] above. See `SanitizeResult`'s fields for what each one
  /// means and whether `fix` can repair it automatically or only flag it.
  /// Computed on its own fresh decode, independent of the bake passes
  /// above: removing a structurally broken layer here never changes
  /// [loopExpressionsToBake]/[propertyExpressionsToBake]/
  /// [unsupportedExpressions], even though `fix` itself does run sanitize
  /// before baking.
  final SanitizeResult sanitize;

  /// Auto-oriented layers (`"ao": 1`) that `fix` will bake into plain
  /// rotation keyframes. `lottie`'s own auto-orient only approximates the
  /// heading, drops it while the layer stands still, and before 3.7 spun the
  /// layer instead of banking it along its path — see `bakeAutoOrient`.
  final int autoOrientLayersToBake;

  /// Auto-oriented layers `fix` will leave as-is — 3D layers, or a position/
  /// rotation still carrying an expression — each as
  /// `"<layer descriptor>: <reason>"`.
  final List<String> skippedAutoOrientLayers;

  /// Fill and Tint effects `lottie` doesn't draw:
  /// [ColorEffectBakeResult.effectsBaked] counts those `fix` will bake into
  /// the colors they change, [ColorEffectBakeResult.skippedEffects] those it
  /// can't bake exactly and will remove like any effect `lottie` ignores.
  /// See `bakeColorEffects`.
  final ColorEffectBakeResult colorEffects;

  /// Layer effects `fix` will remove because `lottie` never renders them —
  /// Expression Controls and the like — which make `lottie` warn "Lottie
  /// doesn't support layer effects" on load. See `stripUnsupportedEffects`.
  final EffectStripResult effects;

  /// Layers in a time-remapped precomp that miss part of the remapped range
  /// although they span the whole cycle, so they vanish for a moment every
  /// loop: [TimeRemapGapResult.layersExtended] counts those `fix` will
  /// extend, [TimeRemapGapResult.skippedLayers] those with a gap too wide to
  /// close automatically. See `closeTimeRemapGaps`.
  final TimeRemapGapResult timeRemapGaps;

  /// Track mattes `lottie` draws wrong: a matte layer an After Effects 2023
  /// file names elsewhere, a luma matte, a matte layer no layer uses —
  /// [TrackMatteResult.lumaMattesLeft] those `fix` can't make it draw. See
  /// `fixTrackMattes`.
  final TrackMatteResult mattes;

  bool get hasIssues =>
      audioLayers > 0 ||
      emptyPrecomps > 0 ||
      loopExpressionsToBake > 0 ||
      propertyExpressionsToBake > 0 ||
      unsupportedExpressions.isNotEmpty ||
      sanitize.changed ||
      sanitize.layersMissingTransform.isNotEmpty ||
      sanitize.propertiesWithEmptyKeyframes.isNotEmpty ||
      sanitize.compositionSettingsProblems.isNotEmpty ||
      autoOrientLayersToBake > 0 ||
      skippedAutoOrientLayers.isNotEmpty ||
      colorEffects.changed ||
      colorEffects.skippedEffects.isNotEmpty ||
      effects.changed ||
      timeRemapGaps.changed ||
      timeRemapGaps.skippedLayers.isNotEmpty ||
      mattes.changed ||
      mattes.lumaMattesLeft > 0;
}

/// Inspects a decoded Lottie [doc] (and its [rawJson] source) without
/// changing anything. Pass the same [options] you intend to call `fix` with
/// so this reports exactly what that call would (or wouldn't) bake — see
/// [BakeOptions].
Diagnosis diagnose(
  String rawJson,
  Map<String, dynamic> doc, {
  BakeOptions options = const BakeOptions(),
}) {
  var audioLayers = 0;
  var emptyPrecomps = 0;

  int countAudioLayers(List<dynamic> layers) =>
      layers.whereType<Map>().where((l) => l['ty'] == 6).length;

  audioLayers += countAudioLayers((doc['layers'] as List?) ?? const []);
  for (final asset in (doc['assets'] as List? ?? const [])) {
    if (asset is Map && asset['layers'] is List) {
      final layers = asset['layers'] as List;
      audioLayers += countAudioLayers(layers);
      if (layers.isEmpty) emptyPrecomps++;
    }
  }

  // sanitizeCrashingLayers and the bake passes all mutate their argument,
  // so each runs on a fresh decode of rawJson rather than the caller's doc,
  // to reuse their detection logic without actually changing anything the
  // caller can see. The bake passes share one decode and run in the same
  // order `fix` runs them, so each only sees (and reports on) what the ones
  // before it left: propertyBake the expressions the loop bake left
  // untouched, and autoOrient the positions both of them already baked.
  //
  // sanitize deliberately gets its *own separate* fresh decode rather than
  // sharing freshDoc with the bake calls: sanitizeCrashingLayers can
  // remove a whole layer (a precomp with a dangling refId, a text layer
  // missing its document data), and that layer could itself carry an
  // expression. Chaining sanitize -> bake on one shared decode (which would
  // more faithfully mirror fix()'s real pipeline order) would then make
  // loopExpressionsToBake/propertyExpressionsToBake/unsupportedExpressions
  // depend on sanitize's findings too, silently changing what those
  // already-public fields report for such a document. Keeping the decodes
  // independent means adding sanitize here never changes what this
  // function already reported for any existing field.
  final sanitize = sanitizeCrashingLayers(
    jsonDecode(rawJson) as Map<String, dynamic>,
  );

  final freshDoc = jsonDecode(rawJson) as Map<String, dynamic>;
  final bake = bakeLoopExpressions(freshDoc);
  final propertyBake = bakePropertyExpressions(freshDoc, options: options);
  final autoOrient = bakeAutoOrient(freshDoc);
  final colorEffects = bakeColorEffects(freshDoc);
  final effects = stripUnsupportedEffects(freshDoc);
  final timeRemapGaps = closeTimeRemapGaps(freshDoc);
  final mattes = fixTrackMattes(freshDoc);

  return Diagnosis(
    audioLayers: audioLayers,
    emptyPrecomps: emptyPrecomps,
    loopExpressionsToBake: bake.propertiesBaked,
    propertyExpressionsToBake: propertyBake.propertiesBaked,
    unsupportedExpressions: propertyBake.skippedExpressions,
    sanitize: sanitize,
    autoOrientLayersToBake: autoOrient.layersBaked,
    skippedAutoOrientLayers: autoOrient.skippedLayers,
    colorEffects: colorEffects,
    effects: effects,
    timeRemapGaps: timeRemapGaps,
    mattes: mattes,
  );
}
