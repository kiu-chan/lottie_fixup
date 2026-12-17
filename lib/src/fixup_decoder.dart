import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:lottie/lottie.dart';

import 'archive_images.dart';
import 'bake_options.dart';
import 'fix.dart';

/// A [LottieDecoder] that runs [fix] on the animation before parsing, so a
/// raw After Effects/Bodymovin export — one that still has audio layers,
/// empty precomps, or an expression `lottie` won't execute (`loopOut()`/
/// `loopIn()`, `wiggle()`, `random()`, `time`-based motion, a cross-layer
/// link) — renders correctly without a separate build-time bake step.
///
/// Pass it to any `lottie` loading API that accepts a `decoder`:
///
/// ```dart
/// Lottie.asset('assets/character.json', decoder: fixupLottieDecoder)
/// ```
///
/// It reads what `lottie`'s own decoder reads — plain JSON, and a dotLottie
/// or zip archive (`.lottie`), whose images and fonts still load from the
/// archive — plus a gzipped Telegram sticker (`.tgs`), with no need for
/// `LottieComposition.decodeGZip`. It also loads the images of a
/// dotLottie 2, which `lottie` looks for outside the archive's `i/` folder
/// and doesn't find (see [locateArchiveImages]).
///
/// Safe on files that are already clean: [fix] is a no-op when there's
/// nothing left to fix, so this can be applied unconditionally to every
/// Lottie asset in an app. The extra JSON decode/walk/re-encode runs once
/// per composition load (results are cached by the `lottie` package's own
/// `LottieCache`), not per frame. And if fixing an animation fails, it's
/// loaded exactly as `lottie` would load it without this decoder (the error
/// is printed in debug builds), so using it never makes things worse.
Future<LottieComposition?> fixupLottieDecoder(List<int> bytes) =>
    decodeFixed(bytes, const BakeOptions());

/// Like [fixupLottieDecoder], but with [options] passed through to [fix] —
/// use this instead when you want to opt out of one of the more
/// approximate/judgment-call parts of expression baking (see
/// [BakeOptions]):
///
/// ```dart
/// Lottie.asset(
///   'assets/character.json',
///   decoder: fixupLottieDecoderWithOptions(
///     const BakeOptions(bakeOnKeyframedProperties: false),
///   ),
/// )
/// ```
LottieDecoder fixupLottieDecoderWithOptions(BakeOptions options) =>
    (bytes) => decodeFixed(bytes, options);

/// What [fixupLottieDecoder] does, with [fixer] standing in for [fix].
@visibleForTesting
Future<LottieComposition?> decodeFixed(
  List<int> bytes,
  BakeOptions options, {
  FixResult Function(Map<String, dynamic> doc, {BakeOptions options}) fixer =
      fix,
}) async {
  List<int> fixedJson(List<int> json, {List<ArchiveFile>? archive}) {
    final doc = jsonDecode(utf8.decode(json));
    if (doc is! Map<String, dynamic>) {
      throw const FormatException('not a Lottie animation');
    }
    fixer(doc, options: options);
    if (archive != null) {
      locateArchiveImages(doc, [
        for (final file in archive)
          if (file.isFile) file.name,
      ]);
    }
    return utf8.encode(jsonEncode(doc));
  }

  if (_startsWith(bytes, 0x50, 0x4B)) {
    try {
      return await LottieComposition.decodeZip(
        bytes,
        filePicker: (files) {
          final file = _animationIn(files);
          if (file == null) return null;
          final json = fixedJson(file.content, archive: files);
          return ArchiveFile(file.name, json.length, json);
        },
      );
    } catch (error) {
      _reportUnfixed(error);
      return LottieComposition.decodeZip(bytes);
    }
  }

  final json = _startsWith(bytes, 0x1F, 0x8B)
      ? GZipDecoder().decodeBytes(bytes)
      : bytes;
  try {
    return LottieComposition.parseJsonBytes(fixedJson(json));
  } catch (error) {
    _reportUnfixed(error);
    return LottieComposition.parseJsonBytes(json);
  }
}

bool _startsWith(List<int> bytes, int first, int second) =>
    bytes.length >= 2 && bytes[0] == first && bytes[1] == second;

/// The animation `lottie`'s zip decoder would pick: the first JSON file
/// under `animations/` (dotLottie), else the first JSON file that isn't a
/// dotLottie manifest.
ArchiveFile? _animationIn(List<ArchiveFile> files) {
  for (final file in files) {
    if (file.name.startsWith('animations/') && file.name.endsWith('.json')) {
      return file;
    }
  }
  for (final file in files) {
    if (file.name.endsWith('.json') &&
        file.name.split('/').last != 'manifest.json') {
      return file;
    }
  }
  return null;
}

void _reportUnfixed(Object error) {
  if (kDebugMode) {
    debugPrint(
      'lottie_fixup: fixing this animation failed, so it is loaded '
      'unchanged: $error',
    );
  }
}
