import 'package:catholic_calendar/features/support/presentation/candle_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    int lit, {
    double width = 358,
    bool still = false,
  }) => tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: width,
            child: CandleScene(lit: lit),
          ),
        ),
      ),
    ),
  );

  CandleSceneFrame frame(WidgetTester tester) =>
      (tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: find.byType(CandleScene),
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as CandleScenePainter)
          .frame();

  test('자리 순서는 가운데, 오른쪽, 왼쪽 번갈아', () {
    expect(List.generate(11, candleSlot), [
      0, 1, -1, 2, -2, 3, -3, 4, -4, 5, -5, //
    ]);
  });

  testWidgets('횟수별 초 개수는 최대 11개', (tester) async {
    for (final (lit, candles) in [(0, 1), (4, 5), (10, 11), (15, 11)]) {
      await tester.pumpWidget(const SizedBox());
      await show(tester, lit);
      expect(frame(tester).candles, hasLength(candles));
    }
  });

  testWidgets('처음 열 때는 켜는 연출 없이 현재 상태 표시', (tester) async {
    await show(tester, 4);
    expect(frame(tester).brightness, 0.4);
    expect(frame(tester).flare, isNull);
    expect(
      frame(tester).candles.every((c) => c.rise == 1 && c.ignite == 1),
      isTrue,
    );
  });

  testWidgets('lit이 늘면 새 초만 켜고 밝기가 서서히 증가', (tester) async {
    await show(tester, 1);
    await tester.pump();
    await show(tester, 2);
    await tester.pump(const Duration(milliseconds: 100));
    final early = frame(tester);
    expect(early.candles.map((c) => c.rise == 1), [true, true, false]);
    expect(early.candles.last.ignite, 0);
    expect(early.brightness, inExclusiveRange(0.1, 0.2));
    expect(early.flare, isNotNull);

    await tester.pump(const Duration(milliseconds: 1200));
    final done = frame(tester);
    expect(done.candles.last.rise, 1);
    expect(done.candles.last.ignite, 1);
    expect(done.brightness, 0.2);
    expect(done.flare, isNull);
  });

  testWidgets('연달아 늘어도 두 초가 모두 켜짐', (tester) async {
    await show(tester, 0);
    await tester.pump();
    await show(tester, 1);
    await tester.pump(const Duration(milliseconds: 200));
    await show(tester, 2);
    await tester.pump(const Duration(milliseconds: 100));
    final rises = frame(tester).candles.map((c) => c.rise).toList();
    expect(rises[1], greaterThan(rises[2]));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(frame(tester).candles.every((c) => c.ignite == 1), isTrue);
    expect(frame(tester).brightness, 0.2);
  });

  testWidgets('10번 이후에도 빛 번짐 표시', (tester) async {
    await show(tester, 10);
    await tester.pump();
    await show(tester, 11);
    await tester.pump(const Duration(milliseconds: 100));
    expect(frame(tester).candles, hasLength(11));
    expect(frame(tester).flare, isNotNull);
  });

  testWidgets('모션 줄이기면 연출 없이 바로 바뀜', (tester) async {
    await show(tester, 1, still: true);
    await show(tester, 2, still: true);
    await tester.pump();
    expect(frame(tester).brightness, 0.2);
    expect(frame(tester).flare, isNull);
    expect(
      frame(tester).candles.every((c) => c.ignite == 1 && c.flicker == 0),
      isTrue,
    );
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('화면 낭독 문구', (tester) async {
    await show(tester, 4);
    expect(find.bySemanticsLabel('달력이 켜 둔 촛불 1개와 내가 켠 촛불 4개'), findsOneWidget);
  });

  testWidgets('좁은 폭에서는 비율대로 축소', (tester) async {
    await show(tester, 10, width: 170);
    expect(tester.getSize(find.byType(CandleScene)), const Size(170, 135));
    expect(tester.takeException(), isNull);
  });
}
