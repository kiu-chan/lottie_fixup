/// Reads a Lottie file, in any of the formats it comes in, into the
/// animations it holds, and writes it back in the same format once they're
/// fixed: plain JSON, a dotLottie or other zip archive (`.lottie`), or a
/// gzipped Telegram sticker (`.tgs`). Used by the command-line tool, which
/// runs without Flutter, so this reads the formats itself rather than
/// through `lottie`.
library;

import 'dart:convert';

import 'package:archive/archive.dart';

import 'archive_images.dart';

/// The formats a Lottie file comes in.
enum LottieFileFormat {
  /// A Lottie animation as JSON.
  json,

  /// A zip archive of one or more animations and what they use: a
  /// dotLottie (`.lottie`).
  archive,

  /// A gzipped Lottie animation: a Telegram sticker (`.tgs`).
  gzip,
}

/// One animation of a [LottieFile].
class LottieFileAnimation {
  LottieFileAnimation._(this.path, this.json, this.doc);

  /// Its path in the archive, or `null` in a JSON or gzipped file.
  final String? path;

  /// Its JSON, as read.
  final String json;

  /// Its JSON decoded, to fix in place before [LottieFile.write].
  final Map<String, dynamic> doc;
}

/// A Lottie file read from its bytes: the animations it holds, and the
/// rest of the file to write them back into.
class LottieFile {
  LottieFile._(this.format, this.animations, this._archive);

  /// Reads [bytes]: a zip archive (a dotLottie), gzipped JSON (a Telegram
  /// sticker) or else JSON, told apart by their first bytes. In an
  /// archive, an animation is each JSON file under `animations/`
  /// (dotLottie 1) or `a/` (dotLottie 2), and any other JSON file holding
  /// `layers`; not the manifest, a theme or a state machine. Throws a
  /// [FormatException] for a file that isn't one of these, or an archive
  /// with no animation.
  factory LottieFile.read(List<int> bytes) {
    if (_startsWith(bytes, 0x50, 0x4B)) return _readArchive(bytes);
    final gzipped = _startsWith(bytes, 0x1F, 0x8B);
    final json = _text(gzipped ? GZipDecoder().decodeBytes(bytes) : bytes);
    final doc = jsonDecode(json);
    if (doc is! Map<String, dynamic>) {
      throw const FormatException('its JSON is not an object');
    }
    return LottieFile._(
      gzipped ? LottieFileFormat.gzip : LottieFileFormat.json,
      [LottieFileAnimation._(null, json, doc)],
      null,
    );
  }

  static LottieFile _readArchive(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final animations = <LottieFileAnimation>[];
    for (final file in archive.files) {
      final path = file.name;
      if (!file.isFile ||
          !path.toLowerCase().endsWith('.json') ||
          path.split('/').last == 'manifest.json') {
        continue;
      }
      final inAnimations =
          path.startsWith('animations/') || path.startsWith('a/');
      final String json;
      final Object? doc;
      try {
        json = _text(file.content);
        doc = jsonDecode(json);
      } on FormatException catch (error) {
        if (!inAnimations) continue;
        throw FormatException('$path: ${error.message}');
      }
      if (doc is Map<String, dynamic> &&
          (inAnimations || doc['layers'] is List)) {
        animations.add(LottieFileAnimation._(path, json, doc));
      } else if (inAnimations) {
        throw FormatException('$path is not a JSON object');
      }
    }
    if (animations.isEmpty) {
      throw const FormatException('no Lottie animation in the archive');
    }
    return LottieFile._(LottieFileFormat.archive, animations, archive);
  }

  final LottieFileFormat format;

  /// The animations, in the order the file holds them.
  final List<LottieFileAnimation> animations;

  final Archive? _archive;

  /// Points the images of [animation] that `lottie` won't find in this
  /// archive at their files in it (see [locateArchiveImages]), and returns
  /// how many it pointed, or with [apply] false would point. Always 0 for
  /// a file that isn't an archive.
  int locateImages(LottieFileAnimation animation, {bool apply = true}) {
    final archive = _archive;
    if (archive == null) return 0;
    return locateArchiveImages(animation.doc, [
      for (final file in archive.files)
        if (file.isFile) file.name,
    ], apply: apply);
  }

  /// The file's bytes, in its own format, with the animations in [changed]
  /// as their [LottieFileAnimation.doc] is now; in an archive, every other
  /// file is kept, in its place.
  List<int> write(Set<LottieFileAnimation> changed) {
    List<int> encode(LottieFileAnimation animation) =>
        utf8.encode(jsonEncode(animation.doc));

    switch (format) {
      case LottieFileFormat.json:
        return encode(animations.single);
      case LottieFileFormat.gzip:
        return GZipEncoder().encodeBytes(encode(animations.single), level: 9);
      case LottieFileFormat.archive:
        final byPath = {
          for (final animation in changed) animation.path: animation,
        };
        final written = Archive();
        for (final file in _archive!.files) {
          final animation = byPath[file.name];
          if (animation == null) {
            written.addFile(file);
            continue;
          }
          final json = encode(animation);
          written.addFile(
            ArchiveFile(file.name, json.length, json)
              ..mode = file.mode
              ..lastModTime = file.lastModTime,
          );
        }
        return ZipEncoder().encodeBytes(written, level: 9);
    }
  }
}

bool _startsWith(List<int> bytes, int first, int second) =>
    bytes.length >= 2 && bytes[0] == first && bytes[1] == second;

/// [bytes] as UTF-8 text, without a byte order mark.
String _text(List<int> bytes) {
  final String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    throw const FormatException('not JSON, a .lottie or a .tgs file');
  }
  return text.startsWith('\uFEFF') ? text.substring(1) : text;
}
