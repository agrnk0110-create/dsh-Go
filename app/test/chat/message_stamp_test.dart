// The stamp line and its copy key share one open state. Copy stays inside the
// opened stamp: tapping it must not fold the line it lives on.

import 'package:dsh_app/ui/chat/widgets/message_stamp.dart';
import 'package:dsh_app/ui/chat/widgets/user_bubble.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

void main() {
  testWidgets('copy stays hidden until the stamp opens, copies, then resets', (tester) async {
    usePhoneView(tester);
    final opened = ValueNotifier<String?>('other');
    final clipboard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      opened.dispose();
    });

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Center(
            child: MessageStampLine(
              id: 'm1',
              open: opened,
              label: () => '16:30',
              copyText: () => '原文\nhttps://example.com/plan',
              end: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('16:30'), findsNothing);
    expect(find.byKey(const ValueKey('stamp-copy')), findsNothing);

    opened.value = 'm1';
    await tester.pumpAndSettle();
    expect(find.text('16:30'), findsOneWidget);
    expect(find.byKey(const ValueKey('stamp-copy')), findsOneWidget);
    expect(find.byIcon(AppIcons.copy), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stamp-copy')));
    await tester.pump();
    expect(clipboard, ['原文\nhttps://example.com/plan']);
    expect(find.byIcon(AppIcons.done), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1400));
    expect(find.byIcon(AppIcons.copy), findsOneWidget);

    opened.value = null;
    await tester.pumpAndSettle();
    expect(find.text('16:30'), findsNothing);
    expect(find.byKey(const ValueKey('stamp-copy')), findsNothing);
  });

  testWidgets('switching messages swaps the single open stamp', (tester) async {
    usePhoneView(tester);
    final opened = ValueNotifier<String?>(null);
    addTearDown(opened.dispose);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Column(
            children: [
              MessageStampLine(id: 'a', open: opened, label: () => '16:30', copyText: () => 'a'),
              MessageStampLine(id: 'b', open: opened, label: () => '16:31', copyText: () => 'b'),
            ],
          ),
        ),
      ),
    );
    opened.value = 'a';
    await tester.pumpAndSettle();
    expect(find.text('16:30'), findsOneWidget);
    expect(find.text('16:31'), findsNothing);
    expect(find.byKey(const ValueKey('stamp-copy')), findsOneWidget);

    opened.value = 'b';
    await tester.pumpAndSettle();
    expect(find.text('16:30'), findsNothing);
    expect(find.text('16:31'), findsOneWidget);
    expect(find.byKey(const ValueKey('stamp-copy')), findsOneWidget);
  });

  testWidgets('a bubble tap opens its stamp; tapping copy keeps it open', (tester) async {
    usePhoneView(tester);
    final opened = ValueNotifier<String?>(null);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      return null;
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      opened.dispose();
    });

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Center(
            child: ValueListenableBuilder<String?>(
              valueListenable: opened,
              builder: (context, value, _) => UserBubble(
                text: '部署好了？',
                onTap: () => opened.value = value == 'u1' ? null : 'u1',
                stamp: MessageStampLine(
                  id: 'u1',
                  open: opened,
                  label: () => '16:30',
                  copyText: () => '部署好了？',
                  end: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('部署好了？'));
    await tester.pumpAndSettle();
    expect(opened.value, 'u1');
    expect(find.text('16:30'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stamp-copy')));
    await tester.pumpAndSettle();
    expect(opened.value, 'u1');
    expect(find.text('16:30'), findsOneWidget);

    await tester.tap(find.text('部署好了？'));
    await tester.pumpAndSettle();
    expect(opened.value, isNull);
    expect(find.text('16:30'), findsNothing);
  });
}
