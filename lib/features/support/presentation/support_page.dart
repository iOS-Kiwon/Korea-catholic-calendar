import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../support_models.dart';
import '../support_providers.dart';
import '../support_summary.dart';
import 'candle_scene.dart';

Future<void> openSupportPage(BuildContext context) {
  return Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const SupportPage()));
}

class SupportPage extends ConsumerStatefulWidget {
  const SupportPage({super.key});

  @override
  ConsumerState<SupportPage> createState() => _SupportPageState();
}

class _SupportPageState extends ConsumerState<SupportPage> {
  final _scrollController = ScrollController();
  late final Future<List<SupportPurchaseOption>> _products;
  late final StreamSubscription<SupportPurchaseEvent> _subscription;
  String? _buyingId;
  int? _candles;

  @override
  void initState() {
    super.initState();
    final store = ref.read(supportPurchaseStoreProvider);
    _products = store.loadProducts();
    _subscription = store.events.listen(_onPurchaseEvent);
    ref.listenManual(
      candleCountProvider,
      (_, next) => unawaited(_onCandleCount(next)),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _subscription.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _onCandleCount(AsyncValue<int> next) async {
    if (next.isLoading) return;
    final count = next.value ?? 0;
    if (_candles != null && count > _candles!) await _scrollToTop();
    if (!mounted || count < (_candles ?? 0)) return;
    setState(() => _candles = count);
  }

  Future<void> _scrollToTop() async {
    if (!_scrollController.hasClients || _scrollController.offset <= 0) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scrollController.jumpTo(0);
      return;
    }
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  Future<void> _buy(SupportPurchaseOption option) async {
    setState(() => _buyingId = option.item.id);
    try {
      await ref.read(supportPurchaseStoreProvider).buy(option.item.id);
    } catch (error) {
      if (!mounted) return;
      setState(() => _buyingId = null);
      _showMessage('결제를 시작하지 못했습니다. $error');
    }
  }

  void _onPurchaseEvent(SupportPurchaseEvent event) {
    if (!mounted) return;
    setState(() => _buyingId = null);
    if (event.type != SupportPurchaseEventType.completed) {
      _showMessage(event.message);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('오늘의 기쁨을 나눠요')),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          controller: _scrollController,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  _CandleCard(
                    candles: _candles,
                    totalCount: ref.watch(supportCountProvider).value,
                  ),
                  _Card(child: _buildProducts()),
                  const _NoticeCard(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProducts() {
    return FutureBuilder<List<SupportPurchaseOption>>(
      future: _products,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: _ErrorBox(message: '상품 정보를 불러오지 못했습니다.\n${snapshot.error}'),
          );
        }
        final products = snapshot.data ?? const [];
        return Column(
          children: [
            for (final (index, product) in products.indexed) ...[
              if (index > 0) const Divider(height: 1),
              _ProductRow(
                option: product,
                busy: _buyingId == product.item.id,
                onPressed: product.enabled && _buyingId == null
                    ? () => _buy(product)
                    : null,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
    this.outlined = false,
  });

  final Widget child;
  final EdgeInsets padding;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: outlined
            ? BorderSide(color: scheme.outlineVariant)
            : BorderSide.none,
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

class _CandleCard extends StatelessWidget {
  const _CandleCard({required this.candles, required this.totalCount});

  final int? candles;
  final int? totalCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final count = candles ?? 0;
    return _Card(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (candles == null)
            Container(height: 270, color: const Color(0xFF1B251A))
          else
            CandleScene(lit: count),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  liveRegion: true,
                  child: _LabelValueRow(
                    label: Text(
                      '내가 켠 촛불',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    value: Text(
                      '$count개',
                      style: theme.textTheme.headlineLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  count == 0 ? '가운데 촛불은 달력이 먼저 켜 두었어요.' : '따뜻한 마음에 감사합니다.',
                  style: secondary,
                ),
                if (totalCount case final total?) ...[
                  const Divider(height: 25),
                  _LabelValueRow(
                    label: Text('올해 함께한 마음', style: secondary),
                    value: Text(
                      '$total번',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LabelValueRow extends StatelessWidget {
  const _LabelValueRow({required this.label, required this.value});

  final Widget label;
  final Widget value;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    children: [label, value],
  );
}

class _ProductRow extends StatelessWidget {
  const _ProductRow({
    required this.option,
    required this.busy,
    required this.onPressed,
  });

  final SupportPurchaseOption option;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.5;
    final description = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        Text(
          option.item.title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(
          option.disabledReason ?? option.item.description,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    final button = MergeSemantics(
      child: Semantics(
        label: '${option.item.title} 결제하기',
        child: FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(92, 44)),
          onPressed: onPressed,
          child: busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(option.price),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: largeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [description, button],
            )
          : Row(
              spacing: 12,
              children: [
                Expanded(child: description),
                button,
              ],
            ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Card(
      outlined: true,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Text(
            '꼭 읽어주세요',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(supportDisclosure, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          message,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onErrorContainer,
          ),
        ),
      ),
    );
  }
}
