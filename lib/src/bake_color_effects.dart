/// Bakes the Fill and Tint layer effects into the colors their layer
/// paints, so `lottie` draws the colors After Effects does.
///
/// `lottie` reads only Gaussian Blur and Drop Shadow out of a layer's
/// effects (see `stripUnsupportedEffects`), so a layer with a Fill
/// (`"ty": 21`) or a Tint (`"ty": 20`) keeps its own colors, while
/// lottie-web and Skia's Skottie draw both as color filters over the
/// layer. Each only changes colors — a Fill paints every pixel one color,
/// at the opacity it gives; a Tint maps black and white to two colors and
/// the grays between them in proportion, mixed in by its amount — so the
/// same change made to the colors the layer is drawn in draws the same:
///
///  * a shape layer's fills, strokes and gradients;
///  * a solid's color — or, under a Fill at partial opacity or with an
///    animated color, the fill of the shape layer the solid becomes, which
///    `lottie` fades once where it fades a solid twice;
///  * a text layer's fill and stroke colors, and those its animators set;
///  * every layer a precomp shows (in a copy of the precomp when another
///    layer shows it too), and the drop shadows they cast.
///
/// A Fill's opacity multiplies the layer's own (`ks.o`). After Effects
/// fades the layer as a whole, while `lottie` fades its shapes (a
/// precomp's layers) one by one, so where they overlap they show through
/// each other — as under any layer opacity — unless the app sets
/// `LottieOptions(enableApplyingOpacityToLayers: true)`. A baked effect is
/// removed — or, when an expression left in the file reads it (see
/// `effectsReadByExpressions`), made a disabled group of its values that no
/// player draws over the colors it already changed.
///
/// An effect is baked only when the colors come out as After Effects draws
/// them; one that wouldn't is listed in
/// [ColorEffectBakeResult.skippedEffects] and left to
/// `stripUnsupportedEffects`, as before:
///
///  * a Fill that fills a mask or is inverted (`Fill Mask`, `All Masks`,
///    `Invert`), which lottie-web doesn't draw either;
///  * an effect after another one `lottie` can't draw (an expression
///    control aside), or after a drop shadow or blur, whose pixels it would
///    change too;
///  * a Tint over colors that aren't gray — After Effects, lottie-web and
///    Skottie each weigh red, green and blue differently into the
///    brightness it maps — unless it maps black and white to one color;
///  * a Tint with animated values, a Fill whose opacity and layer opacity
///    are both animated, a Fill with an animated color over a gradient or
///    text, or a value still holding an expression;
///  * an image layer, a precomp showing one, or a layer in a precomp
///    blended in a mode other than normal.
///
/// A disabled effect (`"en": 0`) isn't drawn by After Effects, so it isn't
/// baked. Runs after the expression passes, so an expression driving an
/// effect's value is baked by then, and before `fixTrackMattes`, which
/// reads the colors of a luma matte.
library;

import 'normalize_document.dart' show readableValue;
import 'solid_layers.dart';
import 'strip_unsupported_effects.dart'
    show effectsReadByExpressions, keepValuesOnly;

/// Result of one [bakeColorEffects] call.
class ColorEffectBakeResult {
  const ColorEffectBakeResult({
    this.effectsBaked = 0,
    this.skippedEffects = const [],
  });

  /// Fill and Tint effects baked into the colors of their layer (or of the
  /// precomp it shows), and removed from it.
  final int effectsBaked;

  /// One `nm=<layer>: <effect> (<reason>)` for each enabled Fill or Tint
  /// that can't be baked exactly, and so goes the way of every effect
  /// `lottie` can't draw (see `stripUnsupportedEffects`).
  final List<String> skippedEffects;

  bool get changed => effectsBaked > 0;
}

/// Bakes every Fill and Tint layer effect in [doc] it can, in place,
/// across the root layers and every precomp's; see the library
/// documentation.
ColorEffectBakeResult bakeColorEffects(Map<String, dynamic> doc) {
  final baker = _Baker(doc)..run();
  return ColorEffectBakeResult(
    effectsBaked: baker.baked,
    skippedEffects: baker.skipped,
  );
}

const _tintType = 20;
const _fillType = 21;
const _dropShadowType = 25;

/// Thrown, with the reason, when an effect can't be baked exactly.
class _Skip implements Exception {
  const _Skip(this.reason);
  final String reason;
}

/// The change of color one Fill or Tint makes.
class _Recolor {
  _Recolor.fill(Map<String, dynamic> this.color)
    : black = const [],
      white = const [],
      amount = 1;

  _Recolor.tint(this.black, this.white, this.amount) : color = null;

  /// A Fill's color, animated or not: what every color becomes.
  final Map<String, dynamic>? color;

  /// A Tint's colors for black and for white (red, green, blue, 0 to 1).
  final List<num> black, white;

  /// How much of the tinted color a Tint mixes in, 0 to 1.
  final num amount;

  bool get isFill => color != null;

  /// Whether a Fill's color changes over time.
  bool get isAnimatedFill {
    final k = color?['k'];
    return k is List && k.isNotEmpty && k.first is Map;
  }

  /// [rgb] (0 to 1) as the effect leaves it, or `null` when that depends
  /// on more than the color: the brightness of a color that isn't gray,
  /// or the time, for an animated Fill color.
  List<num>? map(List<num> rgb) {
    if (isFill) {
      final k = color!['k'];
      return k is List && k.every((e) => e is num)
          ? _unit(k.cast<num>())
          : null;
    }
    if (amount == 0) return rgb;
    num level = 0;
    if (!_sameColor(black, white)) {
      final gray = _gray(rgb);
      if (gray == null) return null;
      level = gray;
    }
    return [
      for (var i = 0; i < 3; i++)
        _round(
          rgb[i] + (black[i] + (white[i] - black[i]) * level - rgb[i]) * amount,
        ),
    ];
  }
}

class _Baker {
  _Baker(this.doc) : _read = effectsReadByExpressions(doc) {
    final assets = doc['assets'];
    if (assets is List) {
      for (final asset in assets) {
        if (asset is! Map) continue;
        final id = asset['id'];
        if (id is String) _assetIds.add(id);
        if (id is String && asset['layers'] is List) precomps[id] = asset;
      }
    }
    _countShown(doc['layers']);
    for (final precomp in precomps.values) {
      _countShown(precomp['layers']);
    }
  }

  final Map<String, dynamic> doc;

  /// Whether an expression left in [doc] reads an effect.
  final bool Function(Map effect) _read;

  /// Precomp assets by id.
  final precomps = <String, Map>{};

  /// Every asset id, precomp or not.
  final _assetIds = <String>{};

  /// How many precomp layers show each precomp.
  final _shown = <String, int>{};

  /// Precomps whose own layers' effects are baked, or being baked.
  final _started = <String>{};

  /// Precomps being recolored, from the outermost in.
  final _recoloring = <String>{};

  var baked = 0;
  final skipped = <String>[];

  void _countShown(dynamic layers) {
    if (layers is! List) return;
    for (final layer in layers) {
      if (layer is Map && layer['ty'] == 0 && layer['refId'] is String) {
        final id = layer['refId'] as String;
        _shown[id] = (_shown[id] ?? 0) + 1;
      }
    }
  }

  void run() {
    for (final id in precomps.keys.toList()) {
      _bakePrecomp(id);
    }
    _bakeLayers(doc['layers']);
  }

  /// Bakes the effects of [id]'s own layers, once: before an effect on a
  /// layer showing it recolors what they draw.
  void _bakePrecomp(String id) {
    final precomp = precomps[id];
    if (precomp == null || !_started.add(id)) return;
    _bakeLayers(precomp['layers']);
  }

  void _bakeLayers(dynamic layers) {
    if (layers is! List) return;
    for (final layer in layers) {
      if (layer is Map) _bakeLayer(layer);
    }
  }

  void _bakeLayer(Map layer) {
    final effects = layer['ef'];
    if (effects is! List ||
        !effects.any((e) => e is Map && _isColorEffect(e) && _enabled(e))) {
      return;
    }
    // A hidden layer, or a null, camera or audio one, draws nothing.
    if (_isSet(layer['hd']) || !const {0, 1, 2, 4, 5}.contains(layer['ty'])) {
      return;
    }
    final ref = layer['ty'] == 0 ? layer['refId'] : null;
    if (ref is String) _bakePrecomp(ref);

    final done = <Map>[];
    // An effect drawn before, whose pixels a Fill or Tint would change too.
    String? before;
    for (final effect in effects) {
      if (effect is! Map || !_enabled(effect)) continue;
      if (!_isColorEffect(effect)) {
        if (!_isControl(effect)) before ??= _effectName(effect);
        continue;
      }
      final problem = before != null ? 'after $before' : _bake(layer, effect);
      if (problem == null) {
        done.add(effect);
        baked++;
      } else {
        skipped.add('nm=${layer['nm']}: ${_effectName(effect)} ($problem)');
        before ??= _effectName(effect);
      }
    }
    if (done.isEmpty) return;
    effects.removeWhere((e) {
      if (!done.any((d) => identical(d, e))) return false;
      if (!_read(e as Map)) return true;
      keepValuesOnly(e);
      return false;
    });
    if (effects.isEmpty) layer.remove('ef');
  }

  /// Bakes [effect] into what [layer] draws, or leaves both as they are
  /// and returns why it can't.
  String? _bake(Map layer, Map effect) {
    try {
      final _Recolor recolor;
      Map<String, dynamic>? opacity;
      if (effect['ty'] == _fillType) {
        (recolor, opacity) = _readFill(effect);
      } else {
        recolor = _readTint(effect);
      }
      // Every check runs before anything changes.
      for (final apply in const [false, true]) {
        _recolorLayer(layer, recolor, apply: apply, inner: false);
        if (opacity != null) _multiplyOpacity(layer, opacity, apply: apply);
      }
      return null;
    } on _Skip catch (skip) {
      return skip.reason;
    }
  }

  // --- Reading the effects ----------------------------------------------

  /// A Fill's color, and its opacity when that isn't full. lottie-web and
  /// Skottie read its values by position: Fill Mask, All Masks, Color,
  /// Invert, Horizontal and Vertical Feather, Opacity.
  (_Recolor, Map<String, dynamic>?) _readFill(Map effect) {
    final values = effect['ef'];
    if (values is! List || values.length < 7) {
      throw const _Skip('unreadable values');
    }
    for (final i in const [0, 1, 3]) {
      if (_staticNumber(_control(values, i, color: false)) != 0) {
        throw _Skip(i == 3 ? 'inverted' : 'fills a mask');
      }
    }
    final color = _control(values, 2, color: true);
    final opacity = _control(values, 6, color: false);
    final k = opacity['k'];
    final fixed = k is List && k.isNotEmpty && k.first is Map ? null : k;
    if (fixed != null && _firstNumber(fixed)! >= 1) {
      return (_Recolor.fill(color), null);
    }
    return (_Recolor.fill(color), opacity);
  }

  /// A Tint's colors for black and white, and its amount. lottie-web and
  /// Skottie read its values by position: Map Black To, Map White To,
  /// Amount to Tint (in percent).
  _Recolor _readTint(Map effect) {
    final values = effect['ef'];
    if (values is! List || values.length < 3) {
      throw const _Skip('unreadable values');
    }
    final black = _staticColor(_control(values, 0, color: true));
    final white = _staticColor(_control(values, 1, color: true));
    final amount = _staticNumber(_control(values, 2, color: false)) / 100;
    return _Recolor.tint(black, white, amount.clamp(0, 1));
  }

  /// The animatable value of an effect's [index]th control, as `lottie`
  /// reads one in a color (or else a number) it draws.
  Map<String, dynamic> _control(
    List<dynamic> values,
    int index, {
    required bool color,
  }) {
    final entry = index < values.length ? values[index] : null;
    final property = entry is Map ? entry['v'] : null;
    if (property is Map && property['x'] is String) {
      throw const _Skip('an expression');
    }
    return readableValue(property, color: color) ??
        (throw const _Skip('unreadable values'));
  }

  num _staticNumber(Map<String, dynamic> property) {
    final k = property['k'];
    if (k is List && k.isNotEmpty && k.first is Map) {
      throw const _Skip('animated values');
    }
    return _firstNumber(k) ?? (throw const _Skip('unreadable values'));
  }

  List<num> _staticColor(Map<String, dynamic> property) {
    final k = property['k'];
    if (k is List && k.isNotEmpty && k.first is Map) {
      throw const _Skip('animated values');
    }
    if (k is! List || k.length < 3 || k.any((e) => e is! num)) {
      throw const _Skip('unreadable values');
    }
    return _unit(k.cast<num>());
  }

  // --- Recoloring -------------------------------------------------------

  /// Recolors what [layer] draws, with [apply]; without, only throws
  /// [_Skip] when it couldn't. An [inner] layer is one a recolored precomp
  /// shows: the drop shadow it casts is recolored too, and a blend mode
  /// would blend the new colors differently.
  void _recolorLayer(
    Map layer,
    _Recolor recolor, {
    required bool apply,
    required bool inner,
  }) {
    if (inner) {
      final mode = layer['bm'];
      if (mode is num && mode != 0) {
        throw const _Skip('a layer in its precomp has a blend mode');
      }
      final effects = layer['ef'];
      if (effects is List) {
        for (final effect in effects) {
          if (effect is! Map || effect['ty'] != _dropShadowType) continue;
          final values = effect['ef'];
          if (values is! List) continue;
          for (final value in values) {
            // `lottie` finds a drop shadow's color by its name.
            if (value is Map && value['nm'] == 'Shadow Color') {
              _recolorColor(value, 'v', recolor, apply);
            }
          }
        }
      }
    }
    switch (layer['ty']) {
      case 0:
        _recolorPrecomp(layer, recolor, apply);
      case 1:
        _recolorSolid(layer, recolor, apply);
      case 2:
        throw const _Skip('an image');
      case 4:
        _recolorShapes(layer['shapes'], recolor, apply);
      case 5:
        _recolorText(layer, recolor, apply);
    }
  }

  /// Recolors every layer the precomp [layer] shows, in a copy of the
  /// precomp when another layer shows it too.
  void _recolorPrecomp(Map layer, _Recolor recolor, bool apply) {
    final id = layer['refId'];
    var precomp = id is String ? precomps[id] : null;
    if (precomp == null) return;
    if (!_recoloring.add(id as String)) {
      throw const _Skip('a precomp that shows itself');
    }
    try {
      if (apply && (_shown[id] ?? 0) > 1) precomp = _copyPrecomp(layer, id);
      for (final inner in precomp['layers'] as List) {
        // A matte layer only lends its pixels to the layer below it.
        if (inner is! Map || _isSet(inner['hd']) || _isSet(inner['td'])) {
          continue;
        }
        _recolorLayer(inner, recolor, apply: apply, inner: true);
      }
    } finally {
      _recoloring.remove(id);
    }
  }

  /// Makes [layer] show a copy of the precomp [id] of its own.
  Map _copyPrecomp(Map layer, String id) {
    final copy = _copy(precomps[id]) as Map<String, dynamic>;
    var n = 1;
    while (_assetIds.contains('${id}_$n')) {
      n++;
    }
    final copyId = '${id}_$n';
    copy['id'] = copyId;
    (doc['assets'] as List).add(copy);
    _assetIds.add(copyId);
    precomps[copyId] = copy;
    _started.add(copyId);
    _shown[id] = _shown[id]! - 1;
    _shown[copyId] = 1;
    // The precomps the copy shows are shown once more.
    _countShown(copy['layers']);
    layer['refId'] = copyId;
    return copy;
  }

  void _recolorShapes(dynamic items, _Recolor recolor, bool apply) {
    if (items is! List) return;
    for (final item in items) {
      if (item is! Map || _isSet(item['hd'])) continue;
      final type = item['ty'];
      if (type == 'gr') {
        _recolorShapes(item['it'], recolor, apply);
        continue;
      }
      if (!const {'fl', 'st', 'gf', 'gs'}.contains(type)) continue;
      final mode = item['bm'];
      if (mode is num && mode != 0) {
        throw const _Skip('a fill or stroke has a blend mode');
      }
      if (type == 'fl' || type == 'st') {
        _recolorColor(item, 'c', recolor, apply);
      } else {
        _recolorGradient(item, recolor, apply);
      }
    }
  }

  /// Recolors the animatable color `owner[key]`: a Fill replaces it, a
  /// Tint maps each of its values.
  void _recolorColor(Map owner, String key, _Recolor recolor, bool apply) {
    final property = owner[key];
    if (property == null) return;
    if (recolor.isFill) {
      if (apply) owner[key] = _withIndexOf(_copy(recolor.color), property);
      return;
    }
    if (property is! Map) throw const _Skip('unreadable colors');
    if (property['x'] is String) throw const _Skip('a color expression');
    if (property.containsKey('sid')) throw const _Skip('a color from a slot');
    _mapValues(property, apply, (value) {
      if (value.length < 3 || value.any((e) => e is! num)) {
        throw const _Skip('unreadable colors');
      }
      final channels = value.cast<num>();
      // `lottie` reads a color as 0 to 255 when a channel is above 1.
      final scale = channels.take(3).any((c) => c > 1) ? 255 : 1;
      final rgb = [for (final c in channels.take(3)) c / scale];
      final mapped =
          recolor.map(rgb) ?? (throw const _Skip("colors that aren't gray"));
      return [
        ...mapped,
        for (final alpha in channels.skip(3))
          scale == 255 && alpha > 1 ? _round(alpha / 255) : alpha,
      ];
    });
  }

  /// Recolors the color stops of a gradient fill or stroke, leaving its
  /// opacity stops as they are.
  void _recolorGradient(Map item, _Recolor recolor, bool apply) {
    final gradient = item['g'];
    if (gradient is! Map) return;
    final count = gradient['p'];
    final property = gradient['k'];
    if (count is! num || property is! Map) {
      throw const _Skip('unreadable gradients');
    }
    if (property['x'] is String) throw const _Skip('a gradient expression');
    if (property.containsKey('sid')) {
      throw const _Skip('a gradient from a slot');
    }
    _mapValues(property, apply, (stops) {
      if (stops.any((e) => e is! num) || stops.length < count * 4) {
        throw const _Skip('unreadable gradients');
      }
      final mapped = [...stops.cast<num>()];
      for (var stop = 0; stop < count; stop++) {
        final at = stop * 4 + 1;
        final rgb = mapped.sublist(at, at + 3);
        final color =
            recolor.map(rgb) ??
            (throw _Skip(
              recolor.isFill
                  ? 'an animated color over a gradient'
                  : "colors that aren't gray",
            ));
        mapped.setRange(at, at + 3, color);
      }
      return mapped;
    });
  }

  /// Recolors a solid's `#rrggbb` (or `#aarrggbb`) color.
  void _recolorSolid(Map layer, _Recolor recolor, bool apply) {
    final color = layer['sc'];
    if (color is! String) return;
    final hex = color.startsWith('#') ? color.substring(1) : '';
    if ((hex.length != 6 && hex.length != 8) ||
        int.tryParse(hex, radix: 16) == null) {
      throw const _Skip('an unreadable solid color');
    }
    if (recolor.isAnimatedFill) {
      // A solid's color can't change over time; the fill of the shape layer
      // it becomes can.
      if (!solidAsShapeLayer(layer, apply: false)) {
        throw const _Skip('an unreadable solid size');
      }
      if (apply) {
        solidAsShapeLayer(layer);
        _recolorShapes(layer['shapes'], recolor, apply);
      }
      return;
    }
    final alpha = hex.substring(0, hex.length - 6);
    final rgb = [
      for (var i = hex.length - 6; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16) / 255,
    ];
    final mapped =
        recolor.map(rgb) ?? (throw const _Skip("colors that aren't gray"));
    if (apply) layer['sc'] = '#$alpha${mapped.map(_hexByte).join()}';
  }

  /// Recolors a text layer's fill and stroke colors in every document it
  /// shows, and the ones its animators set.
  void _recolorText(Map layer, _Recolor recolor, bool apply) {
    final text = layer['t'];
    if (text is! Map) return;
    final document = text['d'];
    final keyframes = document is Map ? document['k'] : null;
    if (keyframes is List) {
      for (final keyframe in keyframes) {
        final style = keyframe is Map ? keyframe['s'] : null;
        if (style is! Map) continue;
        for (final key in const ['fc', 'sc']) {
          final value = style[key];
          if (value is! List) continue;
          if (value.length < 3 || value.any((e) => e is! num)) {
            throw const _Skip('unreadable colors');
          }
          // `lottie` reads a text color as 0 to 1, always.
          final channels = value.cast<num>();
          final mapped =
              recolor.map(channels.take(3).toList()) ??
              (throw _Skip(
                recolor.isFill
                    ? 'an animated color over text'
                    : "colors that aren't gray",
              ));
          if (apply) style[key] = [...mapped, ...channels.skip(3)];
        }
      }
    }
    final animators = text['a'];
    if (animators is! List) return;
    for (final animator in animators) {
      final style = animator is Map ? animator['a'] : null;
      if (style is! Map) continue;
      // Shifts After Effects makes to a color before a Tint maps it, but
      // `lottie` doesn't.
      if (!recolor.isFill &&
          (style.containsKey('fh') ||
              style.containsKey('fs') ||
              style.containsKey('fb'))) {
        throw const _Skip('text animators shift its colors');
      }
      for (final key in const ['fc', 'sc']) {
        _recolorColor(style, key, recolor, apply);
      }
    }
  }

  /// Multiplies [layer]'s opacity by a Fill's [opacity] (0 to 1), static
  /// or animated.
  void _multiplyOpacity(
    Map layer,
    Map<String, dynamic> opacity, {
    required bool apply,
  }) {
    if (layer['ty'] == 1) {
      // `lottie` fades a solid twice, and the shape layer it becomes once.
      if (!solidAsShapeLayer(layer, apply: false)) {
        throw const _Skip('an unreadable solid size');
      }
      if (apply) solidAsShapeLayer(layer);
    }
    final transform = layer['ks'];
    if (transform is! Map) throw const _Skip('no transform');
    final own = transform['o'];
    if (own != null &&
        (own is! Map || own['x'] is String || own.containsKey('sid'))) {
      throw const _Skip('a layer opacity expression');
    }
    final k = opacity['k'];
    if (!(k is List && k.isNotEmpty && k.first is Map)) {
      final factor = _firstNumber(k)!.clamp(0, 1);
      if (own == null) {
        if (apply) transform['o'] = {'a': 0, 'k': _round(100 * factor)};
        return;
      }
      _mapNumbers(own as Map, apply, (value) => _round(value * factor));
      return;
    }
    // An animated Fill opacity: the layer's own must be static.
    final ownK = own is Map ? own['k'] : 100;
    if (ownK is List && ownK.isNotEmpty && ownK.first is Map) {
      throw const _Skip('a Fill and layer opacity both animated');
    }
    final base =
        _firstNumber(ownK) ?? (throw const _Skip('unreadable opacity'));
    // Clamping an animated value would change its curve.
    _mapNumbers(opacity, false, (value) {
      if (value < 0 || value > 1) throw const _Skip('opacity over 100%');
      return value;
    });
    if (!apply) return;
    final animated = _copy(opacity) as Map<String, dynamic>;
    _mapNumbers(animated, true, (value) => _round(value * base));
    transform['o'] = _withIndexOf(animated, own);
  }
}

// --- Values ---------------------------------------------------------------

/// Replaces each value of an animatable [property] (its static value, or
/// each keyframe's start and end) by [map]'s result when [apply], which
/// throws [_Skip] for one it can't map.
void _mapValues(
  Map property,
  bool apply,
  List<num> Function(List<dynamic> value) map,
) {
  final k = property['k'];
  if (k is List && k.isNotEmpty && k.first is Map) {
    for (final keyframe in k) {
      if (keyframe is! Map) continue;
      for (final end in const ['s', 'e']) {
        final value = keyframe[end];
        if (value == null) continue;
        if (value is! List) throw const _Skip('unreadable values');
        final mapped = map(value);
        if (apply) keyframe[end] = mapped;
      }
    }
    return;
  }
  if (k is! List) throw const _Skip('unreadable values');
  final mapped = map(k);
  if (apply) property['k'] = mapped;
}

/// Replaces each number of an animatable number [property] (a number or a
/// list of them, static or in keyframes) by [map]'s result when [apply].
void _mapNumbers(Map property, bool apply, num Function(num value) map) {
  dynamic mapValue(dynamic value) {
    if (value is num) return map(value);
    if (value is List && value.every((e) => e is num)) {
      return [for (final e in value) map(e as num)];
    }
    throw const _Skip('unreadable opacity');
  }

  final k = property['k'];
  if (k is List && k.isNotEmpty && k.first is Map) {
    for (final keyframe in k) {
      if (keyframe is! Map) continue;
      for (final end in const ['s', 'e']) {
        if (keyframe[end] == null) continue;
        final mapped = mapValue(keyframe[end]);
        if (apply) keyframe[end] = mapped;
      }
    }
    return;
  }
  final mapped = mapValue(k);
  if (apply) property['k'] = mapped;
}

bool _isColorEffect(Map effect) =>
    effect['ty'] == _fillType || effect['ty'] == _tintType;

/// Whether After Effects draws [effect]: not when it's disabled.
bool _enabled(Map effect) => effect['en'] != 0 && effect['en'] != false;

/// Whether [effect] is an expression control (Slider Control, Color
/// Control, a pseudo effect...), which draws nothing.
bool _isControl(Map effect) {
  final match = effect['mn'];
  return match is String &&
      (match.startsWith('Pseudo/') ||
          (match.startsWith('ADBE ') && match.endsWith(' Control')));
}

String _effectName(Map effect) {
  final name = effect['nm'];
  if (name is String && name.isNotEmpty) return name;
  return switch (effect['ty']) {
    _fillType => 'Fill',
    _tintType => 'Tint',
    _dropShadowType => 'Drop Shadow',
    final type => 'effect ty=$type',
  };
}

/// The first three channels of a color as 0 to 1, the way `lottie` reads
/// it: as 0 to 255 when one is above 1.
List<num> _unit(List<num> color) {
  final rgb = color.take(3).toList();
  return rgb.any((c) => c > 1) ? [for (final c in rgb) c / 255] : rgb;
}

/// The gray level of a color (0 to 1), or `null` when it isn't gray.
/// Channels apart by less than half a step of 255 count as the same.
num? _gray(List<num> rgb) {
  var low = rgb[0], high = rgb[0];
  for (final channel in rgb.take(3)) {
    if (channel < low) low = channel;
    if (channel > high) high = channel;
  }
  if (high - low > 0.5 / 255) return null;
  return (rgb[0] + rgb[1] + rgb[2]) / 3;
}

bool _sameColor(List<num> a, List<num> b) =>
    a[0] == b[0] && a[1] == b[1] && a[2] == b[2];

num? _firstNumber(dynamic value) {
  if (value is num) return value;
  if (value is List && value.isNotEmpty && value.first is num) {
    return value.first as num;
  }
  return null;
}

/// [value] without float noise: `0.6` rather than `0.6000000000000001`.
num _round(num value) => num.parse(value.toStringAsFixed(9));

String _hexByte(num channel) =>
    (channel.clamp(0, 1) * 255).round().toRadixString(16).padLeft(2, '0');

/// [property] with the index (`ix`) of the property it replaces, if any.
Map<String, dynamic> _withIndexOf(dynamic property, dynamic replaced) {
  final result = property as Map<String, dynamic>;
  if (replaced is Map && replaced.containsKey('ix')) {
    result['ix'] = replaced['ix'];
  } else {
    result.remove('ix');
  }
  return result;
}

/// Whether a flag is set: `true` or a non-zero number.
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
