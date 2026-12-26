// Bare URLs leave the prose and gather into one card; code and authored
// links stay put; the card can fold and each row opens the browser.

import 'package:dsh_app/ui/chat/widgets/message_link_card.dart';
import 'package:dsh_app/ui/chat/widgets/user_bubble.dart';
import 'package:dsh_app/ui/chat/widgets/assistant_message.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/sample_chat.dart';

void main() {
  group('scanMessageLinks', () {
    test('lifts bare http(s) URLs and leaves readable prose', () {
      const source = '部署好了？帮我看看 https://example.com/plan，文档：https://docs.example.com/dshgo。';
      final scan = scanMessageLinks(source);
      expect(scan.links.map((l) => l.url), ['https://example.com/plan', 'https://docs.example.com/dshgo']);
      expect(scan.links.first.host, 'example.com');
      expect(scan.links.first.detail, '/plan');
      expect(scan.text, '部署好了？帮我看看，文档：。');
    });

    test('sentence punctuation stays out of the link', () {
      final scan = scanMessageLinks('看 https://a.test/x). 和 (https://b.test/y).');
      expect(scan.links.map((l) => l.url), ['https://a.test/x', 'https://b.test/y']);
    });

    test('a URL that is alone on a line leaves no blank gap or empty bullet', () {
      final scan = scanMessageLinks('前文\n\n- https://a.test/x\n\n后文');
      expect(scan.links.single.url, 'https://a.test/x');
      expect(scan.text, '前文\n\n后文');
    });

    test('markdown code, images, authored links and reference definitions stay untouched', () {
      const md =
          '正文 https://one.test/a\n\n'
          '`https://code.test/x` 和\n'
          '```\n'
          'https://fence.test/y\n'
          '```\n'
          '[文字](https://auth.test/z) ![图](https://img.test/p.png)\n\n'
          '[ref]: https://def.test/r\n\n'
          '<https://angle.test/q>';
      final scan = scanMessageLinks(md);
      expect(scan.links.map((l) => l.url), ['https://one.test/a', 'https://angle.test/q']);
      expect(scan.text, contains('https://code.test/x'));
      expect(scan.text, contains('https://fence.test/y'));
      expect(scan.text, contains('[文字](https://auth.test/z)'));
      expect(scan.text, contains('[ref]: https://def.test/r'));
      expect(scan.text, isNot(contains('<https://angle.test/q>')));
    });

    test('plain user text still finds URLs in backticks; other schemes are not links', () {
      final scan = scanMessageLinks('看 `https://code.test/x`', markdown: false);
      expect(scan.links.map((l) => l.url), ['https://code.test/x']);
      expect(scanMessageLinks('ftp://x.test/a file:///tmp http:// javascript:alert(1)').links, isEmpty);
    });

    test('the same URL twice is one row and both copies are lifted', () {
      final scan = scanMessageLinks('https://same.test/x 和 https://same.test/x');
      expect(scan.links, hasLength(1));
      expect(scan.text, isNot(contains('https://same.test/x')));
    });
  });

  group('MessageLinkCard', () {
    List<MessageLink> fourLinks() =>
        scanMessageLinks('https://a.test/1 https://b.test/2 https://c.test/3 https://d.test/4').links;

    testWidgets('more than three rows fold behind 展开全部', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: MessageLinkCard(links: fourLinks()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('链接 · 4'), findsOneWidget);
      expect(find.text('a.test'), findsOneWidget);
      expect(find.text('d.test'), findsNothing);
      expect(find.text('展开全部'), findsOneWidget);

      await tester.tap(find.text('展开全部'));
      await tester.pump();
      expect(find.text('d.test'), findsOneWidget);
      expect(find.text('收起'), findsOneWidget);

      await tester.tap(find.text('收起'));
      await tester.pump();
      expect(find.text('d.test'), findsNothing);
    });

    testWidgets('a row opens its full URL with the system browser', (tester) async {
      usePhoneView(tester);
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      const url = 'https://docs.example.com/dshgo?tab=1';
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: MessageLinkCard(links: scanMessageLinks(url).links),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('docs.example.com'));
      await tester.pump();
      expect(calls.any((c) => c.arguments.toString().contains(url)), isTrue);
    });
  });

  group('bubble integration', () {
    testWidgets('a user bubble lifts a URL out of its text into one card', (tester) async {
      usePhoneView(tester);
      const raw = '部署好了？帮我看看 https://example.com/plan';
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Center(child: UserBubble(text: raw)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('链接 · 1'), findsOneWidget);
      expect(find.text('example.com'), findsOneWidget);
      expect(find.textContaining('部署好了', findRichText: true), findsOneWidget);
      expect(find.textContaining('https://example.com/plan', findRichText: true), findsNothing);
      // The copy key takes the original words, URL included.
      expect(UserBubble.shownText(raw), raw);
    });

    testWidgets('a settled reply groups its links; a streaming one keeps raw text', (tester) async {
      usePhoneView(tester);
      final settled = assistant(5, '已上线，文档和调整方案都更新了：\n\nhttps://docs.example.com/dshgo 和 https://example.com/plan');
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SingleChildScrollView(child: AssistantMessage(item: settled)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('链接 · 2'), findsOneWidget);
      expect(find.text('docs.example.com'), findsOneWidget);
      expect(find.textContaining('https://docs.example.com/dshgo', findRichText: true), findsNothing);

      final streaming = assistant(6, '加载中 https://stream.example/a', streaming: true);
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SingleChildScrollView(child: AssistantMessage(item: streaming)),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('链接 · 1'), findsNothing);
      expect(find.textContaining('https://stream.example/a', findRichText: true), findsOneWidget);
    });

    testWidgets('a user bubble link row opens the browser, not the message', (tester) async {
      usePhoneView(tester);
      var messageTaps = 0;
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Center(
              child: UserBubble(text: '看 https://example.com/plan', onTap: () => messageTaps++),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('example.com'));
      await tester.pump();
      expect(calls.any((c) => c.arguments.toString().contains('https://example.com/plan')), isTrue);
      expect(messageTaps, 0);

      await tester.tap(find.text('看'));
      await tester.pump();
      expect(messageTaps, 1);
    });

    testWidgets('an assistant link row opens the browser, not the message', (tester) async {
      usePhoneView(tester);
      var messageTaps = 0;
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SingleChildScrollView(
              child: AssistantMessage(
                item: assistant(7, '已上线，详情 https://example.com/plan'),
                onTap: () => messageTaps++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('example.com'));
      await tester.pump();
      expect(calls.any((c) => c.arguments.toString().contains('https://example.com/plan')), isTrue);
      expect(messageTaps, 0);
    });
  });
}
