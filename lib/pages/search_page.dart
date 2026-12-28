import 'package:fluent_reader_lite/components/list_tile_group.dart';
import 'package:fluent_reader_lite/components/my_list_tile.dart';
import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/design_tokens.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

/// Standalone search page, modelled on IT之家's: a search field in the top bar
/// plus a persistent search-history list below. No trending tags (no data
/// source). Pops the chosen keyword back to the article list, which performs
/// the actual feed search.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final TextEditingController _controller;
  late List<String> _history;
  bool _hasText = false;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // ModalRoute.of reads an InheritedWidget, which is illegal in initState
    // (asserts in debug/profile). Initialize on the first dependency pass.
    if (_initialized) return;
    _initialized = true;
    final args = ModalRoute.of(context)?.settings.arguments;
    _controller = TextEditingController(text: args is String ? args : '');
    _hasText = _controller.text.trim().isNotEmpty;
    _history = Store.getSearchHistory();
  }

  @override
  void dispose() {
    if (_initialized) _controller.dispose();
    super.dispose();
  }

  void _submit(String raw) {
    final keyword = raw.trim();
    if (keyword.isEmpty) return;
    Store.addSearchHistory(keyword);
    Navigator.of(context).pop(keyword);
  }

  void _clearHistory() {
    setState(() {
      Store.clearSearchHistory();
      _history = <String>[];
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ReaderPageScaffold(
      // Keep the body full-height when the keyboard opens: the history list
      // must not collapse to zero height behind it.
      resizeToAvoidBottomInset: false,
      backgroundColor: MyColors.background,
      navigationBar: CupertinoNavigationBar(
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          child: const Icon(CupertinoIcons.back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        middle: CupertinoTextField(
          controller: _controller,
          autofocus: true,
          placeholder: s.search,
          textInputAction: TextInputAction.search,
          clearButtonMode: OverlayVisibilityMode.editing,
          onChanged: (v) => setState(() => _hasText = v.trim().isNotEmpty),
          onSubmitted: _submit,
          prefix: Padding(
            padding: const EdgeInsetsDirectional.only(start: 8, end: 4),
            child: Icon(
              CupertinoIcons.search,
              size: 18,
              color: CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
          ),
        ),
        trailing: _hasText
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                child: Text(s.search),
                onPressed: () => _submit(_controller.text),
              )
            : _history.isNotEmpty
                ? CupertinoButton(
                    padding: EdgeInsets.zero,
                    child: Icon(
                      CupertinoIcons.trash,
                      semanticLabel: s.clearAll,
                    ),
                    onPressed: _clearHistory,
                  )
                : null,
      ),
      child: SafeArea(
        top: false,
        child: _history.isEmpty
            ? const SizedBox.shrink()
            : ListView(
                padding: EdgeInsets.zero,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          s.searchHistory,
                          style: TextStyle(
                            fontSize: 13,
                            color: CupertinoColors.secondaryLabel
                                .resolveFrom(context),
                          ),
                        ),
                        CupertinoButton(
                          padding: EdgeInsets.zero,
                          child: Text(
                            s.clearAll,
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.accent.resolveFrom(context),
                            ),
                          ),
                          onPressed: _clearHistory,
                        ),
                      ],
                    ),
                  ),
                  ListTileGroup(
                    _history
                        .map(
                          (keyword) => MyListTile(
                            title: Text(
                              keyword,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => _submit(keyword),
                          ),
                        )
                        .toList(),
                  ),
                ],
              ),
      ),
    );
  }
}
