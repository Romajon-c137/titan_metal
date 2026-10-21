import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/features/chats/audio_message_player.dart';
import 'package:custom_messenger/features/orders/orders_screen.dart';
import 'package:custom_messenger/design_system/widgets/photo_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';

class TestPlayer implements AudioPlayer {
  final positions = StreamController<Duration>.broadcast();
  final durations = StreamController<Duration>.broadcast();
  final states = StreamController<PlayerState>.broadcast();
  final completions = StreamController<void>.broadcast();
  @override
  PlayerState state = PlayerState.stopped;
  PositionUpdater? updater;
  int stops = 0;
  @override
  set positionUpdater(PositionUpdater? value) => updater = value;
  @override
  Stream<Duration> get onPositionChanged => positions.stream;
  @override
  Stream<Duration> get onDurationChanged => durations.stream;
  @override
  Stream<PlayerState> get onPlayerStateChanged => states.stream;
  @override
  Stream<void> get onPlayerComplete => completions.stream;
  @override
  Future<Duration?> getCurrentPosition() async => Duration.zero;
  @override
  Future<Duration?> getDuration() async => const Duration(seconds: 10);
  @override
  Future<void> setReleaseMode(ReleaseMode mode) async {}
  @override
  Future<void> play(Source source,
      {double? volume,
      double? balance,
      AudioContext? ctx,
      Duration? position,
      PlayerMode? mode}) async {
    state = PlayerState.playing;
    states.add(state);
  }

  @override
  Future<void> pause() async {
    state = PlayerState.paused;
    states.add(state);
  }

  @override
  Future<void> resume() async {
    state = PlayerState.playing;
    states.add(state);
  }

  @override
  Future<void> stop() async {
    stops++;
    state = PlayerState.stopped;
    states.add(state);
  }

  void complete() {
    state = PlayerState.completed;
    completions.add(null);
  }

  @override
  Future<void> dispose() async {
    updater?.dispose();
    await positions.close();
    await durations.close();
    await states.close();
    await completions.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FilterBackend extends FakeBackend {
  int districtLoads = 0;
  final pending = Completer<List<Order>>();
  @override
  Future<List<District>> districts() {
    districtLoads++;
    return super.districts();
  }

  @override
  Future<List<Order>> listOrders(
          {Set<OrderStatus>? statuses,
          int? districtId,
          int? contactId,
          bool onlyMine = false}) =>
      districtId == 1 ? pending.future : Future.value([]);
}

void main() {
  testWidgets(
      'audio thumb advances, completion restores play, switching stops prior recording',
      (tester) async {
    final first = TestPlayer(), second = TestPlayer();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      AudioMessagePlayer(url: 'first', color: Colors.blue, player: first),
      AudioMessagePlayer(url: 'second', color: Colors.blue, player: second),
    ]))));
    expect(first.updater, isA<TimerPositionUpdater>());
    await tester.tap(find.byIcon(Icons.play_arrow).first);
    await tester.pump();
    first.positions.add(const Duration(seconds: 4));
    await tester.pump();
    expect(tester.widget<Slider>(find.byType(Slider).first).value, 4000);
    expect(find.byIcon(Icons.pause), findsOneWidget);
    first.complete();
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow), findsNWidgets(2));
    await tester.tap(find.byIcon(Icons.play_arrow).first);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.play_arrow).last);
    await tester.pump();
    expect(first.stops, 1);
    expect(first.state, PlayerState.stopped);
    expect(find.byIcon(Icons.pause), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider).first).value, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('district controls stay visible while filtered content loads',
      (tester) async {
    final backend = FilterBackend();
    await tester.runAsync(() => backend.login(
        phone: '+996700000001',
        password: 'admin1234',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: const MaterialApp(home: OrdersScreen())));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Все районы'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Ош'));
    await tester.pump();
    expect(find.widgetWithText(ChoiceChip, 'Ош'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Все районы'), findsOneWidget);
    expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Ош'))
            .selected,
        isTrue);
    expect(backend.districtLoads, 1);
    backend.pending.complete([]);
    await tester.pumpAndSettle();
    expect(backend.districtLoads, 1);
  });

  testWidgets('photo opens inside app with zoom and swipe', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (ctx) => Scaffold(
                body: TextButton(
                    onPressed: () => PhotoViewer.open(ctx, ['', '']),
                    child: const Text('Фото'))))));
    await tester.tap(find.text('Фото'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PhotoViewer), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsWidgets);
    expect(find.text('Фото 1 из 2'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(-700, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Фото 2 из 2'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(PhotoViewer), findsNothing);
  });
}
