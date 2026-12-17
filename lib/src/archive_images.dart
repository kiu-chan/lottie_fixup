/// Points the images of an animation read from a zip archive (a
/// dotLottie) at their files in it, where `lottie` would look for them in
/// the wrong place. Used by both `fixupLottieDecoder` and the command-line
/// tool, so it runs without Flutter.
library;

/// Points each image of [doc] that `lottie` won't find in the archive the
/// animation came from at the file a dotLottie player loads in its place,
/// and returns how many it pointed (or, with [apply] false, would point).
///
/// [archiveFiles] are the names of the archive's files. `lottie` looks for
/// an image at its `u` folder and `p` file name, and finds nothing in a
/// dotLottie 2 that keeps its images in its `i/` folder with `u` empty, so
/// the image layer draws nothing. Where that path names no file of the
/// archive, this looks where dotLottie's own player does: for the path,
/// then for its file name, in the `i/` folder (dotLottie 2) and the
/// `images/` folder (dotLottie 1). The image found keeps its name, so the
/// dotLottie player finds it there too.
///
/// Only images an image layer shows are counted, as `fix` removes the
/// others. An image embedded as a `data:` URI needs no file and is left
/// alone.
int locateArchiveImages(
  Map<String, dynamic> doc,
  Iterable<String> archiveFiles, {
  bool apply = true,
}) {
  final assets = doc['assets'];
  if (assets is! List) return 0;

  final shown = <String>{};
  void collect(Object? layers) {
    if (layers is! List) return;
    for (final layer in layers) {
      if (layer is Map && layer['ty'] == 2 && layer['refId'] != null) {
        shown.add('${layer['refId']}');
      }
    }
  }

  collect(doc['layers']);
  for (final asset in assets) {
    if (asset is Map) collect(asset['layers']);
  }

  // Compared as lottie compares them, case ignored; the first file of a
  // name is the one lottie finds.
  final files = <String, String>{};
  for (final name in archiveFiles) {
    files.putIfAbsent(_normalized(name), () => name);
  }
  var pointed = 0;
  for (final asset in assets) {
    if (asset is! Map || !shown.contains('${asset['id']}')) continue;
    final file = asset['p'];
    if (file is! String || file.startsWith('data:')) continue;
    final folder = asset['u'];
    final path = _normalized(folder is String ? _joined(folder, file) : file);
    if (path.isEmpty || files.containsKey(path)) continue;

    final name = path.substring(path.lastIndexOf('/') + 1);
    String? found;
    for (final probe in [path, name]) {
      for (final dotLottieFolder in const ['i/', 'images/']) {
        found ??= files['$dotLottieFolder$probe'];
      }
    }
    if (found == null) continue;

    pointed++;
    if (apply) {
      final slash = found.lastIndexOf('/');
      asset['u'] = found.substring(0, slash + 1);
      asset['p'] = found.substring(slash + 1);
    }
  }
  return pointed;
}

/// [file] in [folder], as `lottie` joins an image's `u` and `p`.
String _joined(String folder, String file) {
  if (folder.isEmpty || file.startsWith('/')) return file;
  return folder.endsWith('/') ? '$folder$file' : '$folder/$file';
}

/// [path] as `lottie` compares paths in an archive: lowercase, without
/// empty or `.` segments, a `..` segment taking the one before it away,
/// and no leading slash.
String _normalized(String path) {
  final segments = <String>[];
  for (final segment in path.toLowerCase().split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..' && segments.isNotEmpty && segments.last != '..') {
      segments.removeLast();
    } else {
      segments.add(segment);
    }
  }
  return segments.join('/');
}
