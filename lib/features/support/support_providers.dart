import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'candle_store.dart';
import 'support_models.dart';
import 'support_purchase.dart';

final supportPurchaseStoreProvider = Provider<SupportPurchaseStore>(
  (_) => SupportPurchaseStore.instance,
);

final candleCountProvider = AsyncNotifierProvider<CandleCountNotifier, int>(
  CandleCountNotifier.new,
);

class CandleCountNotifier extends AsyncNotifier<int> {
  @override
  Future<int> build() {
    final subscription = ref.watch(supportPurchaseStoreProvider).events.listen((
      event,
    ) async {
      if (event.type != SupportPurchaseEventType.completed) return;
      final count = await CandleStore().count();
      if (ref.mounted) state = AsyncData(count);
    });
    ref.onDispose(subscription.cancel);
    return CandleStore().count();
  }
}
