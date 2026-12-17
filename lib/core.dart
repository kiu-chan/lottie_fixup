/// The pure-Dart half of `lottie_fixup`: fixes for common issues in Lottie
/// files exported from After Effects via Bodymovin, with no dependency on
/// Flutter. Import this (instead of `package:lottie_fixup/lottie_fixup.dart`)
/// from code that must run under plain `dart run` — a CLI tool or a script
/// with no Flutter engine attached — since the main library also exports
/// [fixupLottieDecoder], which pulls in `package:lottie` and therefore
/// `dart:ui`.
library;

export 'src/bake_auto_orient.dart' show AutoOrientBakeResult, bakeAutoOrient;
export 'src/bake_color_effects.dart'
    show ColorEffectBakeResult, bakeColorEffects;
export 'src/bake_loop_expressions.dart'
    show BakeResult, bakeLoopExpressions, loopGap;
export 'src/bake_options.dart' show BakeOptions;
export 'src/bake_property_expressions.dart'
    show PropertyBakeResult, bakePropertyExpressions;
export 'src/close_time_remap_gaps.dart'
    show TimeRemapGapResult, closeTimeRemapGaps;
export 'src/diagnose.dart' show Diagnosis, diagnose;
export 'src/fix.dart' show FixResult, fix;
export 'src/sanitize_crashing_layers.dart'
    show SanitizeResult, sanitizeCrashingLayers, audioLayerType;
export 'src/strip_unsupported_effects.dart'
    show EffectStripResult, stripUnsupportedEffects;
export 'src/track_mattes.dart' show TrackMatteResult, fixTrackMattes;
