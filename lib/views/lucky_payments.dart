import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/lucky_meters.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class LuckyPaymentsView extends StatefulWidget {
  const LuckyPaymentsView({super.key});

  @override
  State<LuckyPaymentsView> createState() => _LuckyPaymentsViewState();
}

class _LuckyPaymentsViewState extends State<LuckyPaymentsView> {
  final _api = LuckyApiClient.instance;

  bool _loading = true;
  bool _loadingMore = false;
  bool _busy = false;
  String? _error;

  List<LuckySavedCard> _cards = const [];
  List<LuckyPaymentItem> _payments = const [];
  List<LuckyPaymentBonus> _bonuses = const [];
  String? _nextCursor;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAll());
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait<dynamic>([
        _api.getSavedPaymentMethods().catchError(
          (Object _) => const <LuckySavedCard>[],
        ),
        _api.getPayments(limit: 20),
      ]);
      if (!mounted) return;
      final cards = results[0] as List<LuckySavedCard>;
      final page = results[1] as LuckyPaymentsPage;
      setState(() {
        _cards = cards;
        _payments = page.items;
        _bonuses = page.bonuses;
        _nextCursor = page.nextCursor;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _loadMore() async {
    final cursor = _nextCursor;
    if (cursor == null || cursor.isEmpty || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _api.getPayments(before: cursor, limit: 20);
      if (!mounted) return;
      setState(() {
        _payments = [..._payments, ...page.items];
        _nextCursor = page.nextCursor;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
      context.showNotifier(e.toString(), level: MessageLevel.error);
    }
  }

  Future<void> _unlinkCard(LuckySavedCard card) async {
    final confirmed = await dialogs.showMessage(
      title: 'Отвязать способ оплаты?',
      message: TextSpan(
        text:
            '«${card.title}» больше не будет использоваться для автопродления. При необходимости вы сможете привязать карту снова при следующей оплате.',
      ),
      confirmText: 'Отвязать',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await _api.unlinkPaymentMethod(card.id);
      if (!mounted) return;
      setState(() {
        _cards = _cards.where((c) => c.id != card.id).toList();
        _busy = false;
      });
      context.showNotifier(
        'Способ оплаты отвязан',
        level: MessageLevel.success,
      );
      unawaited(_api.refreshSnapshot());
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      context.showNotifier(e.toString(), level: MessageLevel.error);
    }
  }

  Future<void> _cancelPendingPayment(LuckyPaymentItem item) async {
    final confirmed = await dialogs.showMessage(
      title: 'Отменить неоплаченный счёт?',
      message: TextSpan(
        text: 'Счёт на ${item.amount.format()} будет отменён.',
      ),
      confirmText: 'Отменить счёт',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await _api.cancelPayment(item.id);
      if (!mounted) return;
      context.showNotifier('Счёт отменён', level: MessageLevel.success);
      await _loadAll();
    } catch (e) {
      if (!mounted) return;
      context.showNotifier(e.toString(), level: MessageLevel.error);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _openPayUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return CommonScaffold(
      title: 'Оплаты и карты',
      actions: [
        IconButton(
          tooltip: 'Обновить',
          icon: const GlyphIcon(AppGlyphs.refresh),
          onPressed: _loading ? null : () => unawaited(_loadAll()),
        ),
      ],
      body: _loading
          ? const Center(child: CommonCircleLoading())
          : ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                context.contentTopPadding + 8,
                16,
                32 + context.bottomInset,
              ),
              children: [
                if (_error != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: cs.errorContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _error!,
                      style: TextStyle(color: cs.onErrorContainer),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                generateSection(
                  title: 'Привязанные способы оплаты',
                  items: [
                    if (_cards.isEmpty)
                      ListItem(
                        leading: const GlyphIcon(AppGlyphs.lock),
                        title: const Text('Нет привязанных карт'),
                        subtitle: const Text(
                          'Карта привязывается автоматически при оплате с автопродлением',
                        ),
                      )
                    else
                      for (final card in _cards)
                        ListItem(
                          leading: const GlyphIcon(AppGlyphs.lock),
                          title: Text(card.title),
                          subtitle: const Text('Для автопродления подписки'),
                          trailing: TextButton(
                            onPressed: _busy ? null : () => _unlinkCard(card),
                            child: Text(
                              'Отвязать',
                              style: TextStyle(color: cs.error),
                            ),
                          ),
                        ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_payments.isEmpty)
                  generateSection(
                    title: 'История оплат',
                    items: const [
                      ListItem(
                        leading: GlyphIcon(AppGlyphs.clock),
                        title: Text('Оплат пока нет'),
                        subtitle: Text(
                          'Здесь появятся пополнения баланса и продления подписки',
                        ),
                      ),
                    ],
                  )
                else ...[
                  const ListHeader(title: 'История оплат'),
                  for (final item in _payments)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _buildPaymentCard(context, item),
                    ),
                  if (_nextCursor != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: OutlinedButton(
                        onPressed: _loadingMore
                            ? null
                            : () => unawaited(_loadMore()),
                        child: Text(
                          _loadingMore ? 'Загружаем…' : 'Показать ещё',
                        ),
                      ),
                    ),
                ],
                if (_bonuses.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  generateSection(
                    title: 'Начисления и бонусы',
                    items: [
                      for (final b in _bonuses)
                        ListItem(
                          leading: GlyphIcon(
                            AppGlyphs.sparkle,
                            color: cs.primary,
                          ),
                          title: Text(b.displayTitle()),
                          subtitle: Text(_formatDateTime(b.createdAt)),
                          trailing: Text(
                            '+${b.amount.format()}',
                            style: AppTextStyle.subheadline
                                .of(context, emphasized: true)
                                .copyWith(color: luckySemanticGreen(context)),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }

  Widget _buildPaymentCard(BuildContext context, LuckyPaymentItem item) {
    final cs = context.colorScheme;
    final statusInfo = _statusBadge(item.status, cs);
    final baseTitle = item.purchase?.displayTitle() ?? 'Оплата';
    final title = item.autorenew ? '$baseTitle · Автопродление' : baseTitle;
    final dateText = _formatDateTime(item.paidAt ?? item.createdAt);
    final isPending = item.status.toLowerCase() == 'pending';

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppTextStyle.subheadline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${item.method}${dateText.isNotEmpty ? ' · $dateText' : ''}',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      item.amount.format(),
                      style: AppTextStyle.subheadline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    const SizedBox(height: 4),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: statusInfo.bg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        child: Text(
                          statusInfo.label,
                          style: AppTextStyle.caption1
                              .of(context, emphasized: true)
                              .copyWith(color: statusInfo.fg),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (item.bonus != null && item.bonus!.minor > 0) ...[
              const SizedBox(height: 6),
              Text(
                'Бонус: +${item.bonus!.format()}',
                style: AppTextStyle.caption1
                    .of(context, emphasized: true)
                    .copyWith(color: luckySemanticGreen(context)),
              ),
            ],
            if (item.refunded != null && item.refunded!.minor > 0) ...[
              const SizedBox(height: 6),
              Text(
                'Возвращено: ${item.refunded!.format()}',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
            ],
            if (isPending) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  if (item.payUrl != null && item.payUrl!.isNotEmpty) ...[
                    Expanded(
                      child: FilledButton(
                        onPressed: _busy
                            ? null
                            : () => unawaited(_openPayUrl(item.payUrl!)),
                        child: const Text('Оплатить'),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => unawaited(_cancelPendingPayment(item)),
                      child: const Text('Отменить'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  ({String label, Color fg, Color bg}) _statusBadge(
    String rawStatus,
    ColorScheme cs,
  ) {
    final green = luckySemanticGreen(context);
    final amber = luckySemanticAmber(context);
    final s = rawStatus.toLowerCase();
    return switch (s) {
      'paid' || 'succeeded' || 'completed' || 'fulfilled' => (
        label: 'Оплачен',
        fg: green,
        bg: green.withValues(alpha: 0.14),
      ),
      'pending' || 'waiting' || 'created' => (
        label: 'Ожидает',
        fg: amber,
        bg: amber.withValues(alpha: 0.14),
      ),
      'review' || 'manual_review' => (
        label: 'Проверка',
        fg: amber,
        bg: amber.withValues(alpha: 0.14),
      ),
      'refunded' || 'partially_refunded' => (
        label: 'Возврат',
        fg: cs.primary,
        bg: cs.primary.withValues(alpha: 0.14),
      ),
      'canceled' || 'cancelled' => (
        label: 'Отменён',
        fg: cs.onSurfaceVariant,
        bg: cs.surfaceContainerHighest,
      ),
      'expired' => (
        label: 'Истёк',
        fg: cs.onSurfaceVariant,
        bg: cs.surfaceContainerHighest,
      ),
      'failed' || 'error' => (
        label: 'Ошибка',
        fg: cs.error,
        bg: cs.error.withValues(alpha: 0.14),
      ),
      _ => (
        label: rawStatus,
        fg: cs.onSurfaceVariant,
        bg: cs.surfaceContainerHighest,
      ),
    };
  }

  String _formatDateTime(String raw) {
    final dt = DateTime.tryParse(raw);
    if (dt == null) return raw;
    final local = dt.toLocal();
    final dd = local.day.toString().padLeft(2, '0');
    final mm = local.month.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '$dd.$mm.${local.year} $hh:$min';
  }
}
