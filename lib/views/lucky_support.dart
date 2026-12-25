import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/services/lucky_diagnostics.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class LuckySupportView extends ConsumerStatefulWidget {
  const LuckySupportView({
    super.key,
    this.initialCompose = false,
    this.attachDiagnosticsByDefault = false,
  });

  final bool initialCompose;
  final bool attachDiagnosticsByDefault;

  @override
  ConsumerState<LuckySupportView> createState() => _LuckySupportViewState();
}

class _LuckySupportViewState extends ConsumerState<LuckySupportView> {
  final _api = LuckyApiClient.instance;
  final _subjectController = TextEditingController();
  final _bodyController = TextEditingController();

  bool _loading = true;
  bool _sending = false;
  bool _composing = false;
  bool _attachDiagnostics = true;
  String? _error;
  List<LuckySupportTicket> _tickets = const [];

  @override
  void initState() {
    super.initState();
    _composing = widget.initialCompose;
    _attachDiagnostics = widget.attachDiagnosticsByDefault || true;
    unawaited(_loadTickets());
  }

  @override
  void dispose() {
    _subjectController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  Future<void> _loadTickets({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final list = await _api.getSupportTickets();
      if (!mounted) return;
      setState(() {
        _tickets = list;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _openWebHelp() async {
    await launchUrl(
      Uri.parse(luckyHelpUrl),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _submitTicket() async {
    final text = _bodyController.text.trim();
    if (text.isEmpty) {
      context.showNotifier(
        'Опишите ваш вопрос или проблему',
        level: MessageLevel.warning,
      );
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final fullBody = _attachDiagnostics
          ? '$text\n\n${buildLuckyDiagnostics(ref)}'
          : text;
      final sub = _api.snapshotNotifier.value?.primarySubscription;
      final subId = sub != null ? int.tryParse(sub.id) : null;
      final ticketId = await _api.createSupportTicket(
        subject: _subjectController.text.trim(),
        body: fullBody,
        subscriptionId: subId,
      );
      if (!mounted) return;
      _subjectController.clear();
      _bodyController.clear();
      setState(() {
        _sending = false;
        _composing = false;
      });
      await BaseNavigator.push<void>(
        context,
        LuckySupportThreadView(ticketId: ticketId),
      );
      if (mounted) {
        unawaited(_loadTickets(silent: true));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _openThread(LuckySupportTicket ticket) async {
    await BaseNavigator.push<void>(
      context,
      LuckySupportThreadView(ticketId: ticket.id),
    );
    if (mounted) {
      unawaited(_loadTickets(silent: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final openTickets = _tickets.where((t) => t.isOpen).toList();
    final closedTickets = _tickets.where((t) => !t.isOpen).toList();

    return CommonScaffold(
      title: 'Поддержка',
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.sync,
          tooltip: 'Обновить обращения',
          onPressed: _loading ? null : () => unawaited(_loadTickets()),
        ),
        IconButtonData(
          glyph: AppGlyphs.openExternal,
          tooltip: 'Открыть на сайте (lucky-internet.com/cabinet/help)',
          onPressed: () => unawaited(_openWebHelp()),
        ),
      ],
      body: _loading
          ? const Center(child: CommonCircleLoading.page())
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
                if (_composing)
                  _buildComposerCard(context)
                else
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: () => setState(() => _composing = true),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GlyphIcon(AppGlyphs.add, size: 18),
                              SizedBox(width: 6),
                              Text('Новое обращение'),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () => unawaited(_openWebHelp()),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            GlyphIcon(AppGlyphs.globe, size: 17),
                            SizedBox(width: 6),
                            Text('На сайте'),
                          ],
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 16),
                if (_tickets.isEmpty && !_composing)
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            GlyphIcon(AppGlyphs.support, color: cs.primary),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Обращений пока нет',
                                style: AppTextStyle.headline.of(
                                  context,
                                  emphasized: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Напишите сюда прямо из приложения — сначала мгновенно поможет ИИ-ассистент, а при необходимости подключится оператор. Вся история синхронизирована с lucky-internet.com/cabinet/help.',
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                if (openTickets.isNotEmpty) ...[
                  generateSection(
                    title: 'Открытые обращения (${openTickets.length})',
                    items: [
                      for (final t in openTickets)
                        _TicketListTile(
                          ticket: t,
                          onTap: () => unawaited(_openThread(t)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
                if (closedTickets.isNotEmpty)
                  generateSection(
                    title: 'Закрытые обращения (${closedTickets.length})',
                    items: [
                      for (final t in closedTickets)
                        _TicketListTile(
                          ticket: t,
                          onTap: () => unawaited(_openThread(t)),
                        ),
                    ],
                  ),
              ],
            ),
    );
  }

  Widget _buildComposerCard(BuildContext context) {
    final cs = context.colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.primary.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              GlyphIcon(AppGlyphs.support, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Новое обращение',
                  style: AppTextStyle.headline.of(context, emphasized: true),
                ),
              ),
              IconButton(
                tooltip: 'Свернуть',
                icon: const GlyphIcon(AppGlyphs.close, size: 18),
                onPressed: _sending
                    ? null
                    : () => setState(() => _composing = false),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _subjectController,
            enabled: !_sending,
            decoration: const InputDecoration(
              labelText: 'Тема (необязательно)',
              hintText: 'Например: Не открывается сайт или вопрос по оплате',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _bodyController,
            enabled: !_sending,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: 'Сообщение',
              hintText: 'Подробно опишите проблему…',
            ),
          ),
          const SizedBox(height: 10),
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: _sending
                ? null
                : () => setState(
                    () => _attachDiagnostics = !_attachDiagnostics,
                  ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Checkbox(
                    value: _attachDiagnostics,
                    onChanged: _sending
                        ? null
                        : (v) => setState(
                            () => _attachDiagnostics = v ?? false,
                          ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Прикрепить диагностику (версия, ОС, режим VPN)',
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: _sending ? null : _submitTicket,
                  child: Text(_sending ? 'Отправка…' : 'Отправить'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _sending
                    ? null
                    : () => setState(() => _composing = false),
                child: const Text('Отмена'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TicketListTile extends StatelessWidget {
  const _TicketListTile({required this.ticket, required this.onTap});

  final LuckySupportTicket ticket;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final hasUnread = ticket.unread > 0;
    final waiting = ticket.isOpen && ticket.lastAuthor == 'client';
    final badgeText = hasUnread
        ? 'Ответ (${ticket.unread})'
        : ticket.isClosed
        ? 'Закрыто'
        : waiting
        ? 'Ожидает'
        : 'Ответили';
    final badgeBg = hasUnread
        ? const Color(0xFF18B86A).withValues(alpha: 0.22)
        : ticket.isClosed
        ? cs.onSurface.withValues(alpha: 0.08)
        : waiting
        ? const Color(0xFFF59E0B).withValues(alpha: 0.18)
        : const Color(0xFF18B86A).withValues(alpha: 0.16);
    final badgeFg = hasUnread
        ? const Color(0xFF34D399)
        : ticket.isClosed
        ? cs.onSurfaceVariant
        : waiting
        ? const Color(0xFFFBBF24)
        : const Color(0xFF34D399);

    final authorPrefix = switch (ticket.previewAuthor) {
      'client' => 'Вы: ',
      'ai' => 'ИИ: ',
      'support' => 'Поддержка: ',
      _ => '',
    };
    final preview = ticket.previewText?.trim().isNotEmpty == true
        ? '$authorPrefix${ticket.previewText!.trim()}'
        : ticket.previewFile != null
        ? '$authorPrefix[вложение: ${ticket.previewFile}]'
        : 'Нажмите, чтобы открыть переписку';
    final dateText = _formatSupportTime(
      ticket.previewAt ?? ticket.updatedAt ?? ticket.createdAt,
    );

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: hasUnread
                ? const Color(0xFF18B86A).withValues(alpha: 0.5)
                : cs.outlineVariant.withValues(alpha: 0.3),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '#${ticket.id} · ${ticket.displayTitle}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    badgeText,
                    style: AppTextStyle.caption2
                        .of(context, emphasized: true)
                        .copyWith(color: badgeFg),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
                if (dateText != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    dateText,
                    style: AppTextStyle.caption2
                        .of(context)
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class LuckySupportThreadView extends ConsumerStatefulWidget {
  const LuckySupportThreadView({super.key, required this.ticketId});

  final int ticketId;

  @override
  ConsumerState<LuckySupportThreadView> createState() =>
      _LuckySupportThreadViewState();
}

class _LuckySupportThreadViewState
    extends ConsumerState<LuckySupportThreadView> {
  final _api = LuckyApiClient.instance;
  final _replyController = TextEditingController();
  final _scrollController = ScrollController();

  LuckySupportThread? _thread;
  bool _loading = true;
  bool _sending = false;
  bool _callingOperator = false;
  String? _error;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_loadThread());
    ref.listenManual(appVisibleProvider, (prev, next) {
      if (next && prev == false && mounted) {
        unawaited(_loadThread(silent: true));
      }
    });
    _pollTimer = Timer.periodic(
      const Duration(seconds: 6),
      (_) {
        if (!mounted || !ref.read(appVisibleProvider)) return;
        unawaited(_loadThread(silent: true));
      },
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _replyController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadThread({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final prevCount = _thread?.messages.length ?? 0;
      final thread = await _api.getSupportTicket(widget.ticketId);
      if (!mounted) return;
      setState(() {
        _thread = thread;
        _loading = false;
        _error = null;
      });
      if (thread.messages.length > prevCount) {
        _scrollToBottom();
      }
    } catch (e) {
      if (!mounted || silent) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _sendReply() async {
    final text = _replyController.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final thread = await _api.replySupportTicket(
        widget.ticketId,
        body: text,
      );
      if (!mounted) return;
      _replyController.clear();
      setState(() {
        _thread = thread;
        _sending = false;
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _askOperator() async {
    if (_callingOperator) return;
    setState(() => _callingOperator = true);
    try {
      final thread = await _api.askSupportOperator(widget.ticketId);
      if (!mounted) return;
      setState(() {
        _thread = thread;
        _callingOperator = false;
      });
      context.showNotifier(
        'Переключили на оператора — скоро ответим',
        level: MessageLevel.info,
      );
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() => _callingOperator = false);
      context.showNotifier(e.toString(), level: MessageLevel.error);
    }
  }

  Future<void> _closeTicket() async {
    final confirm = await dialogs.showMessage(
      title: 'Закрыть обращение #${widget.ticketId}?',
      message: const TextSpan(
        text: 'Если вопрос решён, закройте обращение. При необходимости вы всегда сможете открыть новое.',
      ),
      confirmText: 'Закрыть',
      cancelText: 'Отмена',
    );
    if (confirm != true || !mounted) return;
    try {
      await _api.closeSupportTicket(widget.ticketId);
      if (!mounted) return;
      context.showNotifier('Обращение закрыто', level: MessageLevel.info);
      await _loadThread();
    } catch (e) {
      if (!mounted) return;
      context.showNotifier(e.toString(), level: MessageLevel.error);
    }
  }

  Future<void> _openWebHelp() async {
    await launchUrl(
      Uri.parse(luckyHelpUrl),
      mode: LaunchMode.externalApplication,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final thread = _thread;
    final isOpen = thread?.ticket.isOpen ?? true;

    return CommonScaffold(
      title: thread != null
          ? '#${thread.ticket.id} · ${thread.ticket.displayTitle}'
          : 'Обращение #${widget.ticketId}',
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.sync,
          tooltip: 'Обновить',
          onPressed: _loading ? null : () => unawaited(_loadThread()),
        ),
        IconButtonData(
          glyph: AppGlyphs.openExternal,
          tooltip: 'Открыть на сайте (можно прикрепить файлы)',
          onPressed: () => unawaited(_openWebHelp()),
        ),
        if (thread != null && isOpen)
          IconButtonData(
            glyph: AppGlyphs.check,
            tooltip: 'Закрыть обращение',
            onPressed: () => unawaited(_closeTicket()),
          ),
      ],
      body: _loading && thread == null
          ? const Center(child: CommonCircleLoading.page())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      context.contentTopPadding + 8,
                      16,
                      0,
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: cs.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _error!,
                        style: TextStyle(color: cs.onErrorContainer),
                      ),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    controller: _scrollController,
                    padding: EdgeInsets.fromLTRB(
                      16,
                      (_error == null ? context.contentTopPadding : 0) + 12,
                      16,
                      12,
                    ),
                    itemCount: thread?.messages.length ?? 0,
                    itemBuilder: (context, index) {
                      final msg = thread!.messages[index];
                      return _MessageBubble(
                        message: msg,
                        onOpenWeb: () => unawaited(_openWebHelp()),
                      );
                    },
                  ),
                ),
                if (thread != null && isOpen && thread.aiActive)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: cs.outlineVariant.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          GlyphIcon(
                            AppGlyphs.sparkle,
                            size: 16,
                            color: cs.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Сейчас отвечает ИИ-помощник',
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: cs.onSurfaceVariant),
                            ),
                          ),
                          TextButton(
                            onPressed: _callingOperator ? null : _askOperator,
                            child: Text(
                              _callingOperator
                                  ? 'Зовём…'
                                  : 'Позвать оператора',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (isOpen)
                  Container(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      8,
                      12,
                      10 + context.bottomInset,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      border: Border(
                        top: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.3),
                        ),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _replyController,
                            enabled: !_sending,
                            minLines: 1,
                            maxLines: 4,
                            decoration: const InputDecoration(
                              hintText: 'Написать сообщение…',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _sending ? null : _sendReply,
                          child: _sending
                              ? const CommonCircleLoading(size: 18)
                              : const GlyphIcon(AppGlyphs.send, size: 18),
                        ),
                      ],
                    ),
                  )
                else
                  Container(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      12,
                      16,
                      14 + context.bottomInset,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      border: Border(
                        top: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.3),
                        ),
                      ),
                    ),
                    child: Text(
                      'Обращение закрыто. Если нужен новый вопрос — создайте новое обращение.',
                      textAlign: TextAlign.center,
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.onOpenWeb,
  });

  final LuckySupportMessage message;
  final VoidCallback onOpenWeb;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final time = _formatSupportTime(message.createdAt);

    if (message.isSystem) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: cs.onSurface.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              message.body,
              textAlign: TextAlign.center,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ),
      );
    }

    final isMine = message.isClient;
    final senderLabel = message.isClient
        ? 'Вы'
        : message.isAi
        ? 'ИИ-помощник'
        : 'Поддержка';
    final bg = isMine
        ? cs.primaryContainer.withValues(alpha: 0.45)
        : cs.surfaceContainerHigh;
    final borderColor = isMine
        ? cs.primary.withValues(alpha: 0.45)
        : message.isAi
        ? const Color(0xFF22D3EE).withValues(alpha: 0.35)
        : cs.outlineVariant.withValues(alpha: 0.35);

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (message.isAi) ...[
                    const GlyphIcon(
                      AppGlyphs.sparkle,
                      size: 14,
                      color: Color(0xFF22D3EE),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    senderLabel,
                    style: AppTextStyle.caption2
                        .of(context, emphasized: true)
                        .copyWith(
                          color: isMine
                              ? cs.primary
                              : message.isAi
                              ? const Color(0xFF22D3EE)
                              : const Color(0xFF34D399),
                        ),
                  ),
                  if (time != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      time,
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
              if (message.body.trim().isNotEmpty) ...[
                const SizedBox(height: 5),
                SelectableText(
                  message.body.trim(),
                  style: AppTextStyle.subheadline.of(context),
                ),
              ],
              if (message.attachments.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final att in message.attachments)
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: onOpenWeb,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: cs.onSurface.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            att.removed ? 'Файл удалён' : '📎 ${att.name}',
                            style: AppTextStyle.caption1.of(context),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String? _formatSupportTime(String? iso) {
  if (iso == null || iso.trim().isEmpty) return null;
  final dt = DateTime.tryParse(iso.trim())?.toLocal();
  if (dt == null) return null;
  final now = DateTime.now();
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
    return '$hh:$mm';
  }
  final dd = dt.day.toString().padLeft(2, '0');
  final mo = dt.month.toString().padLeft(2, '0');
  return '$dd.$mo $hh:$mm';
}
