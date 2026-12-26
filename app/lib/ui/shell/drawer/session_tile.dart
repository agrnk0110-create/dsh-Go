// The drawer's conversation row and section label.

import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/session_attention_state.dart';
import '../../common/pressable.dart';
import '../../common/status_dot.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../sessions_drawer.dart' show sessionSelectionColor;
import 'session_scrub.dart';

/// One conversation row: 44 high, the highlight on the 30 line, the title on
/// the 40 line (plus [indent] inside a folder). At the end, one marker at
/// most: what it waits for (待确认 / 待回答), a breathing dot while it works,
/// or a quiet dot when it moved on since it was last seen. In multi-select a
/// check slides in before the title.
///
/// In 全部对话 a faint [workspace] name follows the title, before that marker.
class SessionTile extends StatelessWidget {
  const SessionTile({
    super.key,
    required this.title,
    this.workspace,
    required this.running,
    required this.current,
    required this.onTap,
    required this.onLongPress,
    this.pending,
    this.unread = false,
    this.pinned = false,
    this.indent = 0,
    this.selecting = false,
    this.selected = false,
    this.badge,
    this.tier = ScrubTier.rest,
    this.deferLongPress = false,
  });

  final String title;

  /// The conversation's workspace name in 全部对话; null under a workspace.
  final String? workspace;
  final bool running;

  /// The open conversation (soft fill; ignored while selecting).
  final bool current;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final PendingKind? pending;
  final bool unread;

  /// Shown as a small pin (inside folders; elsewhere 置顶 says it).
  final bool pinned;

  /// Content inset from the 40 line (folder members: [folderIndent]).
  final double indent;
  final bool selecting;
  final bool selected;

  /// Optional plugin badge slot rendered beside the title (`drawer.sessionBadge`).
  final Widget? badge;

  /// The drawer's focus tier while choosing a conversation by pushing up/down.
  final ScrubTier tier;

  /// The list owns the long press gesture and opens the menu on release, so
  /// [onLongPress] only serves assistive technology here.
  final bool deferLongPress;

  static const height = 44.0;

  /// A folder's glyph (20) plus its gap (10): members' titles line up with
  /// the folder's name.
  static const folderIndent = 30.0;

  /// Width of the check slot while selecting (a 20 circle and a 10 gap).
  static const checkSlot = 30.0;

  /// Size of the quiet markers at the end of the row.
  static const dot = 7.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final shape = Squircle.border(AppShape.md);
    final highlighted = selecting ? selected : current;
    final focus = !selecting && tier == ScrubTier.focus;
    final near = !selecting && tier == ScrubTier.near;
    // The focus is a white card on the light drawer; dark mode lifts it with a
    // surface tone instead of a literal white. `current` only stays lit while
    // it is also the focus, so scrubbing never leaves two highlighted rows.
    final cardFill = scheme.brightness == Brightness.dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLowest;
    final filled = selecting ? selected : focus;
    final workspace = this.workspace;
    final Widget? marker = switch ((pending, running, unread)) {
      (final PendingKind kind, _, _) => Text(
        kind.label,
        key: const ValueKey('pending'),
        style: theme.textTheme.labelMedium?.copyWith(color: colors.warning, fontWeight: FontWeight.w500),
      ),
      (_, true, _) => const StatusDot(key: ValueKey('running'), tone: StatusTone.busy, size: dot),
      (_, _, true) => _UnreadDot(key: const ValueKey('unread'), color: scheme.onSurfaceVariant),
      _ => null,
    };
    final label = [
      title,
      ?workspace,
      ?pending?.label,
      if (pending == null && running) l10n.shellCurrentlyRunning,
      if (pending == null && !running && unread) l10n.shellUnread,
      if (pinned) l10n.shellPinned,
    ].join(l10n.shellSemanticsSeparator);
    // Touch and screen reader alike. Felt here: InkWell's own feedback is off for the long press.
    final tap = feelTap(onTap);
    final press = feelPress(onLongPress);
    final inkPress = deferLongPress ? null : press;
    return Semantics(
      selected: highlighted,
      checked: selecting ? selected : null,
      label: label,
      button: true,
      onTap: tap,
      onLongPress: press,
      excludeSemantics: true,
      child: AnimatedScale(
        scale: selecting
            ? 1
            : focus
            ? 1.2
            : near
            ? 1.05
            : 1,
        duration: AppMotion.of(context, const Duration(milliseconds: 180)),
        curve: AppMotion.std,
        child: Pressable(
          scale: 0.985,
          behavior: HitTestBehavior.translucent,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: tap,
              onLongPress: inkPress,
              // The long press is felt above; InkWell's own would buzz a second time.
              enableFeedback: press == null,
              customBorder: shape,
              // Ink (not a container's decoration), so the splash draws over the
              // fill; the fill fades in and out.
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: filled ? 1 : 0),
                duration: AppMotion.of(context, AppMotion.quick),
                curve: AppMotion.std,
                builder: (context, t, child) {
                  final fill = selecting ? sessionSelectionColor(context) : cardFill;
                  return Ink(
                    decoration: ShapeDecoration(
                      color: fill.withValues(alpha: fill.a * t),
                      shape: shape,
                      shadows: focus
                          ? [
                              BoxShadow(
                                color: scheme.shadow.withValues(alpha: 0.45),
                                blurRadius: 26,
                                offset: const Offset(0, 12),
                                spreadRadius: -18,
                              ),
                            ]
                          : null,
                    ),
                    height: height,
                    padding: EdgeInsets.only(left: 10 + indent, right: 10),
                    child: child,
                  );
                },
                child: Row(
                  children: [
                    _CheckSlot(selecting: selecting, selected: selected),
                    Expanded(
                      child: AnimatedDefaultTextStyle(
                        duration: AppMotion.of(context, AppMotion.quick),
                        curve: AppMotion.std,
                        style: theme.textTheme.bodyLarge!.copyWith(
                          fontSize: focus
                              ? 18
                              : near
                              ? 15.5
                              : 15,
                          height: 1.4,
                          color: scheme.onSurface,
                          fontWeight: selecting
                              ? FontWeight.w400
                              : focus
                              ? FontWeight.w600
                              : near
                              ? FontWeight.w500
                              : FontWeight.w400,
                        ),
                        child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                    if (workspace != null) ...[
                      const SizedBox(width: 7),
                      ConstrainedBox(
                        key: const ValueKey('workspace-name'),
                        constraints: const BoxConstraints(maxWidth: 96),
                        child: Text(
                          workspace,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.textTertiary,
                            fontSize: 11,
                            height: 1.45,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0,
                          ),
                        ),
                      ),
                    ],
                    ?badge,
                    if (pinned) ...[
                      const SizedBox(width: 8),
                      Icon(AppIcons.pinActive, size: 14, color: colors.textTertiary),
                    ],
                    AnimatedSwitcher(
                      duration: AppMotion.of(context, AppMotion.quick),
                      layoutBuilder: (current, previous) =>
                          Stack(alignment: Alignment.centerRight, children: [...previous, ?current]),
                      child: marker == null
                          ? const SizedBox.shrink(key: ValueKey('none'))
                          : Padding(
                              key: marker.key,
                              padding: EdgeInsets.only(left: workspace == null ? 10 : 7),
                              child: marker,
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UnreadDot extends StatelessWidget {
  const _UnreadDot({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: SessionTile.dot,
    height: SessionTile.dot,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// The check that slides in before the title while selecting: a 20 ring,
/// filled with ink and a tick once chosen (ink, not the brand colour — the
/// drawer keeps one primary element).
class _CheckSlot extends StatelessWidget {
  const _CheckSlot({required this.selecting, required this.selected});

  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: selecting ? 1 : 0),
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.std,
      builder: (context, t, child) {
        if (t == 0) return const SizedBox.shrink();
        return SizedBox(
          width: SessionTile.checkSlot * t,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: SessionTile.checkSlot,
              maxWidth: SessionTile.checkSlot,
              child: Opacity(opacity: t, child: child),
            ),
          ),
        );
      },
      child: Align(
        alignment: Alignment.centerLeft,
        child: AnimatedSwitcher(
          duration: AppMotion.of(context, AppMotion.quick),
          child: selected
              ? DecoratedBox(
                  key: const ValueKey('on'),
                  decoration: ShapeDecoration(color: scheme.onSurface, shape: const CircleBorder()),
                  child: SizedBox.square(
                    dimension: 20,
                    child: Icon(AppIcons.selected, size: 14, color: scheme.surface),
                  ),
                )
              : DecoratedBox(
                  key: const ValueKey('off'),
                  decoration: ShapeDecoration(
                    shape: CircleBorder(
                      side: BorderSide(color: scheme.onSurfaceVariant.withValues(alpha: 0.55), width: 1.5),
                    ),
                  ),
                  child: const SizedBox.square(dimension: 20),
                ),
        ),
      ),
    );
  }
}

/// A section label in the drawer list: small, faint, on the 20 line.
class DrawerEyebrow extends StatelessWidget {
  const DrawerEyebrow(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 16, 10, 6),
      child: Semantics(
        header: true,
        child: Text(text, style: AppType.eyebrow(color: DshColors.of(context).textTertiary)),
      ),
    );
  }
}
