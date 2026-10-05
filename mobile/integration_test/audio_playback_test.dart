import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:custom_messenger/features/chats/audio_message_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Uint8List sample() {
  const rate = 8000, size = rate * 2 * 2;
  final bytes = Uint8List(44 + size), data = ByteData.view(bytes.buffer);
  void text(int offset, String value) => bytes.setRange(offset, offset + value.length, value.codeUnits);
  text(0, 'RIFF'); data.setUint32(4, 36 + size, Endian.little); text(8, 'WAVE');
  text(12, 'fmt '); data.setUint32(16, 16, Endian.little); data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little); data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little); data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little); text(36, 'data'); data.setUint32(40, size, Endian.little);
  return bytes;
}

class SamplePlayer extends AudioPlayer {
  @override
  Future<void> play(Source source, {double? volume, double? balance, AudioContext? ctx, Duration? position, PlayerMode? mode}) =>
    super.play(BytesSource(sample(), mimeType: 'audio/wav'), volume: 0);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('native Android audio moves thumb, completes and switches recordings', (tester) async {
    final first = SamplePlayer(), second = SamplePlayer();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Column(children: [
      AudioMessagePlayer(url: 'local-test-1', color: Colors.blue, player: first),
      AudioMessagePlayer(url: 'local-test-2', color: Colors.blue, player: second),
    ]))));
    await tester.tap(find.byIcon(Icons.play_arrow).first);
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    await tester.pump();
    expect(tester.widget<Slider>(find.byType(Slider).first).value, greaterThan(0));
    expect(find.byIcon(Icons.pause), findsOneWidget);
    await Future<void>.delayed(const Duration(seconds: 2));
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow), findsNWidgets(2));
    await tester.tap(find.byIcon(Icons.play_arrow).first);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.play_arrow).last);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byIcon(Icons.pause), findsOneWidget);
    expect(first.state, PlayerState.stopped);
    await tester.pumpWidget(const SizedBox());
  });
}
