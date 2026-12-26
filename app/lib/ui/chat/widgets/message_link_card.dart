// A message's links: bare http(s) URLs lifted out of the prose and collected
// into one quiet card under it. The prose keeps its flow; a code span, a code
// block, an image or a worded [label](url) link is left exactly as it was.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'message_actions.dart' show copyMessage;

/// One absolute http(s) URL found in a message.
class MessageLink {
  const MessageLink({required this.url, required this.uri});

  final String url;
  final Uri uri;

  String get host => uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;

  /// What the host does not say: the path, query and fragment, for the
  /// smaller second line. A bare host still gets something to read.
  String get detail {
    final path = uri.path.isEmpty ? '/' : uri.path;
    final query = uri.hasQuery ? '?${uri.query}' : '';
    final fragment = uri.hasFragment ? '#${uri.fragment}' : '';
    return '$path$query$fragment';
  }
}

/// The readable text after the bare URLs are lifted out, plus the links in
/// the order they appeared.
class MessageLinkScan {
  const MessageLinkScan({required this.text, required this.links});

  final String text;
  final List<MessageLink> links;
}

class _Span {
  const _Span(this.start, this.end);

  final int start;
  final int end;
}

final _url = RegExp(r"https?://[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+", caseSensitive: false);
final _inlineLink = RegExp(r'!?\[([^\]\n]*)\]\(((?:[^()\n]|\([^()\n]*\))*)\)');
final _angleUrl = RegExp(r'<https?://[^\s<>]+>', caseSensitive: false);
final _htmlTag = RegExp(r'</?[A-Za-z][^>\n]*>');
final _fenceOpening = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})');
final _referenceDefinition = RegExp(r'^[ \t]{0,3}\[[^\]]+\]:');

/// Find the bare http(s) URLs in [source] and return the text with them
/// removed.
///
/// [markdown] protects the syntax a Markdown body renders rather than shows:
/// fenced / indented / inline code, images, worded authored links, HTML tags
/// and reference definitions. A link whose label is the URL itself (what chat
/// replies usually write) counts as a bare URL: its whole markdown is lifted.
/// A user bubble is plain text, so there only the URL has to be recognised.
MessageLinkScan scanMessageLinks(String source, {bool markdown = true}) {
  if (source.isEmpty) return const MessageLinkScan(text: '', links: []);

  final spans = <_Span>[];
  final links = <MessageLink>[];
  final seen = <String>{};

  void record(String url, int start, int end) {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) return;
    spans.add(_Span(start, end));
    if (seen.add(url)) links.add(MessageLink(url: url, uri: uri));
  }

  String? urlAt(int at) {
    final match = _url.matchAsPrefix(source, at);
    if (match == null) return null;
    var raw = match[0]!;
    while (raw.isNotEmpty) {
      final last = raw[raw.length - 1];
      if ('.,;:!?'.contains(last)) {
        raw = raw.substring(0, raw.length - 1);
        continue;
      }
      if (last == ')' && ')'.allMatches(raw).length > '('.allMatches(raw).length) {
        raw = raw.substring(0, raw.length - 1);
        continue;
      }
      if (last == ']' && ']'.allMatches(raw).length > '['.allMatches(raw).length) {
        raw = raw.substring(0, raw.length - 1);
        continue;
      }
      if (last == '*' || last == '~') {
        raw = raw.substring(0, raw.length - 1);
        continue;
      }
      break;
    }
    return raw.isEmpty ? null : raw;
  }

  /// The destination of a markdown link, without its optional <angle> wrapper
  /// or title. Null unless it is an absolute http(s) URL.
  String? linkTarget(String raw) {
    var url = raw.trim();
    if (url.startsWith('<') && url.endsWith('>')) url = url.substring(1, url.length - 1).trim();
    final space = RegExp(r'\s').firstMatch(url);
    if (space != null) url = url.substring(0, space.start);
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) return null;
    return url;
  }

  bool lineStart(int at) => at == 0 || source.codeUnitAt(at - 1) == 0x0A;

  int lineEnd(int at) {
    final end = source.indexOf('\n', at);
    return end < 0 ? source.length : end;
  }

  var i = 0;
  while (i < source.length) {
    if (markdown) {
      if (lineStart(i)) {
        final end = lineEnd(i);
        final line = source.substring(i, end);

        final fence = _fenceOpening.firstMatch(line);
        if (fence != null) {
          final marker = fence.group(1)!;
          final close = RegExp('^[ \\t]{0,3}${RegExp.escape(marker[0])}{${marker.length},}[ \\t]*\$');
          var next = end < source.length ? end + 1 : source.length;
          var blockEnd = source.length;
          while (next < source.length) {
            final closeEnd = lineEnd(next);
            if (close.hasMatch(source.substring(next, closeEnd))) {
              blockEnd = closeEnd < source.length ? closeEnd + 1 : source.length;
              break;
            }
            next = closeEnd < source.length ? closeEnd + 1 : source.length;
          }
          i = blockEnd;
          continue;
        }

        if (line.startsWith('\t') || line.startsWith('    ') || _referenceDefinition.hasMatch(line)) {
          i = end < source.length ? end + 1 : source.length;
          continue;
        }
      }

      final char = source[i];

      // Backslash-escaped punctuation is text; do not start a URL after it.
      if (char == '\\' && i + 1 < source.length) {
        i += 2;
        continue;
      }

      // Inline code: the run of backticks that closes it matches its length.
      if (char == '`') {
        var runEnd = i;
        while (runEnd < source.length && source[runEnd] == '`') {
          runEnd++;
        }
        final width = runEnd - i;
        var at = runEnd;
        while (at < source.length) {
          final open = source.indexOf('`', at);
          if (open < 0) break;
          var close = open;
          while (close < source.length && source[close] == '`') {
            close++;
          }
          if (close - open == width) {
            at = close;
            break;
          }
          at = close;
        }
        if (at > runEnd) {
          i = at;
          continue;
        }
      }

      if (char == '[' || (char == '!' && i + 1 < source.length && source[i + 1] == '[')) {
        final authored = _inlineLink.matchAsPrefix(source, i);
        if (authored != null) {
          final isImage = authored[0]!.startsWith('!');
          final target = isImage ? null : linkTarget(authored[2]!);
          // Chat replies often write `[http://host/path](http://host/path)`.
          // That label is just the URL, so treat it like a bare URL. A
          // worded label ("[说明](…)" or "[见第 3 节](…)") carries meaning and
          // stays in the sentence as authored.
          if (target != null && authored[1]!.trim() == target) {
            record(target, i, authored.end);
          }
          i = authored.end;
          continue;
        }
      }

      if (char == '<') {
        final autolink = _angleUrl.matchAsPrefix(source, i);
        if (autolink != null) {
          final raw = autolink[0]!;
          record(raw.substring(1, raw.length - 1), i, autolink.end);
          i = autolink.end;
          continue;
        }
        final tag = _htmlTag.matchAsPrefix(source, i);
        if (tag != null) {
          i = tag.end;
          continue;
        }
      }
    }

    // A URL that is part of an ASCII word (abc://… has no such prefix, but
    // xhttps://…) is not a link the reader can tap.
    final previous = i == 0 ? null : source.codeUnitAt(i - 1);
    final inWord =
        previous != null &&
        ((previous >= 0x30 && previous <= 0x39) ||
            (previous >= 0x41 && previous <= 0x5A) ||
            (previous >= 0x61 && previous <= 0x7A));
    final url = inWord ? null : urlAt(i);
    if (url != null) {
      record(url, i, i + url.length);
      i += url.length;
      continue;
    }

    i++;
  }

  if (spans.isEmpty) return MessageLinkScan(text: source, links: const []);
  return MessageLinkScan(text: _withoutLinks(source, spans), links: List.unmodifiable(links));
}

/// Drop the lifted spans, then tidy only the lines that actually changed.
String _withoutLinks(String source, List<_Span> spans) {
  final out = StringBuffer();
  var at = 0;
  for (final span in spans) {
    out.write(source.substring(at, span.start));
    at = span.end;
  }
  out.write(source.substring(at));

  final before = source.split('\n');
  final after = out.toString().split('\n');
  final kept = <String>[];
  for (var i = 0; i < after.length; i++) {
    var line = after[i];
    if (line != before[i]) {
      line = line.replaceAll(RegExp(r'[ \t]{2,}'), ' ').trimRight();
      // The URL was the whole item: leave no empty bullet or a blank line.
      if (line.trim().isEmpty || RegExp(r'^[ \t]*([-*+]|\d+\.)[ \t]*$').hasMatch(line)) continue;
      line = line.replaceAll(RegExp(r'[ \t]+(?=[，。；：！？、）】》])'), '');
    }
    kept.add(line);
  }
  return kept.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// One card for every link in a message. Its rows are the tap target (44
/// high at least); the card is stretched to the message's text width.
class MessageLinkCard extends StatefulWidget {
  const MessageLinkCard({super.key, required this.links, this.collapsed = 3});

  final List<MessageLink> links;

  /// More than this many rows fold behind one 「展开全部」 key.
  final int collapsed;

  @override
  State<MessageLinkCard> createState() => _MessageLinkCardState();
}

class _MessageLinkCardState extends State<MessageLinkCard> {
  /// Long enough to read the receipt, short enough that the next tap is not
  /// still showing it.
  static const _copiedFor = Duration(milliseconds: 1400);

  bool _expanded = false;
  int? _copiedIndex;
  Timer? _copiedReset;

  @override
  void dispose() {
    _copiedReset?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(MessageLinkCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    var changed = oldWidget.links.length != widget.links.length;
    for (var i = 0; !changed && i < widget.links.length; i++) {
      changed = oldWidget.links[i].url != widget.links[i].url;
    }
    if (changed) {
      _expanded = false;
      _copiedReset?.cancel();
      _copiedReset = null;
      _copiedIndex = null;
    }
  }

  Future<void> _copy(int index) async {
    await copyMessage(context, widget.links[index].url, toast: false);
    if (!mounted) return;
    setState(() => _copiedIndex = index);
    _copiedReset?.cancel();
    _copiedReset = Timer(_copiedFor, () {
      _copiedReset = null;
      if (mounted) setState(() => _copiedIndex = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final surfaces = DshSurfaces.of(context);
    final theme = Theme.of(context);
    final links = widget.links;
    final shown = _expanded ? links : links.take(widget.collapsed).toList();
    final hasHidden = links.length > widget.collapsed;
    final copiedIndex = _copiedIndex;
    final copied = copiedIndex != null && copiedIndex < links.length;

    // The card itself is the receipt: its edge and fill turn green in place
    // for a moment, then settle back. No floating bar covering the composer.
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: copied ? 1 : 0),
      duration: AppMotion.of(context, AppMotion.quick),
      curve: Curves.easeOut,
      builder: (context, ack, _) {
        final fill = Color.lerp(surfaces.card.fallbackFill, colors.successContainer.withValues(alpha: 0.55), ack)!;
        final edge = Color.lerp(surfaces.card.hairline, Color.lerp(colors.successContainer, colors.success, 0.3), ack)!;
        final rule = Color.lerp(surfaces.card.hairline, colors.success.withValues(alpha: 0.18), ack)!;
        return Material(
          color: fill,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: edge),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 12, 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.chatLinkCardTitle(links.length),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.textTertiary,
                          fontWeight: FontWeight.w600,
                          letterSpacing: .3,
                          height: 1.3,
                        ),
                      ),
                    ),
                    AnimatedSwitcher(
                      duration: AppMotion.of(context, AppMotion.quick),
                      child: copied
                          ? Semantics(
                              key: const ValueKey('link-card-copied'),
                              liveRegion: true,
                              label: l10n.commonCopied,
                              excludeSemantics: true,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(AppIcons.success, size: 12, color: colors.success),
                                  const SizedBox(width: 3),
                                  Text(
                                    l10n.commonCopied,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.success,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 11,
                                      height: 1.3,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : const SizedBox.shrink(key: ValueKey('link-card-idle')),
                    ),
                  ],
                ),
              ),
              for (var index = 0; index < shown.length; index++) ...[
                if (index > 0) Divider(height: 1, thickness: 1, indent: 12, endIndent: 12, color: rule),
                _LinkRow(link: shown[index], copied: index == copiedIndex, onCopy: () => _copy(index)),
              ],
              if (hasHidden) ...[
                Divider(height: 1, thickness: 1, indent: 12, endIndent: 12, color: rule),
                _ExpandRow(
                  label: _expanded ? l10n.commonCollapse : l10n.chatLinkCardShowAll,
                  onTap: () => setState(() => _expanded = !_expanded),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.link, required this.copied, required this.onCopy});

  final MessageLink link;
  final bool copied;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;

    return Semantics(
      button: true,
      label: '${l10n.commonOpen} ${link.host}${link.detail}',
      excludeSemantics: true,
      onTap: () => _openLink(link),
      onLongPress: onCopy,
      child: InkWell(
        onTap: () => _openLink(link),
        onLongPress: onCopy,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(AppIcons.web, size: 18, color: primary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        link.host,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.25),
                      ),
                      Text(
                        link.detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.textTertiary,
                          fontSize: 12.5,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.quick),
                  child: copied
                      ? Container(
                          key: const ValueKey('link-card-tick'),
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(color: colors.successContainer, shape: BoxShape.circle),
                          child: Icon(AppIcons.done, size: 13, color: colors.success),
                        )
                      : Icon(AppIcons.openLink, key: const ValueKey('link-card-open'), size: 17, color: primary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ExpandRow extends StatelessWidget {
  const _ExpandRow({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Center(
          child: Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}

void _openLink(MessageLink link) {
  final uri = link.uri;
  if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) return;
  unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
}
