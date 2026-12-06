// Static guard for the native video path: every common container is readable and decoders fall back cleanly.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File(
          'android/app/src/main/kotlin/com/lucenq/tictactoe/VideoViewFactory.kt')
      .readAsStringSync();

  test(
      'all common containers are enabled (mp4/mov/3gp/webm/mkv/avi/flv/ts/ogg)',
      () {
    // DefaultExtractorsFactory covers MP4/MOV/3GP/M4V (+fragmented), WebM/MKV, FLV, TS/PS, Ogg, MP3/AMR/WAV/FLAC/ADTS
    expect(src, contains('DefaultExtractorsFactory()'));
    // AVI is not in the default list; it must be appended explicitly
    expect(src, contains('AviExtractor()'));
    expect(
        src, contains('ProgressiveMediaSource.Factory(factory, extractors)'));
    expect(src, contains('setConstantBitrateSeekingEnabled(true)'));
  });

  test('hardware decoders first, with fallback to another decoder on failure',
      () {
    expect(src, contains('setEnableDecoderFallback(true)'));
    expect(src, contains('ExoPlayer.Builder(ctx, renderers)'));
  });

  test('media3 dependencies stay pinned and include the extractor module', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('androidx.media3:media3-exoplayer:'));
    expect(gradle, contains('androidx.media3:media3-ui:'));
    expect(gradle, contains('androidx.media3:media3-extractor:'));
  });
}
