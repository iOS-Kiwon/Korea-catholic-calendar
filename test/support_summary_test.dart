import 'dart:convert';

import 'package:catholic_calendar/features/support/support_summary.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final now = DateTime.utc(2027, 1, 15);

  Future<int?> fetch(Object? body, {int status = 200, DateTime? at}) =>
      SupportSummaryService(
        client: MockClient((request) async {
          expect(request.url.path, endsWith('/support/summary'));
          return http.Response(jsonEncode(body), status);
        }),
      ).fetchCount(at ?? now);

  test('올해 횟수 반환', () async {
    expect(await fetch({'year': 2027, 'count': 12}), 12);
  });

  test('연도는 한국 시간 기준', () async {
    final newYear = DateTime.utc(2026, 12, 31, 15);
    expect(await fetch({'year': 2027, 'count': 3}, at: newYear), 3);
  });

  test('작년 값, 비공개, 0, 잘못된 응답은 null', () async {
    expect(await fetch({'year': 2026, 'count': 12}), isNull);
    expect(await fetch({'year': 2027, 'count': null}), isNull);
    expect(await fetch({'year': 2027, 'count': 0}), isNull);
    expect(await fetch({'year': 2027, 'count': '12'}), isNull);
    expect(await fetch(['x']), isNull);
    expect(await fetch({'year': 2027, 'count': 12}, status: 503), isNull);
  });
}
