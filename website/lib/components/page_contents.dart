import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';
import 'package:jaspr_content/jaspr_content.dart';

/// Builds the "On this page" links relative to the site's base path.
///
/// The links of [TableOfContents] start at the root of the domain, so they
/// leave the site when it is served below a path, as on GitHub Pages.
class PageContentsExtension implements PageExtension {
  const PageContentsExtension();

  @override
  Future<List<Node>> apply(Page page, List<Node> nodes) async {
    final result = await const TableOfContentsExtension().apply(page, nodes);
    if (page.data['toc'] case final TableOfContents toc) {
      page.apply(
        data: <String, Object?>{'toc': _PageContents(toc.entries, page.url)},
      );
    }
    return result;
  }
}

class _PageContents extends TableOfContents {
  const _PageContents(super.entries, this.url);

  final String url;

  /// The page's own address, with the slash that GitHub Pages redirects to,
  /// so that a link scrolls instead of loading the page again.
  String get _page {
    final path = url.replaceAll(RegExp(r'^/+|/+$'), '');
    return path.isEmpty ? './' : '$path/';
  }

  @override
  Component build() => ul(_items(entries, 0).toList());

  Iterable<Component> _items(List<TocEntry> entries, int depth) sync* {
    for (final entry in entries) {
      yield li(
        styles: Styles(padding: Padding.only(left: (0.75 * depth).em)),
        <Component>[
          a(href: '$_page#${entry.id}', <Component>[
            Component.text(entry.text),
          ]),
        ],
      );
      yield* _items(entry.children, depth + 1);
    }
  }
}
