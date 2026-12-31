import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

class CandleStore {
  static const _key = 'support_candle_purchase_keys';
  static Future<void>? _pendingWrite;

  Future<int> count() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_key) ?? const []).length;
  }

  Future<bool> light(String purchaseKey) async {
    while (_pendingWrite != null) {
      await _pendingWrite;
    }
    final done = Completer<void>();
    _pendingWrite = done.future;
    try {
      return await _light(purchaseKey);
    } finally {
      _pendingWrite = null;
      done.complete();
    }
  }

  Future<bool> _light(String purchaseKey) async {
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getStringList(_key) ?? const [];
    if (keys.contains(purchaseKey)) return false;
    if (!await prefs.setStringList(_key, [...keys, purchaseKey])) {
      throw StateError('촛불을 저장하지 못했습니다.');
    }
    return true;
  }
}
