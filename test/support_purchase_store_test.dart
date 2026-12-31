import 'dart:async';
import 'dart:convert';

import 'package:catholic_calendar/features/support/candle_store.dart';
import 'package:catholic_calendar/features/support/support_models.dart';
import 'package:catholic_calendar/features/support/support_purchase_mobile.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _productId = 'kcc.support.learning';

class _FakeIap implements InAppPurchase {
  final purchases = StreamController<List<PurchaseDetails>>.broadcast();
  final completed = <String?>[];
  final autoConsume = <bool>[];
  var restoreCalls = 0;
  var available = true;
  Object? buyError;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => purchases.stream;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> ids) async =>
      ProductDetailsResponse(
        productDetails: [
          for (final id in ids)
            ProductDetails(
              id: id,
              title: id,
              description: '',
              price: '₩5,500',
              rawPrice: 5500,
              currencyCode: 'KRW',
            ),
        ],
        notFoundIDs: const [],
      );

  @override
  Future<bool> buyConsumable({
    required PurchaseParam purchaseParam,
    bool autoConsume = true,
  }) async {
    if (buyError case final error?) throw error;
    this.autoConsume.add(autoConsume);
    return true;
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async =>
      completed.add(purchase.purchaseID);

  @override
  Future<void> restorePurchases({String? applicationUserName}) async =>
      restoreCalls++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PurchaseDetails _purchase(
  String id,
  PurchaseStatus status, {
  String productId = _productId,
  Map<String, Object> json = const {},
  IAPError? error,
}) =>
    PurchaseDetails(
        purchaseID: id,
        productID: productId,
        status: status,
        transactionDate: null,
        verificationData: PurchaseVerificationData(
          localVerificationData: jsonEncode(json),
          serverVerificationData: 'token-$id',
          source: 'test',
        ),
      )
      ..error = error
      ..pendingCompletePurchase = status == PurchaseStatus.purchased;

GooglePlayPurchaseDetails _restored(PurchaseStateWrapper state) {
  final details = GooglePlayPurchaseDetails.fromPurchase(
    PurchaseWrapper(
      orderId: 'GPA.1',
      packageName: 'p',
      purchaseTime: 0,
      purchaseToken: 'token',
      signature: '',
      products: const [_productId],
      isAutoRenewing: false,
      originalJson: '{}',
      isAcknowledged: false,
      purchaseState: state,
    ),
  ).single;
  return details..status = PurchaseStatus.restored;
}

void main() {
  late _FakeIap iap;
  late List<String> consumed;
  late List<SupportPurchaseEvent> events;
  var failConsume = false;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    iap = _FakeIap();
    consumed = [];
    events = [];
    failConsume = false;
  });

  Future<SupportPurchaseStore> start({required bool isAndroid}) async {
    final store = SupportPurchaseStore.test(
      iap: iap,
      isAndroid: isAndroid,
      candles: CandleStore(),
      consume: (purchase) async {
        if (failConsume) throw StateError('consume');
        consumed.add(purchase.verificationData.serverVerificationData);
      },
    );
    store.events.listen(events.add);
    await store.start();
    return store;
  }

  Future<void> deliver(List<PurchaseDetails> purchases) async {
    iap.purchases.add(purchases);
    await pumpEventQueue();
  }

  Iterable<SupportPurchaseEventType> types() => events.map((e) => e.type);

  test('Android purchased는 촛불 1개, 소비 1회, completed 1회', () async {
    await start(isAndroid: true);
    await deliver([_purchase('1', PurchaseStatus.purchased)]);
    expect(await CandleStore().count(), 1);
    expect(consumed, ['token-1']);
    expect(iap.completed, isEmpty);
    expect(types(), [SupportPurchaseEventType.completed]);
  });

  test('이미 센 결제가 다시 오면 마무리만 하고 이벤트 없음', () async {
    await start(isAndroid: true);
    await deliver([_purchase('1', PurchaseStatus.purchased)]);
    await deliver([_purchase('1', PurchaseStatus.restored)]);
    expect(await CandleStore().count(), 1);
    expect(consumed, hasLength(2));
    expect(events, hasLength(1));
  });

  test('Android restored 중 처음 보는 결제는 촛불을 켜고 소비', () async {
    await start(isAndroid: true);
    await deliver([_restored(PurchaseStateWrapper.purchased)]);
    expect(await CandleStore().count(), 1);
    expect(consumed, ['token']);
  });

  test('Android restored 중 승인 대기 결제는 무시', () async {
    await start(isAndroid: true);
    await deliver([_restored(PurchaseStateWrapper.pending)]);
    expect(await CandleStore().count(), 0);
    expect(consumed, isEmpty);
    expect(events, isEmpty);
  });

  test('구매 요청의 autoConsume은 Android false, iOS true', () async {
    await (await start(isAndroid: true)).buy(_productId);
    await (await start(isAndroid: false)).buy(_productId);
    expect(iap.autoConsume, [false, true]);
  });

  test('Android start는 여러 번 불러도 복구 1회, iOS는 복구 없음', () async {
    final android = await start(isAndroid: true);
    await android.start();
    expect(iap.restoreCalls, 1);
    await start(isAndroid: false);
    expect(iap.restoreCalls, 1);
  });

  test('스토어를 쓸 수 없던 첫 시도 뒤 상품을 불러올 때 복구 재시도', () async {
    iap.available = false;
    final store = await start(isAndroid: true);
    expect(iap.restoreCalls, 0);
    iap.available = true;
    await store.loadProducts();
    expect(iap.restoreCalls, 1);
  });

  test('iOS purchased는 완료 처리하고 촛불 1개', () async {
    await start(isAndroid: false);
    await deliver([_purchase('1', PurchaseStatus.purchased)]);
    expect(await CandleStore().count(), 1);
    expect(iap.completed, ['1']);
    expect(consumed, isEmpty);
  });

  test('iOS에서 환불된 거래는 완료 처리만 하고 촛불과 이벤트 없음', () async {
    await start(isAndroid: false);
    await deliver([
      _purchase('1', PurchaseStatus.purchased, json: {'revocationDate': 1}),
    ]);
    expect(await CandleStore().count(), 0);
    expect(iap.completed, ['1']);
    expect(events, isEmpty);
  });

  test('소비가 실패해도 다음 결제 처리를 계속함', () async {
    await start(isAndroid: true);
    failConsume = true;
    await deliver([
      _purchase('1', PurchaseStatus.purchased),
      _purchase('2', PurchaseStatus.purchased),
    ]);
    expect(await CandleStore().count(), 2);
    expect(events, hasLength(2));
  });

  test('소비가 실패하면 화면을 다시 열 때 복구 재시도', () async {
    final store = await start(isAndroid: true);
    failConsume = true;
    await deliver([_purchase('1', PurchaseStatus.purchased)]);
    await store.loadProducts();
    expect(iap.restoreCalls, 2);
  });

  test('취소, 실패, 대기는 촛불 없음', () async {
    await start(isAndroid: true);
    await deliver([
      _purchase('', PurchaseStatus.canceled, productId: ''),
      _purchase('', PurchaseStatus.error, productId: ''),
      _purchase('3', PurchaseStatus.pending),
    ]);
    expect(await CandleStore().count(), 0);
    expect(types(), [
      SupportPurchaseEventType.canceled,
      SupportPurchaseEventType.failed,
      SupportPurchaseEventType.pending,
    ]);
  });

  test('후원 상품이 아닌 결제는 촛불 없이 실패 안내', () async {
    await start(isAndroid: true);
    await deliver([_purchase('1', PurchaseStatus.purchased, productId: '')]);
    expect(await CandleStore().count(), 0);
    expect(consumed, isEmpty);
    expect(types(), [SupportPurchaseEventType.failed]);
  });

  test('iOS 구매 요청이 중복 거래로 거부되면 안내 문구 표시', () async {
    final store = await start(isAndroid: false);
    iap.buyError = PlatformException(code: 'storekit_duplicate_product_object');
    await store.buy(_productId);
    await pumpEventQueue();
    expect(events.single.message, '이전 결제가 아직 끝나지 않았어요. 앱을 완전히 닫았다가 다시 열어 주세요.');
    iap.buyError = PlatformException(code: 'other');
    await expectLater(store.buy(_productId), throwsA(isA<PlatformException>()));
  });

  test('마무리되지 않은 이전 결제 오류는 안내 문구로 바꾸고 복구 재시도', () async {
    await start(isAndroid: true);
    for (final error in [
      IAPError(
        source: 's',
        code: 'storekit_duplicate_product_object',
        message: 'x',
      ),
      IAPError(
        source: 's',
        code: 'purchase_error',
        message: 'BillingResponse.itemAlreadyOwned',
      ),
    ]) {
      await deliver([
        _purchase('', PurchaseStatus.error, productId: '', error: error),
      ]);
      expect(events.last.message, '이전 결제를 마무리하고 있어요. 잠시 후 다시 시도해 주세요.');
    }
    expect(iap.restoreCalls, 3);
  });
}
