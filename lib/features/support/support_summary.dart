import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app_update/app_update_service.dart';

final supportCountProvider = FutureProvider.autoDispose<int?>(
  (_) => const SupportSummaryService().fetchCount(DateTime.now()),
);

class SupportSummaryService {
  const SupportSummaryService({
    http.Client? client,
    this.baseUrl = kAppUpdateApiBaseUrl,
  }) : _client = client;

  final http.Client? _client;
  final String baseUrl;

  Future<int?> fetchCount(DateTime now) async {
    if (kIsWeb || baseUrl.isEmpty) return null;

    final uri = Uri.parse(
      '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/support/summary',
    );
    final client = _client ?? http.Client();
    try {
      final response = await client
          .get(uri)
          .timeout(const Duration(seconds: 4));
      if (response.statusCode != 200) return null;
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is! Map<String, dynamic>) return null;
      final koreanYear = now.toUtc().add(const Duration(hours: 9)).year;
      final count = json['count'];
      if (json['year'] != koreanYear || count is! int || count <= 0) {
        return null;
      }
      return count;
    } catch (_) {
      return null;
    } finally {
      if (_client == null) client.close();
    }
  }
}
