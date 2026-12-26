// Bare URLs and URL-labelled markdown links leave the prose and gather into
// one card; code and worded links stay put; the card can fold and each row
// opens the browser.

import 'package:dsh_app/ui/chat/widgets/message_link_card.dart';
import 'package:dsh_app/ui/chat/widgets/user_bubble.dart';
import 'package:dsh_app/ui/chat/widgets/assistant_message.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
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

    test('a non-default port stays on the host line', () {
      final scan = scanMessageLinks('http://192.168.3.160:8765/d.ipa');
      expect(scan.links.single.host, '192.168.3.160:8765');
      expect(scan.links.single.detail, '/d.ipa');
    });

    test('a URL that is alone on a line leaves no blank gap or empty bullet', () {
      final scan = scanMessageLinks('前文\n\n- https://a.test/x\n\n后文');
      expect(scan.links.single.url, 'https://a.test/x');
      expect(scan.text, '前文\n\n后文');
    });

    test('markdown code, images, worded links and reference definitions stay untouched', () {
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

    test('a markdown link whose label is the URL itself is lifted like a bare URL', () {
      const source =
          '- 短地址：[http://192.168.3.160:8765/d.ipa](http://192.168.3.160:8765/d.ipa)\n'
          '- 完整地址：[http://192.168.3.160:8765/dshgo-2.3.3-copy-19.ipa](http://192.168.3.160:8765/dshgo-2.3.3-copy-19.ipa)\n'
          '- Mac 本机：http://127.0.0.1:8765/d.ipa　线上暂无';
      final scan = scanMessageLinks(source);
      expect(scan.links.map((l) => l.url), [
        'http://192.168.3.160:8765/d.ipa',
        'http://192.168.3.160:8765/dshgo-2.3.3-copy-19.ipa',
        'http://127.0.0.1:8765/d.ipa',
      ]);
      expect(scan.text, '- 短地址：\n- 完整地址：\n- Mac 本机：　线上暂无');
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

    testWidgets('a long press copies the whole URL and never opens the browser', (tester) async {
      usePhoneView(tester);
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      final clipboard = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') clipboard.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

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
      await tester.longPress(find.text('docs.example.com'));
      await tester.pump();
      expect(clipboard, [url]);
      expect(calls, isEmpty);
      expect(find.text('已复制'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.text('docs.example.com'));
      await tester.pump();
      expect(calls.any((c) => c.arguments.toString().contains(url)), isTrue);
    });

    testWidgets('a copied row turns into an in-place receipt and settles back', (tester) async {
      usePhoneView(tester);
      final clipboard = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') clipboard.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: MessageLinkCard(links: scanMessageLinks('https://a.test/one https://b.test/two').links),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已复制'), findsNothing);
      expect(find.byIcon(AppIcons.openLink), findsNWidgets(2));

      await tester.longPress(find.text('a.test'));
      await tester.pump();
      expect(clipboard, ['https://a.test/one']);
      expect(find.text('已复制'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byIcon(AppIcons.done), findsOneWidget);
      expect(find.byIcon(AppIcons.openLink), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 1400));
      await tester.pumpAndSettle();
      expect(find.text('已复制'), findsNothing);
      expect(find.byIcon(AppIcons.done), findsNothing);
      expect(find.byIcon(AppIcons.openLink), findsNWidgets(2));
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

    testWidgets('a link row inside a message copies on long press, not the message menu', (tester) async {
      usePhoneView(tester);
      var messageTaps = 0;
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      final clipboard = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') clipboard.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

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
      await tester.longPress(find.text('example.com'));
      await tester.pump();
      expect(clipboard, ['https://example.com/plan']);
      expect(calls, isEmpty);
      expect(messageTaps, 0);
      expect(find.text('选择文字'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SingleChildScrollView(
              child: AssistantMessage(
                item: assistant(7, '已上线，详情 https://docs.example.com/dshgo'),
                onTap: () => messageTaps++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.longPress(find.text('docs.example.com'));
      await tester.pump();
      expect(clipboard, ['https://example.com/plan', 'https://docs.example.com/dshgo']);
      expect(calls, isEmpty);
      expect(messageTaps, 0);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    });

    testWidgets('a settled reply lifts URL-labelled markdown links into the card', (tester) async {
      usePhoneView(tester);
      const md =
          '**局域网下载**\n'
          '- 短地址：[http://192.168.3.160:8765/d.ipa](http://192.168.3.160:8765/d.ipa)\n'
          '- 完整地址：[http://192.168.3.160:8765/dshgo-2.3.3-copy-19.ipa](http://192.168.3.160:8765/dshgo-2.3.3-copy-19.ipa)\n'
          '- Mac 本机：http://127.0.0.1:8765/d.ipa　线上暂无';
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SingleChildScrollView(child: AssistantMessage(item: assistant(7, md))),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('链接 · 3'), findsOneWidget);
      expect(find.text('192.168.3.160:8765'), findsNWidgets(2));
      expect(find.text('127.0.0.1:8765'), findsOneWidget);
      expect(find.textContaining('短地址：http://', findRichText: true), findsNothing);
    });
  });
}
