import 'dart:async';

import 'package:catholic_calendar/app/theme/app_theme.dart';
import 'package:catholic_calendar/features/support/candle_store.dart';
import 'package:catholic_calendar/features/support/presentation/candle_scene.dart';
import 'package:catholic_calendar/features/support/presentation/support_page.dart';
import 'package:catholic_calendar/features/support/support_models.dart';
import 'package:catholic_calendar/features/support/support_providers.dart';
import 'package:catholic_calendar/features/support/support_purchase.dart';
import 'package:catholic_calendar/features/support/support_summary.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeStore implements SupportPurchaseStore {
  final _events = StreamController<SupportPurchaseEvent>.broadcast();
  final bought = <String>[];
  Object? buyError;

  @override
  Stream<SupportPurchaseEvent> get events => _events.stream;

  @override
  Future<void> start() async {}

  @override
  Future<List<SupportPurchaseOption>> loadProducts() async => [
    for (final item in supportCatalogItems)
      SupportPurchaseOption(item: item, price: '₩5,500', enabled: true),
  ];

  @override
  Future<void> buy(String productId) async {
    if (buyError case final error?) throw error;
    bought.add(productId);
  }

  Future<void> complete(String key) async {
    await CandleStore().light(key);
    emit(SupportPurchaseEventType.completed, supportThanksMessage);
  }

  void emit(SupportPurchaseEventType type, String message) =>
      _events.add(SupportPurchaseEvent(type, message));
}

void main() {
  late _FakeStore store;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    store = _FakeStore();
  });

  Future<void> show(
    WidgetTester tester, {
    int? count = 12,
    Size size = const Size(390, 844),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          supportPurchaseStoreProvider.overrideWithValue(store),
          supportCountProvider.overrideWith((ref) async => count),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(textScale),
            ),
            child: const SupportPage(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  int lit(WidgetTester tester) =>
      tester.widget<CandleScene>(find.byType(CandleScene)).lit;

  testWidgets('처음에는 0개와 달력이 켜 둔 촛불 안내', (tester) async {
    await show(tester);
    expect(lit(tester), 0);
    expect(find.text('가운데 촛불은 달력이 먼저 켜 두었어요.'), findsOneWidget);
    expect(find.text('12번'), findsOneWidget);
  });

  testWidgets('결제 완료 후 화면을 유지하고 맨 위에서 촛불이 1 증가', (tester) async {
    await show(tester, size: const Size(390, 500));
    final button = find.text('₩5,500').last;
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
    expect(store.bought, ['kcc.support.tomorrow']);

    await store.complete('a');
    await settle(tester);
    expect(find.byType(SupportPage), findsOneWidget);
    expect(lit(tester), 1);
    expect(find.text('따뜻한 마음에 감사합니다.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.getTopLeft(find.byType(CandleScene)).dy, greaterThan(0));
    expect(find.text('₩5,500'), findsNWidgets(3));
  });

  testWidgets('연속 결제 두 번이면 2 증가', (tester) async {
    await show(tester);
    await store.complete('a');
    await store.complete('b');
    await settle(tester);
    expect(lit(tester), 2);
  });

  testWidgets('스크롤이 끝나는 순간 두 번째 결제가 와도 2 증가', (tester) async {
    await show(tester, size: const Size(390, 500));
    await tester.ensureVisible(find.text(supportDisclosure));
    await tester.pump();
    await store.complete('a');
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await store.complete('b');
    await settle(tester);
    expect(lit(tester), 2);
  });

  testWidgets('결제 버튼은 상품 이름과 가격을 함께 낭독', (tester) async {
    await show(tester);
    expect(
      tester.getSemantics(find.text('₩5,500').first),
      isSemantics(
        label: '작은 나눔 한 잔 결제하기\n₩5,500',
        isButton: true,
        hasTapAction: true,
      ),
    );
  });

  testWidgets('취소, 실패, 대기는 촛불 그대로이고 안내 표시', (tester) async {
    await show(tester);
    for (final type in [
      SupportPurchaseEventType.canceled,
      SupportPurchaseEventType.failed,
      SupportPurchaseEventType.pending,
    ]) {
      await tester.ensureVisible(find.text('₩5,500').first);
      await tester.pump();
      await tester.tap(find.text('₩5,500').first);
      await tester.pump();
      store.emit(type, '안내 ${type.name}');
      await settle(tester);
      expect(find.text('안내 ${type.name}'), findsOneWidget);
      expect(find.text('₩5,500'), findsNWidgets(3));
      expect(lit(tester), 0);
    }
  });

  testWidgets('결제를 시작하지 못하면 안내하고 버튼을 되살림', (tester) async {
    store.buyError = StateError('x');
    await show(tester);
    await tester.ensureVisible(find.text('₩5,500').first);
    await tester.pump();
    await tester.tap(find.text('₩5,500').first);
    await settle(tester);
    expect(find.textContaining('결제를 시작하지 못했습니다.'), findsOneWidget);
    expect(find.text('₩5,500'), findsNWidgets(3));
  });

  testWidgets('횟수가 없으면 그 줄만 없고 결제 버튼은 활성', (tester) async {
    await show(tester, count: null);
    expect(find.text('올해 함께한 마음'), findsNothing);
    expect(
      tester
          .widgetList<FilledButton>(find.byType(FilledButton))
          .every((b) => b.enabled),
      isTrue,
    );
  });

  testWidgets('안내 카드가 상품 아래에 있고 원문 그대로', (tester) async {
    await show(tester);
    final notice = tester.getTopLeft(find.text(supportDisclosure)).dy;
    expect(
      notice,
      greaterThan(tester.getBottomLeft(find.text('내일을 밝히는 마음')).dy),
    );
  });

  testWidgets('저장된 촛불은 켜지는 연출 없이 바로 표시', (tester) async {
    await CandleStore().light('a');
    await show(tester);
    expect(lit(tester), 1);
    final painter =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byType(CandleScene),
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as CandleScenePainter;
    expect(painter.frame().flare, isNull);
  });

  testWidgets('폭 320, 글자 2배에서 넘침 없음', (tester) async {
    await show(tester, size: const Size(320, 640), textScale: 2);
    expect(tester.takeException(), isNull);
  });
}
