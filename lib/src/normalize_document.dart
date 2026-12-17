/// Rewrites the parts of a Lottie document `lottie` reads into the types,
/// shapes and key order its parser reads them as.
///
/// `lottie` reads its JSON with a strict streaming reader: a field it reads
/// as a string, number, whole number or boolean throws on any other JSON
/// type (`null` included) and on a fraction where it wants a whole number;
/// an array it reads as objects throws on any other entry; a value is read
/// as exactly as many numbers as its type has; and a few objects are only
/// read right in one key order, since their reader acts on a key as soon as
/// it meets it. A file written by hand, by a script, or by a tool other
/// than After Effects is easily off in one of these ways, and `lottie`
/// fails to load it. This walks exactly what `lottie` 3.8.2's parser reads,
/// and only that, and makes each such value one it can read, the way
/// lottie-web reads it where that's clear (a `null` in a list of numbers is
/// `0`, a `1` where a flag goes is `true`), or else removes it so `lottie`
/// falls back to its default. Used by `sanitizeCrashingLayers`.
library;

import 'dart:math' as math;

/// What [normalizeDocument] changed, each counted in the `SanitizeResult`
/// field of the same name.
class NormalizeCounts {
  /// See `SanitizeResult.mistypedValuesFixed`.
  int mistypedValuesFixed = 0;

  /// See `SanitizeResult.malformedEntriesRemoved`.
  int malformedEntriesRemoved = 0;

  /// See `SanitizeResult.keyframesWithoutStartValueFixed`.
  int keyframesWithoutStartValueFixed = 0;

  /// See `SanitizeResult.componentCountsFixed`.
  int componentCountsFixed = 0;

  /// See `SanitizeResult.keysReordered`.
  int keysReordered = 0;

  /// See `SanitizeResult.glyphShapesGrouped`.
  int glyphShapesGrouped = 0;

  /// See `SanitizeResult.numericStringValuesFixed`.
  int numericStringValuesFixed = 0;

  /// See `SanitizeResult.outOfRangeColorsFixed`.
  int outOfRangeColorsFixed = 0;

  /// See `SanitizeResult.dropShadowNamesFixed`.
  int dropShadowNamesFixed = 0;

  /// See `SanitizeResult.propertiesWithEmptyKeyframes`.
  final List<String> propertiesWithEmptyKeyframes = [];
}

/// Normalizes [doc] in place; see the library documentation.
NormalizeCounts normalizeDocument(Map<String, dynamic> doc) {
  final normalizer = _Normalizer();
  normalizer.root(doc);
  return normalizer.counts;
}

/// A copy of the animatable [property] — a [color], or else a number —
/// with the types and sizes [normalizeDocument] gives such a value where
/// `lottie` reads one, or `null` when `lottie` couldn't read a value from
/// it, or it names a slot. For a value `lottie` never reads, such as a
/// layer effect's, that this package moves to where it does.
Map<String, dynamic>? readableValue(dynamic property, {required bool color}) {
  if (property is! Map || property.containsKey('sid')) return null;
  final owner = <String, dynamic>{'v': _copy(property)};
  _Normalizer()._property(
    owner,
    'v',
    color ? _Value.color : _Value.number,
    'v',
  );
  final value = owner['v'];
  return value is Map<String, dynamic> && value.containsKey('k') ? value : null;
}

/// How `lottie` reads a field.
enum _Field {
  /// `nextString`: a string, or a number it turns into one.
  string,

  /// A string `lottie` matches against another (an asset id, a reference
  /// to one, a slot id), so a number is turned into the string `lottie`
  /// reads it as, for this package's own matching.
  id,

  /// `nextDouble`.
  number,

  /// `nextInt` for a quantity: a fraction is rounded.
  integer,

  /// `nextInt` for a code with meaning only as a whole number (a flag, a
  /// mode): a fraction is removed, leaving `lottie`'s default.
  code,

  /// [code] used as an index into a list, which also throws below 0.
  listIndex,

  /// `nextBoolean`.
  boolean,
}

/// What an animatable value holds, which decides what its values may be.
enum _Value {
  /// A number, or a list whose first entry is one.
  number,

  /// A point: at least two numbers, or an `{x, y}` object.
  point,

  /// A scale: at least two numbers.
  scale,

  /// A color: three or four numbers.
  color,

  /// Gradient color stops: any count of numbers.
  gradient,

  /// A path: `{c, v, i, o}`, or one in a one-element list.
  shape,

  /// A text document object.
  document,

  /// A slot's value, whose kind depends on the property using it.
  unknown,
}

/// Returned by the value normalizers for a value `lottie` can't read.
const Object _invalid = _Invalid();

class _Invalid {
  const _Invalid();
}

class _Normalizer {
  final counts = NormalizeCounts();

  /// Slots `lottie` can take a property's value from.
  Set<String> _slotIds = const {};

  /// Describes the layer (or glyph, or slot) being walked, for
  /// [NormalizeCounts.propertiesWithEmptyKeyframes].
  String _where = '';

  /// Whether a number written as a string was turned back into a number in
  /// the animatable value being normalized.
  bool _numericStringSeen = false;

  /// Whether a property takes its value from a slot alone, with none of its
  /// own to fall back on.
  bool _slotOnlyProperty = false;

  void root(Map<String, dynamic> doc) {
    for (final key in const ['w', 'h', 'ip', 'op', 'fr']) {
      _field(doc, key, _Field.number);
    }
    _slots(doc);
    final layers = _list(doc, 'layers');
    if (layers != null) _layers(layers);
    // An asset that isn't an object is left for sanitize to count as one
    // with no usable id.
    final assets = _list(doc, 'assets');
    if (assets != null) {
      for (final asset in assets) {
        if (asset is Map) _asset(asset);
      }
    }
    _fonts(doc);
    _chars(doc);
    _markers(doc);
    // `lottie` parses the file before it knows slots that come after the
    // properties naming them, then parses it again with them; a property
    // with no value but its slot throws in the first parse.
    if (_slotOnlyProperty && doc.containsKey('slots')) {
      final keys = doc.keys.toList();
      final slots = keys.indexOf('slots');
      if (const [
        'layers',
        'assets',
        'chars',
      ].any((key) => keys.contains(key) && keys.indexOf(key) < slots)) {
        _moveToFront(doc, const ['slots']);
      }
    }
  }

  // --- Fields ---------------------------------------------------------

  /// Makes `owner[key]` a value `lottie` reads as [type], or removes it.
  void _field(Map owner, String key, _Field type) {
    if (!owner.containsKey(key)) return;
    var value = owner[key];
    if (value is String && type != _Field.string && type != _Field.id) {
      final number = _parseNumber(value);
      if (number != null) {
        owner[key] = value = number;
        counts.numericStringValuesFixed++;
      }
    }
    final fixed = _fieldValue(value, type);
    if (identical(fixed, value)) return;
    if (identical(fixed, _invalid)) {
      owner.remove(key);
    } else {
      owner[key] = fixed;
    }
    counts.mistypedValuesFixed++;
  }

  static Object? _fieldValue(dynamic value, _Field type) {
    if (value == null) return _invalid;
    switch (type) {
      case _Field.string:
        return value is String || value is num ? value : _invalid;
      case _Field.id:
        if (value is String) return value;
        return value is num ? '$value' : _invalid;
      case _Field.number:
        if (value is num) return value;
        return value is bool ? (value ? 1 : 0) : _invalid;
      case _Field.integer:
        if (value is bool) return value ? 1 : 0;
        if (value is! num) return _invalid;
        return _isWhole(value) ? value : value.round();
      case _Field.code || _Field.listIndex:
        if (value is bool) return value ? 1 : 0;
        if (value is! num || !_isWhole(value)) return _invalid;
        return type == _Field.listIndex && value < 0 ? _invalid : value;
      case _Field.boolean:
        if (value is bool) return value;
        return value is num ? value != 0 : _invalid;
    }
  }

  /// `owner[key]` when it's a list; removed when it's anything else.
  List<dynamic>? _list(Map owner, String key) {
    if (!owner.containsKey(key)) return null;
    final value = owner[key];
    if (value is List) return value;
    owner.remove(key);
    counts.mistypedValuesFixed++;
    return null;
  }

  /// `owner[key]` when it's an object; removed when it's anything else.
  Map<dynamic, dynamic>? _object(Map owner, String key) {
    if (!owner.containsKey(key)) return null;
    final value = owner[key];
    if (value is Map) return value;
    owner.remove(key);
    counts.mistypedValuesFixed++;
    return null;
  }

  /// Removes the entries of [list] that aren't objects.
  void _objectsOnly(List<dynamic> list) {
    final before = list.length;
    list.removeWhere((e) => e is! Map);
    counts.malformedEntriesRemoved += before - list.length;
  }

  // --- Key order ------------------------------------------------------

  /// Moves [keys] (those present, in this order) to the front of [map].
  /// Returns whether its order changed.
  bool _moveToFront(Map map, List<String> keys) {
    final present = [
      for (final key in keys)
        if (map.containsKey(key)) key,
    ];
    final order = map.keys.toList();
    var inPlace = true;
    for (var i = 0; i < present.length; i++) {
      if (order[i] != present[i]) inPlace = false;
    }
    if (inPlace) return false;
    final entries = map.entries.toList();
    map.clear();
    for (final key in present) {
      map[key] = entries.firstWhere((e) => e.key == key).value;
    }
    for (final entry in entries) {
      if (!present.contains(entry.key)) map[entry.key] = entry.value;
    }
    counts.keysReordered++;
    return true;
  }

  /// Whether [first] comes before [second] in [map]'s key order.
  static bool _before(Map map, String first, String second) {
    for (final key in map.keys) {
      if (key == first) return true;
      if (key == second) return false;
    }
    return false;
  }

  // --- Document structure ---------------------------------------------

  void _slots(Map<String, dynamic> doc) {
    final slots = _object(doc, 'slots');
    if (slots == null) return;
    _where = 'slots';
    // `lottie` skips a slot that isn't an object; one with no property to
    // give goes, so properties naming it keep their own value.
    for (final id in slots.keys.toList()) {
      final slot = slots[id];
      if (slot is! Map || slot['p'] is! Map) continue;
      if (!_animatable(slot['p'] as Map, _Value.unknown, '$id.p')) {
        slots.remove(id);
        counts.propertiesWithEmptyKeyframes.add('slots: $id.p');
      }
    }
    _slotIds = {
      for (final entry in slots.entries)
        if (entry.key is String &&
            entry.value is Map &&
            (entry.value as Map)['p'] is Map)
          entry.key as String,
    };
  }

  void _asset(Map asset) {
    _field(asset, 'id', _Field.id);
    _field(asset, 'w', _Field.integer);
    _field(asset, 'h', _Field.integer);
    _field(asset, 'p', _Field.string);
    _field(asset, 'u', _Field.string);
    final layers = _list(asset, 'layers');
    if (layers != null) _layers(layers);
  }

  void _fonts(Map<String, dynamic> doc) {
    final fonts = _object(doc, 'fonts');
    if (fonts == null) return;
    final list = _list(fonts, 'list');
    if (list == null) return;
    _objectsOnly(list);
    for (final font in list) {
      for (final key in const ['fFamily', 'fName', 'fStyle']) {
        _field(font as Map, key, _Field.string);
      }
      _field(font as Map, 'ascent', _Field.number);
    }
  }

  void _chars(Map<String, dynamic> doc) {
    final chars = _list(doc, 'chars');
    if (chars == null) return;
    _objectsOnly(chars);
    for (var i = 0; i < chars.length; i++) {
      final char = chars[i] as Map;
      _where = 'chars[$i]';
      for (final key in const ['ch', 'style', 'fFamily']) {
        _field(char, key, _Field.string);
      }
      _field(char, 'size', _Field.number);
      _field(char, 'w', _Field.number);
      final data = _object(char, 'data');
      if (data == null) continue;
      final shapes = _list(data, 'shapes');
      if (shapes == null) continue;
      _groupGlyphShapes(data, shapes);
      _shapes(data['shapes'] as List, 'data.shapes');
    }
  }

  /// `lottie` casts every top-level shape of a glyph to a group: each run
  /// of shape items outside one is wrapped in a group of its own.
  void _groupGlyphShapes(Map data, List<dynamic> shapes) {
    bool loose(dynamic item) =>
        item is Map && item['ty'] != null && item['ty'] != 'gr';
    if (!shapes.any(loose)) return;
    final grouped = <dynamic>[];
    List<dynamic>? run;
    for (final item in shapes) {
      if (loose(item)) {
        if (run == null) {
          run = <dynamic>[];
          grouped.add(<String, dynamic>{'ty': 'gr', 'it': run});
        }
        run.add(item);
        counts.glyphShapesGrouped++;
      } else {
        run = null;
        grouped.add(item);
      }
    }
    data['shapes'] = grouped;
  }

  void _markers(Map<String, dynamic> doc) {
    final markers = _list(doc, 'markers');
    if (markers == null) return;
    _objectsOnly(markers);
    for (final marker in markers) {
      _field(marker as Map, 'cm', _Field.string);
      _field(marker, 'tm', _Field.number);
      _field(marker, 'dr', _Field.number);
    }
  }

  // --- Layers ---------------------------------------------------------

  void _layers(List<dynamic> layers) {
    _objectsOnly(layers);
    _indices(layers);
    for (final layer in layers) {
      _layer(layer as Map);
    }
  }

  /// Makes every layer index (`ind`) and parent link (`parent`, and the
  /// track matte parent `tp`) in one list of [layers] a whole number,
  /// keeping links intact: an index that isn't one gets a new one past
  /// every other, and the links to it follow. A parent that isn't a whole
  /// number and names no layer is removed: it had no parent to keep.
  void _indices(List<dynamic> layers) {
    for (final layer in layers) {
      for (final key in const ['ind', 'parent', 'tp']) {
        final value = (layer as Map)[key];
        if (value is String) {
          final number = _parseNumber(value);
          if (number != null) {
            layer[key] = number;
            counts.numericStringValuesFixed++;
          }
        } else if (value == null && layer.containsKey(key)) {
          layer.remove(key);
          counts.mistypedValuesFixed++;
        }
      }
    }
    bool valid(dynamic v) => v is num && _isWhole(v);
    final used = <num>[
      for (final layer in layers)
        if (valid((layer as Map)['ind'])) layer['ind'] as num,
    ];
    var next = used.isEmpty ? 1 : used.reduce(math.max).toInt() + 1;
    final renumbered = <Object, int>{};
    for (final layer in layers) {
      final ind = (layer as Map)['ind'];
      if (ind != null && !valid(ind)) {
        renumbered.putIfAbsent(ind as Object, () => next++);
      }
    }
    for (final layer in layers.cast<Map>()) {
      final ind = layer['ind'];
      if (ind != null && renumbered.containsKey(ind)) {
        layer['ind'] = renumbered[ind];
        counts.mistypedValuesFixed++;
      }
      for (final key in const ['parent', 'tp']) {
        final link = layer[key];
        if (link == null || valid(link)) continue;
        if (renumbered.containsKey(link)) {
          layer[key] = renumbered[link];
          counts.mistypedValuesFixed++;
        } else if (key == 'parent') {
          // `lottie` reads it as a whole number; `tp` it doesn't read.
          layer.remove(key);
          counts.mistypedValuesFixed++;
        }
      }
    }
  }

  void _layer(Map layer) {
    if (layer.containsKey('ty')) {
      final ty = layer['ty'];
      if (ty is String && _parseNumber(ty) != null) {
        layer['ty'] = _parseNumber(ty);
        counts.numericStringValuesFixed++;
      }
      final type = layer['ty'];
      // A layer type lottie-web doesn't know plays as a null layer there;
      // `lottie` throws on one below 0 or not a whole number.
      if (type is! num || !_isWhole(type) || type < 0) {
        layer['ty'] = 3;
        counts.mistypedValuesFixed++;
      }
    }
    _where = 'ty=${layer['ty']} nm=${layer['nm']}';
    _field(layer, 'nm', _Field.string);
    _field(layer, 'refId', _Field.id);
    _field(layer, 'sw', _Field.integer);
    _field(layer, 'sh', _Field.integer);
    _field(layer, 'sc', _Field.string);
    _solidColor(layer);
    _field(layer, 'tt', _Field.listIndex);
    _field(layer, 'bm', _Field.listIndex);
    _field(layer, 'ao', _Field.code);
    for (final key in const ['sr', 'st', 'ip', 'op', 'w', 'h']) {
      _field(layer, key, _Field.number);
    }
    _field(layer, 'cl', _Field.string);
    _field(layer, 'hd', _Field.boolean);
    final ks = _object(layer, 'ks');
    if (ks != null) _transform(ks, 'ks');
    _property(layer, 'tm', _Value.number, 'tm');
    final masks = _list(layer, 'masksProperties');
    if (masks != null) {
      for (var i = 0; i < masks.length; i++) {
        final mask = masks[i];
        // An entry that isn't an object is left for sanitize's mask check.
        if (mask is! Map) continue;
        _field(mask, 'mode', _Field.string);
        _field(mask, 'inv', _Field.boolean);
        _property(mask, 'pt', _Value.shape, 'masksProperties[$i].pt');
        _property(mask, 'o', _Value.number, 'masksProperties[$i].o');
      }
    }
    final shapes = _list(layer, 'shapes');
    if (shapes != null) _shapes(shapes, 'shapes');
    _text(layer);
    _effects(layer);
  }

  /// A solid's color as `lottie` reads it: `#` and a hex number, which it
  /// takes as `#rrggbb` or `#aarrggbb`. It throws on anything else after a
  /// `#`, which lottie-web paints black, and paints a three-digit color
  /// (`#f00`) white, which lottie-web paints as the six-digit one.
  void _solidColor(Map layer) {
    final color = layer['sc'];
    if (color is! String || !color.startsWith('#')) return;
    final hex = color.substring(1);
    if (int.tryParse(hex, radix: 16) == null) {
      layer['sc'] = '#000000';
    } else if (hex.length == 3) {
      layer['sc'] =
          '#${[for (final digit in hex.split('')) '$digit$digit'].join()}';
    } else {
      return;
    }
    counts.mistypedValuesFixed++;
  }

  void _transform(Map ks, String path) {
    _property(ks, 'a', _Value.point, '$path.a');
    _position(ks, 'p', '$path.p');
    _property(ks, 's', _Value.scale, '$path.s');
    for (final key in const ['o', 'r', 'rz', 'rx', 'ry', 'so', 'eo', 'sk']) {
      _property(ks, key, _Value.number, '$path.$key');
    }
    _property(ks, 'sa', _Value.number, '$path.sa');
  }

  /// A position, which may have its dimensions separated (`"s": true`) into
  /// values of their own, `x` and `y`. A string there is the position's
  /// expression, which `lottie` skips. An axis missing from a separated
  /// position is left for sanitize to fill in.
  void _position(Map owner, String key, String path) {
    final position = owner[key];
    if (position is Map) {
      final axes = [
        for (final axis in const ['x', 'y'])
          if (position.containsKey(axis) && position[axis] is! String) axis,
      ];
      if (axes.isNotEmpty || position['s'] == true) {
        _field(position, 'sid', _Field.id);
        final sid = position['sid'];
        if (axes.isEmpty &&
            !position.containsKey('k') &&
            sid is String &&
            _slotIds.contains(sid)) {
          _slotOnlyProperty = true;
        }
        for (final axis in axes) {
          _property(position, axis, _Value.number, '$path.$axis');
        }
        // `lottie` takes a combined value over the axes, but reads both.
        if (position.containsKey('k') &&
            !_animatable(position, _Value.point, path)) {
          position.remove('k');
        }
        return;
      }
    }
    _property(owner, key, _Value.point, path);
  }

  void _text(Map layer) {
    final text = _object(layer, 't');
    if (text == null) return;
    _property(text, 'd', _Value.document, 't.d');
    final animators = _list(text, 'a');
    if (animators == null) return;
    _objectsOnly(animators);
    // `lottie` reads only the first.
    if (animators.isEmpty) return;
    final animator = animators.first as Map;
    final selector = _object(animator, 's');
    if (selector != null) {
      for (final key in const ['s', 'e', 'o']) {
        _property(selector, key, _Value.number, 't.a[0].s.$key');
      }
      _field(selector, 'r', _Field.code);
    }
    final style = _object(animator, 'a');
    if (style != null) {
      _property(style, 'fc', _Value.color, 't.a[0].a.fc');
      _property(style, 'sc', _Value.color, 't.a[0].a.sc');
      for (final key in const ['sw', 't', 'o']) {
        _property(style, key, _Value.number, 't.a[0].a.$key');
      }
    }
  }

  void _effects(Map layer) {
    final effects = _list(layer, 'ef');
    if (effects == null) return;
    _objectsOnly(effects);
    for (var i = 0; i < effects.length; i++) {
      final effect = effects[i] as Map;
      _field(effect, 'ty', _Field.code);
      _field(effect, 'nm', _Field.string);
      final type = effect['ty'];
      if (type != 25 && type != 29) continue;
      // A Gaussian Blur or Drop Shadow is read from its `ty` on, so a
      // value list before it is skipped.
      if (_before(effect, 'ef', 'ty')) _moveToFront(effect, const ['ty']);
      final values = _list(effect, 'ef');
      if (values == null) continue;
      _objectsOnly(values);
      if (type == 25 && _nameDropShadowValues(values)) {
        counts.dropShadowNamesFixed++;
      }
      for (var j = 0; j < values.length; j++) {
        final value = values[j] as Map;
        final path = 'ef[$i].ef[$j].v';
        if (type == 29) {
          // The blur reads its radius from the value whose `ty` is 0,
          // known only once `ty` is read.
          if (_before(value, 'v', 'ty')) _moveToFront(value, const ['ty']);
          _field(value, 'ty', _Field.code);
          if (value['ty'] == 0) _property(value, 'v', _Value.number, path);
        } else {
          // A drop shadow tells its values apart by `nm`.
          if (_before(value, 'v', 'nm')) _moveToFront(value, const ['nm']);
          _field(value, 'nm', _Field.string);
          switch (value['nm']) {
            case 'Shadow Color':
              _property(value, 'v', _Value.color, path);
            case 'Opacity' || 'Direction' || 'Distance' || 'Softness':
              _property(value, 'v', _Value.number, path);
          }
        }
      }
    }
  }

  /// The names `lottie` tells a Drop Shadow's values apart by, in the order
  /// After Effects lists them.
  static const _dropShadowNames = [
    'Shadow Color',
    'Opacity',
    'Direction',
    'Distance',
    'Softness',
  ];

  /// Names a Drop Shadow's values the way `lottie` looks them up. After
  /// Effects exports the names in its own language (`Schattenfarbe`,
  /// `Deckkraft`...), and `lottie` draws no shadow without the English
  /// ones; lottie-web takes the values by their position, which is what
  /// they're named by here. Returns whether a name changed.
  static bool _nameDropShadowValues(List<dynamic> values) {
    // lottie-web reads all five; a shadow with fewer it can't draw either.
    if (values.length < _dropShadowNames.length) return false;
    var renamed = false;
    for (var j = 0; j < _dropShadowNames.length; j++) {
      final value = values[j] as Map;
      if (value['nm'] == _dropShadowNames[j]) continue;
      value['nm'] = _dropShadowNames[j];
      renamed = true;
    }
    return renamed;
  }

  // --- Shapes ---------------------------------------------------------

  void _shapes(List<dynamic> items, String path) {
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      // An entry that isn't an object is left for sanitize to remove.
      if (item is! Map) continue;
      if (!_readBeforeType(item)) _moveToFront(item, const ['ty']);
      _shapeItem(item, '$path[$i]');
    }
  }

  /// Whether `lottie` loses nothing it reads from [item] to keys before its
  /// `ty`, all of which it skips but a whole-number direction `d`. Bodymovin
  /// writes a path's `ind` (which `lottie` never uses) and a direction
  /// there.
  static bool _readBeforeType(Map item) {
    for (final key in item.keys) {
      if (key == 'ty') return true;
      if (key == 'ind') continue;
      final d = item['d'];
      if (key != 'd' || d is! num || !_isWhole(d)) return false;
    }
    return true;
  }

  void _shapeItem(Map item, String path) {
    _field(item, 'ty', _Field.string);
    _field(item, 'nm', _Field.string);
    _field(item, 'hd', _Field.boolean);
    void number(String key) =>
        _property(item, key, _Value.number, '$path.$key');
    switch (item['ty']) {
      case 'gr':
        final items = _list(item, 'it');
        if (items != null) _shapes(items, '$path.it');
      case 'st' || 'gs':
        if (item['ty'] == 'st') {
          _property(item, 'c', _Value.color, '$path.c');
        } else {
          _gradient(item, path);
        }
        number('w');
        number('o');
        _field(item, 'lc', _Field.code);
        _field(item, 'lj', _Field.code);
        _field(item, 'ml', _Field.number);
        _dashes(item, path);
      case 'fl':
        _property(item, 'c', _Value.color, '$path.c');
        number('o');
        _field(item, 'fillEnabled', _Field.boolean);
        _field(item, 'r', _Field.code);
      case 'gf':
        _gradient(item, path);
        number('o');
        _field(item, 'r', _Field.code);
      case 'tr':
        _transform(item, path);
      case 'sh':
        _field(item, 'ind', _Field.integer);
        _property(item, 'ks', _Value.shape, '$path.ks');
      case 'el' || 'rc':
        _position(item, 'p', '$path.p');
        _property(item, 's', _Value.point, '$path.s', multiDimensional: true);
        if (item['ty'] == 'el') _field(item, 'd', _Field.code);
        if (item['ty'] == 'rc') number('r');
      case 'tm':
        for (final key in const ['s', 'e', 'o']) {
          number(key);
        }
        _field(item, 'm', _Field.code);
      case 'sr':
        _field(item, 'sy', _Field.code);
        _position(item, 'p', '$path.p');
        for (final key in const ['pt', 'r', 'or', 'os', 'ir', 'is']) {
          number(key);
        }
        _field(item, 'd', _Field.code);
      case 'mm':
        _field(item, 'mm', _Field.code);
      case 'rp':
        number('c');
        number('o');
        final transform = _object(item, 'tr');
        if (transform != null) _transform(transform, '$path.tr');
      case 'rd':
        number('r');
    }
  }

  /// A gradient fill's or stroke's colors (`g`), type and start and end.
  void _gradient(Map item, String path) {
    _field(item, 't', _Field.code);
    _property(item, 's', _Value.point, '$path.s', multiDimensional: true);
    _property(item, 'e', _Value.point, '$path.e', multiDimensional: true);
    final g = _object(item, 'g');
    if (g == null) return;
    // `lottie` reads the colors with the stop count read before them.
    if (_before(g, 'k', 'p')) _moveToFront(g, const ['p']);
    _field(g, 'p', _Field.integer);
    _property(g, 'k', _Value.gradient, '$path.g.k');
    final colors = g['k'];
    if (colors is! Map) return;
    final stops = colors['k'];
    if (stops is List && stops.isNotEmpty && stops.first is Map) {
      for (final keyframe in stops) {
        for (final key in const ['s', 'e']) {
          _clampGradientColors((keyframe as Map)[key], g['p']);
        }
      }
    } else {
      _clampGradientColors(stops, g['p']);
    }
  }

  /// Moves each color stop's channels in [stops] into 0 to 1. `lottie`
  /// reads them as 0 to 1 and wraps one outside around (`1.2` comes out as
  /// `0.2`, `-0.2` as `0.8`), where lottie-web takes the nearest value in
  /// range. [count] is the number of color stops, as `g.p` gives it; the
  /// opacity stops after them `lottie` reads into range itself.
  void _clampGradientColors(dynamic stops, dynamic count) {
    if (stops is! List || stops.any((e) => e is! num)) return;
    final available = stops.length ~/ 4;
    final colorStops = count is num && count > 0
        ? math.min(count.toInt(), available)
        : available;
    var fixed = false;
    for (var stop = 0; stop < colorStops; stop++) {
      for (var channel = 1; channel <= 3; channel++) {
        final i = stop * 4 + channel;
        final value = stops[i] as num;
        if (value >= 0 && value <= 1) continue;
        stops[i] = value.clamp(0, 1);
        fixed = true;
      }
    }
    if (fixed) counts.outOfRangeColorsFixed++;
  }

  /// A stroke's dashes: a dash or gap with no length goes, since `lottie`
  /// needs one for each.
  void _dashes(Map item, String path) {
    final dashes = _list(item, 'd');
    if (dashes == null) return;
    _objectsOnly(dashes);
    for (var i = 0; i < dashes.length; i++) {
      final dash = dashes[i] as Map;
      _field(dash, 'n', _Field.string);
      _property(dash, 'v', _Value.number, '$path.d[$i].v');
    }
    final before = dashes.length;
    dashes.removeWhere(
      (dash) =>
          (dash['n'] == 'd' || dash['n'] == 'g') &&
          !(dash as Map).containsKey('v'),
    );
    counts.malformedEntriesRemoved += before - dashes.length;
  }

  // --- Animatable values ----------------------------------------------

  /// Normalizes the animatable value `owner[key]` holding [kind] values,
  /// and removes it when it has no value `lottie` can read.
  void _property(
    Map owner,
    String key,
    _Value kind,
    String path, {
    bool multiDimensional = false,
  }) {
    if (!owner.containsKey(key)) return;
    final property = owner[key];
    if (property is Map &&
        _animatable(property, kind, path, multiDimensional: multiDimensional)) {
      return;
    }
    owner.remove(key);
    counts.propertiesWithEmptyKeyframes.add('$_where: $path');
  }

  /// Normalizes [property]'s value (`k`) and slot id (`sid`). Returns
  /// whether `lottie` gets a value from it: a value of its own, or a slot.
  bool _animatable(
    Map property,
    _Value kind,
    String path, {
    bool multiDimensional = false,
  }) {
    _field(property, 'sid', _Field.id);
    final sid = property['sid'];
    final slotted = sid is String && _slotIds.contains(sid);
    if (!property.containsKey('k')) {
      if (slotted) _slotOnlyProperty = true;
      return slotted;
    }
    _numericStringSeen = false;
    var k = property['k'];
    bool hasValue;
    if (kind == _Value.shape &&
        k is List &&
        k.length == 1 &&
        k.first is Map &&
        _isPath(k.first as Map)) {
      // `lottie` reads a static path only as an object of its own.
      property['k'] = k = k.first;
      counts.mistypedValuesFixed++;
    }
    if (k is List && k.isNotEmpty && (k.first is Map || k.first is List)) {
      hasValue = _keyframes(k, kind, multiDimensional);
    } else {
      final value = _staticValue(k, kind);
      if (identical(value, _invalid)) {
        // Read before the slot it's replaced by, so it can't stay.
        property.remove('k');
        hasValue = false;
      } else {
        if (!identical(value, k)) property['k'] = value;
        hasValue = true;
      }
    }
    if (_numericStringSeen) counts.numericStringValuesFixed++;
    if (slotted && !hasValue) _slotOnlyProperty = true;
    return hasValue || slotted;
  }

  static bool _isPath(Map value) =>
      !value.containsKey('t') &&
      !value.containsKey('s') &&
      value.containsKey('v');

  /// A property's static value as `lottie` reads [kind]: the value itself,
  /// or a list `lottie` reads from inside, or [_invalid].
  Object? _staticValue(dynamic k, _Value kind) {
    switch (kind) {
      case _Value.number:
        final number = _number(k);
        if (number != null) return identical(number, k) ? k : number;
        if (k is! List) return _invalid;
        final numbers = _numbers(k);
        if (numbers == null || numbers.isEmpty) return _invalid;
        // Read as one number, then the list must end.
        if (numbers.length > 1) {
          counts.componentCountsFixed++;
          return <dynamic>[numbers.first];
        }
        return numbers;
      case _Value.point || _Value.scale || _Value.color:
        if (kind == _Value.point && k is Map) return _pointObject(k);
        return _components(k, kind);
      case _Value.gradient:
        if (k is! List) return _invalid;
        final numbers = _numbers(k);
        return numbers == null || numbers.isEmpty ? _invalid : numbers;
      case _Value.shape:
        return k is Map ? _path(k) : _invalid;
      case _Value.document:
        return k is Map ? _document(k) : _invalid;
      case _Value.unknown:
        if (k is Map) return k;
        if (k is List) {
          // A path in a list, kept as it is: only numbers are checked.
          if (k.any((e) => e is Map || e is List)) return k;
          final numbers = _numbers(k);
          return numbers == null || numbers.isEmpty ? _invalid : numbers;
        }
        return _number(k) ?? _invalid;
    }
  }

  /// A keyframe's `s`/`e` as `lottie` reads [kind], or [_invalid].
  Object? _keyframeValue(dynamic value, _Value kind) {
    switch (kind) {
      case _Value.number:
        final number = _number(value);
        if (number != null) return identical(number, value) ? value : number;
        if (value is! List) return _invalid;
        final numbers = _numbers(value);
        return numbers == null || numbers.isEmpty ? _invalid : numbers;
      case _Value.point || _Value.scale || _Value.color:
        if (kind == _Value.point && value is Map) return _pointObject(value);
        return _components(value, kind);
      case _Value.gradient:
        return _staticValue(value, kind);
      case _Value.shape:
        if (value is Map) return _path(value);
        if (value is! List || value.isEmpty || value.first is! Map) {
          return _invalid;
        }
        // One path, in a one-element list: `lottie` reads no other.
        final path = _path(value.first as Map);
        if (value.length == 1 && identical(path, value.first)) return value;
        if (value.length > 1) counts.componentCountsFixed++;
        return <dynamic>[path];
      case _Value.document:
        return value is Map ? _document(value) : _invalid;
      case _Value.unknown:
        return _staticValue(value, kind);
    }
  }

  /// A point, scale or color as the numbers `lottie` reads: a point's or
  /// scale's missing second number is `0` or the first (a uniform scale), a
  /// color's missing channels `0`, and a color stops at four numbers.
  Object? _components(dynamic value, _Value kind) {
    final number = _number(value);
    final numbers = number != null
        ? <dynamic>[number]
        : (value is List ? _numbers(value) : null);
    if (numbers == null || numbers.isEmpty) return _invalid;
    // A lone number isn't a color.
    if (number != null && kind == _Value.color) return _invalid;
    List<dynamic> fixed;
    switch (kind) {
      case _Value.point:
        fixed = numbers.length >= 2 ? numbers : [numbers.first, 0];
      case _Value.scale:
        fixed = numbers.length >= 2 ? numbers : [numbers.first, numbers.first];
      default:
        fixed = numbers.length < 3
            ? [...numbers, for (var i = numbers.length; i < 3; i++) 0]
            : (numbers.length > 4 ? numbers.sublist(0, 4) : numbers);
    }
    if (number != null || fixed.length != numbers.length) {
      counts.componentCountsFixed++;
    }
    if (kind == _Value.color) fixed = _colorInRange(fixed);
    return identical(fixed, value) ? value : fixed;
  }

  /// [color] (three or four numbers) with its red, green and blue moved
  /// into the range `lottie` reads them in. `lottie` reads a color as 0 to
  /// 1 unless a channel is above 1, and then as 0 to 255; lottie-web always
  /// reads 0 to 1 and takes the nearest value in range. So a color with a
  /// channel above 1 and a fraction in it is a 0 to 1 color After Effects
  /// lets run over (`[1.2, 0.5, 0.1]`, which `lottie` draws near black),
  /// while one of whole numbers is 0 to 255, as `lottie` reads it. A
  /// negative channel `lottie` wraps around to near full.
  List<dynamic> _colorInRange(List<dynamic> color) {
    final rgb = color.take(3).cast<num>();
    if (rgb.every((c) => c >= 0 && c <= 1)) return color;
    final max = rgb.any((c) => c > 1) && rgb.every(_isWhole) ? 255 : 1;
    if (rgb.every((c) => c >= 0 && c <= max)) return color;
    counts.outOfRangeColorsFixed++;
    return [
      for (var i = 0; i < color.length; i++)
        i < 3 ? (color[i] as num).clamp(0, max) : color[i],
    ];
  }

  /// An `{x, y}` point object, each axis a number or a list starting with
  /// one, as `lottie` reads it.
  Object? _pointObject(Map point) {
    for (final axis in const ['x', 'y']) {
      _axis(point, axis, maxLength: null);
    }
    return point;
  }

  /// Normalizes `owner[axis]`, an easing or point coordinate: a number, or a
  /// list of numbers no longer than [maxLength]. Removed when it's neither.
  void _axis(Map owner, String axis, {required int? maxLength}) {
    if (!owner.containsKey(axis)) return;
    final value = owner[axis];
    final number = _number(value);
    if (number != null) {
      if (!identical(number, value)) owner[axis] = number;
      return;
    }
    final numbers = value is List ? _numbers(value) : null;
    if (numbers == null || numbers.isEmpty) {
      owner.remove(axis);
      counts.mistypedValuesFixed++;
      return;
    }
    if (maxLength != null && numbers.length > maxLength) {
      owner[axis] = numbers.sublist(0, maxLength);
      counts.componentCountsFixed++;
    } else if (!identical(numbers, value)) {
      owner[axis] = numbers;
    }
  }

  /// Normalizes every keyframe of [keyframes], then gives a keyframe with
  /// no value one, or drops it. Returns whether any keyframe has a value.
  bool _keyframes(List<dynamic> keyframes, _Value kind, bool multiDimensional) {
    _objectsOnly(keyframes);
    for (final keyframe in keyframes.cast<Map>()) {
      _field(keyframe, 't', _Field.number);
      _field(keyframe, 'h', _Field.code);
      for (final key in const ['o', 'i']) {
        _easing(keyframe, key, multiDimensional);
      }
      for (final key in const ['to', 'ti']) {
        _tangent(keyframe, key);
      }
      for (final key in const ['s', 'e']) {
        if (!keyframe.containsKey(key)) continue;
        final value = keyframe[key];
        final fixed = value == null ? _invalid : _keyframeValue(value, kind);
        if (identical(fixed, value)) continue;
        if (identical(fixed, _invalid)) {
          keyframe.remove(key);
          counts.mistypedValuesFixed++;
        } else {
          keyframe[key] = fixed;
        }
      }
    }
    // A keyframe without a start value: legacy Bodymovin keyframes carry
    // the value each one reaches as the previous one's `e`; a keyframe with
    // no value to take is dropped, as if it weren't there. The last
    // keyframe only ends the previous one, so `lottie` drops it itself.
    var i = 0;
    while (i < keyframes.length) {
      final keyframe = keyframes[i] as Map;
      if (keyframe.containsKey('s') ||
          (i == keyframes.length - 1 && keyframes.length > 1)) {
        i++;
        continue;
      }
      final previous = i > 0 ? keyframes[i - 1] as Map : null;
      counts.keyframesWithoutStartValueFixed++;
      if (previous != null && previous['e'] != null) {
        keyframe['s'] = _copy(previous['e']);
        i++;
      } else {
        keyframes.removeAt(i);
      }
    }
    return keyframes.any((keyframe) => (keyframe as Map).containsKey('s'));
  }

  /// A keyframe's easing handle (`o`/`i`): an `{x, y}` object whose axes
  /// are numbers or lists of them (at most two for a value whose dimensions
  /// ease separately), or a list of two numbers. Removed when it's neither,
  /// which makes the keyframe linear.
  void _easing(Map keyframe, String key, bool multiDimensional) {
    if (!keyframe.containsKey(key)) return;
    final handle = keyframe[key];
    if (handle is Map) {
      for (final axis in const ['x', 'y']) {
        _axis(handle, axis, maxLength: multiDimensional ? 2 : null);
      }
      return;
    }
    final numbers = handle is List ? _numbers(handle) : null;
    if (numbers != null && numbers.length >= 2) {
      if (!identical(numbers, handle)) keyframe[key] = numbers;
      return;
    }
    keyframe.remove(key);
    counts.mistypedValuesFixed++;
  }

  /// A keyframe's spatial tangent (`to`/`ti`): a point.
  void _tangent(Map keyframe, String key) {
    if (!keyframe.containsKey(key)) return;
    final tangent = keyframe[key];
    if (tangent is Map) {
      _pointObject(tangent);
      return;
    }
    final fixed = tangent is List ? _components(tangent, _Value.point) : null;
    if (fixed == null || identical(fixed, _invalid)) {
      keyframe.remove(key);
      counts.mistypedValuesFixed++;
    } else if (!identical(fixed, tangent)) {
      keyframe[key] = fixed;
    }
  }

  /// A path's closed flag and point lists. A point that isn't one is left
  /// for sanitize's path repair.
  Map _path(Map path) {
    _field(path, 'c', _Field.boolean);
    for (final key in const ['v', 'i', 'o']) {
      final points = _list(path, key);
      if (points == null) continue;
      List<dynamic>? fixed;
      for (var j = 0; j < points.length; j++) {
        final point = points[j];
        if (point is! List) continue;
        final numbers = _numbers(point);
        if (numbers == null || numbers.isEmpty) continue;
        final full = numbers.length >= 2 ? numbers : [numbers.first, 0];
        if (!identical(full, numbers)) counts.componentCountsFixed++;
        if (identical(full, point)) continue;
        (fixed ??= [...points])[j] = full;
      }
      if (fixed != null) path[key] = fixed;
    }
    return path;
  }

  /// A text document's fields.
  Map _document(Map document) {
    _field(document, 't', _Field.string);
    _field(document, 'f', _Field.string);
    _field(document, 's', _Field.number);
    _field(document, 'j', _Field.code);
    _field(document, 'tr', _Field.integer);
    for (final key in const ['lh', 'ls', 'sw']) {
      _field(document, key, _Field.number);
    }
    _field(document, 'of', _Field.boolean);
    // Colors: read as three numbers from 0 to 1, the rest skipped; a
    // channel out of range `lottie` wraps around, lottie-web clamps.
    for (final key in const ['fc', 'sc']) {
      if (!document.containsKey(key)) continue;
      final value = document[key];
      final numbers = value is List ? _numbers(value) : null;
      if (numbers == null || numbers.isEmpty) {
        document.remove(key);
        counts.mistypedValuesFixed++;
        continue;
      }
      var color = numbers;
      if (color.length < 3) {
        color = [...color, for (var i = color.length; i < 3; i++) 0];
        counts.componentCountsFixed++;
      }
      if (color.take(3).any((c) => (c as num) < 0 || c > 1)) {
        color = [
          for (var i = 0; i < color.length; i++)
            i < 3 ? (color[i] as num).clamp(0, 1) : color[i],
        ];
        counts.outOfRangeColorsFixed++;
      }
      if (!identical(color, value)) document[key] = color;
    }
    // The text box's position and size: read as exactly two numbers.
    for (final key in const ['ps', 'sz']) {
      if (!document.containsKey(key)) continue;
      final value = document[key];
      final numbers = value is List ? _numbers(value) : null;
      if (numbers == null) {
        document.remove(key);
        counts.mistypedValuesFixed++;
      } else if (numbers.length < 2) {
        document.remove(key);
        counts.componentCountsFixed++;
      } else if (numbers.length > 2) {
        document[key] = numbers.sublist(0, 2);
        counts.componentCountsFixed++;
      } else if (!identical(numbers, value)) {
        document[key] = numbers;
      }
    }
    return document;
  }

  // --- Numbers --------------------------------------------------------

  /// [value] as a number `lottie` reads: itself, a number written as a
  /// string, or `null` when it's none.
  num? _number(dynamic value) {
    if (value is num) return value;
    if (value is String) {
      final number = _parseNumber(value);
      if (number != null) _numericStringSeen = true;
      return number;
    }
    return null;
  }

  /// [list] as numbers, the way lottie-web reads a list of numbers: `null`
  /// is `0` and a boolean `0` or `1`; a number written as a string is that
  /// number. `null` when an entry is anything else. [list] itself when it
  /// already holds only numbers.
  List<dynamic>? _numbers(List<dynamic> list) {
    if (list.every((e) => e is num)) return list;
    final numbers = <dynamic>[];
    var mistyped = 0;
    var numericStrings = false;
    for (final e in list) {
      if (e is num) {
        numbers.add(e);
      } else if (e == null || e is bool) {
        numbers.add(e == true ? 1 : 0);
        mistyped++;
      } else {
        final number = e is String ? _parseNumber(e) : null;
        if (number == null) return null;
        numbers.add(number);
        numericStrings = true;
      }
    }
    counts.mistypedValuesFixed += mistyped;
    if (numericStrings) _numericStringSeen = true;
    return numbers;
  }
}

/// Whether [value] is a whole number.
bool _isWhole(num value) => value is int || value == value.roundToDouble();

/// A finite number spelled by [text], or `null` (JSON has no NaN/Infinity).
num? _parseNumber(String text) {
  final number = num.tryParse(text.trim());
  return number != null && number.isFinite ? number : null;
}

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
