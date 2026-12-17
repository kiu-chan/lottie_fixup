/// Bakes the expressions `bakeLoopExpressions` doesn't handle — anything
/// other than a `loopOut`/`loopIn`/`loopOutDuration`/`loopInDuration` call —
/// by evaluating them at every frame in `[doc.ip, doc.op]` and writing the
/// result as real keyframes: continuous `time`-based motion (e.g.
/// `time * 180`), cross-layer links
/// (`thisComp.layer('Name').transform.position[.valueAtTime(t)]`) and their
/// same-layer equivalent (`thisLayer.transform.position`, or bare
/// `transform.position`), effect controls (`effect('Slider Control')
/// ('Slider')`, on this layer or another), the layer's `index`/`inPoint`/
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
/// A cross-layer or same-layer reference that is the *entire* expression
/// (`thisComp.layer('Name').transform.<prop>`/`thisLayer.transform.<prop>`,
/// nothing else, on a never-keyframed target) is copied exactly — the
/// referenced property's own keyframes and easing, verbatim — since nothing
/// needs sampling for that case; so is an effect control that is the whole
/// expression, on a property with as many dimensions as it has. Combined
/// into a larger expression (e.g. added to a constant), or pointing at a
/// position with separated dimensions, it's instead sampled like any other
/// expression.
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
/// non-`wiggle()` expression on a shape path.
///
/// Baking `random()`/`wiggle()`, an expression on an already-keyframed
/// property, `wiggle()` on a shape path, and `ease()`/`easeIn()`/
/// `easeOut()` are each individually approximations or judgment calls
/// rather than an exact match to After Effects — pass a [BakeOptions] to opt
/// out of any of them; see its doc comments for what each one changes.
library;

import 'bake_options.dart';
import 'expression_evaluator.dart';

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

const _aliasToKey = {
  'position': 'p',
  'rotation': 'r',
  'scale': 's',
  'opacity': 'o',
  'anchorPoint': 'a',
  'skew': 'sk',
  'skewAxis': 'sa',
};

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
/// moment the top-down walk happened to reach it (see `_findLayerRefs`).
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
    final targets = <(Map<String, dynamic>, Object?)>[
      for (final (selector, key) in _findLayerRefs(program))
        if (selector == null ? layer : findLayer(layers, selector)
            case final targetLayer?)
          (targetLayer, (targetLayer['ks'] as Map?)?[key]),
      for (final ref in _findEffectRefs(program))
        if (ref.layer == null ? layer : findLayer(layers, ref.layer)
            case final targetLayer?)
          (targetLayer, _effectValue(targetLayer, ref.path)),
    ];
    for (final (targetLayer, targetProp) in targets) {
      if (targetProp is Map<String, dynamic> &&
          targetProp['x'] is String &&
          !attempted.contains(targetProp)) {
        _bakeWithDeps(
          targetProp,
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
  final k = node['k'];
  if (k is Map<String, dynamic> && k['v'] is List) {
    if (!options.bakeShapePathWiggle || !options.bakeRandomAndWiggle) {
      return false;
    }
    return _tryBakeShapePath(node, k, expr, layer, fr, start, end);
  }
  return _tryBakeNumeric(
    node,
    k,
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

bool _tryBakeNumeric(
  Map<String, dynamic> node,
  dynamic k,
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
  if (isKeyframed && !options.bakeOnKeyframedProperties) return false;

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

  if (isRaw) {
    final bareRef = _extractBareRefFromProgram(program);
    if (bareRef != null) {
      final selector = bareRef.$1;
      final key = bareRef.$2;
      // A null selector means a same-layer (`thisLayer`/bare `transform`)
      // reference — resolve it against this property's own layer instead
      // of searching for it.
      final source = selector == null ? layer : findLayer(layers, selector);
      final sourceProp = source == null ? null : (source['ks'] as Map?)?[key];
      if (sourceProp is! Map<String, dynamic>) return false;
      // A position with separated dimensions keeps its values in `x`/`y`
      // rather than `k`, so there's nothing to copy: it's sampled below.
      if (sourceProp['s'] != true && sourceProp['k'] != null) {
        node['a'] = sourceProp['a'];
        node['k'] = _deepClone(sourceProp['k']);
        node.remove('x');
        return true;
      }
    }
    // A bare effect control, of the same size as the property: its own
    // keyframes, easing included, copied as they are.
    final effectRef = _bareEffectRef(program);
    if (effectRef != null) {
      final source = effectRef.layer == null
          ? layer
          : findLayer(layers, effectRef.layer);
      final value = source == null
          ? null
          : _effectValue(source, effectRef.path);
      if (value != null &&
          value['x'] is! String &&
          _dimensions(value['k']) == (k is List ? k.length : 1)) {
        node['a'] = value['a'] ?? 0;
        node['k'] = _deepClone(value['k']);
        node.remove('x');
        return true;
      }
    }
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

  final keyframes = <Map<String, dynamic>>[];
  try {
    for (var f = start.ceil(); f <= end.floor(); f++) {
      ctx.timeFrame = f;
      if (originalKeyframedProp != null) {
        ctx.baseValue = sampleRawProperty(originalKeyframedProp, f);
      }
      final value = runProgram(program, ctx);
      final sVal = targetDims == 1
          ? [_toNum(value)]
          : _toVector(value, targetDims, ctx.baseValue);
      keyframes.add({'t': f, 's': sVal, if (isHold) 'h': 1});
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
  if (isHold) keyframes.last.remove('h');

  node['a'] = 1;
  node['k'] = keyframes;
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

  final List<StmtNode> program;
  try {
    program = parseProgram(expr);
  } catch (_) {
    return false;
  }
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

  node['a'] = 1;
  node['k'] = keyframes;
  node.remove('x');
  return true;
}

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

/// If [program] is (ignoring `var $bm_rt;`) a single statement assigning or
/// evaluating exactly `thisComp.layer(<selector>).transform.<prop>` (or the
/// same-layer `thisLayer.transform.<prop>`/bare `transform.<prop>`) with
/// nothing else combined in, returns the literal selector — null for a
/// same-layer reference, resolved against the property's own layer instead
/// of searched for — and the matching `ks` key (`p`/`r`/`s`/`o`/`a`/`sk`/
/// `sa`), so the caller can copy that property verbatim instead of sampling
/// it.
(dynamic, String)? _extractBareRefFromProgram(List<StmtNode> program) {
  final expr = _finalValueExpr(program);
  if (expr == null) return null;
  final bare = _matchBareLayerRef(expr);
  if (bare != null) return bare;
  final selfKey = _matchSelfLayerRef(expr);
  return selfKey == null ? null : (null, selfKey);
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

bool _programCallsFunction(List<StmtNode> program, String name) {
  var found = false;
  void visitExpr(ExprNode node) {
    if (found) return;
    switch (node) {
      case CallNode c:
        final callee = c.callee;
        if (callee is IdentNode && callee.name == name) {
          found = true;
          return;
        }
        // `Math.random()`, which bakes the way `random()` does.
        if (callee is MemberNode &&
            callee.name == name &&
            callee.target is IdentNode &&
            (callee.target as IdentNode).name == 'Math') {
          found = true;
          return;
        }
        visitExpr(c.callee);
        for (final a in c.args) {
          visitExpr(a);
        }
      case BinaryNode b:
        visitExpr(b.left);
        visitExpr(b.right);
      case CompareNode c:
        visitExpr(c.left);
        visitExpr(c.right);
      case LogicalNode l:
        visitExpr(l.left);
        visitExpr(l.right);
      case TernaryNode t:
        visitExpr(t.cond);
        visitExpr(t.thenExpr);
        visitExpr(t.elseExpr);
      case UnaryNode u:
        visitExpr(u.operand);
      case MemberNode m:
        visitExpr(m.target);
      case IndexNode ix:
        visitExpr(ix.target);
        visitExpr(ix.index);
      case ArrayNode arr:
        for (final e in arr.elements) {
          visitExpr(e);
        }
      case NumNode _:
      case StrNode _:
      case IdentNode _:
        break;
    }
  }

  void visitStmt(StmtNode stmt) {
    if (found) return;
    switch (stmt) {
      case VarDeclStmt v:
        if (v.init != null) visitExpr(v.init!);
      case AssignStmt a:
        visitExpr(a.value);
      case ExprStmt e:
        visitExpr(e.expr);
      case IfStmt f:
        visitExpr(f.cond);
        for (final s in f.thenBranch) {
          visitStmt(s);
        }
        for (final s in f.elseBranch ?? const []) {
          visitStmt(s);
        }
      case GroupStmt g:
        for (final s in g.body) {
          visitStmt(s);
        }
    }
  }

  for (final stmt in program) {
    visitStmt(stmt);
    if (found) break;
  }
  return found;
}

(dynamic, String)? _matchBareLayerRef(ExprNode ast) {
  if (ast is! MemberNode) return null;
  final key = _aliasToKey[ast.name];
  if (key == null) return null;
  final transformCall = ast.target;
  if (transformCall is! MemberNode || transformCall.name != 'transform') {
    return null;
  }
  final layerCall = transformCall.target;
  if (layerCall is! CallNode || layerCall.args.length != 1) return null;
  final callee = layerCall.callee;
  if (callee is! MemberNode || callee.name != 'layer') return null;
  if (callee.target is! IdentNode ||
      (callee.target as IdentNode).name != 'thisComp') {
    return null;
  }
  final selectorNode = layerCall.args.single;
  final dynamic selector = switch (selectorNode) {
    StrNode s => s.value,
    NumNode n => n.value,
    _ => null,
  };
  if (selector == null) return null;
  return (selector, key);
}

/// Like [_matchBareLayerRef], but for a same-layer reference with no
/// `thisComp.layer(...)` hop — `thisLayer.transform.<prop>` or bare
/// `transform.<prop>` — returning just the matching `ks` key, since there's
/// no selector to resolve.
String? _matchSelfLayerRef(ExprNode ast) {
  if (ast is! MemberNode) return null;
  final key = _aliasToKey[ast.name];
  if (key == null) return null;
  final target = ast.target;
  if (target is IdentNode && target.name == 'transform') return key;
  if (target is MemberNode &&
      target.name == 'transform' &&
      target.target is IdentNode &&
      (target.target as IdentNode).name == 'thisLayer') {
    return key;
  }
  return null;
}

/// Finds every `thisComp.layer(...).transform.<prop>` or same-layer
/// `thisLayer.transform.<prop>`/bare `transform.<prop>` reference anywhere
/// in [program] — not just its final value, since a reference can sit
/// inside an `if` branch or a `var` initializer — paired with the `ks` key
/// it resolves to. A null selector (the first tuple element) means a
/// same-layer reference. Shares its traversal shape with
/// [_programCallsFunction]; unlike that function, every [MemberNode] is
/// tested (so a match's own sub-chain — the `layer(...)` call's selector
/// argument, `.transform` — is never itself descended into as a second,
/// spurious match) and matches accumulate instead of short-circuiting on
/// the first hit, since a single expression can combine more than one
/// reference (e.g. `add(thisComp.layer('A')...,  thisComp.layer('B')...)`).
List<(dynamic, String)> _findLayerRefs(List<StmtNode> program) {
  final found = <(dynamic, String)>[];

  void visitExpr(ExprNode node) {
    if (node is MemberNode) {
      final bare = _matchBareLayerRef(node);
      if (bare != null) {
        found.add(bare);
        return;
      }
      final selfKey = _matchSelfLayerRef(node);
      if (selfKey != null) {
        found.add((null, selfKey));
        return;
      }
    }
    switch (node) {
      case CallNode c:
        visitExpr(c.callee);
        for (final a in c.args) {
          visitExpr(a);
        }
      case BinaryNode b:
        visitExpr(b.left);
        visitExpr(b.right);
      case CompareNode c:
        visitExpr(c.left);
        visitExpr(c.right);
      case LogicalNode l:
        visitExpr(l.left);
        visitExpr(l.right);
      case TernaryNode t:
        visitExpr(t.cond);
        visitExpr(t.thenExpr);
        visitExpr(t.elseExpr);
      case UnaryNode u:
        visitExpr(u.operand);
      case MemberNode m:
        visitExpr(m.target);
      case IndexNode ix:
        visitExpr(ix.target);
        visitExpr(ix.index);
      case ArrayNode arr:
        for (final e in arr.elements) {
          visitExpr(e);
        }
      case NumNode _:
      case StrNode _:
      case IdentNode _:
        break;
    }
  }

  void visitStmt(StmtNode stmt) {
    switch (stmt) {
      case VarDeclStmt v:
        if (v.init != null) visitExpr(v.init!);
      case AssignStmt a:
        visitExpr(a.value);
      case ExprStmt e:
        visitExpr(e.expr);
      case IfStmt f:
        visitExpr(f.cond);
        for (final s in f.thenBranch) {
          visitStmt(s);
        }
        for (final s in f.elseBranch ?? const []) {
          visitStmt(s);
        }
      case GroupStmt g:
        for (final s in g.body) {
          visitStmt(s);
        }
    }
  }

  for (final stmt in program) {
    visitStmt(stmt);
  }
  return found;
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

/// A reference to an effect control written with literal names:
/// `effect('Slider Control')('Slider')`, on this layer ([layer] null) or on
/// `thisComp.layer(<layer>)`, picking [path] one entry at a time.
typedef _EffectPath = ({dynamic layer, List<dynamic> path});

/// [node] as an [_EffectPath], or null when it isn't one.
_EffectPath? _matchEffectRef(ExprNode node) {
  if (node is! CallNode || node.args.length != 1) return null;
  final selector = _literal(node.args.single);
  if (selector == null) return null;
  final callee = node.callee;
  if (callee is IdentNode && callee.name == 'effect') {
    return (layer: null, path: [selector]);
  }
  if (callee is MemberNode && callee.name == 'effect') {
    final target = callee.target;
    if (target is IdentNode && target.name == 'thisLayer') {
      return (layer: null, path: [selector]);
    }
    final layer = _thisCompLayer(target);
    return layer == null ? null : (layer: layer, path: [selector]);
  }
  final inner = _matchEffectRef(
    callee is MemberNode && callee.name == 'param' ? callee.target : callee,
  );
  return inner == null
      ? null
      : (layer: inner.layer, path: [...inner.path, selector]);
}

/// The literal selector of `thisComp.layer(<selector>)`, or null.
dynamic _thisCompLayer(ExprNode node) {
  if (node is! CallNode || node.args.length != 1) return null;
  final callee = node.callee;
  if (callee is! MemberNode ||
      callee.name != 'layer' ||
      callee.target is! IdentNode ||
      (callee.target as IdentNode).name != 'thisComp') {
    return null;
  }
  return _literal(node.args.single);
}

/// A string or number literal's value, or null.
dynamic _literal(ExprNode node) => switch (node) {
  StrNode s => s.value,
  NumNode n => n.value,
  _ => null,
};

/// The effect control [program]'s value is, and nothing more (a trailing
/// `.value` allowed), or null.
_EffectPath? _bareEffectRef(List<StmtNode> program) {
  var expr = _finalValueExpr(program);
  if (expr is MemberNode && expr.name == 'value') expr = expr.target;
  return expr == null ? null : _matchEffectRef(expr);
}

/// Every effect control [program] reads, for baking an expression on one
/// of them first.
List<_EffectPath> _findEffectRefs(List<StmtNode> program) {
  final found = <_EffectPath>[];
  void visit(ExprNode node) {
    final ref = _matchEffectRef(node);
    if (ref != null) {
      found.add(ref);
      return;
    }
    switch (node) {
      case CallNode c:
        visit(c.callee);
        c.args.forEach(visit);
      case BinaryNode b:
        visit(b.left);
        visit(b.right);
      case CompareNode c:
        visit(c.left);
        visit(c.right);
      case LogicalNode l:
        visit(l.left);
        visit(l.right);
      case TernaryNode t:
        visit(t.cond);
        visit(t.thenExpr);
        visit(t.elseExpr);
      case UnaryNode u:
        visit(u.operand);
      case MemberNode m:
        visit(m.target);
      case IndexNode ix:
        visit(ix.target);
        visit(ix.index);
      case ArrayNode arr:
        arr.elements.forEach(visit);
      case NumNode _ || StrNode _ || IdentNode _:
        break;
    }
  }

  void visitStmt(StmtNode stmt) {
    switch (stmt) {
      case VarDeclStmt v:
        if (v.init != null) visit(v.init!);
      case AssignStmt a:
        visit(a.value);
      case ExprStmt e:
        visit(e.expr);
      case IfStmt f:
        visit(f.cond);
        f.thenBranch.forEach(visitStmt);
        (f.elseBranch ?? const []).forEach(visitStmt);
      case GroupStmt g:
        g.body.forEach(visitStmt);
    }
  }

  program.forEach(visitStmt);
  return found;
}

/// The animatable value of [layer]'s effect control at [path], or null.
Map<String, dynamic>? _effectValue(
  Map<String, dynamic> layer,
  List<dynamic> path,
) {
  try {
    dynamic current = layerEffects(layer);
    for (final selector in path) {
      if (current is! EffectRef) return null;
      current = selectEffect(current, selector);
    }
    return current is PropertyRef ? current.prop : null;
  } on ExpressionEvalError {
    return null;
  }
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
