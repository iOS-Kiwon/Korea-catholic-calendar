import 'package:catholic_calendar/features/support/candle_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('같은 결제 번호는 한 번만 세고 light가 false 반환', () async {
    final store = CandleStore();
    expect(await store.light('a'), isTrue);
    expect(await store.light('a'), isFalse);
    expect(await store.count(), 1);
  });

  test('동시에 켠 서로 다른 결제를 인스턴스가 달라도 모두 저장', () async {
    await Future.wait([for (var i = 0; i < 5; i++) CandleStore().light('$i')]);
    expect(await CandleStore().count(), 5);
  });
}
