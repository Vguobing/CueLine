import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:material_ui/material_ui.dart';

import '../app/debug_scenario.dart';
import '../app/settings_store.dart';
import '../app/theme.dart';
import '../data/script_repository.dart';
import '../models/script_item.dart';
import 'script_decoder.dart';
import 'script_editor_page.dart';

/// 文稿页（对应 iOS `LibraryView`，V0.0.048 改名「文稿」）：
/// - 整行点按 = 进编辑页；行尾「▶ 提词」= 直接用这篇开拍
/// - 左滑编辑 / 删除（蓝 / 红），长按菜单作为补充入口
/// - 搜索常驻；空库 / 搜索无结果都有空态
/// - 右上角 +：新建空白文稿 / 导入 .txt / .md 文件
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.settings,
    required this.repo,
    required this.onOpenPrompter,
  });

  final SettingsStore settings;
  final ScriptRepository repo;

  /// 行尾「▶ 提词」/ 编辑页「▶ 开始提词」：设为当前提词稿并切到拍摄页
  final void Function(ScriptItem item) onOpenPrompter;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final TextEditingController _search = TextEditingController();
  String _searchText = '';
  ScriptItem? _pendingPrompterItem;

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      if (_search.text != _searchText) setState(() => _searchText = _search.text);
    });
    if (DebugScenario.isOn('editor')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.repo.items.isEmpty) return;
        _edit(widget.repo.items.first);
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<ScriptItem> get _filtered {
    final items = widget.repo.items;
    final q = _searchText.trim().toLowerCase();
    if (q.isEmpty) return items;
    return items
        .where((e) => e.title.toLowerCase().contains(q) || e.content.toLowerCase().contains(q))
        .toList();
  }

  // MARK: - 操作

  Future<void> _addNew() async {
    final item = widget.repo.add(title: '', content: '');
    await _openEditor(item, isNew: true);
  }

  Future<void> _edit(ScriptItem item) async {
    await _openEditor(item, isNew: false);
  }

  Future<void> _openEditor(ScriptItem item, {required bool isNew}) async {
    _pendingPrompterItem = null;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ScriptEditorPage(
          item: item,
          repo: widget.repo,
          isNew: isNew,
          onStartPrompt: (saved) => _pendingPrompterItem = saved,
        ),
      ),
    );
    if (!mounted) return;
    final pending = _pendingPrompterItem;
    _pendingPrompterItem = null;
    if (pending != null) {
      widget.onOpenPrompter(pending);
    }
  }

  void _delete(ScriptItem item) {
    // 删的是正在提词的稿子：清掉 lastScriptID，拍摄页自动回落「选择一篇文稿开始提词」列表
    if (widget.settings.lastScriptID == item.id) {
      widget.settings.setLastScriptID('');
    }
    widget.repo.delete(item);
  }

  void _openInPrompter(ScriptItem item) {
    widget.onOpenPrompter(item);
  }

  Future<void> _importFile() async {
    try {
      const typeGroup = XTypeGroup(label: '文稿', extensions: ['txt', 'md']);
      final XFile? file = await openFile(acceptedTypeGroups: const [typeGroup]);
      if (file == null || !mounted) return;
      final Uint8List bytes = await file.readAsBytes();
      final text = decodeScriptBytes(bytes);
      if (!mounted) return;
      if (text == null) {
        _showImportError('无法识别的文件编码（支持 UTF-8 / UTF-16 / GBK）');
        return;
      }
      String name = file.name;
      final dot = name.lastIndexOf('.');
      if (dot > 0) name = name.substring(0, dot);
      widget.repo.add(title: name, content: text);
    } catch (e) {
      if (!mounted) return;
      _showImportError('无法读取文件：$e');
    }
  }

  void _showImportError(String message) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2E),
        title: const Text('导入失败', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        content: Text(message, style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('好'),
          ),
        ],
      ),
    );
  }

  Future<void> _showRowMenu(ScriptItem item, Offset globalPosition) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(globalPosition & const Size(1, 1), Offset.zero & overlay.size),
      color: const Color(0xFF2C2C2E),
      items: const [
        PopupMenuItem(value: 'edit', child: Row(children: [Icon(Icons.edit, size: 18), SizedBox(width: 10), Text('编辑')])),
        PopupMenuItem(value: 'delete', child: Row(children: [Icon(Icons.delete_outline, size: 18, color: Colors.red), SizedBox(width: 10), Text('删除', style: TextStyle(color: Colors.red))])),
      ],
    );
    if (!mounted) return;
    if (selected == 'edit') {
      await _edit(item);
    } else if (selected == 'delete') {
      _delete(item);
    }
  }

  // MARK: - build

  @override
  Widget build(BuildContext context) {
    final bottomInset = ScreenInsets.bottom(context);
    return Material(
      color: Colors.black,
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: widget.repo,
          builder: (context, _) {
            final scripts = widget.repo.items;
            final filtered = _filtered;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(context),
                _searchBar(),
                const SizedBox(height: 12),
                Expanded(
                  child: scripts.isEmpty
                      ? const _EmptyState(
                          icon: Icons.description_outlined,
                          title: '还没有文稿',
                          subtitle: '点右上角 + 新建或导入',
                        )
                      : filtered.isEmpty
                          ? const _EmptyState(
                              icon: Icons.search,
                              title: '没有匹配的文稿',
                              subtitle: '换个关键词试试',
                            )
                          : _scriptList(filtered),
                ),
                SizedBox(height: RootChrome.bottomBarHeight + bottomInset),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 大标题导航栏（对应 iOS NavigationStack 大标题 + 工具栏右上角「+」）：
  /// 第一行右侧「+」，第二行大标题「文稿」，其下常驻搜索栏
  Widget _header(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _AddMenuButton(
                onNew: _addNew,
                onImport: _importFile,
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.only(left: 4),
            child: Text(
              '文稿',
              style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Widget _searchBar() {
    return Container(
      height: 40,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.search, size: 19, color: Colors.white.withValues(alpha: 0.55)),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              key: const Key('librarySearch'),
              controller: _search,
              style: const TextStyle(fontSize: 17, color: Colors.white),
              decoration: InputDecoration(
                hintText: '搜索文稿',
                hintStyle: TextStyle(fontSize: 17, color: Colors.white.withValues(alpha: 0.45)),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          if (_searchText.isNotEmpty)
            GestureDetector(
              onTap: () => _search.clear(),
              child: Icon(Icons.cancel, size: 17, color: Colors.white.withValues(alpha: 0.4)),
            ),
        ],
      ),
    );
  }

  Widget _scriptList(List<ScriptItem> filtered) {
    return SlidableAutoCloseBehavior(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1E),
              borderRadius: BorderRadius.circular(14),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < filtered.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 0.5,
                      thickness: 0.5,
                      indent: 16,
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                  _row(filtered[i]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(ScriptItem item) {
    return Slidable(
      key: ValueKey('scriptRow-${item.id}'),
      endActionPane: ActionPane(
        motion: const DrawerMotion(),
        extentRatio: 0.44,
        children: [
          SlidableAction(
            onPressed: (_) => _edit(item),
            backgroundColor: const Color(0xFF0A84FF),
            foregroundColor: Colors.white,
            icon: Icons.edit,
            label: '编辑',
          ),
          SlidableAction(
            onPressed: (_) => _delete(item),
            backgroundColor: const Color(0xFFFF453A),
            foregroundColor: Colors.white,
            icon: Icons.delete,
            label: '删除',
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: _PressableRow(
                key: const Key('scriptRow'),
                onTap: () => _edit(item),
                onLongPress: (pos) => _showRowMenu(item, pos),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        scriptPreview(item.content),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15, color: Colors.white.withValues(alpha: 0.55)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _PromptPill(onTap: () => _openInPrompter(item)),
          ],
        ),
      ),
    );
  }
}

/// 预览：换行压成空格、去掉空行，最多 40 字后加省略号；空稿显示「暂无内容」
String scriptPreview(String content) {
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

/// 整行按压反馈：高亮 + 轻微缩放（对应 iOS `ScriptRowButtonStyle`）
class _PressableRow extends StatefulWidget {
  const _PressableRow({
    super.key,
    required this.onTap,
    required this.onLongPress,
    required this.child,
  });

  final VoidCallback onTap;
  final void Function(Offset globalPosition) onLongPress;
  final Widget child;

  @override
  State<_PressableRow> createState() => _PressableRowState();
}

class _PressableRowState extends State<_PressableRow> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      onLongPressStart: (details) => widget.onLongPress(details.globalPosition),
      child: AnimatedScale(
        scale: _pressed ? 0.985 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: _pressed ? CueLineColors.accentRed.withValues(alpha: 0.14) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// 行尾「▶ 提词」小胶囊
class _PromptPill extends StatelessWidget {
  const _PromptPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '提词',
      hint: '直接开始提词',
      child: GestureDetector(
        key: const Key('scriptRowPrompt'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 30,
          padding: const EdgeInsets.only(left: 9, right: 11),
          decoration: BoxDecoration(
            color: CueLineColors.accentRed.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: CueLineColors.accentRed.withValues(alpha: 0.46), width: 1),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.play_arrow, size: 12, color: CueLineColors.promptLabel),
              SizedBox(width: 3),
              Text(
                '提词',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                  color: CueLineColors.promptLabel,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 右上角「+」圆钮 + 菜单：新建空白文稿 / 导入 .txt / .md 文件
class _AddMenuButton extends StatelessWidget {
  const _AddMenuButton({required this.onNew, required this.onImport});

  final VoidCallback onNew;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      key: const Key('libraryAddMenu'),
      tooltip: '新建或导入',
      color: const Color(0xFF2C2C2E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onSelected: (v) {
        if (v == 'new') {
          onNew();
        } else {
          onImport();
        }
      },
      itemBuilder: (context) => const [
        PopupMenuItem(
          value: 'new',
          child: Row(children: [
            Icon(Icons.edit_square, size: 18),
            SizedBox(width: 10),
            Text('新建空白文稿'),
          ]),
        ),
        PopupMenuItem(
          value: 'import',
          child: Row(children: [
            Icon(Icons.file_download_outlined, size: 18),
            SizedBox(width: 10),
            Text('导入 .txt / .md 文件'),
          ]),
        ),
      ],
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10), width: 1),
        ),
        alignment: Alignment.center,
        child: const Icon(Icons.add, size: 24, color: Colors.white),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.title, required this.subtitle});

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 44, color: Colors.white.withValues(alpha: 0.3)),
          const SizedBox(height: 12),
          Text(title, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.85))),
          const SizedBox(height: 6),
          Text(subtitle, style: TextStyle(fontSize: 14, color: Colors.white.withValues(alpha: 0.5))),
        ],
      ),
    );
  }
}
