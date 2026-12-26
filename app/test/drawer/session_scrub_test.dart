import 'package:dsh_app/ui/shell/drawer/session_scrub.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SessionScrub', () {
    test('starts on the open conversation, else the first visible one', () {
      final ids = ['a', 'b', 'c'];
      expect(SessionScrub(ids: ids, currentId: 'b').focusId, 'b');
      expect(SessionScrub(ids: ids, currentId: 'missing').focusId, 'a');
      expect(SessionScrub(ids: ids).focusId, 'a');
      expect(SessionScrub(ids: const []).focusId, isNull);
    });

    test('22pt of vertical travel changes one row and carries the rest', () {
      final scrub = SessionScrub(ids: ['a', 'b', 'c', 'd'], currentId: 'c')..begin(100);
      expect(scrub.move(79), ScrubMove.none);
      expect(scrub.focusId, 'c');
      expect(scrub.move(78), ScrubMove.step);
      expect(scrub.focusId, 'b');
      expect(scrub.stepped, isTrue);
      expect(scrub.move(70), ScrubMove.none); // 8pt carried
      expect(scrub.move(56), ScrubMove.step); // +14 = 22
      expect(scrub.focusId, 'a');
      expect(scrub.move(78), ScrubMove.step);
      expect(scrub.focusId, 'b');
      expect(scrub.move(100), ScrubMove.step);
      expect(scrub.focusId, 'c');
      expect(scrub.move(122), ScrubMove.step);
      expect(scrub.focusId, 'd');
    });

    test('one move can pass several rows and the last one wins', () {
      final scrub = SessionScrub(ids: ['a', 'b', 'c', 'd'], currentId: 'a')..begin(0);
      expect(scrub.move(70), ScrubMove.step);
      expect(scrub.focusId, 'd');
      expect(scrub.tierAt(2), ScrubTier.near);
      expect(scrub.tierAt(1), ScrubTier.rest);
      expect(scrub.tierAt(3), ScrubTier.focus);
    });

    test('pushing back returns focus and leaves stepped set', () {
      final scrub = SessionScrub(ids: ['a', 'b', 'c'], currentId: 'b')..begin(100);
      expect(scrub.move(77), ScrubMove.step);
      expect(scrub.focusId, 'a');
      expect(scrub.move(100), ScrubMove.step);
      expect(scrub.focusId, 'b');
      expect(scrub.stepped, isTrue);
    });

    test('a boundary stops, signals once, and does not bank extra travel', () {
      final scrub = SessionScrub(ids: ['a', 'b', 'c'], currentId: 'a')..begin(100);
      expect(scrub.move(77), ScrubMove.edge);
      expect(scrub.focusId, 'a');
      expect(scrub.stepped, isFalse);
      expect(scrub.move(50), ScrubMove.none); // further push: silent, not banked
      expect(scrub.move(20), ScrubMove.none);
      expect(scrub.move(42), ScrubMove.step); // 22 from the furthest point
      expect(scrub.focusId, 'b');
      expect(scrub.move(64), ScrubMove.step);
      expect(scrub.focusId, 'c');
      expect(scrub.move(86), ScrubMove.edge); // bottom
      expect(scrub.move(120), ScrubMove.none);
      expect(scrub.focusId, 'c');
      expect(scrub.move(98), ScrubMove.step);
      expect(scrub.focusId, 'b');
    });

    test('tiers are relative to focus, including both neighbours', () {
      final scrub = SessionScrub(ids: ['a', 'b', 'c', 'd', 'e'], currentId: 'c');
      expect(
        [for (var i = 0; i < 5; i++) scrub.tierAt(i)],
        [ScrubTier.rest, ScrubTier.near, ScrubTier.focus, ScrubTier.near, ScrubTier.rest],
      );
    });

    test('begin resets the anchor and stepped flag', () {
      final scrub = SessionScrub(ids: ['a', 'b', 'c'], currentId: 'a')..begin(0);
      scrub.move(30);
      expect(scrub.focusId, 'b');
      expect(scrub.stepped, isTrue);
      scrub.begin(100);
      expect(scrub.stepped, isFalse);
      expect(scrub.move(110), ScrubMove.none);
      expect(scrub.focusId, 'b');
    });
  });
}
