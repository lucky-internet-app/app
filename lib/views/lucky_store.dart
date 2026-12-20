import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class LuckyStoreView extends ConsumerStatefulWidget {
  const LuckyStoreView({
    super.key,
    this.subscriptionId,
    this.currentTitle,
    this.userEmail,
  });

  final int? subscriptionId;
  final String? currentTitle;
  final String? userEmail;

  @override
  ConsumerState<LuckyStoreView> createState() => _LuckyStoreViewState();
}

class _LuckyStoreViewState extends ConsumerState<LuckyStoreView> {
  final _api = LuckyApiClient.instance;
  final _promoController = TextEditingController();
  final _emailController = TextEditingController();

  bool _loadingCatalog = true;
  bool _loadingQuote = false;
  bool _submitting = false;
  String? _error;

  List<LuckyCatalogOffer> _offers = const [];
  LuckyCatalogOffer? _selectedOffer;
  LuckyCatalogPeriod? _selectedPeriod;
  int _extraDevices = 0;
  String _appliedPromo = '';

  LuckyQuote? _quote;
  LuckyPaymentMethod? _selectedMethod;
  bool _noReceipt = false;

  LuckyCheckoutResult? _activeCheckout;
  LuckyPaymentStatus? _paymentStatus;
  Timer? _paymentPollTimer;

  @override
  void initState() {
    super.initState();
    if (widget.userEmail != null && widget.userEmail!.isNotEmpty) {
      _emailController.text = widget.userEmail!;
    }
    unawaited(_loadCatalog());
  }

  @override
  void dispose() {
    _paymentPollTimer?.cancel();
    _promoController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    setState(() {
      _loadingCatalog = true;
      _error = null;
    });
    try {
      final catalog = await _api.getCatalog();
      if (!mounted) return;
      final offers = catalog.offersForSubscription(widget.subscriptionId);
      LuckyCatalogOffer? initialOffer;
      if (offers.isNotEmpty) {
        initialOffer = offers.firstWhere(
          (o) => o.tariffId == catalog.featuredTariffId,
          orElse: () => offers.first,
        );
      }
      final initialPeriod =
          (initialOffer != null && initialOffer.periods.isNotEmpty)
          ? initialOffer.periods.first
          : null;
      setState(() {
        _offers = offers;
        _selectedOffer = initialOffer;
        _selectedPeriod = initialPeriod;
        _extraDevices = 0;
        _loadingCatalog = false;
      });
      if (initialOffer != null && initialPeriod != null) {
        await _refreshQuote();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingCatalog = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _refreshQuote() async {
    final offer = _selectedOffer;
    final period = _selectedPeriod;
    if (offer == null || period == null) return;
    setState(() {
      _loadingQuote = true;
      _error = null;
    });
    try {
      final quote = await _api.getQuote(
        tariffId: offer.tariffId,
        periodId: period.periodId,
        extraDevices: _extraDevices,
        subscriptionId: widget.subscriptionId,
        promoCode: _appliedPromo.isEmpty ? null : _appliedPromo,
      );
      if (!mounted) return;

      LuckyPaymentMethod? nextMethod;
      final prevKey = _selectedMethod?.selectionKey;
      if (prevKey != null) {
        for (final m in quote.methods) {
          if (m.selectionKey == prevKey && m.isAvailable) {
            nextMethod = m;
            break;
          }
        }
      }
      if (nextMethod == null) {
        final available = quote.methods.where((m) => m.isAvailable).toList();
        if (available.isNotEmpty) {
          nextMethod = available.first;
        }
      }

      setState(() {
        _quote = quote;
        _selectedMethod = nextMethod;
        _loadingQuote = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingQuote = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _launchExternal(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _startCheckout() async {
    final offer = _selectedOffer;
    final period = _selectedPeriod;
    final method = _selectedMethod;
    if (offer == null || period == null || method == null) return;

    final needReceiptEmail =
        method.needsEmail && !(method.receiptOptional && _noReceipt);
    final email = _emailController.text.trim();
    if (needReceiptEmail && email.isEmpty) {
      setState(() => _error = 'Укажите email для чека (или выберите «Без чека»)');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final res = await _api.checkout(
        tariffId: offer.tariffId,
        periodId: period.periodId,
        provider: method.provider,
        method: method.method,
        extraDevices: _extraDevices,
        subscriptionId: widget.subscriptionId,
        promoCode: _appliedPromo.isEmpty ? null : _appliedPromo,
        email: needReceiptEmail ? email : null,
        noReceipt: method.receiptOptional && _noReceipt,
      );
      if (!mounted) return;
      setState(() {
        _activeCheckout = res;
        _paymentStatus = LuckyPaymentStatus(
          paymentId: res.paymentId,
          status: res.isRedirect ? 'pending' : 'paid',
          orderStatus: res.isRedirect ? 'pending' : 'paid',
          payUrl: res.payUrl,
        );
        _submitting = false;
      });
      if (res.isRedirect && res.payUrl != null) {
        unawaited(_launchExternal(res.payUrl!));
      }
      _startPaymentPolling(
        res.paymentId,
        interval: Duration(milliseconds: res.isRedirect ? 3000 : 900),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.toString();
      });
    }
  }

  void _startPaymentPolling(String paymentId, {required Duration interval}) {
    _paymentPollTimer?.cancel();
    _paymentPollTimer = Timer.periodic(
      interval,
      (_) => unawaited(_pollPaymentOnce(paymentId)),
    );
  }

  Future<void> _pollPaymentOnce(String paymentId) async {
    if (!mounted) return;
    try {
      final status = await _api.getPaymentStatus(paymentId);
      if (!mounted) return;
      setState(() => _paymentStatus = status);
      if (status.isFulfilled) {
        _paymentPollTimer?.cancel();
        await _syncAfterFulfilled(status.subscriptionId);
        if (!mounted) return;
        context.showNotifier(
          'Оплата прошла! Подписка активирована и обновлена.',
          level: MessageLevel.success,
        );
        Navigator.of(context).pop(true);
      } else if (status.isReview) {
        _paymentPollTimer?.cancel();
        context.showNotifier(
          'Платёж принят и проходит проверку. Подписка скоро активируется.',
          level: MessageLevel.info,
        );
      } else if (status.isFailed) {
        _paymentPollTimer?.cancel();
        setState(() => _error = 'Платёж был отменён или возвращён');
      }
    } catch (_) {}
  }

  Future<void> _syncAfterFulfilled(String? subscriptionId) async {
    try {
      LuckySubscription? sub;
      if (subscriptionId != null && subscriptionId.isNotEmpty) {
        sub = await _api.getSubscriptionDetail(subscriptionId);
      } else {
        final list = await _api.getSubscriptions();
        final withUrl = list
            .where(
              (s) => s.subscriptionUrl != null && s.subscriptionUrl!.isNotEmpty,
            )
            .toList();
        if (withUrl.isNotEmpty) {
          sub = withUrl.first;
        }
      }
      final url = sub?.subscriptionUrl;
      if (url == null || url.isEmpty) return;

      final profiles = ref.read(profilesProvider);
      Profile? existing;
      for (final p in profiles) {
        if (p.url.trim() == url.trim()) {
          existing = p;
          break;
        }
      }
      if (existing != null) {
        await ref
            .read(profilesActionProvider.notifier)
            .updateProfile(existing, showLoading: true);
      } else {
        await ref
            .read(profilesActionProvider.notifier)
            .addProfileFromLink(
              url,
              label: sub?.title ?? 'Lucky Internet',
              showProfiles: false,
            );
      }
    } catch (_) {}
  }

  Future<void> _cancelActivePayment() async {
    final active = _activeCheckout;
    if (active == null) return;
    _paymentPollTimer?.cancel();
    setState(() => _submitting = true);
    try {
      await _api.cancelPayment(active.paymentId);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _activeCheckout = null;
      _paymentStatus = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isRenewal = widget.subscriptionId != null;
    return CommonScaffold(
      title: isRenewal ? 'Продление подписки' : 'Тарифы Lucky Internet',
      isLoading: _loadingCatalog || _loadingQuote || _submitting,
      body: _loadingCatalog
          ? const Center(child: CircularProgressIndicator())
          : _activeCheckout != null
          ? _buildPaymentWaitingView(context)
          : _buildStoreView(context),
    );
  }

  Widget _buildPaymentWaitingView(BuildContext context) {
    final cs = context.colorScheme;
    final st = _paymentStatus;
    final payUrl = st?.payUrl ?? _activeCheckout?.payUrl;
    final isPaidWaitingProvision = st?.status == 'paid' && !(st?.isTerminal ?? false);
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        context.contentTopPadding + 16,
        16,
        32 + context.bottomInset,
      ),
      children: [
        _StoreCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: CircularProgressIndicator()),
              const SizedBox(height: 16),
              Text(
                isPaidWaitingProvision
                    ? 'Оплата получена, активируем подписку…'
                    : 'Ожидаем оплату…',
                textAlign: TextAlign.center,
                style: AppTextStyle.title2.of(context, emphasized: true),
              ),
              const SizedBox(height: 8),
              Text(
                'Завершите оплату на открывшейся странице. Как только платёж подтвердится, подписка автоматически обновится в приложении.',
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.error),
                ),
              ],
              const SizedBox(height: 18),
              if (payUrl != null && payUrl.isNotEmpty) ...[
                FilledButton(
                  onPressed: () => unawaited(_launchExternal(payUrl)),
                  child: const Text('Открыть страницу оплаты'),
                ),
                const SizedBox(height: 8),
              ],
              OutlinedButton(
                onPressed: _submitting
                    ? null
                    : () => unawaited(
                        _pollPaymentOnce(_activeCheckout!.paymentId),
                      ),
                child: const Text('Проверить статус сейчас'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _submitting ? null : _cancelActivePayment,
                child: const Text('Отменить платёж'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStoreView(BuildContext context) {
    final cs = context.colorScheme;
    if (_offers.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error ?? 'Список тарифов пока пуст.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => unawaited(_launchExternal(luckyCabinetUrl)),
                child: const Text('Открыть веб-кабинет'),
              ),
            ],
          ),
        ),
      );
    }

    final offer = _selectedOffer;
    final quote = _quote;
    final method = _selectedMethod;

    return ListView(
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
            child: Text(_error!, style: TextStyle(color: cs.onErrorContainer)),
          ),
          const SizedBox(height: 14),
        ],
        generateSection(
          title: '1. Выберите тариф',
          items: [
            for (final o in _offers)
              _buildTariffCard(context, o, o.tariffId == offer?.tariffId),
          ],
        ),
        if (offer != null) ...[
          const SizedBox(height: 16),
          generateSection(
            title: '2. Выберите срок',
            items: [
              _StoreCard(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in offer.periods)
                      _buildPeriodChip(
                        context,
                        p,
                        p.periodId == _selectedPeriod?.periodId,
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (offer.extraDevicesMax > 0) ...[
            const SizedBox(height: 16),
            generateSection(
              title: 'Дополнительные устройства',
              items: [
                _StoreCard(
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Включено: ${offer.includedDevices} · Доп.: $_extraDevices (макс. ${offer.extraDevicesMax})',
                          style: AppTextStyle.subheadline.of(context),
                        ),
                      ),
                      IconButton(
                        onPressed: _extraDevices > 0 && !_loadingQuote
                            ? () {
                                setState(() => _extraDevices--);
                                unawaited(_refreshQuote());
                              }
                            : null,
                        icon: const Text('−', style: TextStyle(fontSize: 20)),
                      ),
                      IconButton(
                        onPressed:
                            _extraDevices < offer.extraDevicesMax &&
                                !_loadingQuote
                            ? () {
                                setState(() => _extraDevices++);
                                unawaited(_refreshQuote());
                              }
                            : null,
                        icon: const GlyphIcon(AppGlyphs.add),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
        const SizedBox(height: 16),
        generateSection(
          title: 'Промокод (необязательно)',
          items: [
            _StoreCard(
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _promoController,
                      decoration: const InputDecoration(
                        labelText: 'Промокод',
                        hintText: 'Если есть',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: _loadingQuote
                        ? null
                        : () {
                            setState(
                              () => _appliedPromo = _promoController.text.trim(),
                            );
                            unawaited(_refreshQuote());
                          },
                    child: const Text('Применить'),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (quote != null) ...[
          const SizedBox(height: 16),
          generateSection(
            title: '3. Способ оплаты',
            items: [
              for (final m in quote.methods)
                ListItem(
                  leading: GlyphIcon(
                    m.selectionKey == method?.selectionKey
                        ? AppGlyphs.checkCircle
                        : AppGlyphs.bolt,
                  ),
                  title: Text(
                    m.title,
                    style: m.isAvailable
                        ? null
                        : TextStyle(color: cs.onSurfaceVariant),
                  ),
                  subtitle: Text(
                    m.unavailableReason ??
                        m.hint ??
                        (m.kind == 'balance'
                            ? 'Мгновенное списание с баланса'
                            : 'Переход на страницу оплаты'),
                  ),
                  onTap: m.isAvailable
                      ? () => setState(() {
                          _selectedMethod = m;
                          _noReceipt = false;
                        })
                      : null,
                ),
            ],
          ),
          if (method != null && method.needsEmail) ...[
            const SizedBox(height: 16),
            generateSection(
              title: 'Чек об оплате',
              items: [
                if (!method.receiptOptional || !_noReceipt)
                  _StoreCard(
                    child: TextField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email для чека',
                        hintText: 'you@example.com',
                      ),
                    ),
                  ),
                if (method.receiptOptional)
                  ListItem.checkbox(
                    title: const Text('Не отправлять чек'),
                    value: _noReceipt,
                    onChanged: (v) => setState(() => _noReceipt = v ?? false),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          generateSection(
            title: 'Итого к оплате',
            items: [
              _StoreCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final line in quote.lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                line.label,
                                style: AppTextStyle.footnote
                                    .of(context)
                                    .copyWith(color: cs.onSurfaceVariant),
                              ),
                            ),
                            Text(
                              line.amount.format(),
                              style: AppTextStyle.footnote.of(context),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Итого',
                          style: AppTextStyle.headline.of(
                            context,
                            emphasized: true,
                          ),
                        ),
                        Text(
                          quote.total.format(),
                          style: AppTextStyle.title2
                              .of(context, emphasized: true)
                              .copyWith(color: cs.primary),
                        ),
                      ],
                    ),
                    if (quote.expirePreview != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Действует до: ${_formatIsoDate(quote.expirePreview!)}',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed:
                          (_submitting || _loadingQuote || method == null)
                          ? null
                          : _startCheckout,
                      child: Text('Оплатить ${quote.total.format()}'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildTariffCard(
    BuildContext context,
    LuckyCatalogOffer o,
    bool selected,
  ) {
    final cs = context.colorScheme;
    final meta = <String>[
      if (o.includedDevices > 0) '${o.includedDevices} устр.',
      if (o.description != null && o.description!.isNotEmpty) o.description!,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            if (_selectedOffer?.tariffId == o.tariffId) return;
            setState(() {
              _selectedOffer = o;
              _selectedPeriod = o.periods.first;
              _extraDevices = 0;
            });
            unawaited(_refreshQuote());
          },
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? cs.primary : cs.outlineVariant,
                width: selected ? 1.8 : 1,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        o.name,
                        style: AppTextStyle.headline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      if (meta.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          meta,
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  'от ${o.periods.first.price.format()}',
                  style: AppTextStyle.subheadline
                      .of(context, emphasized: true)
                      .copyWith(color: cs.primary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPeriodChip(
    BuildContext context,
    LuckyCatalogPeriod p,
    bool selected,
  ) {
    final cs = context.colorScheme;
    final badge = p.promoPercent ?? p.savingsPercent;
    return Material(
      color: selected ? cs.primaryContainer : cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          if (_selectedPeriod?.periodId == p.periodId) return;
          setState(() => _selectedPeriod = p);
          unawaited(_refreshQuote());
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? cs.primary : cs.outlineVariant,
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    p.title,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                  if (badge != null && badge > 0) ...[
                    const SizedBox(width: 6),
                    Text(
                      '-$badge%',
                      style: AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .copyWith(color: cs.primary),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                p.price.format(),
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatIsoDate(String raw) {
    final dt = DateTime.tryParse(raw);
    if (dt == null) return raw;
    final local = dt.toLocal();
    final dd = local.day.toString().padLeft(2, '0');
    final mm = local.month.toString().padLeft(2, '0');
    return '$dd.$mm.${local.year}';
  }
}

class _StoreCard extends StatelessWidget {
  const _StoreCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(padding: const EdgeInsets.all(14), child: child),
    );
  }
}
