// Hold anywhere in the list, push up/down 22pt per row, release to open.
// The open conversation is the focus on entry; its neighbours sit a little
// smaller and everything else is normal size.

import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/session_attention_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/shell/drawer/drawer_list.dart';
import 'package:dsh_app/ui/shell/drawer/session_tile.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support.dart';

class _Workspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState(status: WorkspacesStatus.ready);
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  String? current = 's3',
  bool readOnly = false,
  double height = 400,
  List<SessionSummary>? sessions,
  ValueChanged<String>? onOpen,
  ValueChanged<SessionSummary>? onLongPress,
}) async {
  SharedPreferences.setMockInitialValues(storedView(const DrawerView(loaded: true)));
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      overrides: [
        drawerScopeProvider.overrideWithValue(
          DrawerScope(sessions: sessions ?? sampleSessions(), bots: const [], scoped: false),
        ),
        workspacesProvider.overrideWith(() => _Workspaces()),
        currentSessionProvider.overrideWith(() => FakeCurrentSession(current)),
        pendingInteractionsProvider.overrideWith(() => FixedPending(const {})),
        unreadSessionIdsProvider.overrideWithValue(const {}),
      ],
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 320,
            height: height,
            child: Consumer(
              builder: (context, ref, _) {
                if (!ref.watch(drawerViewProvider).loaded) return const SizedBox.shrink();
                return DrawerConversationList(
                  now: sampleNow,
                  leading: const SizedBox(key: ValueKey('leading-blank'), height: 44),
                  readOnly: readOnly,
                  onOpen: onOpen ?? (_) {},
                  onLongPress: onLongPress ?? (_) {},
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  return ProviderScope.containerOf(tester.element(find.byType(DrawerConversationList)));
}

Finder _tile(String id) => find.byKey(ValueKey('session-$id'));

double _scale(WidgetTester tester, String id) {
  final scales = tester.widgetList<AnimatedScale>(find.descendant(of: _tile(id), matching: find.byType(AnimatedScale)));
  return scales.first.scale;
}

Future<TestGesture> _hold(WidgetTester tester, Offset at) async {
  final gesture = await tester.startGesture(at);
  await tester.pump(kLongPressTimeout + kPressTimeout);
  return gesture;
}

void main() {
  testWidgets('the open conversation is the focus on entry, its neighbours are slightly smaller', (tester) async {
    await _pump(tester);

    expect(_scale(tester, 's3'), 1.2);
    expect(_scale(tester, 's2'), 1.05);
    expect(_scale(tester, 's4'), 1.05);
    expect(_scale(tester, 's1'), 1.0);
    expect(_scale(tester, 's5'), 1.0);
    // The paint box grows with the scale while the row height stays 44.
    final ink = tester.getRect(find.descendant(of: _tile('s3'), matching: find.byType(Ink)).first);
    expect(ink.height, closeTo(SessionTile.height * 1.2, 0.05));
    expect(tester.getRect(_tile('s3')).height, closeTo(SessionTile.height, 0.01));
  });

  testWidgets('the focus is a white card, and moving the focus leaves the old current row unfilled', (tester) async {
    await _pump(tester);
    final scheme = Theme.of(tester.element(_tile('s3'))).colorScheme;
    ShapeDecoration decoration(String id) =>
        tester.widget<Ink>(find.descendant(of: _tile(id), matching: find.byType(Ink)).first).decoration!
            as ShapeDecoration;

    expect(decoration('s3').color, scheme.surfaceContainerLowest);
    expect(decoration('s3').shadows, hasLength(1));
    expect(decoration('s2').color!.a, 0);
    expect(decoration('s2').shadows, isNull);

    final gesture = await _hold(tester, tester.getCenter(_tile('s4')));
    await gesture.moveBy(const Offset(0, -22));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(decoration('s2').color, scheme.surfaceContainerLowest);
    expect(decoration('s2').shadows, hasLength(1));
    expect(decoration('s3').color!.a, 0);
    expect(decoration('s3').shadows, isNull);

    await gesture.up();
    await tester.pump();
  });

  testWidgets('holding anywhere starts on the open conversation, not the pressed row', (tester) async {
    final opened = <String>[];
    final longPressed = <String>[];
    await _pump(tester, onOpen: opened.add, onLongPress: (s) => longPressed.add(s.sessionId));

    final gesture = await _hold(tester, tester.getCenter(_tile('s4')));
    expect(_scale(tester, 's3'), 1.2);
    expect(_scale(tester, 's4'), 1.05);
    expect(_scale(tester, 's2'), 1.05);
    expect(_scale(tester, 's1'), 1.0);

    await gesture.moveBy(const Offset(0, -22));
    await tester.pump();
    expect(_scale(tester, 's2'), 1.2);
    expect(_scale(tester, 's1'), 1.05);
    expect(_scale(tester, 's3'), 1.05);
    expect(_scale(tester, 's4'), 1.0);

    await gesture.moveBy(const Offset(0, -22));
    await tester.pump();
    expect(_scale(tester, 's1'), 1.2);
    expect(_scale(tester, 's2'), 1.05);

    // Pushing past the first row stays there.
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    expect(_scale(tester, 's1'), 1.2);

    await gesture.moveBy(const Offset(0, 22));
    await tester.pump();
    expect(_scale(tester, 's2'), 1.2);

    await gesture.up();
    await tester.pump();
    expect(opened, ['s2']);
    expect(longPressed, isEmpty);
  });

  testWidgets('releasing without pushing opens the pressed row’s actions', (tester) async {
    final opened = <String>[];
    final longPressed = <String>[];
    await _pump(tester, onOpen: opened.add, onLongPress: (s) => longPressed.add(s.sessionId));

    final gesture = await _hold(tester, tester.getCenter(_tile('s4')));
    await gesture.up();
    await tester.pump();
    expect(opened, isEmpty);
    expect(longPressed, ['s4']);
  });

  testWidgets('releasing a hold on blank space does nothing', (tester) async {
    final opened = <String>[];
    final longPressed = <String>[];
    await _pump(
      tester,
      sessions: sampleSessions().take(2).toList(),
      onOpen: opened.add,
      onLongPress: (s) => longPressed.add(s.sessionId),
    );
    final listRect = tester.getRect(find.byType(DrawerConversationList));

    final gesture = await _hold(tester, Offset(listRect.center.dx, listRect.bottom - 12));
    await gesture.up();
    await tester.pump();
    expect(opened, isEmpty);
    expect(longPressed, isEmpty);
  });

  testWidgets('dragging before the hold scrolls the list and never changes focus', (tester) async {
    final opened = <String>[];
    await _pump(tester, onOpen: opened.add);
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: find.byType(DrawerConversationList), matching: find.byType(Scrollable)),
    );

    final gesture = await tester.startGesture(tester.getCenter(_tile('s4')));
    await tester.pump(const Duration(milliseconds: 80));
    await gesture.moveBy(const Offset(0, -20));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(scroll.position.pixels, greaterThan(0));
    expect(opened, isEmpty);
    expect(_scale(tester, 's3'), 1.2);
  });

  testWidgets('cancelling returns the three tiers to the open conversation', (tester) async {
    final opened = <String>[];
    final longPressed = <String>[];
    await _pump(tester, onOpen: opened.add, onLongPress: (s) => longPressed.add(s.sessionId));

    final gesture = await _hold(tester, tester.getCenter(_tile('s4')));
    await gesture.moveBy(const Offset(0, -22));
    await tester.pump();
    expect(_scale(tester, 's2'), 1.2);
    await gesture.cancel();
    await tester.pump();

    expect(_scale(tester, 's3'), 1.2);
    expect(_scale(tester, 's2'), 1.05);
    expect(_scale(tester, 's4'), 1.05);
    expect(opened, isEmpty);
    expect(longPressed, isEmpty);
  });

  testWidgets('multi-select is flat and read-only lists do not start choosing', (tester) async {
    final container = await _pump(tester);
    container.read(drawerSelectionProvider.notifier).start('s2');
    await tester.pump();
    for (final id in ['s1', 's2', 's3', 's4']) {
      expect(_scale(tester, id), 1.0);
    }
    container.read(drawerSelectionProvider.notifier).end();
    await tester.pump();
    expect(_scale(tester, 's3'), 1.2);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester, readOnly: true);
    for (final id in ['s1', 's2', 's3', 's4']) {
      expect(_scale(tester, id), 1.0);
    }
  });

  testWidgets('a short list scrolls by itself when the focus moves past the bottom', (tester) async {
    final opened = <String>[];
    await _pump(tester, height: 212, onOpen: opened.add);
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: find.byType(DrawerConversationList), matching: find.byType(Scrollable)),
    );
    expect(scroll.position.pixels, 0);

    final gesture = await _hold(tester, tester.getCenter(_tile('s1')));
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(0, 22));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(_scale(tester, 's7'), 1.2);
    expect(scroll.position.pixels, greaterThan(0));

    final listRect = tester.getRect(find.byType(DrawerConversationList));
    final focusRect = tester.getRect(find.descendant(of: _tile('s7'), matching: find.byType(Ink)).first);
    expect(focusRect.top, greaterThanOrEqualTo(listRect.top));
    expect(focusRect.bottom, lessThanOrEqualTo(listRect.bottom + 0.01));

    await gesture.up();
    await tester.pump();
    expect(opened, ['s7']);
  });
}
