/// Bakes the expressions `bakeLoopExpressions` doesn't handle — anything
/// other than a `loopOut`/`loopIn`/`loopOutDuration`/`loopInDuration` call —
/// by evaluating them at every frame in `[doc.ip, doc.op]` and writing the
/// result as real keyframes, only as many as play it back the same (see
/// `keyframesFromSamples`): one wherever the value changes speed, moving on
/// linearly (a color, one every frame it changes: `lottie` blends colors
/// in linear light), a hold where it jumps between two frames, and a static
/// value when it never changes. Supported: continuous `time`-based motion
/// (e.g. `time * 180`), cross-layer links
/// (`thisComp.layer('Name').transform.position[.valueAtTime(t)]`) and their
/// same-layer equivalent (`thisLayer.transform.position`, or bare
/// `transform.position`), effect controls (`effect('Slider Control')
/// ('Slider')`, on this layer or another), the properties of a shape
/// layer's contents (`content('Shape 1').content('Stroke 1').strokeWidth`,
/// on this layer, another or its `parent`), the layer's `index`/`inPoint`/
/// `outPoint`, `thisComp.width`/`height`/`duration`/`frameDuration`/
/// `numLayers`, the `Math.*` namespace,
/// `linear()`/`ease()`/`easeIn()`/`easeOut()`/`clamp()`,
/// `add()`/`sub()`/`mul()`/`div()`, `length()`/`normalize()`/
/// `degreesToRadians()`/`radiansToDegrees()`, `if`/`else`, and the
/// `random()`/`Math.random()`/`wiggle()` builtins — written plainly or the
/// way Bodymovin rewrites them on export (`$bm_mul(time, 180)`).
///
/// This runs on both never-keyframed properties (`"a": 0`, value stored
/// directly in `k`) and already-keyframed ones (`"a": 1`): for the latter,
/// the property's own original keyframe curve — sampled the way After
/// Effects plays it, holds, easing and motion path included — becomes the
/// per-frame `value`/`wiggle()` base, matching how After Effects evaluates an
/// expression layered on top of real keyframes (the expression's result is
/// authoritative; the original keyframes are only "raw material" available
/// through `value`/`valueAtTime()`, not blended with the expression's
/// output).
///
/// `random()`/`wiggle()` can't be reproduced bit-for-bit — After Effects'
/// noise/PRNG is proprietary — so this bakes a plausible approximation
/// instead: `random(min, max)` draws a fresh uniform value every frame
/// (held, not interpolated, matching AE's per-frame flicker), and
/// `wiggle(freq, amp)` linearly interpolates between random knots placed
/// `1/freq` seconds apart. Both use a seed derived from the layer and
/// expression text, so baking the same file twice produces the same result.
///
/// A reference that is the *entire* expression — to a layer's transform
/// (`thisComp.layer('Name').transform.<prop>`/`thisLayer.transform.<prop>`),
/// an effect control, or a property of a shape layer's contents
/// (`thisComp.layer('Colors').content('Fill 1').color`, a path) — is copied
/// exactly, the referenced property's own keyframes and easing verbatim,
/// onto a never-keyframed property with as many dimensions, and a path onto
/// any path. One reading the very property it is on reads that property's
/// value before the expression, as After Effects does, so the expression is
/// just removed. Combined into a larger expression (e.g. added to a
/// constant), or pointing at a position with separated dimensions, a
/// reference is instead sampled like any other expression.
///
/// A reference to a property (or an effect control) that itself still has
/// a pending expression is baked in dependency order — the referenced
/// property is baked first, recursively, regardless of which order
/// layers/properties happen to appear in the document — so it's always the
/// referenced property's final value being copied/sampled, never a stale
/// pre-expression one. A genuine
/// reference cycle (already undefined behavior in After Effects itself)
/// bakes against the cycle-closing property's current state rather than
/// recursing forever.
///
/// A `wiggle()`-only expression on a shape path's `ks` (a `{i,o,v,c}` map,
/// not a plain number/vector) gets its own dedicated bake: each vertex is
/// wiggled independently (its own seed, its own knots), leaving the `i`/`o`
/// tangent handles untouched since Lottie stores them as offsets relative to
/// `v`, not absolute points. General arithmetic on a path value isn't
/// supported — After Effects doesn't support it either.
///
/// Not supported (left untouched, reported via
/// [PropertyBakeResult.skippedExpressions]): references into a nested comp,
/// any expression using syntax this evaluator doesn't understand, and any
/// expression on a shape path but `wiggle()` and a reference to a path.
///
/// Baking `random()`/`wiggle()`, an expression on an already-keyframed
/// property, `wiggle()` on a shape path, and `ease()`/`easeIn()`/
/// `easeOut()` are each individually approximations or judgment calls
/// rather than an exact match to After Effects — pass a [BakeOptions] to opt
/// out of any of them; see its doc comments for what each one changes.
library;

import 'bake_options.dart';
import 'expression_evaluator.dart';
import 'property_sampler.dart' show keyframesFromSamples, sameValue;

/// Result of baking property expressions in one document.
class PropertyBakeResult {
  const PropertyBakeResult({
    required this.propertiesBaked,
    required this.skippedExpressions,
  });

  /// How many properties had an expression baked into real keyframes or
  /// (for a bare cross-layer reference) an exact keyframe copy.
  final int propertiesBaked;

  /// Expressions found that were left untouched: unresolvable references, or
  /// syntax this evaluator doesn't understand.
  final List<String> skippedExpressions;

  bool get changed => propertiesBaked > 0;
}

/// Walks [doc] and bakes every supported non-loop expression found, mutating
/// [doc] in place. Meant to run after `bakeLoopExpressions` in the same
/// document, so loop expressions it already handled are gone by the time
/// this pass sees the tree.
PropertyBakeResult bakePropertyExpressions(
  Map<String, dynamic> doc, {
  BakeOptions options = const BakeOptions(),
}) {
  final rate = doc['fr'], ip = doc['ip'], op = doc['op'];
  final num fr = rate is num ? rate : 30;
  final num start = ip is num ? ip : 0;
  final num end = op is num ? op : start;
  var baked = 0;
  final skipped = <String>[];
  // Tracked across the whole document (not reset per layer/asset) so a
  // reference to a property that hasn't been walked to yet — anywhere in
  // the same comp — is baked on demand, in dependency order, instead of
  // copying/sampling whatever stale pre-expression value it still held at
  // the moment the top-down walk happened to reach it. See _bakeWithDeps.
  final visiting = <Map<String, dynamic>>{};
  final attempted = <Map<String, dynamic>>{};

  void walkLayers(List<dynamic> rawLayers, _Comp comp) {
    final layers = rawLayers.whereType<Map<String, dynamic>>().toList();
    for (final layer in layers) {
      _walkNode(
        layer,
        layer,
        layers,
        comp,
        fr,
        start,
        end,
        options,
        (didBake) {
          if (didBake) {
            baked++;
          }
        },
        skipped,
        visiting,
        attempted,
      );
    }
  }

  walkLayers((doc['layers'] as List?) ?? const [], (
    width: doc['w'] as num?,
    height: doc['h'] as num?,
    duration: end / fr,
  ));
  final sizes = _precompSizes(doc);
  for (final asset in (doc['assets'] as List? ?? const [])) {
    if (asset is Map && asset['layers'] is List) {
      final size = sizes[asset['id']];
      walkLayers(asset['layers'] as List, (
        width: size?.$1,
        height: size?.$2,
        duration: null,
      ));
    }
  }

  return PropertyBakeResult(
    propertiesBaked: baked,
    skippedExpressions: skipped,
  );
}

void _walkNode(
  dynamic node,
  Map<String, dynamic> layer,
  List<Map<String, dynamic>> layers,
  _Comp comp,
  num fr,
  num start,
  num end,
  BakeOptions options,
  void Function(bool baked) report,
  List<String> skipped,
  Set<Map<String, dynamic>> visiting,
  Set<Map<String, dynamic>> attempted,
) {
  if (node is Map<String, dynamic>) {
    if (node['x'] is String) {
      _bakeWithDeps(
        node,
        layer,
        layers,
        comp,
        fr,
        start,
        end,
        options,
        report,
        skipped,
        visiting,
        attempted,
      );
    }
    for (final value in node.values.toList()) {
      _walkNode(
        value,
        layer,
        layers,
        comp,
        fr,
        start,
        end,
        options,
        report,
        skipped,
        visiting,
        attempted,
      );
    }
  } else if (node is List) {
    for (final value in node) {
      _walkNode(
        value,
        layer,
        layers,
        comp,
        fr,
        start,
        end,
        options,
        report,
        skipped,
        visiting,
        attempted,
      );
    }
  }
}

/// Bakes [node]'s expression, first recursively baking any not-yet-baked
/// same-layer or cross-layer property it references, so a bare/sampled
/// reference always sees its source's *final* baked value — regardless of
/// which order layers or properties happen to appear in the document —
/// rather than whatever pre-expression value the source still held at the
/// moment the top-down walk happened to reach it (see
/// `_referencedProperties`).
/// Memoized via [attempted] so no node is ever (re-)baked or (re-)reported
/// twice; [visiting] breaks a reference cycle (already undefined behavior
/// in After Effects itself) by letting the cycle-closing node bake against
/// its target's current — possibly still-unbaked — state instead of
/// recursing forever.
void _bakeWithDeps(
  Map<String, dynamic> node,
  Map<String, dynamic> layer,
  List<Map<String, dynamic>> layers,
  _Comp comp,
  num fr,
  num start,
  num end,
  BakeOptions options,
  void Function(bool baked) report,
  List<String> skipped,
  Set<Map<String, dynamic>> visiting,
  Set<Map<String, dynamic>> attempted,
) {
  if (attempted.contains(node)) return;
  if (!visiting.add(node)) {
    return; // cycle: bake this edge against current state
  }

  final expr = node['x'] as String;
  try {
    final program = parseProgram(expr);
    final ctx = _referenceContext(layers, layer, fr);
    for (final target in _referencedProperties(program, ctx)) {
      if (target['x'] is! String || attempted.contains(target)) continue;
      final targetLayer = _layerHolding(layers, target);
      if (targetLayer == null) continue;
      _bakeWithDeps(
        target,
        targetLayer,
        layers,
        comp,
        fr,
        start,
        end,
        options,
        report,
        skipped,
        visiting,
        attempted,
      );
    }
  } catch (_) {
    // Unparsable or otherwise malformed; _tryBake below fails the same way
    // and reports it — nothing to prebake here either way.
  }

  visiting.remove(node);
  final ok = _tryBake(node, expr, layer, layers, comp, fr, start, end, options);
  attempted.add(node);
  report(ok);
  if (!ok) skipped.add(expr);
}

/// Whether `k` is a never-keyframed raw value (a plain number, or a plain
/// list of numbers).
bool _isRawValue(dynamic k) {
  if (k is num) return true;
  if (k is List) return k.every((v) => v is num);
  return false;
}

/// Whether `k` is an already-keyframed numeric property (a list of keyframe
/// objects whose `s` is a plain numeric list) — position/scale/rotation/
/// opacity/anchorPoint, not a shape path. In Bodymovin's legacy shape the
/// last keyframe has no `s`: it only marks where the one before it, which
/// carries its own end value `e`, ends.
bool _isNumericKeyframeList(dynamic k) {
  if (k is! List || k.isEmpty) return false;
  bool numeric(dynamic v) =>
      v is List && v.isNotEmpty && v.every((e) => e is num);
  for (var i = 0; i < k.length; i++) {
    final kf = k[i];
    if (kf is! Map) return false;
    if (numeric(kf['s'])) continue;
    final legacyEnd =
        i > 0 &&
        i == k.length - 1 &&
        kf['s'] == null &&
        numeric((k[i - 1] as Map)['e']);
    if (!legacyEnd) return false;
  }
  return true;
}

int _stableSeed(String key) {
  var h = 0x811c9dc5;
  for (final unit in key.codeUnits) {
    h ^= unit;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

bool _tryBake(
  Map<String, dynamic> node,
  String expr,
  Map<String, dynamic> layer,
  List<Map<String, dynamic>> layers,
  _Comp comp,
  num fr,
  num start,
  num end,
  BakeOptions options,
) {
  final List<StmtNode> program;
  try {
    program = parseProgram(expr);
  } catch (_) {
    // Anything from an unparsable expression — an `ExpressionEvalError`, or
    // a lower-level exception from unusual/malformed syntax the tokenizer
    // wasn't expecting (e.g. a malformed numeric literal) — is treated the
    // same way: leave this one expression unsupported rather than letting
    // it crash processing of the rest of the document.
    return false;
  }
  final k = node['k'];
  if (_isKeyframed(k) && !options.bakeOnKeyframedProperties) return false;
  if (_bakeReference(node, program, layer, layers, fr)) return true;
  if (k is Map<String, dynamic> && k['v'] is List) {
    if (!options.bakeShapePathWiggle || !options.bakeRandomAndWiggle) {
      return false;
    }
    return _tryBakeShapePath(node, k, program, expr, layer, fr, start, end);
  }
  return _tryBakeNumeric(
    node,
    k,
    program,
    expr,
    layer,
    layers,
    comp,
    fr,
    start,
    end,
    options,
  );
}

/// Bakes [node]'s expression when it is only a reference to a property
/// (see [resolveReference]), and returns whether it did: when that
/// property is [node] itself, it keeps its value before the expression, as
/// After Effects reads a property's own value, so only the expression goes;
/// when it is another of the same kind — numbers with as many dimensions
/// onto a never-keyframed [node], or a path onto a path — its value is
/// copied, keyframes and easing included.
bool _bakeReference(
  Map<String, dynamic> node,
  List<StmtNode> program,
  Map<String, dynamic> layer,
  List<Map<String, dynamic>> layers,
  num fr,
) {
  var expr = _finalValueExpr(program);
  if (expr is MemberNode && expr.name == 'value') expr = expr.target;
  if (expr == null) return false;
  final dynamic ref;
  try {
    ref = resolveReference(expr, _referenceContext(layers, layer, fr));
  } catch (_) {
    return false;
  }
  if (ref is! PropertyRef) return false;
  final source = ref.prop;
  if (identical(source, node)) {
    node.remove('x');
    return true;
  }
  final value = source['k'];
  // A position with separated dimensions keeps its values in `x`/`y`, and
  // a property still waiting on its own expression has no value to copy.
  if (value == null || source['s'] == true || source['x'] is String) {
    return false;
  }
  final k = node['k'];
  final sameKind = _isPathValue(k)
      ? _isPathValue(value)
      : _isRawValue(k) && _dimensions(value) == _dimensions(k);
  if (!sameKind) return false;
  node['a'] = source['a'] ?? (_isKeyframed(value) ? 1 : 0);
  node['k'] = _deepClone(value);
  node.remove('x');
  return true;
}

bool _tryBakeNumeric(
  Map<String, dynamic> node,
  dynamic k,
  List<StmtNode> program,
  String expr,
  Map<String, dynamic> layer,
  List<Map<String, dynamic>> layers,
  _Comp comp,
  num fr,
  num start,
  num end,
  BakeOptions options,
) {
  final isRaw = _isRawValue(k);
  final isKeyframed = !isRaw && _isNumericKeyframeList(k);
  if (!isRaw && !isKeyframed) return false; // e.g. a shape path handled above

  if (!options.bakeRandomAndWiggle &&
      (_programCallsFunction(program, 'random') ||
          _programCallsFunction(program, 'wiggle'))) {
    return false;
  }
  if (!options.bakeApproximateEasing &&
      (_programCallsFunction(program, 'ease') ||
          _programCallsFunction(program, 'easeIn') ||
          _programCallsFunction(program, 'easeOut'))) {
    return false;
  }

  final int targetDims;
  final List<num> initialBaseValue;
  final Map<String, dynamic>? originalKeyframedProp;
  if (isRaw) {
    targetDims = k is List ? k.length : 1;
    initialBaseValue = k is List ? k.cast<num>() : [k as num];
    originalKeyframedProp = null;
  } else {
    final keyframes = (k as List).cast<Map<String, dynamic>>();
    targetDims = (keyframes.first['s'] as List).length;
    originalKeyframedProp = {'a': 1, 'k': _deepClone(keyframes)};
    try {
      initialBaseValue = sampleRawProperty(
        originalKeyframedProp,
        (keyframes.first['t'] as num?) ?? 0,
      );
    } catch (_) {
      return false;
    }
  }

  final seedKey =
      '${layer['nm'] ?? layer['ind'] ?? layers.indexOf(layer)}::$expr';
  final ctx = EvalContext(
    layers: layers,
    selfLayer: layer,
    fr: fr,
    targetDims: targetDims,
    baseValue: initialBaseValue,
    seed: _stableSeed(seedKey),
    compWidth: comp.width,
    compHeight: comp.height,
    compDuration: comp.duration,
  );
  final isHold = _programCallsFunction(program, 'random');

  List<num> valueAt(num frame) {
    ctx.timeFrame = frame;
    if (originalKeyframedProp != null) {
      ctx.baseValue = sampleRawProperty(originalKeyframedProp, frame);
    }
    final value = runProgram(program, ctx);
    return targetDims == 1
        ? [_toNum(value)]
        : _toVector(value, targetDims, ctx.baseValue);
  }

  final keyframes = <Map<String, dynamic>>[];
  try {
    for (var f = start.ceil(); f <= end.floor(); f++) {
      keyframes.add({'t': f, 's': valueAt(f), if (isHold) 'h': 1});
    }
    // A value that stays put until the next frame and changes right there —
    // read from a property with hold keyframes, or posterized — jumps
    // rather than moving between the two: its keyframe holds. Not checked
    // for random()/wiggle(), whose values each call draws.
    if (!isHold && !_programCallsFunction(program, 'wiggle')) {
      for (var i = 0; i < keyframes.length - 1; i++) {
        final value = keyframes[i]['s'] as List<num>;
        if (sameValue(value, keyframes[i + 1]['s'] as List<num>)) continue;
        final next = keyframes[i + 1]['t'] as num;
        if (sameValue(value, valueAt(next - _justBefore))) {
          keyframes[i]['h'] = 1;
        }
      }
    }
  } catch (_) {
    // As above: any failure sampling any single frame (an unsupported
    // construct, a non-finite result from `_toNum`/`_toVector`, or a
    // lower-level exception from malformed data reached through a
    // cross-layer reference) discards this property's partial bake and
    // reports it unsupported, rather than crashing or writing a partially
    // baked property.
    return false;
  }
  if (keyframes.isEmpty) return false;

  final kept = keyframesFromSamples(keyframes, color: _isColor(node, layer));
  if (kept.length == 1) {
    // Never changes: a static value, a number where the property had one.
    final value = kept.single['s'] as List<num>;
    node['a'] = 0;
    node['k'] = (isRaw ? k is num : targetDims == 1) ? value.single : value;
  } else {
    node['a'] = 1;
    node['k'] = kept;
  }
  node.remove('x');
  return true;
}

/// Bakes a `wiggle(freq, amp)`-only expression on a shape path (`k` shaped
/// `{i, o, v, c}`): wiggles each vertex independently (its own seed derived
/// from the vertex index, so points don't all jitter in lockstep), leaving
/// the `i`/`o` tangent handles as-is since Lottie stores them as offsets
/// relative to `v`. Any other expression on a path is left unsupported —
/// arithmetic directly on a path value isn't something After Effects
/// supports either.
bool _tryBakeShapePath(
  Map<String, dynamic> node,
  Map<String, dynamic> k,
  List<StmtNode> program,
  String expr,
  Map<String, dynamic> layer,
  num fr,
  num start,
  num end,
) {
  final vRaw = k['v'];
  final iRaw = k['i'];
  final oRaw = k['o'];
  if (vRaw is! List || iRaw is! List || oRaw is! List) return false;
  if (vRaw.any((p) => p is! List || p.length != 2)) return false;

  final valueExpr = _finalValueExpr(program);
  if (valueExpr is! CallNode ||
      valueExpr.callee is! IdentNode ||
      (valueExpr.callee as IdentNode).name != 'wiggle') {
    return false;
  }

  final vertices = vRaw.map((p) => (p as List).cast<num>()).toList();
  final layers = [layer];
  final seedKey = '${layer['nm'] ?? layer['ind']}::$expr';
  final contexts = [
    for (var i = 0; i < vertices.length; i++)
      EvalContext(
        layers: layers,
        selfLayer: layer,
        fr: fr,
        targetDims: 2,
        baseValue: vertices[i],
        seed: _stableSeed('$seedKey::v$i'),
      ),
  ];

  final keyframes = <Map<String, dynamic>>[];
  try {
    for (var f = start.ceil(); f <= end.floor(); f++) {
      final newVerts = <List<num>>[];
      for (final vertexCtx in contexts) {
        vertexCtx.timeFrame = f;
        newVerts.add(
          _toVector(runProgram(program, vertexCtx), 2, vertexCtx.baseValue),
        );
      }
      keyframes.add({
        't': f,
        's': [
          {'i': iRaw, 'o': oRaw, 'v': newVerts, 'c': k['c']},
        ],
      });
    }
  } catch (_) {
    return false;
  }
  if (keyframes.isEmpty) return false;

  final kept = keyframesFromSamples(keyframes);
  if (kept.length == 1) {
    node['a'] = 0;
    node['k'] = (kept.single['s'] as List).single;
  } else {
    node['a'] = 1;
    node['k'] = kept;
  }
  node.remove('x');
  return true;
}

/// Whether [node] is a color of [layer]: a fill's or a stroke's, a
/// gradient's colors, a text animator's fill or stroke color, or a color
/// effect control.
bool _isColor(Map<String, dynamic> node, Map<String, dynamic> layer) {
  bool holds(dynamic parent) {
    if (parent is List) return parent.any(holds);
    if (parent is! Map) return false;
    for (final MapEntry(:key, :value) in parent.entries) {
      if (identical(value, node)) {
        return switch (key) {
          'c' => parent['ty'] == 'fl' || parent['ty'] == 'st',
          'fc' || 'sc' => true,
          'v' => parent['ty'] == 2,
          _ => false,
        };
      }
      if (key == 'g' && value is Map && identical(value['k'], node)) {
        return parent['ty'] == 'gf' || parent['ty'] == 'gs';
      }
      if (holds(value)) return true;
    }
    return false;
  }

  return holds(layer);
}

/// How long before a frame a baked value is read to tell whether it
/// jumps at that frame, in frames.
const _justBefore = 1e-3;

/// Rejects a non-finite (`NaN`/`Infinity`) result rather than letting it
/// reach a baked keyframe: Dart's arithmetic doesn't throw on e.g. division
/// by zero (`1 / 0` is silently `Infinity`, not an error), but `jsonEncode`
/// throws on a non-finite double, and it would do so later — at
/// serialization time, in `fixup_decoder.dart`/`bin/lottie_fixup.dart` —
/// rather than here, where the offending property and expression are still
/// known. Checked only at final materialization (here), not on every
/// intermediate arithmetic op, so an expression like `clamp(1 / x, -100,
/// 100)` still bakes: `_clamp` already saturates an intermediate `Infinity`
/// to its finite bounds before the result ever reaches this check.
num _finite(num v) {
  if (!v.isFinite) {
    throw ExpressionEvalError('expected a finite number, got $v');
  }
  return v;
}

num _toNum(dynamic v) {
  if (v is num) return _finite(v);
  if (v is List && v.length == 1 && v.first is num) {
    return _finite(v.first as num);
  }
  throw ExpressionEvalError('expected a scalar result');
}

/// [v] as a [dims]-component value. An array with fewer components keeps
/// [base]'s for the rest — a 2D layer's `[x, y]` for its `[x, y, z]`
/// position — and one with more drops the extra ones.
List<num> _toVector(dynamic v, int dims, List<num> base) {
  if (v is num) return [for (var i = 0; i < dims; i++) _finite(v)];
  if (v is List && v.isNotEmpty && v.every((e) => e is num)) {
    return [
      for (var i = 0; i < dims; i++)
        _finite(i < v.length ? v[i] as num : (i < base.length ? base[i] : 0)),
    ];
  }
  throw ExpressionEvalError('expected a $dims-component result');
}

/// The value-producing expression of [program]'s last assignment/bare
/// statement — mirroring how a simplified AE expression's "returned" value
/// works — or null if [program] uses any control flow (`if`/a standalone
/// block), which the fast-path checks that consume this can't safely
/// pattern-match through. `var` declarations (with or without an
/// initializer) never change the candidate, matching how they're
/// side-effect-only for this purpose.
ExprNode? _finalValueExpr(List<StmtNode> program) {
  ExprNode? candidate;
  for (final stmt in program) {
    switch (stmt) {
      case VarDeclStmt _:
        continue;
      case AssignStmt a:
        candidate = a.value;
      case ExprStmt e:
        candidate = e.expr;
      default:
        return null;
    }
  }
  return candidate;
}

/// Whether [program] calls [name]: `random()`, or `Math.random()`, which
/// bakes the way `random()` does.
bool _programCallsFunction(List<StmtNode> program, String name) {
  var found = false;
  _visitExpressions(program, (node) {
    if (!found && node is CallNode) {
      final callee = node.callee;
      found =
          (callee is IdentNode && callee.name == name) ||
          (callee is MemberNode &&
              callee.name == name &&
              callee.target is IdentNode &&
              (callee.target as IdentNode).name == 'Math');
    }
    return found;
  });
  return found;
}

/// Every property [program] reads through a reference (see
/// [resolveReference]) — anywhere in it, since a reference can sit inside
/// an `if` branch or a `var` initializer — for baking an expression on one
/// of them first.
List<Map<String, dynamic>> _referencedProperties(
  List<StmtNode> program,
  EvalContext ctx,
) {
  final found = <Map<String, dynamic>>[];
  _visitExpressions(program, (node) {
    final ref = resolveReference(node, ctx);
    if (ref is! PropertyRef) return false;
    found.add(ref.prop);
    return true;
  });
  return found;
}

/// Calls [visit] on every expression of [program], each before the
/// expressions inside it, which are skipped when [visit] returns true.
void _visitExpressions(
  List<StmtNode> program,
  bool Function(ExprNode node) visit,
) {
  void expression(ExprNode node) {
    if (visit(node)) return;
    switch (node) {
      case CallNode c:
        expression(c.callee);
        c.args.forEach(expression);
      case BinaryNode b:
        expression(b.left);
        expression(b.right);
      case CompareNode c:
        expression(c.left);
        expression(c.right);
      case LogicalNode l:
        expression(l.left);
        expression(l.right);
      case TernaryNode t:
        expression(t.cond);
        expression(t.thenExpr);
        expression(t.elseExpr);
      case UnaryNode u:
        expression(u.operand);
      case MemberNode m:
        expression(m.target);
      case IndexNode ix:
        expression(ix.target);
        expression(ix.index);
      case ArrayNode arr:
        arr.elements.forEach(expression);
      case NumNode _ || StrNode _ || IdentNode _:
        break;
    }
  }

  void statement(StmtNode stmt) {
    switch (stmt) {
      case VarDeclStmt v:
        if (v.init != null) expression(v.init!);
      case AssignStmt a:
        expression(a.value);
      case ExprStmt e:
        expression(e.expr);
      case IfStmt f:
        expression(f.cond);
        f.thenBranch.forEach(statement);
        (f.elseBranch ?? const []).forEach(statement);
      case GroupStmt g:
        g.body.forEach(statement);
    }
  }

  program.forEach(statement);
}

/// An [EvalContext] to resolve references from [layer] with: only its
/// composition's layers matter to one.
EvalContext _referenceContext(
  List<Map<String, dynamic>> layers,
  Map<String, dynamic> layer,
  num fr,
) => EvalContext(
  layers: layers,
  selfLayer: layer,
  fr: fr,
  targetDims: 1,
  baseValue: [0],
  seed: 0,
);

/// The layer of [layers] that holds [prop], or null.
Map<String, dynamic>? _layerHolding(
  List<Map<String, dynamic>> layers,
  Map<String, dynamic> prop,
) {
  bool holds(dynamic node) =>
      identical(node, prop) ||
      (node is Map && node.values.any(holds)) ||
      (node is List && node.any(holds));
  for (final layer in layers) {
    if (holds(layer)) return layer;
  }
  return null;
}

/// Whether [k] is keyframes rather than a value: numbers', or a path's.
bool _isKeyframed(dynamic k) => k is List && k.isNotEmpty && k.first is Map;

/// Whether [k] is a path's value: one path, or path keyframes.
bool _isPathValue(dynamic k) {
  if (k is Map) return k['v'] is List;
  if (!_isKeyframed(k)) return false;
  final s = ((k as List).first as Map)['s'];
  return s is List && s.isNotEmpty && s.first is Map;
}

dynamic _deepClone(dynamic value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries)
        entry.key as String: _deepClone(entry.value),
    };
  }
  if (value is List) {
    return [for (final v in value) _deepClone(v)];
  }
  return value;
}

/// What an expression can read of the composition its layer is in — see
/// [EvalContext.compWidth]/[EvalContext.compDuration].
typedef _Comp = ({num? width, num? height, num? duration});

/// The size each precomp is placed at (its precomp layers' `w`/`h`, what
/// lottie-web gives as its `thisComp.width`/`height`), for the precomps
/// placed at one size only.
Map<String, (num, num)> _precompSizes(Map<String, dynamic> doc) {
  final sizes = <String, (num, num)?>{};
  void scan(dynamic layers) {
    if (layers is! List) return;
    for (final layer in layers) {
      if (layer is! Map || layer['ty'] != 0) continue;
      final id = layer['refId'];
      if (id is! String) continue;
      final (w, h) = (layer['w'], layer['h']);
      final size = w is num && h is num ? (w, h) : null;
      sizes[id] = sizes.containsKey(id) && sizes[id] != size ? null : size;
    }
  }

  scan(doc['layers']);
  for (final asset in (doc['assets'] as List? ?? const [])) {
    if (asset is Map) scan(asset['layers']);
  }
  return {for (final entry in sizes.entries) entry.key: ?entry.value};
}

/// How many numbers a property's value `k` has: a static value's, or its
/// first keyframe's. -1 when it isn't numbers.
int _dimensions(dynamic k) {
  if (k is num) return 1;
  if (k is! List || k.isEmpty) return -1;
  if (k.every((e) => e is num)) return k.length;
  final first = k.first;
  final s = first is Map ? first['s'] : null;
  if (s is num) return 1;
  if (s is List && s.isNotEmpty && s.every((e) => e is num)) return s.length;
  return -1;
}
