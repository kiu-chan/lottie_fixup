/// Undoes the changes lottie-web makes to the animation data it plays, for
/// a file saved from a page or tool that loaded it with lottie-web first.
///
/// Before playing an animation, lottie-web's data manager completes it in
/// place (`completeData`): it turns the in/out tangents of every path in a
/// shape layer, and of every mask, from offsets relative to their vertex
/// into absolute points, marks each such layer `"completed": true`, gives
/// each precomp layer a copy of its precomp's layers, and marks the
/// document `"__complete": true` so it's never completed twice. A page or
/// tool that saves that object again saves those changes too — LottieFiles
/// does when you download an animation after changing its color palette
/// (lottie-flutter issue #359). lottie-web skips a completed document, so
/// it still plays it right; every other player, `lottie` included, reads
/// the tangents as relative ones again and draws every curve wrong, each
/// handle pushed off by its vertex's own position, so shapes balloon into
/// blobs.
library;

/// The version from which lottie-web completes glyph shapes as well
/// (`checkChars` in its data manager).
const List<int> _glyphsCompletedFrom = [4, 7, 99];

/// Restores the data lottie-web changed in [doc], in place: every layer it
/// marked completed gets relative tangents back, loses that mark and, if
/// it's a precomp layer, the copy of its precomp's layers; and when [doc]
/// itself is marked complete, so do the glyphs lottie-web completed (those
/// of Bodymovin 4.7.99 or later, as lottie-web only completes those), which
/// also lose the empty item lottie-web appends to each. The marks go too,
/// so lottie-web completes the result again when it plays it. Returns how
/// many layers and glyphs were restored.
int restoreLottieWebData(Map<String, dynamic> doc) {
  var restored = 0;

  void restoreLayers(dynamic layers) {
    if (layers is! List) return;
    for (final layer in layers) {
      if (layer is! Map || layer['completed'] != true) continue;
      layer.remove('completed');
      restored++;
      // lottie-web converts masks only when the layer says it has some.
      if (_isTruthy(layer['hasMask']) && layer['masksProperties'] is List) {
        for (final mask in layer['masksProperties'] as List) {
          if (mask is Map) _relativizePathProperty(mask['pt']);
        }
      }
      switch (layer['ty']) {
        case 0:
          // A copy of the precomp's layers, already completed. `lottie`
          // reads the precomp itself through `refId`.
          layer.remove('layers');
        case 4:
          _relativizeShapes(layer['shapes']);
      }
    }
  }

  restoreLayers(doc['layers']);
  final assets = doc['assets'];
  if (assets is List) {
    for (final asset in assets) {
      if (asset is Map) restoreLayers(asset['layers']);
    }
  }

  if (doc['__complete'] == true) {
    doc.remove('__complete');
    final chars = doc['chars'];
    final glyphsCompleted = !_isOlderThan(doc['v'], _glyphsCompletedFrom);
    if (chars is List) {
      for (final char in chars) {
        if (char is! Map || char['data'] is! Map) continue;
        final data = char['data'] as Map;
        final shapes = data['shapes'];
        if (glyphsCompleted && shapes is List) {
          _relativizeShapes(shapes);
          // Appended by lottie-web to every shape glyph; no Bodymovin type.
          shapes.removeWhere((s) => s is Map && s['ty'] == 'no');
          restored++;
        }
        // A copy of a precomp glyph's layers, like a precomp layer's.
        if (char['t'] == 1) data.remove('layers');
      }
    }
  }
  return restored;
}

/// JavaScript truthiness of a JSON value.
bool _isTruthy(dynamic value) =>
    value != null &&
    value != false &&
    value != 0 &&
    value != '' &&
    !(value is double && value.isNaN);

/// Whether the Bodymovin [version] is older than [minimum], compared the way
/// lottie-web's `checkVersion` compares them: part by part as numbers, a
/// missing version counting as the newest. A part that isn't a number
/// compares as neither older nor newer.
bool _isOlderThan(dynamic version, List<int> minimum) {
  if (version == null) return false;
  final parts = '$version'.split('.');
  for (var i = 0; i < minimum.length; i++) {
    final part = i < parts.length ? num.tryParse(parts[i]) : null;
    if (part == null) continue;
    if (minimum[i] > part) return true;
    if (part > minimum[i]) return false;
  }
  return false;
}

/// Turns the paths of every path item in [shapes] (and in nested groups)
/// back into relative tangents, as lottie-web's `completeShapes` made them
/// absolute.
void _relativizeShapes(dynamic shapes) {
  if (shapes is! List) return;
  for (final item in shapes) {
    if (item is! Map) continue;
    if (item['ty'] == 'sh') {
      _relativizePathProperty(item['ks']);
    } else if (item['ty'] == 'gr') {
      _relativizeShapes(item['it']);
    }
  }
}

/// A path property's static path, or each keyframe's start and end path —
/// the first entry of their one-element lists — the same paths lottie-web
/// converts.
void _relativizePathProperty(dynamic property) {
  if (property is! Map) return;
  final k = property['k'];
  if (k is Map && _isTruthy(k['i'])) {
    _relativize(k);
  } else if (k is List) {
    for (final keyframe in k) {
      if (keyframe is! Map) continue;
      for (final key in const ['s', 'e']) {
        final value = keyframe[key];
        if (value is List && value.isNotEmpty) _relativize(value.first);
      }
    }
  }
}

/// Subtracts each vertex from its in and out tangent, undoing lottie-web's
/// `convertPathsToAbsoluteValues`.
void _relativize(dynamic path) {
  if (path is! Map) return;
  final vertices = path['v'];
  final ins = path['i'];
  final outs = path['o'];
  if (vertices is! List || ins is! List || outs is! List) return;
  for (var j = 0; j < ins.length && j < vertices.length; j++) {
    final vertex = vertices[j];
    if (vertex is! List || vertex.length < 2) continue;
    for (final tangents in [ins, outs]) {
      if (j >= tangents.length) continue;
      final tangent = tangents[j];
      if (tangent is! List || tangent.length < 2) continue;
      for (var axis = 0; axis < 2; axis++) {
        final t = tangent[axis];
        final v = vertex[axis];
        if (t is num && v is num) tangent[axis] = t - v;
      }
    }
  }
}
