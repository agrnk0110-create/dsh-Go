// The drawer's conversation list once it has loaded:
// DS Bot's row, 置顶, the folders (opening and closing in place), then the
// rest by day; or, under a status filter, just the matches. Loading, error
// and empty-host states stay with the drawer (sessions_drawer.dart).

import 'package:dsh_client/dsh_client.dart' show SessionSummary;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/drawer_view_state.dart';
import '../../../state/session_attention_state.dart';
import '../../../state/session_created_state.dart';
import '../../../state/sessions_state.dart';
import '../../common/empty_view.dart';
import '../../common/fluid_bits.dart';
import '../../plugins/native/native_drawer_seams.dart' show NativeSessionBadgeSlot;
import '../../theme/app_icons.dart';
import '../../theme/motion.dart';
import '../sessions_drawer.dart' show sessionTitle;
import 'drawer_actions.dart';
import 'folder_header.dart';
import 'session_scrub.dart';
import 'session_tile.dart';

class DrawerConversationList extends ConsumerStatefulWidget {
  const DrawerConversationList({
    super.key,
    required this.onOpen,
    required this.onLongPress,
    this.onNewChat,
    this.leading,
    this.now,
    this.readOnly = false,
  });

  /// Opens a conversation (and closes the drawer).
  final ValueChanged<String> onOpen;

  /// Closes the drawer after choosing a folder for a new conversation.
  final VoidCallback? onNewChat;

  /// A conversation's actions.
  final void Function(SessionSummary session) onLongPress;

  /// Above everything when nothing is filtered or chosen (DS Bot's row).
  final Widget? leading;

  /// Clock override for the day groups (tests).
  final DateTime? now;
  final bool readOnly;

  /// The list's padding: rows start on the drawer's 30 line, leaving room for
  /// the focused row's 1.2× scale inside the drawer's 10 line.
  static const padding = EdgeInsets.fromLTRB(30, 4, 30, 16);

  @override
  ConsumerState<DrawerConversationList> createState() => _DrawerConversationListState();
}

class _DrawerConversationListState extends ConsumerState<DrawerConversationList> {
  final _scroll = ScrollController();
  final _rowKeys = <String, GlobalKey>{};
  SessionScrub? _scrub;
  String? _pressedRowId;
  List<String> _visibleIds = const [];
  Map<String, SessionSummary> _sessions = const {};

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  String? _currentGroup() {
    final current = ref.read(currentSessionProvider);
    if (current == null || widget.readOnly) return null;
    return ref.read(drawerReplyVersionsProvider)?.drawerGroupId(current) ?? current;
  }

  /// The conversation under [global], if any: a row's paint box, or the blank
  /// space between rows and section labels (which still starts choosing).
  String? _rowAt(Offset global) {
    for (final entry in _rowKeys.entries) {
      final box = entry.value.currentContext?.findRenderObject();
      if (box is RenderBox && box.hasSize && box.localToGlobal(Offset.zero).isFinite) {
        final topLeft = box.localToGlobal(Offset.zero);
        if ((topLeft & box.size).contains(global)) return entry.key;
      }
    }
    return null;
  }

  /// Keeps the focused row fully in view (with a 6pt margin either side) by
  /// scrolling the list, never following the finger directly.
  void _revealFocus({bool animate = true, bool retry = false}) {
    final id = _scrub?.focusId;
    final viewport = context.findRenderObject();
    if (id == null || !_scroll.hasClients || viewport is! RenderBox || !viewport.hasSize) return;
    final box = _rowKeys[id]?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      // A far-away row is not built yet. Bring the list near its index once,
      // then let its row key do the exact alignment on the next frame.
      if (retry) return;
      final index = _visibleIds.indexOf(id);
      if (index < 0) return;
      final position = _scroll.position;
      final fraction = _visibleIds.length == 1 ? 0.0 : index / (_visibleIds.length - 1);
      _scroll.jumpTo(
        (position.maxScrollExtent * fraction).clamp(position.minScrollExtent, position.maxScrollExtent).toDouble(),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrub != null) _revealFocus(retry: true);
      });
      return;
    }
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    final bottom = top + box.size.height;
    // The focused row paints 1.2× around its 44-high box: leave room for that
    // overshoot so the enlarged row itself, not just its layout box, is visible.
    const margin = 6.0;
    final delta = top < margin
        ? top - margin
        : bottom > viewport.size.height - margin
        ? bottom - (viewport.size.height - margin)
        : 0.0;
    if (delta == 0) return;
    final position = _scroll.position;
    final target = (position.pixels + delta).clamp(position.minScrollExtent, position.maxScrollExtent).toDouble();
    final motion = AppMotion.of(context, const Duration(milliseconds: 160));
    if (animate && motion != Duration.zero) {
      _scroll.animateTo(target, duration: motion, curve: Curves.easeOut);
    } else {
      _scroll.jumpTo(target);
    }
  }

  void _onLongPressStart(LongPressStartDetails details) {
    if (widget.readOnly || _visibleIds.isEmpty || _scrub != null) return;
    if (ref.read(drawerSelectionProvider) != null) return;
    final scrub = SessionScrub(ids: _visibleIds, currentId: _currentGroup())..begin(details.globalPosition.dy);
    setState(() {
      _scrub = scrub;
      _pressedRowId = _rowAt(details.globalPosition);
    });
    Feel.press();
    _revealFocus();
  }

  void _onLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    final scrub = _scrub;
    if (scrub == null) return;
    final before = scrub.focusIndex;
    final move = scrub.move(details.globalPosition.dy);
    if (scrub.focusIndex != before) {
      setState(() {});
      Feel.detent();
      Feel.cue(Cue.on);
      _revealFocus();
    } else if (move == ScrubMove.edge) {
      Feel.threshold();
    }
  }

  void _onLongPressEnd(LongPressEndDetails details) {
    final scrub = _scrub;
    if (scrub == null) return;
    final focusId = scrub.focusId;
    final stepped = scrub.stepped;
    final pressed = _pressedRowId;
    setState(() {
      _scrub = null;
      _pressedRowId = null;
    });
    if (stepped) {
      if (focusId != null) {
        Feel.moment(Haptic.tap, Cue.settle);
        widget.onOpen(focusId);
      }
      return;
    }
    final session = pressed == null ? null : _sessions[pressed];
    if (session != null) widget.onLongPress(session);
  }

  void _onLongPressCancel() {
    if (_scrub == null) return;
    setState(() {
      _scrub = null;
      _pressedRowId = null;
    });
  }

  Key _rowKey(String rid) => _rowKeys.putIfAbsent(rid, GlobalKey.new);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final blocks = watchDrawerBlocks(ref, now: widget.now);
    if (blocks == null) return const SizedBox.shrink();
    final workspaceNames = ref.watch(drawerWorkspaceNamesProvider);
    final selecting = !widget.readOnly && ref.watch(drawerSelectionProvider.select((s) => s != null));
    final filter = ref.watch(drawerFilterProvider);
    final current = ref.watch(currentSessionProvider);
    final versions = ref.watch(drawerReplyVersionsProvider);
    String rowId(String id) => versions?.drawerGroupId(id) ?? id;
    final currentGroup = current == null || widget.readOnly ? null : rowId(current);
    final pending = ref.watch(pendingInteractionsProvider);
    final unread = ref.watch(unreadSessionIdsProvider);
    final sort = ref.watch(drawerViewProvider.select((v) => v.sort));
    if (!widget.readOnly && sort == DrawerSort.created) {
      final ids = [
        for (final block in blocks)
          for (final s in block.items) s.sessionId,
      ];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(sessionCreatedProvider.notifier).ensure(ids);
      });
    }
    final selectionNotifier = ref.read(drawerSelectionProvider.notifier);

    final visibleIds = drawerSelectableIds(blocks);
    _visibleIds = visibleIds;
    _sessions = {
      for (final block in blocks)
        for (final s in block.items) rowId(s.sessionId): s,
    };
    final idleFocus = visibleIds.isEmpty
        ? null
        : currentGroup != null && visibleIds.contains(currentGroup)
        ? currentGroup
        : visibleIds.first;
    final scrub = _scrub;
    final focusId = scrub != null && visibleIds.contains(scrub.focusId) ? scrub.focusId : idleFocus;
    final focusIndex = widget.readOnly || selecting || focusId == null ? -1 : visibleIds.indexOf(focusId);
    ScrubTier tierAt(int index) {
      if (focusIndex < 0) return ScrubTier.rest;
      final distance = (index - focusIndex).abs();
      return distance == 0
          ? ScrubTier.focus
          : distance == 1
          ? ScrubTier.near
          : ScrubTier.rest;
    }

    Widget tile(SessionSummary s, {bool inFolder = false, bool pinned = false}) {
      final id = s.sessionId;
      final rid = rowId(id);
      final title = sessionTitle(s);
      final index = visibleIds.indexOf(rid);
      return KeyedSubtree(
        key: _rowKey(rid),
        child: Consumer(
          key: ValueKey('session-$rid'),
          builder: (context, ref, _) => SessionTile(
            title: title,
            workspace: workspaceNames[id],
            running: s.running,
            current: id == current || rid == currentGroup,
            pending: widget.readOnly ? null : pending[id],
            unread: !widget.readOnly && unread.contains(id),
            pinned: pinned,
            indent: inFolder ? SessionTile.folderIndent : 0,
            selecting: selecting,
            selected: ref.watch(drawerSelectionProvider.select((s) => s?.contains(id) ?? false)),
            badge: widget.readOnly ? null : NativeSessionBadgeSlot(sessionId: id),
            tier: index < 0 ? ScrubTier.rest : tierAt(index),
            deferLongPress: !widget.readOnly && !selecting,
            onTap: selecting ? () => selectionNotifier.toggle(id) : () => widget.onOpen(id),
            onLongPress: widget.readOnly
                ? null
                : selecting
                ? () => selectionNotifier.toggle(id)
                : () => widget.onLongPress(s),
          ),
        ),
      );
    }

    // Keep only builders for off-screen rows: preparing a title and a tile for
    // every conversation makes even a selection change scale with the history.
    final rows = <({Key key, WidgetBuilder builder})>[];
    void add(Key key, WidgetBuilder builder) => rows.add((key: key, builder: builder));
    void addSessions(List<SessionSummary> items) {
      for (final s in items) {
        add(_rowKey(rowId(s.sessionId)), (_) => tile(s));
      }
    }

    final showLeading = widget.leading != null && filter == DrawerFilter.all && !selecting;
    if (showLeading) {
      const key = ValueKey('leading');
      add(key, (_) => KeyedSubtree(key: key, child: widget.leading!));
    }
    var foldersLabelled = false;
    for (final block in blocks) {
      switch (block) {
        case FilteredBlock(filter: final matching, :final items) when items.isEmpty:
          const key = ValueKey('filter-empty');
          add(key, (_) => _FilterEmpty(matching, key: key));
        case FilteredBlock(:final items):
          addSessions(items);
        case PinnedBlock(:final items):
          const key = ValueKey('pinned-label');
          add(key, (_) => DrawerEyebrow(l10n.commonPin, key: key));
          addSessions(items);
        case FolderBlock(:final folder, :final items, :final pinnedIds):
          if (!foldersLabelled) {
            foldersLabelled = true;
            const key = ValueKey('folders-label');
            add(key, (_) => DrawerEyebrow(l10n.shellFolders, key: key));
          }
          final headerKey = ValueKey('folder-${folder.id}');
          add(
            headerKey,
            (_) => DrawerFolderHeader(
              key: headerKey,
              folder: folder,
              count: items.length,
              onTap: () {
                Feel.tick();
                ref.read(drawerViewProvider.notifier).toggleCollapsed(folder.id);
              },
              onLongPress: () {
                if (widget.readOnly) return;
                Feel.unlessFelt(
                  () => folderActionsFlow(context, ref, folder, onNewChat: widget.onNewChat),
                  Haptic.press,
                );
              },
            ),
          );
          final bodyKey = ValueKey('folder-body-${folder.id}');
          add(
            bodyKey,
            (_) => DrawerFolderBody(
              key: bodyKey,
              open: !folder.collapsed,
              childrenBuilder: () => [
                for (final s in items) tile(s, inFolder: true, pinned: pinnedIds.contains(s.sessionId)),
              ],
            ),
          );
        case DayBlock(:final day, :final items):
          final key = ValueKey('day-${day.name}');
          add(key, (_) => DrawerEyebrow(sessionDayLabels[day]!, key: key));
          addSessions(items);
      }
    }
    // Preserve keyed row/folder state when pinning, sorting or hiding the
    // leading row changes indices. A new filter still starts at the top.
    final indices = {for (var i = 0; i < rows.length; i++) rows[i].key: i};
    return FluidFadeIn(
      key: ValueKey(filter),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        onLongPressStart: _onLongPressStart,
        onLongPressMoveUpdate: _onLongPressMoveUpdate,
        onLongPressEnd: _onLongPressEnd,
        onLongPressCancel: _onLongPressCancel,
        child: ListView.builder(
          controller: _scroll,
          physics: AppMotion.scrollPhysics(context),
          padding: DrawerConversationList.padding,
          itemCount: rows.length,
          itemBuilder: (context, index) => rows[index].builder(context),
          findChildIndexCallback: (key) => indices[key],
        ),
      ),
    );
  }
}

/// A status filter with no matches.
class _FilterEmpty extends StatelessWidget {
  const _FilterEmpty(this.filter, {super.key});

  final DrawerFilter filter;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (icon, title) = switch (filter) {
      DrawerFilter.running => (AppIcons.running, l10n.shellNoRunningChats),
      DrawerFilter.pending => (AppIcons.toConfirm, l10n.shellNoPendingChats),
      DrawerFilter.unread => (AppIcons.allRead, l10n.shellNoUnreadChats),
      DrawerFilter.all => (AppIcons.chat, l10n.shellNoChatsYet),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 56),
      child: EmptyView(compact: true, icon: icon, title: title),
    );
  }
}
