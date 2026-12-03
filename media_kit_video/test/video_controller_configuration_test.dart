import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart';

void main() {
  group('VideoControllerConfiguration.frameIntervalMs', () {
    test('is null by default: every frame reaches Flutter', () {
      expect(const VideoControllerConfiguration().frameIntervalMs, isNull);
    });

    test('keeps the value it is given', () {
      expect(
        const VideoControllerConfiguration(frameIntervalMs: 200).frameIntervalMs,
        200,
      );
    });

    test('survives copyWith when other fields change', () {
      // The native controller rebuilds the configuration with copyWith before
      // sending it; a dropped field would silently turn pacing off.
      final copy = const VideoControllerConfiguration(frameIntervalMs: 200)
          .copyWith(vo: 'libmpv', hwdec: 'auto', width: 640, height: 360);
      expect(copy.frameIntervalMs, 200);
    });

    test('copyWith replaces it', () {
      final copy = const VideoControllerConfiguration(frameIntervalMs: 200)
          .copyWith(frameIntervalMs: 100);
      expect(copy.frameIntervalMs, 100);
    });
  });
}
