import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import 'candle_store.dart';
import 'support_models.dart';

class SupportPurchaseStore {
  SupportPurchaseStore._()
    : _isAndroid = Platform.isAndroid,
      _isSupportedPlatform = Platform.isIOS || Platform.isAndroid,
      _candles = CandleStore(),
      _consume = _consumeOnPlay {
    if (_isSupportedPlatform) _iap = InAppPurchase.instance;
  }

  @visibleForTesting
  SupportPurchaseStore.test({
    required InAppPurchase iap,
    required bool isAndroid,
    required CandleStore candles,
    required Future<void> Function(PurchaseDetails) consume,
  }) : _isAndroid = isAndroid,
       _isSupportedPlatform = true,
       _candles = candles,
       _consume = consume {
    _iap = iap;
  }

  static final instance = SupportPurchaseStore._();

  static const _duplicateTransactionCode = 'storekit_duplicate_product_object';
  static const _unknownStateMessage = '결제 상태를 확인하지 못했습니다.';

  final bool _isAndroid;
  final bool _isSupportedPlatform;
  final CandleStore _candles;
  final Future<void> Function(PurchaseDetails) _consume;
  late final InAppPurchase _iap;
  final _events = StreamController<SupportPurchaseEvent>.broadcast();
  final Map<String, ProductDetails> _products = {};
  StreamSubscription<List<PurchaseDetails>>? _subscription;

  Future<void>? _recovery;

  Stream<SupportPurchaseEvent> get events => _events.stream;

  Future<void> start() {
    if (!_isSupportedPlatform) return Future.value();
    _ensureListening();
    if (!_isAndroid) return Future.value();
    return _recovery ??= _recoverUnfinished();
  }

  Future<void> _recoverUnfinished() async {
    try {
      if (await _iap.isAvailable()) {
        await _iap.restorePurchases();
        return;
      }
    } catch (error) {
      debugPrint('[KCC support] 중단된 결제 회수 실패: $error');
    }
    _recovery = null;
  }

  static Future<void> _consumeOnPlay(PurchaseDetails purchase) async {
    final result = await InAppPurchase.instance
        .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>()
        .consumePurchase(purchase);
    if (result.responseCode != BillingResponse.ok) {
      throw StateError('${result.responseCode}');
    }
  }

  Future<List<SupportPurchaseOption>> loadProducts() async {
    if (!_isSupportedPlatform) {
      return _disabledOptions('iOS 또는 Android 앱에서 이용할 수 있습니다.');
    }

    await start();
    final available = await _iap.isAvailable();
    if (!available) {
      return _disabledOptions('스토어 결제를 사용할 수 없습니다.');
    }

    final ids = supportCatalogItems.map((item) => item.id).toSet();
    final response = await _iap.queryProductDetails(ids);
    _products
      ..clear()
      ..addEntries(response.productDetails.map((p) => MapEntry(p.id, p)));

    final queryError = response.error?.message;
    return [
      for (final item in supportCatalogItems)
        if (_products[item.id] case final product?)
          SupportPurchaseOption(item: item, price: product.price, enabled: true)
        else
          SupportPurchaseOption(
            item: item,
            price: '상품 준비 중',
            enabled: false,
            disabledReason: queryError ?? '스토어에 상품이 아직 등록되지 않았습니다.',
          ),
    ];
  }

  Future<void> buy(String productId) async {
    if (!_isSupportedPlatform) {
      throw UnsupportedError(
        'Support purchases are only available on iOS and Android.',
      );
    }

    _ensureListening();
    var product = _products[productId];
    if (product == null) {
      final response = await _iap.queryProductDetails({productId});
      if (response.productDetails.isNotEmpty) {
        product = response.productDetails.first;
        _products[product.id] = product;
      }
    }
    if (product == null) {
      throw StateError('상품 정보를 불러오지 못했습니다.');
    }

    final bool started;
    try {
      started = await _iap.buyConsumable(
        purchaseParam: PurchaseParam(productDetails: product),
        autoConsume: !_isAndroid,
      );
    } on PlatformException catch (error) {
      if (error.code != _duplicateTransactionCode) rethrow;
      _onUnfinishedPurchase();
      return;
    }
    if (!started) {
      _events.add(
        const SupportPurchaseEvent(
          SupportPurchaseEventType.failed,
          '결제를 시작하지 못했습니다.',
        ),
      );
    }
  }

  void _ensureListening() {
    _subscription ??= _iap.purchaseStream.listen(
      _onPurchases,
      onError: (_) => _events.add(
        const SupportPurchaseEvent(
          SupportPurchaseEventType.failed,
          '결제 상태를 확인하지 못했습니다.',
        ),
      ),
    );
  }

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      switch (purchase.status) {
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          await _settle(purchase);
        case PurchaseStatus.error:
          _onPurchaseError(purchase.error);
        case PurchaseStatus.canceled:
          _emit(SupportPurchaseEventType.canceled, '결제가 취소되었습니다.');
        case PurchaseStatus.pending:
          _emit(SupportPurchaseEventType.pending, '결제 승인을 기다리고 있습니다.');
      }
    }
  }

  /// 촛불을 먼저 저장해야 결제 마무리 도중 앱이 꺼져도 다시 전달된 결제를 한 번만 셈
  Future<void> _settle(PurchaseDetails purchase) async {
    if (!supportCatalogItems.any((item) => item.id == purchase.productID)) {
      _emit(SupportPurchaseEventType.failed, _unknownStateMessage);
      return;
    }
    if (_isAwaitingApproval(purchase)) return;

    try {
      final isNew =
          !_isRevoked(purchase) && await _candles.light(_key(purchase));
      if (isNew) {
        _emit(SupportPurchaseEventType.completed, supportThanksMessage);
      }
    } catch (error) {
      debugPrint('[KCC support] 촛불 저장 실패: $error');
      _emit(SupportPurchaseEventType.failed, _unknownStateMessage);
      return;
    }

    try {
      if (_isAndroid) {
        await _consume(purchase);
      } else if (purchase.pendingCompletePurchase) {
        await _iap.completePurchase(purchase);
      }
    } catch (error) {
      debugPrint('[KCC support] 결제 마무리 실패: $error');
      _recovery = null;
    }
  }

  /// Android 복구 목록은 승인 대기 결제도 restored 상태로 전달됨
  bool _isAwaitingApproval(PurchaseDetails purchase) =>
      purchase is GooglePlayPurchaseDetails &&
      purchase.billingClientPurchase.purchaseState !=
          PurchaseStateWrapper.purchased;

  /// StoreKit 2는 환불된 거래도 purchased 상태로 전달됨
  bool _isRevoked(PurchaseDetails purchase) {
    if (_isAndroid) return false;
    try {
      final json = jsonDecode(purchase.verificationData.localVerificationData);
      return json is Map && json['revocationDate'] != null;
    } on FormatException {
      return false;
    }
  }

  String _key(PurchaseDetails purchase) {
    final id = purchase.purchaseID ?? '';
    return id.isEmpty ? purchase.verificationData.serverVerificationData : id;
  }

  void _onPurchaseError(IAPError? error) {
    final isUnfinished =
        error?.code == _duplicateTransactionCode ||
        error?.message == BillingResponse.itemAlreadyOwned.toString();
    if (!isUnfinished) {
      _emit(
        SupportPurchaseEventType.failed,
        error?.message ?? '결제가 완료되지 않았습니다.',
      );
      return;
    }
    _onUnfinishedPurchase();
  }

  void _onUnfinishedPurchase() {
    _emit(
      SupportPurchaseEventType.failed,
      _isAndroid
          ? '이전 결제를 마무리하고 있어요. 잠시 후 다시 시도해 주세요.'
          : '이전 결제가 아직 끝나지 않았어요. 앱을 완전히 닫았다가 다시 열어 주세요.',
    );
    _recovery = null;
    unawaited(start());
  }

  void _emit(SupportPurchaseEventType type, String message) =>
      _events.add(SupportPurchaseEvent(type, message));

  List<SupportPurchaseOption> _disabledOptions(String reason) {
    return [
      for (final item in supportCatalogItems)
        SupportPurchaseOption(
          item: item,
          price: '이용 불가',
          enabled: false,
          disabledReason: reason,
        ),
    ];
  }
}
