import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class LuckyTopupView extends StatefulWidget {
  const LuckyTopupView({super.key, this.userEmail});

  final String? userEmail;

  @override
  State<LuckyTopupView> createState() => _LuckyTopupViewState();
}

class _LuckyTopupViewState extends State<LuckyTopupView> {
  final _api = LuckyApiClient.instance;
  final _amountController = TextEditingController();
  final _emailController = TextEditingController();

  bool _loading = true;
  bool _submitting = false;
  String? _error;
  LuckyTopupOptions? _options;
  LuckyTopupMethod? _selectedMethod;
  LuckyMoney? _selectedFixedAmount;

  String? _pendingPaymentId;
  String? _pendingPayUrl;
  Timer? _paymentPollTimer;

  @override
  void initState() {
    super.initState();
    if (widget.userEmail != null && widget.userEmail!.isNotEmpty) {
      _emailController.text = widget.userEmail!;
    }
    unawaited(_loadOptions());
  }

  @override
  void dispose() {
    _paymentPollTimer?.cancel();
    _amountController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _loadOptions() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final opts = await _api.getTopupOptions();
      if (!mounted) return;
      final firstMethod = opts.methods.isNotEmpty ? opts.methods.first : null;
      final defaultAmount = _initialAmountFor(opts, firstMethod);
      setState(() {
        _options = opts;
        _selectedMethod = firstMethod;
        _selectedFixedAmount =
            (firstMethod?.amounts != null && firstMethod!.amounts!.isNotEmpty)
            ? firstMethod.amounts!.first
            : null;
        if (defaultAmount != null) {
          _amountController.text = _formatUnits(defaultAmount.minor);
        }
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

  LuckyMoney? _initialAmountFor(
    LuckyTopupOptions opts,
    LuckyTopupMethod? method,
  ) {
    if (method?.amounts != null && method!.amounts!.isNotEmpty) {
      return method.amounts!.first;
    }
    if (opts.presets.isNotEmpty) {
      return opts.presets.first;
    }
    return opts.min;
  }

  String _formatUnits(int minor) {
    if (minor % 100 == 0) {
      return (minor ~/ 100).toString();
    }
    return (minor / 100.0).toStringAsFixed(2);
  }

  double? _currentAmountUnits() {
    final fixed = _selectedFixedAmount;
    if (fixed != null) return fixed.minor / 100.0;
    final raw = _amountController.text.trim().replaceAll(',', '.');
    return double.tryParse(raw);
  }

  String _currentAmountParam() {
    final fixed = _selectedFixedAmount;
    if (fixed != null) return _formatUnits(fixed.minor);
    return _amountController.text.trim().replaceAll(',', '.');
  }

  void _selectMethod(LuckyTopupMethod method) {
    final opts = _options;
    setState(() {
      _selectedMethod = method;
      if (method.amounts != null && method.amounts!.isNotEmpty) {
        _selectedFixedAmount = method.amounts!.first;
        _amountController.text = _formatUnits(_selectedFixedAmount!.minor);
      } else {
        _selectedFixedAmount = null;
        if (_amountController.text.trim().isEmpty && opts != null) {
          final def = _initialAmountFor(opts, method);
          if (def != null) {
            _amountController.text = _formatUnits(def.minor);
          }
        }
      }
      _error = null;
    });
  }

  Future<void> _submitTopup() async {
    final method = _selectedMethod;
    final opts = _options;
    if (method == null || opts == null || _submitting) return;
    final units = _currentAmountUnits();
    if (units == null || units <= 0) {
      setState(() => _error = 'Введите корректную сумму пополнения');
      return;
    }
    final minor = (units * 100).round();
    if (minor < opts.min.minor || minor > opts.max.minor) {
      setState(
        () => _error =
            'Сумма должна быть от ${opts.min.format()} до ${opts.max.format()}',
      );
      return;
    }
    if (method.needsEmail && _emailController.text.trim().isEmpty) {
      setState(() => _error = 'Укажите email для чека');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await _api.topupBalance(
        amount: _currentAmountParam(),
        provider: method.provider,
        method: method.method,
        email: method.needsEmail ? _emailController.text.trim() : null,
      );
      if (!mounted) return;
      if (result.type == 'completed' || result.payUrl == null) {
        await _api.refreshSnapshot();
        if (!mounted) return;
        context.showNotifier(
          'Баланс успешно пополнен!',
          level: MessageLevel.success,
        );
        Navigator.of(context).pop(true);
        return;
      }

      setState(() {
        _submitting = false;
        _pendingPaymentId = result.paymentId;
        _pendingPayUrl = result.payUrl;
      });
      await launchUrl(
        Uri.parse(result.payUrl!),
        mode: LaunchMode.externalApplication,
      );
      _startPaymentPolling(result.paymentId);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.toString();
      });
    }
  }

  void _startPaymentPolling(String paymentId) {
    _paymentPollTimer?.cancel();
    _paymentPollTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(_pollPaymentOnce(paymentId)),
    );
  }

  Future<void> _pollPaymentOnce(String paymentId) async {
    try {
      final status = await _api.getPaymentStatus(paymentId);
      if (!mounted) return;
      if (status.isFulfilled) {
        _paymentPollTimer?.cancel();
        await _api.refreshSnapshot();
        if (!mounted) return;
        context.showNotifier(
          'Баланс пополнен!',
          level: MessageLevel.success,
        );
        Navigator.of(context).pop(true);
      } else if (status.isFailed) {
        _paymentPollTimer?.cancel();
        setState(() {
          _pendingPaymentId = null;
          _pendingPayUrl = null;
          _error = 'Платёж отменён или не прошёл. Попробуйте снова.';
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final opts = _options;
    final method = _selectedMethod;

    return CommonScaffold(
      title: 'Пополнить баланс',
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.sync,
          tooltip: 'Обновить',
          onPressed: _loading ? null : () => unawaited(_loadOptions()),
        ),
      ],
      body: _loading
          ? const Center(child: CommonCircleLoading.page())
          : _pendingPaymentId != null
          ? _buildPendingPayment(context)
          : opts == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _error ?? 'Пополнение баланса сейчас недоступно',
                      textAlign: TextAlign.center,
                      style: AppTextStyle.subheadline.of(context),
                    ),
                    const SizedBox(height: 14),
                    FilledButton(
                      onPressed: () => unawaited(_loadOptions()),
                      child: const Text('Повторить'),
                    ),
                  ],
                ),
              ),
            )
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
                  const SizedBox(height: 12),
                ],
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: cs.primary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: cs.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Center(
                          child: GlyphIcon(AppGlyphs.bolt, color: cs.primary),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Текущий баланс',
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: cs.onSurfaceVariant),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              opts.balance.format(),
                              style: AppTextStyle.title3.of(
                                context,
                                emphasized: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (opts.methods.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      'Нет доступных способов пополнения. Попробуйте пополнить в веб-кабинете.',
                      style: AppTextStyle.subheadline.of(context),
                    ),
                  )
                else ...[
                  generateSection(
                    title: 'Сумма пополнения',
                    items: [
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (method?.amounts != null &&
                                method!.amounts!.isNotEmpty)
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final item in method.amounts!)
                                    _AmountChip(
                                      label: item.format(),
                                      selected:
                                          _selectedFixedAmount?.minor ==
                                          item.minor,
                                      onTap: () => setState(() {
                                        _selectedFixedAmount = item;
                                        _amountController.text = _formatUnits(
                                          item.minor,
                                        );
                                      }),
                                    ),
                                ],
                              )
                            else ...[
                              if (opts.presets.isNotEmpty) ...[
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final preset in opts.presets)
                                      _AmountChip(
                                        label: preset.format(),
                                        selected:
                                            _amountController.text.trim() ==
                                            _formatUnits(preset.minor),
                                        onTap: () => setState(() {
                                          _amountController.text = _formatUnits(
                                            preset.minor,
                                          );
                                          _error = null;
                                        }),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                              ],
                              TextField(
                                controller: _amountController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                onChanged: (_) => setState(() {}),
                                decoration: InputDecoration(
                                  labelText: 'Своя сумма (${opts.currency})',
                                  helperText:
                                      'От ${opts.min.format()} до ${opts.max.format()}',
                                ),
                              ),
                            ],
                            if (method?.bonus != null) ...[
                              const SizedBox(height: 10),
                              _buildBonusHint(context, method!.bonus!),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  generateSection(
                    title: 'Способ оплаты',
                    items: [
                      for (final m in opts.methods)
                        _TopupMethodTile(
                          method: m,
                          selected: m.key == method?.key,
                          onTap: () => _selectMethod(m),
                        ),
                    ],
                  ),
                  if (method?.needsEmail == true) ...[
                    const SizedBox(height: 14),
                    TextField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email для чека',
                        hintText: 'you@example.com',
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _submitting ? null : _submitTopup,
                    child: Text(
                      _submitting
                          ? 'Создаём платёж…'
                          : _payButtonLabel(opts.currency),
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  String _payButtonLabel(String currency) {
    final units = _currentAmountUnits();
    if (units == null || units <= 0) return 'Перейти к оплате';
    final minor = (units * 100).round();
    final formatted = LuckyMoney(minor: minor, currency: currency).format();
    return 'Пополнить на $formatted';
  }

  Widget _buildBonusHint(BuildContext context, LuckyTopupMethodBonus bonus) {
    final cs = context.colorScheme;
    final parts = <String>['Бонус +${bonus.percent}% к сумме пополнения'];
    if (bonus.min != null) {
      parts.add('от ${bonus.min!.format()}');
    }
    return Row(
      children: [
        const GlyphIcon(
          AppGlyphs.sparkle,
          size: 16,
          color: Color(0xFF34D399),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            parts.join(' · '),
            style: AppTextStyle.caption1
                .of(context, emphasized: true)
                .copyWith(color: const Color(0xFF34D399)),
          ),
        ),
      ],
    );
  }

  Widget _buildPendingPayment(BuildContext context) {
    final cs = context.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: cs.primary.withValues(alpha: 0.4)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: CommonCircleLoading(size: 32)),
              const SizedBox(height: 16),
              Text(
                'Ожидаем подтверждение оплаты…',
                textAlign: TextAlign.center,
                style: AppTextStyle.headline.of(context, emphasized: true),
              ),
              const SizedBox(height: 6),
              Text(
                'Завершите оплату в браузере. Баланс обновится автоматически.',
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              if (_pendingPayUrl != null)
                FilledButton(
                  onPressed: () => unawaited(
                    launchUrl(
                      Uri.parse(_pendingPayUrl!),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                  child: const Text('Открыть страницу оплаты'),
                ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () {
                  _paymentPollTimer?.cancel();
                  setState(() {
                    _pendingPaymentId = null;
                    _pendingPayUrl = null;
                  });
                },
                child: const Text('Отмена'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AmountChip extends StatelessWidget {
  const _AmountChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? cs.primary.withValues(alpha: 0.20)
              : cs.onSurface.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? cs.primary
                : cs.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
        child: Text(
          label,
          style: AppTextStyle.subheadline
              .of(context, emphasized: selected)
              .copyWith(color: selected ? cs.primary : cs.onSurface),
        ),
      ),
    );
  }
}

class _TopupMethodTile extends StatelessWidget {
  const _TopupMethodTile({
    required this.method,
    required this.selected,
    required this.onTap,
  });

  final LuckyTopupMethod method;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: selected
              ? cs.primaryContainer.withValues(alpha: 0.30)
              : cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? cs.primary
                : cs.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? cs.primary : Colors.transparent,
                border: Border.all(
                  color: selected ? cs.primary : cs.outlineVariant,
                  width: 2,
                ),
              ),
              child: selected
                  ? Center(
                      child: GlyphIcon(
                        AppGlyphs.check,
                        size: 13,
                        color: cs.onPrimary,
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          method.title,
                          style: AppTextStyle.subheadline.of(
                            context,
                            emphasized: true,
                          ),
                        ),
                      ),
                      if (method.bonus != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(
                              0xFF18B86A,
                            ).withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '+${method.bonus!.percent}%',
                            style: AppTextStyle.caption2
                                .of(context, emphasized: true)
                                .copyWith(color: const Color(0xFF34D399)),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (method.hint != null && method.hint!.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      method.hint!,
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
