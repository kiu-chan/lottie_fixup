/// Removes layer effects (`ef`) the `lottie` Flutter package never renders,
/// so a composition loads without its "Lottie doesn't support layer effects"
/// warning.
///
/// `lottie`'s layer parser reads only two effect types out of a layer's
/// `ef` list — Gaussian Blur (`"ty": 29`) and Drop Shadow (`"ty": 25`) — and
/// skips every other entry. But it adds the warning for *any* `ef` key, even
/// one holding nothing but those two. The usual culprits are After Effects
/// Expression Controls (Slider/Angle/Checkbox/Color/Point/Layer Control,
/// exported as `"ty": 5` groups) that a rig's expressions read their
/// parameters from, plus effects `lottie` can't draw (Brightness & Contrast,
/// Stroke, a Fill or Tint `bakeColorEffects` couldn't bake...). None of
/// them change what `lottie` renders, so removing them is lossless for it.
///
/// Blur and Drop Shadow entries are kept, unless disabled (`"en": 0`, which
/// Bodymovin writes when it exports hidden data): After Effects doesn't draw
/// a disabled effect, but `lottie` reads no `en` and draws it. A layer left
/// with an empty `ef` list has the key removed entirely, since the empty
/// list alone still triggers the warning.
///
/// Runs after expression baking, so an expression reading an effect's
/// value has been baked by then — but one that couldn't be is left in the
/// file, and an effect it reads stays (see [effectsReadByExpressions]):
/// `lottie` runs no expression, but lottie-web does, and it stops drawing
/// the whole animation at one that reads an effect no longer there. A
/// disabled Blur or Drop Shadow that stays becomes a disabled group of its
/// values (`"ty": 5`, as an expression control is exported), which no
/// player draws.
library;

/// `lottie`-supported layer effect types: Drop Shadow and Gaussian Blur.
const Set<int> _supportedEffectTypes = {25, 29};

/// Result of one [stripUnsupportedEffects] call.
class EffectStripResult {
  const EffectStripResult({
    required this.effectsRemoved,
    required this.layersCleared,
    required this.effectNames,
    this.keptEffectNames = const [],
    this.effectsKeptAsValues = 0,
  });

  /// Top-level `ef` entries removed, across the root and every precomp.
  final int effectsRemoved;

  /// Layers whose `ef` key was removed entirely — every entry in it was
  /// unsupported, or it was already empty (or not a list) on input.
  final int layersCleared;

  /// The `nm` of every removed entry (with repeats), for reporting.
  final List<String> effectNames;

  /// The `nm` of every effect `lottie` ignores, or draws although it's
  /// disabled, that stays because an expression left in the file reads it
  /// (with repeats).
  final List<String> keptEffectNames;

  /// Disabled Blur and Drop Shadow effects among [keptEffectNames], turned
  /// into a disabled group of their values that no player draws.
  final int effectsKeptAsValues;

  bool get changed =>
      effectsRemoved > 0 || layersCleared > 0 || effectsKeptAsValues > 0;
}

/// Removes every layer effect `lottie` ignores, or draws although it's
/// disabled, from [doc] in place, across the root layers and every precomp
/// asset's layers — but those an expression left in the file reads.
EffectStripResult stripUnsupportedEffects(Map<String, dynamic> doc) {
  final read = effectsReadByExpressions(doc);
  var removed = 0;
  var cleared = 0;
  var asValues = 0;
  final names = <String>[];
  final kept = <String>[];

  void strip(List<dynamic> layers) {
    for (final l in layers) {
      if (l is! Map || !l.containsKey('ef')) continue;
      final ef = l['ef'];
      if (ef is List) {
        ef.removeWhere((e) {
          final drawn = e is Map && _supportedEffectTypes.contains(e['ty']);
          if (drawn && e['en'] != 0 && e['en'] != false) return false;
          if (e is Map && read(e)) {
            if (drawn) {
              keepValuesOnly(e);
              asValues++;
            }
            kept.add('${e['nm']}');
            return false;
          }
          removed++;
          names.add(e is Map ? '${e['nm']}' : '$e');
          return true;
        });
        if (ef.isNotEmpty) continue;
      }
      l.remove('ef');
      cleared++;
    }
  }

  strip((doc['layers'] as List?) ?? const []);
  for (final asset in (doc['assets'] as List? ?? const [])) {
    if (asset is Map && asset['layers'] is List) {
      strip(asset['layers'] as List);
    }
  }

  return EffectStripResult(
    effectsRemoved: removed,
    layersCleared: cleared,
    effectNames: names,
    keptEffectNames: kept,
    effectsKeptAsValues: asValues,
  );
}

/// Which layer effects the expressions left in [doc] may read, as a test
/// on an effect. An expression reads the effects it names — calling
/// `effect('Name')`, or a layer's Effects group (`('ADBE Effect
/// Parade')`, `('Effects')`, or its index, `(4)`, as RubberHose does) and
/// then the name, matched as lottie-web does by name (`nm`) or match name
/// (`mn`) — or, reading one any other way (by index, or by a name it
/// works out as it runs), any effect.
bool Function(Map effect) effectsReadByExpressions(Map<String, dynamic> doc) {
  final names = <String>{};
  var any = false;
  void walk(dynamic node) {
    if (node is List) {
      for (final value in node) {
        walk(value);
      }
    } else if (node is Map) {
      final expression = node['x'];
      if (expression is String) {
        final rest = expression.replaceAllMapped(_namedEffect, (match) {
          names.add(_unquoted(match[1]!));
          return ' ';
        });
        if (_otherEffectRead.hasMatch(rest)) any = true;
      }
      for (final value in node.values) {
        walk(value);
      }
    }
  }

  walk(doc);
  if (any) return (_) => true;
  return (effect) =>
      names.contains(effect['nm']) || names.contains(effect['mn']);
}

/// Makes [effect] a disabled group of its values (`"ty": 5`, `"en": 0`),
/// as an expression control is exported: an expression reads its values
/// as before, but no player draws it.
void keepValuesOnly(Map effect) {
  effect['ty'] = 5;
  effect['en'] = 0;
}

/// An effect named in an expression: `effect('Name')`, or a layer's
/// Effects group and then `('Name')`. Group 1 is the quoted name.
final _namedEffect = RegExp(
  r'(?:\beffect\s*\(|\(\s*(?:4|'
  r'''['"](?:ADBE Effect Parade|[Ee]ffects)['"]'''
  r')\s*\)\s*\()'
  r'''\s*('(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*")\s*\)''',
);

/// Reading an effect some other way, once the reads that name one are
/// taken out: by the word, or through a layer's Effects group by index.
final _otherEffectRead = RegExp(
  r'\beffects?\b|effect parade|\b(?:thisLayer|parent)\s*\(\s*4\s*\)|'
  r'\)\s*\(\s*4\s*\)',
  caseSensitive: false,
);

/// [literal], a quoted string in an expression, without its quotes and
/// escapes.
String _unquoted(String literal) => literal
    .substring(1, literal.length - 1)
    .replaceAllMapped(RegExp(r'\\(.)'), (match) => match[1]!);
