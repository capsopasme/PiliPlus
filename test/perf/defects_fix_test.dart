import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:PiliPlus/common/widgets/progress_bar/audio_video_progress_bar.dart';
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Native gzip codec fixes', () {
    test('GrpcReq skips compression below threshold and round-trips native gzip above it', () {
      final small = Uint8List.fromList(utf8.encode('short-payload'));
      final smallFrame = GrpcReq.compressProtobuf(small);
      expect(smallFrame[0], 0);
      expect(GrpcReq.decompressProtobuf(smallFrame), small);

      final large = Uint8List.fromList(
        utf8.encode('piliplus-hyperos-fuxi-' * 20),
      );
      final compressedFrame = GrpcReq.compressProtobuf(large);
      expect(compressedFrame[0], 1);
      expect(compressedFrame.length, lessThan(large.length + 5));
      expect(GrpcReq.decompressProtobuf(compressedFrame), large);
    });

    test('GrpcReq handles zero-length compressed frame safely', () {
      final frame = Uint8List(5)..[0] = 1;
      expect(GrpcReq.decompressProtobuf(frame), isEmpty);
    });

    test('Request.responseBytesDecoder decodes gzip, empty bytes, and passthrough', () {
      final raw = utf8.encode('{"code":0,"data":{"ok":true}}');
      final zipped = gzip.encode(raw);

      expect(
        Request.responseBytesDecoder(zipped, const {
          'content-encoding': ['gzip'],
        }),
        raw,
      );
      expect(
        Request.responseBytesDecoder(const [], const {
          'content-encoding': ['gzip'],
        }),
        isEmpty,
      );
      expect(Request.responseBytesDecoder(raw, const {}), raw);
    });
  });

  group('ProgressBar Paint reuse', () {
    testWidgets('renders and repaints progress and buffered updates cleanly', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 20,
                child: ProgressBar(
                  progress: 10,
                  buffered: 25,
                  total: 100,
                  progressBarColor: Colors.pink,
                  baseBarColor: Colors.grey,
                  bufferedBarColor: Colors.white54,
                  thumbColor: Colors.pinkAccent,
                  thumbGlowColor: Colors.pinkAccent,
                  barHeight: 3.5,
                  thumbRadius: 7,
                  thumbGlowRadius: 25,
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 20,
                child: ProgressBar(
                  progress: 50,
                  buffered: 75,
                  total: 100,
                  progressBarColor: Colors.pink,
                  baseBarColor: Colors.grey,
                  bufferedBarColor: Colors.white54,
                  thumbColor: Colors.pinkAccent,
                  thumbGlowColor: Colors.pinkAccent,
                  barHeight: 3.5,
                  thumbRadius: 7,
                  thumbGlowRadius: 25,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(ProgressBar), findsOneWidget);
    });
  });
}
