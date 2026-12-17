import 'package:flutter_test/flutter_test.dart';
import 'package:lottie_fixup/src/archive_images.dart';

/// An animation showing the image [asset] on one layer, inside a precomp
/// when [inPrecomp].
Map<String, dynamic> _showing(
  Map<String, dynamic> asset, {
  bool inPrecomp = false,
}) {
  final imageLayer = {'ty': 2, 'ind': 1, 'refId': asset['id']};
  return {
    'assets': [
      asset,
      if (inPrecomp)
        {
          'id': 'comp_0',
          'layers': [imageLayer],
        },
    ],
    'layers': [
      if (inPrecomp) {'ty': 0, 'ind': 1, 'refId': 'comp_0'} else imageLayer,
    ],
  };
}

Map<String, dynamic> _image({required String u, String p = 'image_0.png'}) => {
  'id': 'image_0',
  'w': 1,
  'h': 1,
  'u': u,
  'p': p,
  'e': 0,
};

void main() {
  group('locateArchiveImages', () {
    test("points a dotLottie 2's image at its file in i/", () {
      final asset = _image(u: '');
      final doc = _showing(asset);

      final pointed = locateArchiveImages(doc, [
        'manifest.json',
        'a/anim.json',
        'i/image_0.png',
      ]);

      expect(pointed, 1);
      expect(asset['u'], 'i/');
      expect(asset['p'], 'image_0.png');
    });

    test('leaves an image lottie finds where u and p say', () {
      for (final (u, p) in [
        ('/images/', 'image_0.png'),
        ('images', 'image_0.png'),
        ('./Images/', 'Image_0.PNG'), // lottie ignores case
        ('', 'images/image_0.png'),
      ]) {
        final asset = _image(u: u, p: p);

        expect(
          locateArchiveImages(_showing(asset), ['images/image_0.png']),
          0,
          reason: '$u$p',
        );
        expect(asset['u'], u);
        expect(asset['p'], p);
      }
    });

    test("looks for the image's file name when its folder is wrong", () {
      final asset = _image(u: '/images/');

      expect(locateArchiveImages(_showing(asset), ['i/image_0.png']), 1);
      expect(asset['u'], 'i/');
      expect(asset['p'], 'image_0.png');
    });

    test("keeps the name of the file it finds, case and all", () {
      final asset = _image(u: '', p: 'image_0.png');

      expect(locateArchiveImages(_showing(asset), ['I/Image_0.png']), 1);
      expect(asset['u'], 'I/');
      expect(asset['p'], 'Image_0.png');
    });

    test('points the image a layer of a precomp shows', () {
      final asset = _image(u: '');

      expect(
        locateArchiveImages(_showing(asset, inPrecomp: true), [
          'i/image_0.png',
        ]),
        1,
      );
      expect(asset['u'], 'i/');
    });

    test('leaves an embedded image, a missing one and one no layer shows', () {
      final embedded = {
        'id': 'image_0',
        'u': '',
        'p': 'data:image/png;base64,AAAA',
        'e': 1,
      };
      expect(locateArchiveImages(_showing(embedded), ['i/image_0.png']), 0);
      expect(embedded['u'], '');

      final missing = _image(u: '', p: 'image_9.png');
      expect(locateArchiveImages(_showing(missing), ['i/image_0.png']), 0);
      expect(missing['u'], '');

      final unshown = _image(u: '');
      final doc = {
        'assets': [unshown],
        'layers': <dynamic>[],
      };
      expect(locateArchiveImages(doc, ['i/image_0.png']), 0);
      expect(unshown['u'], '');
    });

    test('only counts with apply false', () {
      final asset = _image(u: '');

      expect(
        locateArchiveImages(_showing(asset), ['i/image_0.png'], apply: false),
        1,
      );
      expect(asset['u'], '');
    });
  });
}
