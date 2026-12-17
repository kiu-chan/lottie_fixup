/// Draws a solid layer (`"ty": 1`) at the opacity After Effects does.
///
/// `lottie` applies a solid layer's opacity twice: in the alpha it draws
/// every layer with, and again when it paints the solid. So a solid at 50%
/// opacity draws at 25%, one at 75% at 56%. A shape layer filling the same
/// rectangle in the same color is faded once, as After Effects and
/// lottie-web fade the solid, and drawn the same in every other way: the
/// same transform, masks, mattes, parent and timing. On a shape layer
/// `lottie` also draws a Gaussian Blur or Drop Shadow, which it skips on a
/// solid, and After Effects draws.
library;

/// Whether `lottie` draws the solid [layer] fainter than After Effects at
/// some point: whether its opacity is ever between 0 and 100%.
bool isTranslucentSolid(Map layer) {
  if (layer['ty'] != 1) return false;
  final transform = layer['ks'];
  final opacity = transform is Map ? transform['o'] : null;
  if (opacity is! Map) return false;
  final values = <num>[];
  void add(dynamic value) {
    if (value is num) {
      values.add(value);
    } else if (value is List && value.isNotEmpty && value.first is num) {
      values.add(value.first as num);
    }
  }

  final k = opacity['k'];
  if (k is List && k.isNotEmpty && k.first is Map) {
    for (final keyframe in k) {
      if (keyframe is! Map) continue;
      add(keyframe['s']);
      add(keyframe['e']);
    }
    // Going from one value to another, it passes every one between.
    if (values.toSet().length > 1) return true;
  } else {
    add(k);
  }
  return values.any((value) => value != 0 && value != 100);
}

/// Turns the solid [layer] into a shape layer drawing the same rectangle
/// in the same color, when [apply]; either way, returns whether it can be:
/// not when `lottie` can't read its color or size.
bool solidAsShapeLayer(Map layer, {bool apply = true}) {
  final color = layer['sc'];
  final width = layer['sw'], height = layer['sh'];
  if (layer['ty'] != 1 || color is! String || width is! num || height is! num) {
    return false;
  }
  // `lottie` reads `#rrggbb`, or `#aarrggbb` with an alpha.
  final hex = color.startsWith('#') ? color.substring(1) : '';
  if ((hex.length != 6 && hex.length != 8) ||
      int.tryParse(hex, radix: 16) == null) {
    return false;
  }
  if (!apply) return true;
  num channel(int at) => int.parse(hex.substring(at, at + 2), radix: 16) / 255;
  final rgb = hex.length - 6;
  final alpha = hex.length == 8 ? channel(0) : 1;
  layer
    ..['ty'] = 4
    ..remove('sc')
    ..remove('sw')
    ..remove('sh')
    ..['shapes'] = [
      {
        'ty': 'rc',
        'nm': 'Solid',
        'd': 1,
        'p': {
          'a': 0,
          'k': [width / 2, height / 2],
        },
        's': {
          'a': 0,
          'k': [width, height],
        },
        'r': {'a': 0, 'k': 0},
      },
      {
        'ty': 'fl',
        'nm': 'Solid Color',
        'c': {
          'a': 0,
          'k': [channel(rgb), channel(rgb + 2), channel(rgb + 4), 1],
        },
        'o': {'a': 0, 'k': alpha * 100},
        'r': 1,
      },
    ];
  return true;
}
