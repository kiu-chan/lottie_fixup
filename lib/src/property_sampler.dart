/// Reads the value of a numeric animatable property at any frame the way
/// After Effects evaluates it, so an expression baked on top of it — its own
/// `value`, or another layer's property — keeps the original motion: hold
/// keyframes, temporal easing (per dimension when each has its own),
/// travel along a spatial bezier by distance, separated dimensions, and
/// Bodymovin's legacy keyframes that carry their own end value (`e`).
library;

import 'dart:math' as math;

/// [keyframes], values sampled frame by frame (`{"t": .., "s": ..}`), each
/// set to move on to the next at a constant rate: given the linear easing
/// (`o`/`i`) that a keyframe needs unless it is the last or held. `lottie`
/// reads a keyframe without one as linear, but lottie-web stops drawing
/// the whole animation at it.
List<Map<String, dynamic>> easedLinearly(List<Map<String, dynamic>> keyframes) {
  for (var i = 0; i < keyframes.length - 1; i++) {
    final keyframe = keyframes[i];
    if (keyframe['h'] == 1) continue;
    keyframe['o'] = {'x': 0, 'y': 0};
    keyframe['i'] = {'x': 1, 'y': 1};
  }
  return keyframes;
}

/// The value of [prop] at [frame], one number per dimension. [prop] is an
/// animatable value — `{"a": 0, "k": value}`, `{"a": 1, "k": [keyframes]}` —
/// or a position with separated dimensions (`{"s": true, "x": .., "y":
/// ..}`). Throws a [FormatException] for anything else, or for keyframes
/// without the values to sample.
List<num> sampleProperty(Map<dynamic, dynamic> prop, num frame) {
  if (prop['s'] == true) {
    final axes = [
      for (final axis in const ['x', 'y', 'z'])
        if (prop[axis] is Map) prop[axis] as Map,
    ];
    if (axes.isEmpty) {
      throw const FormatException('separated position without dimensions');
    }
    return [for (final axis in axes) sampleProperty(axis, frame).first];
  }
  final k = prop['k'];
  final value = _numbers(k);
  if (value != null) return value;
  if (k is! List || k.isEmpty || k.first is! Map) {
    throw const FormatException('not a numeric animatable value');
  }
  return _sampleKeyframes([
    for (final keyframe in k) keyframe as Map,
  ], frame.toDouble());
}

/// [value] as numbers: a number, or a non-empty list of numbers.
List<num>? _numbers(dynamic value) {
  if (value is num) return [value];
  if (value is List && value.isNotEmpty && value.every((v) => v is num)) {
    return List<num>.from(value);
  }
  return null;
}

double _time(Map keyframe) {
  final t = keyframe['t'];
  return t is num ? t.toDouble() : 0;
}

List<num> _sampleKeyframes(List<Map> keyframes, double t) {
  final first = _numbers(keyframes.first['s']);
  if (first == null) throw const FormatException('keyframe without a value');
  if (keyframes.length == 1 || t <= _time(keyframes.first)) return first;

  for (var i = 0; i < keyframes.length - 1; i++) {
    final keyframe = keyframes[i];
    final t0 = _time(keyframe);
    final t1 = _time(keyframes[i + 1]);
    if (t < t0 || t >= t1) continue;
    final from = _numbers(keyframe['s']);
    if (from == null) throw const FormatException('keyframe without a value');
    // As in `lottie`: a keyframe ends on its own `e` when it has one (the
    // legacy shape), otherwise on the next keyframe's value.
    final to = _numbers(keyframe['e']) ?? _numbers(keyframes[i + 1]['s']);
    if (keyframe['h'] == 1 || to == null) return from;
    return _segmentValue(keyframe, from, to, (t - t0) / (t1 - t0));
  }

  // At or past the last keyframe: its value, or — when it only marks where
  // the previous segment ends, as in the legacy shape — that segment's end.
  final last = keyframes.last;
  final previous = keyframes[keyframes.length - 2];
  final end =
      _numbers(last['s']) ?? _numbers(previous['e']) ?? _numbers(previous['s']);
  if (end == null) throw const FormatException('keyframe without a value');
  return end;
}

/// The value [progress] (linear, 0 to 1) of the way through the segment
/// that [keyframe] starts, from [from] to [to].
List<num> _segmentValue(
  Map keyframe,
  List<num> from,
  List<num> to,
  double progress,
) {
  final path = _MotionPath.of(keyframe, from, to);
  if (path != null) {
    // A spatial property has one easing for the whole motion; it says how
    // far along the path the layer is, by distance.
    return path.at(_ease(keyframe, 0, progress));
  }
  return [
    for (var d = 0; d < from.length; d++)
      d < to.length
          ? from[d] + (to[d] - from[d]) * _ease(keyframe, d, progress)
          : from[d],
  ];
}

/// [progress] eased by the bezier through the segment's departure (`o`) and
/// arrival (`i`) handles for dimension [dim]. A handle with one coordinate
/// per dimension (scale's `{"x": [..], "y": [..]}`) eases each separately.
/// Linear without both handles.
double _ease(Map keyframe, int dim, double progress) {
  final out = keyframe['o'];
  final into = keyframe['i'];
  if (out is! Map || into is! Map) return progress;
  double coordinate(dynamic v) {
    if (v is List && v.isNotEmpty) v = v[math.min(dim, v.length - 1)];
    // A missing coordinate reads as 0, as in `lottie`.
    return v is num ? v.toDouble() : 0;
  }

  return _bezierEasing(
    coordinate(out['x']),
    coordinate(out['y']),
    coordinate(into['x']),
    coordinate(into['y']),
    progress,
  );
}

/// The cubic bezier easing from (0, 0) through (x1, y1) and (x2, y2) to
/// (1, 1), at [x]. The handles' x stays within [0, 1], so the curve never
/// doubles back and bisection finds it; y is clamped like `lottie` does.
double _bezierEasing(double x1, double y1, double x2, double y2, double x) {
  if (x <= 0) return 0;
  if (x >= 1) return 1;
  x1 = x1.clamp(0.0, 1.0);
  x2 = x2.clamp(0.0, 1.0);
  y1 = y1.clamp(-100.0, 100.0);
  y2 = y2.clamp(-100.0, 100.0);
  double cubic(double a, double b, double s) {
    final m = 1 - s;
    return 3 * m * m * s * a + 3 * m * s * s * b + s * s * s;
  }

  var lo = 0.0;
  var hi = 1.0;
  for (var i = 0; i < 50; i++) {
    final mid = (lo + hi) / 2;
    if (cubic(x1, x2, mid) < x) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return cubic(y1, y2, (lo + hi) / 2);
}

/// A segment of a spatial property's motion path: the cubic bezier through
/// a keyframe's spatial handles (`to`/`ti`), travelled by distance.
class _MotionPath {
  _MotionPath(this.p0, this.c1, this.c2, this.p3) {
    var previous = p0;
    for (var i = 1; i <= _steps; i++) {
      final point = _point(i / _steps);
      _lengths[i] = _lengths[i - 1] + _distance(point, previous);
      previous = point;
    }
  }

  /// The path of the segment [keyframe] starts, or null when it moves in a
  /// straight line: like `lottie`, a curve only when both handles are there
  /// and either has a length.
  static _MotionPath? of(Map keyframe, List<num> from, List<num> to) {
    final outHandle = _numbers(keyframe['to']);
    final inHandle = _numbers(keyframe['ti']);
    if (outHandle == null || inHandle == null) return null;
    if (outHandle.every((v) => v == 0) && inHandle.every((v) => v == 0)) {
      return null;
    }
    final dims = math.min(from.length, to.length);
    if (dims < 2) return null;
    double at(List<num> list, int d) =>
        d < list.length ? list[d].toDouble() : 0;
    return _MotionPath(
      [for (var d = 0; d < dims; d++) at(from, d)],
      [for (var d = 0; d < dims; d++) at(from, d) + at(outHandle, d)],
      [for (var d = 0; d < dims; d++) at(to, d) + at(inHandle, d)],
      [for (var d = 0; d < dims; d++) at(to, d)],
    );
  }

  static const int _steps = 128;

  final List<double> p0;
  final List<double> c1;
  final List<double> c2;
  final List<double> p3;
  final List<double> _lengths = List.filled(_steps + 1, 0);

  /// The point [fraction] of the way along the path by distance. Past
  /// either end (easing that overshoots), it carries on along the path's
  /// direction there, as `lottie` does.
  List<num> at(double fraction) {
    final length = _lengths.last;
    if (length == 0) return p0;
    if (fraction <= 0) {
      return _plus(
        p0,
        _unit(_minus(_point(1 / _steps), p0)),
        fraction * length,
      );
    }
    if (fraction >= 1) {
      final before = _point(1 - 1 / _steps);
      return _plus(p3, _unit(_minus(p3, before)), (fraction - 1) * length);
    }
    final target = fraction * length;
    var lo = 0;
    var hi = _steps;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (_lengths[mid] < target) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final span = _lengths[hi] - _lengths[lo];
    final within = span > 0 ? (target - _lengths[lo]) / span : 0.0;
    return _point((lo + within) / _steps);
  }

  List<double> _point(double u) {
    final m = 1 - u;
    final a = m * m * m;
    final b = 3 * m * m * u;
    final c = 3 * m * u * u;
    final d = u * u * u;
    return [
      for (var i = 0; i < p0.length; i++)
        a * p0[i] + b * c1[i] + c * c2[i] + d * p3[i],
    ];
  }

  static double _distance(List<double> a, List<double> b) {
    var sum = 0.0;
    for (var i = 0; i < a.length; i++) {
      sum += (a[i] - b[i]) * (a[i] - b[i]);
    }
    return math.sqrt(sum);
  }

  static List<double> _minus(List<double> a, List<double> b) => [
    for (var i = 0; i < a.length; i++) a[i] - b[i],
  ];

  static List<double> _unit(List<double> v) {
    final length = _distance(v, List.filled(v.length, 0));
    return length == 0 ? v : [for (final x in v) x / length];
  }

  static List<num> _plus(List<double> a, List<double> direction, double by) => [
    for (var i = 0; i < a.length; i++) a[i] + direction[i] * by,
  ];
}
