import 'package:material_ui/material_ui.dart';

import '../data/script_repository.dart';
import '../models/script_item.dart';

/// 文稿编辑页（对应 iOS `ScriptEditorView`）：标题 + 正文 + 底部红色主按钮「▶ 开始提词」。
/// - 「保存」：保存（标题空 → 未命名稿件）→ 返回列表
/// - 「取消」/ 返回手势：新建草稿没保存时删除空壳（不留「未命名稿件」垃圾）
/// - 「▶ 开始提词」：先保存（新建草稿也存）→ onStartPrompt 回调 → 关闭编辑页
class ScriptEditorPage extends StatefulWidget {
  const ScriptEditorPage({
    super.key,
    required this.item,
    required this.repo,
    this.isNew = false,
    this.onStartPrompt,
  });

  final ScriptItem item;
  final ScriptRepository repo;
  final bool isNew;
  final void Function(ScriptItem item)? onStartPrompt;

  @override
  State<ScriptEditorPage> createState() => _ScriptEditorPageState();
}

class _ScriptEditorPageState extends State<ScriptEditorPage> {
  late final TextEditingController _title;
  late final TextEditingController _content;
  bool _didSave = false;
  bool _didDiscard = false;

  @override
  void initState() {
    super.initState();
    // 新建草稿标题从空开始（占位符「标题」），保存时为空才回落「未命名稿件」
    _title = TextEditingController(text: widget.isNew ? '' : widget.item.title);
    _content = TextEditingController(text: widget.item.content);
    _content.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  String get _trimmedTitle => _title.text.trim();

  /// 保存（校验 + 显式落盘）：成功置 _didSave 并返回 true
  bool _persist() {
    try {
      final t = _trimmedTitle;
      widget.item.title = t.isEmpty ? '未命名稿件' : t;
      widget.item.content = _content.text;
      widget.repo.save(widget.item);
      _didSave = true;
      return true;
    } catch (e) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('保存失败：$e')));
      return false;
    }
  }

  void _save() {
    if (_didSave) return; // 快速连点「保存」只生效一次
    if (!_persist()) return;
    Navigator.of(context).pop(true);
  }

  /// 「▶ 开始提词」：先保存 → 通知列表 → 关闭编辑页
  void _saveAndStartPrompt() {
    if (_didSave) return;
    if (!_persist()) return;
    widget.onStartPrompt?.call(widget.item);
    Navigator.of(context).pop(true);
  }

  void _cancel() {
    _discardDraftIfNeeded();
    Navigator.of(context).pop(false);
  }

  void _discardDraftIfNeeded() {
    if (!widget.isNew || _didSave || _didDiscard) return;
    _didDiscard = true;
    widget.repo.delete(widget.item);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _discardDraftIfNeeded();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _topBar(context),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    _fieldCard(
                      child: TextField(
                        key: const Key('editorTitle'),
                        controller: _title,
                        style: const TextStyle(fontSize: 17, color: Colors.white),
                        decoration: InputDecoration(
                          hintText: '标题',
                          hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 17),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 8),
                      child: Text(
                        '正文（可直接粘贴）',
                        style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.55)),
                      ),
                    ),
                    _fieldCard(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 320),
                        child: TextField(
                          key: const Key('editorContent'),
                          controller: _content,
                          maxLines: null,
                          minLines: 14,
                          keyboardType: TextInputType.multiline,
                          style: TextStyle(fontSize: 17, height: 1.35, color: Colors.white.withValues(alpha: 0.92)),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 4, top: 10),
                      child: Text(
                        '${_content.text.runes.length} 字 · 分段以空行分隔',
                        style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.55)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: _startPromptBar(),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            left: 4,
            child: TextButton(
              key: const Key('editorCancel'),
              onPressed: _cancel,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white.withValues(alpha: 0.9),
                textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w400),
              ),
              child: const Text('取消'),
            ),
          ),
          const Text('编辑稿件', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white)),
          Positioned(
            right: 4,
            child: TextButton(
              key: const Key('editorSave'),
              onPressed: _save,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
              child: const Text('保存'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fieldCard({required Widget child, EdgeInsetsGeometry padding = const EdgeInsets.all(14)}) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }

  /// 底部主按钮「▶ 开始提词」：保存后直接进场拍摄
  Widget _startPromptBar() {
    return Container(
      padding: const EdgeInsets.only(left: 16, right: 16, top: 8, bottom: 10),
      decoration: BoxDecoration(
        color: const Color(0xF21C1C1E),
        border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.06), width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: GestureDetector(
          key: const Key('editorStartPrompt'),
          behavior: HitTestBehavior.opaque,
          onTap: _saveAndStartPrompt,
          child: Container(
            height: 50,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(25),
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color.fromARGB(255, 255, 102, 87), Color.fromARGB(255, 230, 59, 46)],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 1),
              boxShadow: [
                BoxShadow(
                  color: const Color.fromARGB(255, 230, 59, 46).withValues(alpha: 0.45),
                  blurRadius: 10,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.play_arrow, size: 15, color: Colors.white),
                SizedBox(width: 7),
                Text(
                  '开始提词',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 0.8, color: Colors.white),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
