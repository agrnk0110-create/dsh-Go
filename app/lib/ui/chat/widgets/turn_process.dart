// The whole-turn fold (DSH Web's foldCompletedTurns, dsh-TUI's settled groups)
// for the native chat list.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../chat_rows.dart';
import '../turn_summary.dart';
import 'stream_row.dart';
import 'tool_images.dart';

/// 一轮结束后收起的过程:一行安静的摘要,点开在下面按原样列出思考、
/// 工具调用和中间消息,左边一道细线表示"属于这一轮"([StreamThread])。
///
/// ```
/// ✓ 已完成 · 7 次工具调用 · 1 条消息  ⌄
/// │ ⚛ 思考 · 先看 pubspec…
/// │ ▣ 读取 · lib/main.dart
/// ```
///
/// 用时不写在这里:回答下面的回合脚注已经有了。
///
/// 打开会话时已有的行在列表里是"往上长"的(见 ChatList 的两段 sliver),
/// 直接展开会把摘要行顶上去。这里自己驱动展开动画,每一帧在布局之前把
/// 滚动位置补回长出来的高度:摘要行不动,内容向下展开。上面的内容不够
/// 一屏时滚到顶就停(不留空白),摘要行只上移到顶上内容允许的位置。
class TurnProcess extends StatefulWidget {
  const TurnProcess({
    super.key,
    required this.row,
    required this.buildRow,
    required this.gapBefore,
    this.settle = false,
    this.onOpenChanged,
    this.collapse,
    this.headKey,
  });

  final TurnProcessRow row;

  /// 这一轮刚在眼前结束:先按展开的样子出现,再收成摘要。
  final bool settle;

  /// 展开 / 收起后告诉列表:它靠这个决定输入区上方那颗「收起」胶囊的显隐。
  final ValueChanged<bool>? onOpenChanged;

  /// 底部「收起」胶囊发来的收起信号(变化即收;只对运行中的这条有效)。
  final Listenable? collapse;

  /// 列表量摘要条位置用(滚出屏顶后才浮出「收起」胶囊)。
  final Key? headKey;

  /// 展开后每一行怎么画(就是列表自己的行)。
  final Widget Function(ChatRow row) buildRow;

  /// 行与行之间的间距(列表的规则)。
  final double Function(ChatRow row, ChatRow? previous) gapBefore;

  @override
  State<TurnProcess> createState() => _TurnProcessState();
}

/// 摘要:完成的一轮是 `已完成 · 12 次工具调用 · 2 条消息`(只有几段思考时
/// `已完成 · 3 段思考`);还在跑的一轮是 `展开之前 8 步` / `收起之前 8 步`。
String turnProcessLabel(TurnProcessRow row, {bool open = false}) {
  if (row.live) {
    final steps = row.rows.length;
    return open ? appL10n.chatTurnCollapseEarlier(steps) : appL10n.chatTurnExpandEarlier(steps);
  }
  late final thoughts = row.rows.whereType<AssistantRow>().where((r) => r.item.reasoning.trim().isNotEmpty).length;
  return [
    _turnProcessEnd(row.trace),
    if (row.toolCalls > 0) appL10n.chatTurnToolCalls(row.toolCalls),
    if (row.messages > 0) appL10n.chatTurnMessages(row.messages),
    if (row.toolCalls == 0 && row.messages == 0 && thoughts > 0) appL10n.chatTurnThoughts(thoughts),
  ].join(' · ');
}

/// 摘要的前缀跟着这一轮怎么结束:被停下的是「已停止」,不是「已完成」。
String _turnProcessEnd(TurnTrace trace) => switch (trace.endReason?.kind) {
  'aborted' => appL10n.commonStopped,
  'interrupted' => appL10n.chatInterrupted,
  'error' => appL10n.chatTurnError,
  'blocked' => appL10n.chatTurnBlocked,
  'max-tokens' => appL10n.chatOutputLimitReached,
  _ => appL10n.commonCompleted,
};

/// 折叠条前面的图标跟着这一轮怎么结束:被停下的不是打勾。
IconData _turnProcessIcon(TurnTrace trace) => switch (trace.endReason?.kind) {
  'aborted' => AppIcons.stopped,
  'blocked' => AppIcons.blocked,
  'error' => AppIcons.error,
  'interrupted' => AppIcons.restart,
  'max-tokens' => AppIcons.outputLimit,
  _ => AppIcons.completed,
};

/// 运行中折叠条上的小字:`思考 4 · 运行 3 · 编辑 1`(只列出现过的种类)。
String turnProcessStepBreakdown(TurnProcessRow row) {
  var thoughts = 0;
  final kinds = <ToolKind, int>{};
  for (final r in row.rows) {
    switch (r) {
      case AssistantRow():
        thoughts++;
      case ToolCallRow(:final item):
        kinds.update(toolKindOf(item), (n) => n + 1, ifAbsent: () => 1);
      case ToolGroupRow(:final tools):
        for (final t in tools) {
          kinds.update(toolKindOf(t), (n) => n + 1, ifAbsent: () => 1);
        }
      default:
        break;
    }
  }
  String kindLabel(ToolKind kind) => switch (kind) {
    ToolKind.command => appL10n.botsGlyphRun,
    ToolKind.edit => appL10n.commonEdit,
    ToolKind.read => appL10n.botsGlyphRead,
    ToolKind.search => appL10n.botsGlyphSearch,
    ToolKind.web => appL10n.botsGlyphOpenWeb,
    ToolKind.agent => appL10n.botsGlyphSubagent,
    ToolKind.todo => appL10n.botsGlyphTodo,
    ToolKind.other => appL10n.chatTimelineToolCalls,
  };
  const order = [
    ToolKind.command,
    ToolKind.edit,
    ToolKind.read,
    ToolKind.search,
    ToolKind.web,
    ToolKind.agent,
    ToolKind.todo,
    ToolKind.other,
  ];
  return [
    if (thoughts > 0) '${appL10n.activityThinking} $thoughts',
    for (final kind in order)
      if ((kinds[kind] ?? 0) > 0) '${kindLabel(kind)} ${kinds[kind]}',
  ].join(' · ');
}

Iterable<ToolChatItem> _toolsInRows(List<ChatRow> rows) sync* {
  for (final row in rows) {
    switch (row) {
      case ToolCallRow(:final item):
        yield item;
      case ToolGroupRow(:final tools):
        yield* tools;
      default:
        break;
    }
  }
}

class _TurnProcessState extends State<TurnProcess> with SingleTickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(vsync: this, duration: AppMotion.collapse)
    ..addListener(_holdHeader)
    ..addStatusListener((status) {
      // 收完了:把内容从树上拿掉。
      if (status == AnimationStatus.dismissed && mounted) setState(() {});
    });
  late final CurvedAnimation _factor = CurvedAnimation(parent: _reveal, curve: AppMotion.collapseCurve);
  late final Animation<double> _summaryFactor = ReverseAnimation(_factor);

  // 展开时先让出空间再淡入,收起时先淡出再收高度(同 ExpandReveal)。
  late final CurvedAnimation _fade = CurvedAnimation(
    parent: _reveal,
    curve: const Interval(0.3, 1, curve: Curves.easeOut),
  );
  final _body = GlobalKey();

  /// 已经补进滚动位置的高度(内容在动画途中还可能变高,按高度记账)。
  double _held = 0;

  /// Automatic completion follows ChatList's content boundary, without the
  /// title compensation used when the person manually expands the process.
  late bool _settling = widget.settle;

  bool get _open => _reveal.status == AnimationStatus.forward || _reveal.status == AnimationStatus.completed;

  @override
  void initState() {
    super.initState();
    widget.collapse?.addListener(_collapseRequest);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reveal.duration = AppMotion.of(context, _settling ? AppMotion.standard : AppMotion.collapse);
    if (!_settling || !_reveal.isDismissed) return;
    if (_reveal.duration == Duration.zero) {
      _settling = false;
      return;
    }
    // Match the reply action row's reveal: the old process shrinks while
    // its summary and the actions grow by the same progress. Start in this
    // frame, too; a post-frame start would leave the actions one frame ahead.
    _factor.reverseCurve = AppMotion.std.flipped;
    _reveal.value = 1;
    _reveal.reverse().whenCompleteOrCancel(() {
      if (!mounted) return;
      _settling = false;
      _factor.reverseCurve = null;
      _reveal.duration = AppMotion.of(context, AppMotion.collapse);
    });
  }

  @override
  void didUpdateWidget(TurnProcess oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.collapse != widget.collapse) {
      oldWidget.collapse?.removeListener(_collapseRequest);
      widget.collapse?.addListener(_collapseRequest);
    }
    // 运行中被手动展开的过程:轮一结束仍按旧契约收回摘要(展开的细节/
    // 工具详情随之关掉)。运行中本来就折着的没有可收的,保持不动。
    if (oldWidget.row.live && !widget.row.live && _reveal.value > 0) {
      _held = 0;
      _reveal.value = 0;
      oldWidget.onOpenChanged?.call(false);
    }
  }

  @override
  void dispose() {
    widget.collapse?.removeListener(_collapseRequest);
    _fade.dispose();
    _factor.dispose();
    _reveal.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_open) {
      _reveal.reverse();
    } else {
      _reveal.forward();
    }
    setState(() {});
    widget.onOpenChanged?.call(_open);
  }

  /// 输入区上方胶囊上的「收起」:和点顶上那条「收起之前 N 步」一样。
  void _collapseRequest() {
    if (!_open) return;
    _reveal.reverse();
    setState(() {});
    widget.onOpenChanged?.call(false);
  }

  /// 动画的每一帧(布局之前):在往上长的那段里,把长出来的高度从滚动
  /// 位置里扣掉。内容高度要等第一次布局后才知道,那之前先记着,帧后再补。
  void _holdHeader() {
    if (!mounted || _settling) return;
    final box = _body.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      if (_factor.value > 0) {
        SchedulerBinding.instance.addPostFrameCallback((_) => _holdHeader());
      }
      return;
    }
    final shown = _factor.value * box.size.height;
    final delta = shown - _held;
    if (delta.abs() < 0.01) return;
    _held = shown;
    final sliver = context.findAncestorRenderObjectOfType<RenderSliver>();
    if (sliver == null || sliver.constraints.growthDirection != GrowthDirection.reverse) {
      return;
    }
    final position = Scrollable.maybeOf(context)?.position;
    if (position == null || !position.hasPixels) return;
    position.jumpTo(position.pixels - delta);
  }

  /// 运行中的折叠条:框起来的「⌄ 展开之前 8 步 · 思考 4 · 运行 3 · 编辑 1」。
  /// 点整条展开之前各步;展开后同一位置换成「⌃ 收起之前 8 步」。
  Widget _liveHeader(BuildContext context, bool open, List<ToolImageRef> stripImages) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final title = turnProcessLabel(widget.row, open: open);
    final breakdown = turnProcessStepBreakdown(widget.row);
    return StreamRowFrame(
      key: widget.headKey,
      onTap: _toggle,
      child: Semantics(
        button: true,
        expanded: open,
        label: breakdown.isEmpty ? title : '$title · $breakdown',
        excludeSemantics: true,
        onTap: _toggle,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.06),
            border: Border.all(color: accent.withValues(alpha: 0.25)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                ExcludeSemantics(child: StreamChevron(open: open)),
                const SizedBox(width: 4),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(color: accent, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (breakdown.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            breakdown,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (stripImages.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  ToolImageStrip(images: stripImages),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 展开之前各步之后、当前还没收的那一步之前:「──── 以下为当前 ────」。
  Widget _nowDivider(BuildContext context) {
    final line = Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.7);
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Row(
        children: [
          Expanded(child: Divider(height: 1, thickness: 1, color: line)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              appL10n.chatTurnNowDivider,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary),
            ),
          ),
          Expanded(child: Divider(height: 1, thickness: 1, color: line)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = turnProcessLabel(widget.row, open: _open);
    final rows = widget.row.rows;
    final open = _open;
    final stripImages = open ? const <ToolImageRef>[] : collectToolImageRefs(_toolsInRows(rows));

    final header = widget.row.live
        ? _liveHeader(context, open, stripImages)
        : StreamRowFrame(
      onTap: _toggle,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              expanded: open,
              label: label,
              excludeSemantics: true,
              onTap: _toggle,
              child: Row(
                children: [
                  StreamLead(
                    child: Icon(
                      widget.row.live ? AppIcons.running : _turnProcessIcon(widget.row.trace),
                      size: 18,
                      color: DshColors.of(context).textTertiary,
                    ),
                  ),
                  const SizedBox(width: StreamRow.gap),
                  Expanded(
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: StreamRow.label(context)),
                  ),
                ],
              ),
            ),
          ),
          if (stripImages.isNotEmpty) ...[
            const SizedBox(width: 8),
            ToolImageStrip(images: stripImages),
          ],
          const SizedBox(width: 4),
          ExcludeSemantics(child: StreamChevron(open: open)),
        ],
      ),
    );

    Widget body() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < rows.length; i++)
          Padding(
            key: ValueKey(rows[i].key),
            padding: EdgeInsets.only(top: i == 0 ? 0 : widget.gapBefore(rows[i], rows[i - 1])),
            child: widget.buildRow(rows[i]),
          ),
        if (widget.row.live) _nowDivider(context),
      ],
    );
    if (_settling) {
      // Keep the running rows' width and spacing until they disappear. Adding
      // the expanded thread's indent/padding would change their height at t=0.
      // The emerging summary becomes interactive when this brief handoff ends.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizeTransition(
            sizeFactor: _summaryFactor,
            alignment: AlignmentDirectional.topCenter,
            child: FadeTransition(
              opacity: _summaryFactor,
              child: IgnorePointer(child: header),
            ),
          ),
          SizeTransition(
            sizeFactor: _factor,
            alignment: AlignmentDirectional.topCenter,
            child: FadeTransition(
              opacity: _fade,
              child: KeyedSubtree(key: _body, child: body()),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header,
        if (_reveal.status != AnimationStatus.dismissed)
          SizeTransition(
            sizeFactor: _factor,
            alignment: AlignmentDirectional.topCenter,
            child: FadeTransition(
              opacity: _fade,
              child: Padding(
                key: _body,
                padding: const EdgeInsets.only(top: 4, bottom: 4),
                child: StreamThread(child: body()),
              ),
            ),
          ),
      ],
    );
  }
}
