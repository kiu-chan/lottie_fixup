// ignore_for_file: avoid_print
import 'dart:io';

import 'package:lottie_fixup/core.dart';
import 'package:lottie_fixup/src/lottie_file.dart';

const _usage = '''
Usage:
  dart run lottie_fixup diagnose [flags] <file> [other files...]
  dart run lottie_fixup fix [flags] <file> [other files...]

  Each file is a Lottie animation as .json, a .lottie archive (every
  animation in it) or a .tgs sticker (gzipped JSON), and is written back
  in its own format.

  diagnose  only reports issues, does not modify the file.
  fix       fixes in place: removes/repairs crashing layers, assets, masks,
            shape content, keyframes, and values of a type or in a key
            order lottie can't read, restores paths saved by lottie-web,
            bakes loopOut()/loopIn() and other expressions, bakes
            auto-orient into plain rotation keyframes, bakes Fill and Tint
            effects into the colors they change, removes layer effects
            lottie ignores, extends layers that blink out once per
            time-remapped loop, rewrites track mattes (After Effects 2023
            matte layers, luma mattes) into ones lottie draws, and points
            the images of a .lottie at their files in it.

Flags (each opts out of one approximation/judgment call in expression
baking; see BakeOptions in the library docs for details on each):
  --no-random-wiggle          Don't bake random()/wiggle() expressions.
  --no-keyframed-properties   Don't bake expressions on properties that already have real keyframes.
  --no-shape-path-wiggle      Don't bake wiggle() on a shape path's vertices.
  --no-approximate-easing     Don't bake ease()/easeIn()/easeOut() (linear() is unaffected).
''';

void main(List<String> args) {
  final paths = <String>[];
  var bakeRandomAndWiggle = true;
  var bakeOnKeyframedProperties = true;
  var bakeShapePathWiggle = true;
  var bakeApproximateEasing = true;

  if (args.isEmpty) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }
  final command = args.first;

  for (final arg in args.skip(1)) {
    switch (arg) {
      case '--no-random-wiggle':
        bakeRandomAndWiggle = false;
      case '--no-keyframed-properties':
        bakeOnKeyframedProperties = false;
      case '--no-shape-path-wiggle':
        bakeShapePathWiggle = false;
      case '--no-approximate-easing':
        bakeApproximateEasing = false;
      default:
        if (arg.startsWith('--')) {
          stderr.writeln('Unknown flag: $arg\n');
          stderr.writeln(_usage);
          exitCode = 64;
          return;
        }
        paths.add(arg);
    }
  }

  if (paths.isEmpty) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final options = BakeOptions(
    bakeRandomAndWiggle: bakeRandomAndWiggle,
    bakeOnKeyframedProperties: bakeOnKeyframedProperties,
    bakeShapePathWiggle: bakeShapePathWiggle,
    bakeApproximateEasing: bakeApproximateEasing,
  );

  if (command == 'diagnose') {
    _runDiagnose(paths, options);
  } else if (command == 'fix') {
    _runFix(paths, options);
  } else {
    stderr.writeln('Invalid command: $command\n');
    stderr.writeln(_usage);
    exitCode = 64;
  }
}

void _runDiagnose(List<String> paths, BakeOptions options) {
  for (final path in paths) {
    final file = _read(path);
    if (file == null) continue;
    for (final animation in file.animations) {
      _printDiagnosis(
        _label(path, animation),
        diagnose(animation.json, animation.doc, options: options),
        imagesToLocate: file.locateImages(animation, apply: false),
      );
    }
  }
}

void _printDiagnosis(
  String label,
  Diagnosis report, {
  required int imagesToLocate,
}) {
  if (!report.hasIssues && imagesToLocate == 0) {
    print('$label: no issues detected.');
    return;
  }
  print('$label:');
  if (report.audioLayers > 0) {
    print('  - ${report.audioLayers} audio layer(s) (ty=6) that may crash');
  }
  if (report.emptyPrecomps > 0) {
    print('  - ${report.emptyPrecomps} empty precomp(s)');
  }
  if (report.sanitize.precompLayersWithBadRefRemoved > 0) {
    print(
      '  - ${report.sanitize.precompLayersWithBadRefRemoved} precomp '
      'layer(s) with an unresolvable refId that may crash',
    );
  }
  if (report.sanitize.textLayersMissingDataRemoved > 0) {
    print(
      '  - ${report.sanitize.textLayersMissingDataRemoved} text layer(s) '
      'missing document data that may crash',
    );
  }
  if (report.sanitize.assetsMissingIdRemoved > 0) {
    print(
      '  - ${report.sanitize.assetsMissingIdRemoved} asset(s) with no '
      'usable id that may crash',
    );
  }
  if (report.sanitize.maskEntriesRemoved > 0) {
    print(
      '  - ${report.sanitize.maskEntriesRemoved} malformed mask '
      'entrie(s) that may crash',
    );
  }
  if (report.sanitize.malformedShapeContentRemoved > 0) {
    print(
      '  - ${report.sanitize.malformedShapeContentRemoved} malformed '
      'shape item(s) that may crash',
    );
  }
  if (report.sanitize.invalidStrokeCapsOrJoinsFixed > 0) {
    print(
      '  - ${report.sanitize.invalidStrokeCapsOrJoinsFixed} stroke(s) '
      'with an out-of-range cap/join value',
    );
  }
  if (report.sanitize.keyframesWithoutEndValueFixed > 0) {
    print(
      '  - ${report.sanitize.keyframesWithoutEndValueFixed} animated '
      'propert(y/ies) with a keyframe missing its end value that may crash',
    );
  }
  for (final line in _sanitizeRepairs(report.sanitize)) {
    print('  - $line that may crash');
  }
  for (final line in _sanitizeRenderRepairs(report.sanitize)) {
    print('  - $line that lottie draws wrong');
  }
  if (report.loopExpressionsToBake > 0) {
    print(
      '  - ${report.loopExpressionsToBake} unbaked loopOut()/loopIn() expression(s)',
    );
  }
  if (report.propertyExpressionsToBake > 0) {
    print(
      '  - ${report.propertyExpressionsToBake} unbaked property expression(s) '
      '(cross-layer link, time-based, random()/wiggle())',
    );
  }
  if (report.autoOrientLayersToBake > 0) {
    print(
      '  - ${report.autoOrientLayersToBake} auto-oriented layer(s) that '
      'lottie renders with the wrong rotation',
    );
  }
  if (report.colorEffects.effectsBaked > 0) {
    print(
      '  - ${report.colorEffects.effectsBaked} Fill/Tint effect(s) lottie '
      "doesn't draw (the colors stay as before the effect)",
    );
  }
  if (report.effects.changed) {
    print(
      '  - ${_effectsSummary(report.effects)} that lottie ignores '
      '(load warning)',
    );
  }
  if (report.timeRemapGaps.layersExtended > 0) {
    print(
      '  - ${report.timeRemapGaps.layersExtended} layer(s) missing a frame '
      'of their time-remapped cycle (blinks out every loop)',
    );
  }
  for (final line in _matteRepairs(report.mattes)) {
    print('  - $line that lottie draws wrong');
  }
  if (imagesToLocate > 0) {
    print(
      "  - $imagesToLocate image(s) lottie can't find in the archive "
      '(not drawn)',
    );
  }
  if (report.mattes.lumaMattesLeft > 0) {
    print(
      '  ! ${report.mattes.lumaMattesLeft} luma matte(s) will be left '
      'as-is: lottie draws the matte layer instead of matting with it',
    );
  }
  for (final expr in report.unsupportedExpressions.toSet()) {
    print('  ! unsupported expression, will be left as-is: ${_oneLine(expr)}');
  }
  for (final layer in report.skippedAutoOrientLayers) {
    print('  ! auto-orient will be left as-is: $layer');
  }
  for (final effect in report.colorEffects.skippedEffects) {
    print("  ! Fill/Tint effect lottie can't draw: $effect");
  }
  if (report.effects.keptEffectNames.isNotEmpty) {
    print(
      '  ! ${_keptEffectsSummary(report.effects)} will be kept for '
      'expressions left as-is to read',
    );
  }
  for (final layer in report.timeRemapGaps.skippedLayers) {
    print('  ! time-remap gap will be left as-is: $layer');
  }
  for (final warning in report.sanitize.layersMissingTransform) {
    print('  ! layer missing "ks" (transform), may still crash: $warning');
  }
  for (final problem in report.sanitize.compositionSettingsProblems) {
    print('  ! composition setting lottie cannot play: $problem');
  }
}

void _runFix(List<String> paths, BakeOptions options) {
  for (final path in paths) {
    final file = _read(path);
    if (file == null) continue;
    final results = {
      for (final animation in file.animations)
        animation: (
          fix: fix(animation.doc, options: options),
          imagesLocated: file.locateImages(animation),
        ),
    };
    final changed = {
      for (final MapEntry(:key, :value) in results.entries)
        if (value.fix.changed || value.imagesLocated > 0) key,
    };
    if (changed.isNotEmpty) File(path).writeAsBytesSync(file.write(changed));
    for (final MapEntry(:key, :value) in results.entries) {
      _printFix(
        _label(path, key),
        value.fix,
        imagesLocated: value.imagesLocated,
      );
    }
  }
}

void _printFix(String label, FixResult result, {required int imagesLocated}) {
  if (!result.changed && imagesLocated == 0) {
    print('$label: nothing to fix.');
  } else {
    final parts = <String>[];
    if (result.sanitize.audioLayersRemoved > 0) {
      parts.add('removed ${result.sanitize.audioLayersRemoved} audio layer(s)');
    }
    if (result.sanitize.emptyPrecompsRemoved > 0) {
      parts.add(
        'removed ${result.sanitize.emptyPrecompsRemoved} empty precomp(s)',
      );
    }
    if (result.sanitize.unreferencedAssetsRemoved > 0) {
      parts.add(
        'removed ${result.sanitize.unreferencedAssetsRemoved} '
        'unreferenced asset(s)',
      );
    }
    if (result.sanitize.precompLayersWithBadRefRemoved > 0) {
      parts.add(
        'removed ${result.sanitize.precompLayersWithBadRefRemoved} '
        'precomp layer(s) with an unresolvable refId',
      );
    }
    if (result.sanitize.textLayersMissingDataRemoved > 0) {
      parts.add(
        'removed ${result.sanitize.textLayersMissingDataRemoved} text '
        'layer(s) missing document data',
      );
    }
    if (result.sanitize.assetsMissingIdRemoved > 0) {
      parts.add(
        'removed ${result.sanitize.assetsMissingIdRemoved} asset(s) with '
        'no usable id',
      );
    }
    if (result.sanitize.maskEntriesRemoved > 0) {
      parts.add(
        'removed ${result.sanitize.maskEntriesRemoved} malformed mask '
        'entrie(s)',
      );
    }
    if (result.sanitize.malformedShapeContentRemoved > 0) {
      parts.add(
        'removed ${result.sanitize.malformedShapeContentRemoved} '
        'malformed shape item(s)',
      );
    }
    if (result.sanitize.invalidStrokeCapsOrJoinsFixed > 0) {
      parts.add(
        'fixed ${result.sanitize.invalidStrokeCapsOrJoinsFixed} stroke(s) '
        'with an out-of-range cap/join value',
      );
    }
    if (result.sanitize.keyframesWithoutEndValueFixed > 0) {
      parts.add(
        'held ${result.sanitize.keyframesWithoutEndValueFixed} '
        'keyframe(s) missing an end value',
      );
    }
    for (final line in [
      ..._sanitizeRepairs(result.sanitize),
      ..._sanitizeRenderRepairs(result.sanitize),
    ]) {
      parts.add('fixed $line');
    }
    if (result.bake.propertiesBaked > 0) {
      parts.add(
        'baked ${result.bake.propertiesBaked} propert(y/ies) '
        '(${result.bake.totalLoops} loop(s))',
      );
    }
    if (result.propertyBake.propertiesBaked > 0) {
      parts.add(
        'baked ${result.propertyBake.propertiesBaked} property '
        'expression(s)',
      );
    }
    if (result.autoOrient.layersBaked > 0) {
      parts.add(
        'baked auto-orient on ${result.autoOrient.layersBaked} layer(s)',
      );
    }
    if (result.colorEffects.effectsBaked > 0) {
      parts.add(
        'baked ${result.colorEffects.effectsBaked} Fill/Tint effect(s) '
        'into the colors they change',
      );
    }
    if (result.effects.changed) {
      parts.add('removed ${_effectsSummary(result.effects)}');
    }
    if (result.timeRemapGaps.layersExtended > 0) {
      parts.add(
        'extended ${result.timeRemapGaps.layersExtended} layer(s) to '
        'cover their time-remapped cycle',
      );
    }
    for (final line in _matteRepairs(result.mattes)) {
      parts.add('fixed $line');
    }
    if (imagesLocated > 0) {
      parts.add('pointed $imagesLocated image(s) at their file in the archive');
    }
    print('$label: ${parts.join(', ')}.');
  }

  // Printed regardless of whether anything was actually changed above --
  // these are all diagnostics fix() never touches (see SanitizeResult's
  // docs on why each is report-only), so a file with nothing else to fix
  // can still have one of these worth a human looking at.
  for (final expr in result.propertyBake.skippedExpressions.toSet()) {
    print('  ! skipped unsupported expression: ${_oneLine(expr)}');
  }
  for (final layer in result.autoOrient.skippedLayers) {
    print('  ! skipped auto-orient: $layer');
  }
  for (final effect in result.colorEffects.skippedEffects) {
    print("  ! Fill/Tint effect lottie can't draw: $effect");
  }
  if (result.effects.keptEffectNames.isNotEmpty) {
    print(
      '  ! kept ${_keptEffectsSummary(result.effects)} for expressions '
      'left as-is to read',
    );
  }
  for (final layer in result.timeRemapGaps.skippedLayers) {
    print('  ! skipped time-remap gap: $layer');
  }
  if (result.mattes.lumaMattesLeft > 0) {
    print(
      '  ! left ${result.mattes.lumaMattesLeft} luma matte(s) lottie '
      'can\'t draw',
    );
  }
  for (final warning in result.sanitize.layersMissingTransform) {
    print('  ! layer missing "ks" (transform), may still crash: $warning');
  }
  for (final problem in result.sanitize.compositionSettingsProblems) {
    print('  ! composition setting lottie cannot play: $problem');
  }
}

/// The Lottie file at [path], or `null` once it's reported why it can't
/// be read.
LottieFile? _read(String path) {
  try {
    return LottieFile.read(File(path).readAsBytesSync());
  } on FileSystemException catch (error) {
    stderr.writeln('$path: ${error.osError?.message ?? error.message}');
  } on FormatException catch (error) {
    stderr.writeln('$path: not a Lottie file: ${error.message}');
  }
  exitCode = 1;
  return null;
}

/// [text] on one line: an expression's lines run together.
String _oneLine(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');

/// [path], and in an archive, the animation's path in it.
String _label(String path, LottieFileAnimation animation) =>
    animation.path == null ? path : '$path (${animation.path})';

/// One phrase per kind of in-place repair [sanitize] made (or would make),
/// e.g. "2 shape path(s) with missing tangents" — the same wording for
/// `diagnose` and `fix`.
List<String> _sanitizeRepairs(SanitizeResult sanitize) => [
  if (sanitize.shapeContentFieldsPatched > 0)
    '${sanitize.shapeContentFieldsPatched} shape field(s) missing a '
        'default value',
  if (sanitize.shapePathsRepaired > 0)
    '${sanitize.shapePathsRepaired} shape path(s) with missing tangents',
  if (sanitize.gradientColorCountsFixed > 0)
    '${sanitize.gradientColorCountsFixed} gradient(s) with a wrong '
        'color-stop count',
  if (sanitize.splitPositionsFixed > 0)
    '${sanitize.splitPositionsFixed} split position(s) missing an axis',
  if (sanitize.numericStringValuesFixed > 0)
    '${sanitize.numericStringValuesFixed} value(s) written as strings',
  if (sanitize.parentCyclesBroken > 0)
    '${sanitize.parentCyclesBroken} parent loop(s)',
  if (sanitize.precompCycleLayersRemoved > 0)
    '${sanitize.precompCycleLayersRemoved} precomp loop(s)',
  if (sanitize.malformedVersionFixed > 0) 'a malformed version string',
  if (sanitize.tooSmallMovesSnapped > 0)
    '${sanitize.tooSmallMovesSnapped} move(s) too small to measure',
  if (sanitize.zeroRadiusPolygonsFixed > 0)
    '${sanitize.zeroRadiusPolygonsFixed} rounded polygon(s) with a zero '
        'radius',
  if (sanitize.mistypedValuesFixed > 0)
    '${sanitize.mistypedValuesFixed} value(s) of a type lottie can\'t read',
  if (sanitize.malformedEntriesRemoved > 0)
    '${sanitize.malformedEntriesRemoved} malformed list entrie(s)',
  if (sanitize.keyframesWithoutStartValueFixed > 0)
    '${sanitize.keyframesWithoutStartValueFixed} keyframe(s) without a '
        'value',
  if (sanitize.propertiesWithEmptyKeyframes.isNotEmpty)
    '${sanitize.propertiesWithEmptyKeyframes.length} animated value(s) '
        'with no keyframes',
  if (sanitize.componentCountsFixed > 0)
    '${sanitize.componentCountsFixed} value(s) with the wrong number of '
        'components',
  if (sanitize.glyphShapesGrouped > 0)
    '${sanitize.glyphShapesGrouped} glyph shape(s) outside a group',
];

/// One phrase per kind of repair [sanitize] made (or would make) to a file
/// `lottie` loads but draws wrong, the same wording for `diagnose` and
/// `fix`.
List<String> _sanitizeRenderRepairs(SanitizeResult sanitize) => [
  if (sanitize.keysReordered > 0)
    '${sanitize.keysReordered} object(s) with keys in an order lottie '
        'misreads',
  if (sanitize.lottieWebLayersRestored > 0)
    '${sanitize.lottieWebLayersRestored} layer(s) whose paths lottie-web '
        'saved changed',
  if (sanitize.outOfRangeColorsFixed > 0)
    '${sanitize.outOfRangeColorsFixed} color(s) out of range',
  if (sanitize.dropShadowNamesFixed > 0)
    '${sanitize.dropShadowNamesFixed} drop shadow(s) with translated value '
        'names',
  if (sanitize.missingFontsDeclared > 0)
    '${sanitize.missingFontsDeclared} undeclared text font(s)',
  if (sanitize.translucentSolidsConverted > 0)
    '${sanitize.translucentSolidsConverted} solid layer(s) at partial opacity',
];

/// One phrase per kind of track matte repair [mattes] made (or would
/// make), the same wording for `diagnose` and `fix`.
List<String> _matteRepairs(TrackMatteResult mattes) => [
  if (mattes.mattesRelinked > 0)
    '${mattes.mattesRelinked} track matte(s) naming their matte layer (tp)',
  if (mattes.lumaMattesConverted > 0)
    '${mattes.lumaMattesConverted} luma matte(s)',
  if (mattes.matteLayersHidden > 0)
    '${mattes.matteLayersHidden} unused matte layer(s)',
];

/// "3 layer effect(s) (Limber)": the effects kept for expressions.
String _keptEffectsSummary(EffectStripResult effects) =>
    '${effects.keptEffectNames.length} layer effect(s) '
    '(${effects.keptEffectNames.toSet().join(', ')})';

/// "3 layer effect(s) (Slider Control, Tint)", or "1 empty layer effect
/// list" when only an empty `ef` key goes.
String _effectsSummary(EffectStripResult effects) {
  if (effects.effectsRemoved == 0) {
    return '${effects.layersCleared} empty layer effect list(s)';
  }
  return '${effects.effectsRemoved} layer effect(s) '
      '(${effects.effectNames.toSet().join(', ')})';
}
