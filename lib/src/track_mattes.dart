/// Rewrites track mattes into the one form `lottie` draws.
///
/// `lottie` finds a layer's track matte in one place only: the layer right
/// above it. It draws that layer as the matte and nowhere else, and it
/// can only use the matte's alpha, never its brightness. After Effects 2023
/// lets any layer be the matte: Bodymovin then names it by its `ind` in
/// `tp` on the matted layer, and marks the matte layer `td: 1`, which
/// lottie-web never draws on its own. A matte by brightness is a luma
/// matte (`tt` 3, or 4 inverted). So `lottie` mattes a layer with whatever
/// layer sits above it, draws the real matte layer as a layer of its own,
/// and draws a luma-matted layer whole with its matte layer drawn over it.
///
/// [fixTrackMattes] puts a copy of the layer `tp` names right above each
/// layer that names one elsewhere, turns a luma matte whose brightness is
/// its alpha into an alpha matte, and hides a matte layer no layer uses,
/// which lottie-web doesn't draw. Runs after the expression passes, so a
/// copied matte layer carries its baked values.
library;

import 'solid_layers.dart';

/// What [fixTrackMattes] changed in a document.
class TrackMatteResult {
  const TrackMatteResult({
    this.mattesRelinked = 0,
    this.lumaMattesConverted = 0,
    this.matteLayersHidden = 0,
    this.lumaMattesLeft = 0,
  });

  /// Matted layers naming their matte layer with `tp` (After Effects 2023
  /// and later) where `lottie` would take another: a copy of the named
  /// layer now sits right above each, where `lottie` looks for it. A layer
  /// naming a layer that doesn't exist loses its matte, as in lottie-web.
  final int mattesRelinked;

  /// Luma mattes (`tt` 3 and 4) turned into the alpha mattes (`tt` 1 and
  /// 2) that draw the same, since the matte's brightness is its alpha: it
  /// is white and black, any black below any white and made transparent;
  /// a precomp of white layers; a null layer; or a single gray fill or
  /// gradient, its gray made its opacity.
  final int lumaMattesConverted;

  /// Matte layers (`td`) no layer uses as its matte, hidden: lottie-web
  /// never draws a matte layer on its own, `lottie` drew it as a layer.
  final int matteLayersHidden;

  /// Luma mattes left as they are, since no alpha matte draws them the
  /// same: `lottie` draws the matted layer whole, and its matte layer
  /// over it. Only reported.
  final int lumaMattesLeft;

  bool get changed =>
      mattesRelinked > 0 || lumaMattesConverted > 0 || matteLayersHidden > 0;
}

/// Rewrites [doc]'s track mattes in place, in the root and every precomp;
/// see the library documentation.
TrackMatteResult fixTrackMattes(Map<String, dynamic> doc) {
  final fixer = _MatteFixer(doc);
  final layers = doc['layers'];
  if (layers is List) fixer.layers(layers);
  for (final asset in fixer.assets) {
    if (asset is Map && asset['layers'] is List) {
      fixer.layers(asset['layers'] as List);
    }
  }
  return TrackMatteResult(
    mattesRelinked: fixer.relinked,
    lumaMattesConverted: fixer.converted,
    matteLayersHidden: fixer.hidden,
    lumaMattesLeft: fixer.left,
  );
}

class _MatteFixer {
  _MatteFixer(Map<String, dynamic> doc)
    : assets = doc['assets'] is List ? doc['assets'] as List : const [];

  final List<dynamic> assets;
  var relinked = 0;
  var converted = 0;
  var hidden = 0;
  var left = 0;

  void layers(List<dynamic> layers) {
    _relink(layers);
    _convertLumaMattes(layers);
    _hideUnusedMattes(layers);
  }

  /// Puts a copy of the layer each matted layer names in `tp` right above
  /// it, and drops the matte of a layer naming none.
  void _relink(List<dynamic> layers) {
    var nextInd = 1;
    for (final layer in layers) {
      final ind = layer is Map ? layer['ind'] : null;
      if (ind is num && ind >= nextInd) nextInd = ind.floor() + 1;
    }
    final out = <dynamic>[];
    var changed = false;
    for (var i = 0; i < layers.length; i++) {
      final layer = layers[i];
      if (layer is Map &&
          _isSet(layer['tt']) &&
          layer.containsKey('tp') &&
          !_isMatteOfNext(layers, i)) {
        final source = _indexOfInd(layers, layer['tp']);
        if (source == -1) {
          // lottie-web draws it without a matte.
          layer
            ..remove('tt')
            ..remove('tp');
          relinked++;
          changed = true;
        } else if (source != i - 1) {
          // Named still: lottie-web's canvas renderer looks a matte up by
          // `tp`, or else by the matted layer's own `ind` less one.
          layer['tp'] = nextInd;
          out.add(_matteCopy(layers, source, nextInd++));
          relinked++;
          changed = true;
        }
      }
      out.add(layer);
    }
    if (changed) {
      layers
        ..clear()
        ..addAll(out);
    }
  }

  /// A copy of `layers[source]` to use as a matte right above the layer it
  /// mattes, numbered [ind].
  Map<String, dynamic> _matteCopy(List<dynamic> layers, int source, int ind) {
    final original = layers[source] as Map;
    final copy = _copy(original) as Map<String, dynamic>;
    copy['ind'] = ind;
    // Only a matte: lottie-web must not draw it as a layer either.
    copy['td'] = 1;
    // A matte layer's own matte is the layer above the original, which
    // isn't above the copy, so the copy names it. `lottie` can't draw a
    // matte's matte, but lottie-web can.
    if (_isSet(original['tt']) && !original.containsKey('tp')) {
      final above = source > 0 ? layers[source - 1] : null;
      if (above is Map && above['ind'] is num) {
        copy['tp'] = above['ind'];
      } else {
        copy.remove('tt');
      }
    }
    return copy;
  }

  /// Turns each luma matte `lottie` would use into an alpha matte where
  /// one draws the same. Walks the layers from the bottom, as `lottie`
  /// pairs them, so a matte layer's own matte is left alone: `lottie`
  /// never draws it.
  void _convertLumaMattes(List<dynamic> layers) {
    var matteNext = false;
    for (var i = layers.length - 1; i >= 0; i--) {
      final layer = layers[i];
      if (layer is! Map) continue;
      if (matteNext) {
        matteNext = false;
        continue;
      }
      var tt = layer['tt'];
      if ((tt == 3 || tt == 4) && i > 0 && layers[i - 1] is Map) {
        final matte = layers[i - 1] as Map;
        final named = !layer.containsKey('tp') || layer['tp'] == matte['ind'];
        if (named && _lumaAsAlpha(matte)) {
          tt = layer['tt'] = tt == 3 ? 1 : 2;
          converted++;
        } else {
          left++;
        }
      }
      if (tt == 1 || tt == 2) matteNext = true;
    }
  }

  /// Hides each matte layer (`td`) no layer uses as its matte.
  void _hideUnusedMattes(List<dynamic> layers) {
    final used = <int>{};
    for (var i = 0; i < layers.length; i++) {
      final layer = layers[i];
      if (layer is! Map || !_isSet(layer['tt'])) continue;
      used.add(
        layer.containsKey('tp') ? _indexOfInd(layers, layer['tp']) : i - 1,
      );
    }
    for (var i = 0; i < layers.length; i++) {
      final layer = layers[i];
      if (layer is! Map || !_isSet(layer['td']) || used.contains(i)) {
        continue;
      }
      if (layer['hd'] == true) continue;
      layer['hd'] = true;
      hidden++;
    }
  }

  // --- Luma to alpha --------------------------------------------------

  /// Rewrites [matte] so its alpha is the brightness a luma matte takes
  /// from it, when one can be: returns false, changing nothing, when not.
  bool _lumaAsAlpha(Map matte) {
    if (_hasDropShadow(matte)) return false;
    // A matte that `lottie` or lottie-web also draws as a layer can only
    // be used unchanged.
    final changeable = _isSet(matte['td']) && matte['hd'] != true;
    switch (matte['ty']) {
      case 3:
        // A null layer draws nothing: no brightness, no alpha.
        return true;
      case 1:
        return _solidAsAlpha(matte, changeable);
      case 4:
        final shapes = matte['shapes'];
        return _shapesAsAlpha(shapes is List ? shapes : const [], changeable);
      case 0:
        return _isWhitePrecomp(matte, const {});
    }
    return false;
  }

  /// A solid layer of white; of black, which turns transparent; or of a
  /// gray, which becomes a shape layer whose fill takes the gray as its
  /// opacity: `lottie` applies a solid's opacity twice, so the solid would
  /// come out as its square.
  bool _solidAsAlpha(Map layer, bool changeable) {
    final level = _hexGray(layer['sc']);
    if (level == 1) return true;
    if (level == null || !changeable) return false;
    if (level == 0) {
      final ks = layer['ks'];
      if (ks is! Map) return false;
      return _scaleOpacity(ks, 'o', 0) &&
          _scaleOpacity(ks, 'o', 0, apply: true);
    }
    // One gray fill, which [_shapesAsAlpha] always takes.
    return solidAsShapeLayer(layer) &&
        _shapesAsAlpha(layer['shapes'] as List, changeable);
  }

  /// A shape layer's paints, bottom to top: each white, or black below
  /// every white one; or a single gray fill or gradient.
  bool _shapesAsAlpha(List<dynamic> shapes, bool changeable) {
    final paints = <_Paint>[];
    var repeats = false;
    if (!_collectPaints(shapes, paints, () => repeats = true)) return false;
    if (paints.every((p) => p.level == 1)) return true;
    if (!changeable) return false;

    final blackWhite = paints.every((p) => p.level == 0 || p.level == 1);
    if (blackWhite) {
      final firstWhite = paints.indexWhere((p) => p.level == 1);
      // A repeater draws its copies over each other.
      if (firstWhite != -1 &&
          (repeats || paints.skip(firstWhite).any((p) => p.level == 0))) {
        return false;
      }
      for (final paint in paints) {
        if (paint.level == 0 && !_scaleOpacity(paint.item, 'o', 0)) {
          return false;
        }
      }
      for (final paint in paints) {
        if (paint.level == 0) {
          _scaleOpacity(paint.item, 'o', 0, apply: true);
        }
      }
      return true;
    }

    // One paint drawn once: its alpha can take its own brightness.
    if (paints.length != 1 || repeats) return false;
    final paint = paints.single;
    if (paint.level case final level?) {
      return _scaleOpacity(paint.item, 'o', level) &&
          _scaleOpacity(paint.item, 'o', level, apply: true);
    }
    return _gradientOpacityFromGray(paint.item);
  }

  /// Adds [shapes]' visible paints to [paints] in the order they're drawn,
  /// bottom first. False when a paint's color isn't the same gray all the
  /// time, or one is something else this can't read.
  bool _collectPaints(
    List<dynamic> shapes,
    List<_Paint> paints,
    void Function() onRepeater,
  ) {
    // The first item of a group is drawn on top.
    for (final item in shapes.reversed) {
      if (item is! Map || item['hd'] == true) continue;
      switch (item['ty']) {
        case 'gr':
          final items = item['it'];
          if (items is List && !_collectPaints(items, paints, onRepeater)) {
            return false;
          }
        case 'rp':
          onRepeater();
        case 'fl' || 'st':
          final level = _colorGray(item['c']);
          if (level == null) return false;
          paints.add(_Paint(item, level));
        case 'gf' || 'gs':
          final levels = _gradientGrays(item['g']);
          if (levels == null) return false;
          paints.add(_Paint(item, levels.length == 1 ? levels.single : null));
      }
    }
    return true;
  }

  /// A precomp whose layers draw nothing but white, all the way down.
  bool _isWhitePrecomp(Map layer, Set<String> seen) {
    final id = layer['refId'];
    if (id is! String || seen.contains(id)) return false;
    final asset = assets.whereType<Map>().where((a) => a['id'] == id);
    if (asset.isEmpty || asset.first['layers'] is! List) return false;
    for (final inner in asset.first['layers'] as List) {
      if (inner is! Map || inner['hd'] == true) continue;
      if (_hasDropShadow(inner)) return false;
      final white = switch (inner['ty']) {
        3 => true,
        1 => _hexGray(inner['sc']) == 1,
        4 => _shapesAsAlpha(
          inner['shapes'] is List ? inner['shapes'] as List : const [],
          false,
        ),
        0 => _isWhitePrecomp(inner, {...seen, id}),
        _ => false,
      };
      if (!white) return false;
    }
    return true;
  }
}

/// A fill, stroke or gradient of a matte, and its gray level: 1 for white,
/// 0 for black, `null` for a gradient of more than one gray.
class _Paint {
  _Paint(this.item, this.level);
  final Map item;
  final num? level;
}

/// The one gray a color property (`c`) holds at every keyframe, from 0 to
/// 1, or `null` when it holds a color or more than one gray.
num? _colorGray(dynamic property) {
  final levels = <num>{};
  if (!_eachValue(property, (value) {
    final level = value is List && value.length >= 3
        ? _gray(value[0], value[1], value[2])
        : null;
    if (level == null) return false;
    levels.add(level);
    return true;
  })) {
    return null;
  }
  return levels.length == 1 ? levels.single : null;
}

/// The grays a gradient's color stops hold at every keyframe — one when
/// they're all the same — or `null` when a stop isn't gray, or the stops
/// already have opacity, or there's an expression.
Set<num>? _gradientGrays(dynamic gradient) {
  if (gradient is! Map) return null;
  final count = gradient['p'];
  if (count is! num || count < 1) return null;
  final levels = <num>{};
  final ok = _eachValue(gradient['k'], (value) {
    if (value is! List || value.any((e) => e is! num)) return false;
    // Opacity stops after the colors: a luma matte multiplies them by the
    // brightness, which no list of stops holds.
    if (value.length != count * 4) return false;
    for (var stop = 0; stop < count; stop++) {
      final level = _gray(
        value[stop * 4 + 1],
        value[stop * 4 + 2],
        value[stop * 4 + 3],
      );
      if (level == null) return false;
      levels.add(level);
    }
    return true;
  });
  return ok ? levels : null;
}

/// Gives a gray gradient's stops their brightness as opacity, the alpha
/// a luma matte takes from them. Needs two stops at least: `lottie`
/// draws a one-stop gradient its own way.
bool _gradientOpacityFromGray(Map item) {
  final gradient = item['g'] as Map;
  final count = (gradient['p'] as num).toInt();
  if (count < 2) return false;
  _eachValue(gradient['k'], (value) {
    final stops = value as List;
    for (var stop = 0; stop < count; stop++) {
      stops.addAll([
        stops[stop * 4],
        _gray(stops[stop * 4 + 1], stops[stop * 4 + 2], stops[stop * 4 + 3])!,
      ]);
    }
    return true;
  });
  return true;
}

/// Calls [visit] with each value of an animatable [property]: its static
/// value, or each keyframe's start and end. False when [visit] returns
/// false for one, or [property] has an expression `lottie` won't run but
/// lottie-web would, or no value.
bool _eachValue(dynamic property, bool Function(dynamic value) visit) {
  if (property is! Map || property['x'] is String) return false;
  if (!property.containsKey('k')) return false;
  final k = property['k'];
  if (k is List && k.isNotEmpty && k.first is Map) {
    for (final keyframe in k) {
      if (keyframe is! Map) return false;
      for (final key in const ['s', 'e']) {
        final value = keyframe[key];
        if (value != null && !visit(value)) return false;
      }
    }
    return true;
  }
  return visit(k);
}

/// Multiplies the opacity `owner[key]` by [factor] when [apply], or tells
/// whether it can be. A missing opacity is a full one.
bool _scaleOpacity(Map owner, String key, num factor, {bool apply = false}) {
  final property = owner[key];
  if (property == null) {
    if (apply) owner[key] = <String, dynamic>{'a': 0, 'k': 100 * factor};
    return true;
  }
  if (property is! Map || property['x'] is String) return false;
  if (property.containsKey('sid')) return false;
  num scale(num value) => value * factor;
  final k = property['k'];
  if (k is num) {
    if (apply) property['k'] = scale(k);
    return true;
  }
  if (k is List && k.isNotEmpty && k.every((e) => e is num)) {
    if (apply) property['k'] = [for (final e in k) scale(e as num)];
    return true;
  }
  if (k is List && k.isNotEmpty && k.every((e) => e is Map)) {
    for (final keyframe in k.cast<Map>()) {
      for (final end in const ['s', 'e']) {
        final value = keyframe[end];
        if (value == null) continue;
        if (value is num) {
          if (apply) keyframe[end] = scale(value);
        } else if (value is List && value.every((e) => e is num)) {
          if (apply) keyframe[end] = [for (final e in value) scale(e as num)];
        } else {
          return false;
        }
      }
    }
    return true;
  }
  return false;
}

/// The gray level of a color, from 0 to 1, or `null` when it isn't gray.
/// Channels apart by less than half a step of 255 count as the same.
num? _gray(dynamic r, dynamic g, dynamic b) {
  if (r is! num || g is! num || b is! num) return null;
  final low = [r, g, b].reduce((x, y) => x < y ? x : y);
  final high = [r, g, b].reduce((x, y) => x > y ? x : y);
  if (high - low > 0.5 / 255) return null;
  final level = (r + g + b) / 3;
  if (level >= 1 - 0.5 / 255) return 1;
  if (level <= 0.5 / 255) return 0;
  return level;
}

/// The gray level of a solid's `#rrggbb` color, or `null`.
num? _hexGray(dynamic color) {
  if (color is! String) return null;
  final hex = color.startsWith('#') ? color.substring(1) : color;
  if (hex.length != 6) return null;
  int? channel(int i) => int.tryParse(hex.substring(i, i + 2), radix: 16);
  final r = channel(0), g = channel(2), b = channel(4);
  if (r == null || g == null || b == null) return null;
  return _gray(r / 255, g / 255, b / 255);
}

bool _hasDropShadow(Map layer) {
  final effects = layer['ef'];
  return effects is List && effects.any((e) => e is Map && e['ty'] == 25);
}

/// Whether [layers] holds a layer right below `layers[i]` that uses it as
/// its matte.
bool _isMatteOfNext(List<dynamic> layers, int i) {
  if (i + 1 >= layers.length) return false;
  final next = layers[i + 1];
  final layer = layers[i];
  if (next is! Map || !_isSet(next['tt']) || layer is! Map) return false;
  return !next.containsKey('tp') || next['tp'] == layer['ind'];
}

/// The index of the first layer numbered [ind], or -1, as lottie-web finds
/// the layer `tp` names.
int _indexOfInd(List<dynamic> layers, dynamic ind) {
  if (ind is! num) return -1;
  return layers.indexWhere((l) => l is Map && l['ind'] == ind);
}

/// Whether a flag or mode is set: a non-zero number or `true`.
bool _isSet(dynamic value) => value == true || (value is num && value != 0);

/// A deep copy of a JSON value.
dynamic _copy(dynamic value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries) '${entry.key}': _copy(entry.value),
    };
  }
  if (value is List) return [for (final e in value) _copy(e)];
  return value;
}
