import 'package:material_ui/material_ui.dart';

import '../app/chrome_state.dart';
import '../app/settings_store.dart';
import '../app/theme.dart';
import '../data/script_repository.dart';
import 'prompter_page.dart';

/// 「拍摄」Tab（对应 iOS `PrompterTabView`，底栏最左）：无选中文稿时给引导；
/// 有文稿（从文稿页进入过 / 上次选中的还在）直接进拍摄页。
class PrompterTabPage extends StatelessWidget {
  const PrompterTabPage({
    super.key,
    required this.settings,
    required this.repo,
    required this.chrome,
    required this.isActive,
  });

  final SettingsStore settings;
  final ScriptRepository repo;
  final ChromeState chrome;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([settings, repo]),
      builder: (context, _) {
        final item = repo.byId(settings.lastScriptID);
        if (item != null) {
          return PrompterPage(
            key: ValueKey('prompter-${item.id}'),
            item: item,
            settings: settings,
            repo: repo,
            chrome: chrome,
            isActive: isActive,
          );
        }
        return _SelectScriptPage(
          repo: repo,
          onSelect: (id) => settings.setLastScriptID(id),
        );
      },
    );
  }
}

/// 没有选中文稿时的引导列表：「选择一篇文稿开始提词」
class _SelectScriptPage extends StatelessWidget {
  const _SelectScriptPage({required this.repo, required this.onSelect});

  final ScriptRepository repo;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final bottomInset = ScreenInsets.bottom(context);
    final items = repo.items;
    return ColoredBox(
      color: Colors.black,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: RootChrome.bottomBarHeight + bottomInset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Text(
                  '拍摄',
                  style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: Colors.white.withValues(alpha: 0.95)),
                ),
              ),
              if (items.isEmpty)
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.description_outlined, size: 44, color: Colors.white.withValues(alpha: 0.35)),
                        const SizedBox(height: 12),
                        Text(
                          '请先在「文稿」添加文稿',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.85)),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
                        child: Text(
                          '选择一篇文稿开始提词',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.5)),
                        ),
                      ),
                      for (final item in items)
                        InkWell(
                          key: Key('pickScript-${item.id}'),
                          onTap: () => onSelect(item.id),
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08), width: 0.5),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _preview(item.content),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.55)),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static String _preview(String content) {
    final flat = content
        .split(RegExp(r'\r\n|\r|\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .join(' ');
    if (flat.isEmpty) return '暂无内容';
    final runes = flat.runes.toList();
    if (runes.length > 40) {
      return '${String.fromCharCodes(runes.take(40))}…';
    }
    return flat;
  }
}
