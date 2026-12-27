import 'package:cueline/app/app.dart';
import 'package:cueline/app/settings_store.dart';
import 'package:cueline/data/script_repository.dart';
import 'package:cueline/settings/settings_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'test_helpers.dart';

Future<void> pumpApp(WidgetTester tester, SettingsStore store, ScriptRepository repo) async {
  await tester.pumpWidget(CueLineApp(settings: store, repo: repo));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('默认页是拍摄（tab 1，D1）：无选中文稿时显示选稿引导 + 自绘底栏三项', (tester) async {
    final (store, repo) = await makeDeps();
    usePhoneSurface(tester);
    await pumpApp(tester, store, repo);
    expect(find.text('选择一篇文稿开始提词'), findsOneWidget);
    expect(repo.items.length, 2, reason: '首次启动预置两篇示例稿');
    expect(find.byKey(Key('pickScript-${repo.items.first.id}')), findsOneWidget);
    // 底部固定栏：拍摄 / 文稿 / 设置
    expect(find.byKey(const Key('tabShoot')), findsOneWidget);
    expect(find.byKey(const Key('tabScripts')), findsOneWidget);
    expect(find.byKey(const Key('tabSettings')), findsOneWidget);
    // 点选稿引导行 → 进入拍摄页
    await tester.tap(find.byKey(Key('pickScript-${repo.items.first.id}')));
    await tester.pumpAndSettle();
    expect(store.lastScriptID, repo.items.first.id);
    expect(find.byKey(const Key('jumpUp')), findsOneWidget);
    expect(find.byKey(const Key('recordButton')), findsOneWidget);
  });

  testWidgets('底栏切换：文稿页显示示例稿、搜索过滤、无结果空态；设置页显示版本', (tester) async {
    final (store, repo) = await makeDeps();
    usePhoneSurface(tester);
    await pumpApp(tester, store, repo);

    await tester.tap(find.byKey(const Key('tabScripts')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('librarySearch')), findsOneWidget);
    expect(find.text('示例：产品介绍口播'), findsOneWidget);
    expect(find.text('示例：即兴测试稿（短句）'), findsOneWidget);
    expect(find.byKey(const Key('scriptRowPrompt')), findsNWidgets(2));

    await tester.enterText(find.byKey(const Key('librarySearch')), '即兴');
    await tester.pump();
    expect(find.text('示例：产品介绍口播'), findsNothing);
    expect(find.text('示例：即兴测试稿（短句）'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('librarySearch')), '不存在的关键词xyz');
    await tester.pump();
    expect(find.text('没有匹配的文稿'), findsOneWidget);
    expect(find.text('换个关键词试试'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('librarySearch')), '');
    await tester.pump();

    await tester.tap(find.byKey(const Key('tabSettings')));
    await tester.pumpAndSettle();
    expect(find.text('显示与排版'), findsOneWidget);
    expect(find.byKey(const Key('slider-字号')), findsOneWidget);

    // 回到拍摄
    await tester.tap(find.byKey(const Key('tabShoot')));
    await tester.pumpAndSettle();
    expect(find.text('选择一篇文稿开始提词'), findsOneWidget);
  });

  testWidgets('文稿页：新建草稿取消 → 草稿不留；新建空标题保存 → 未命名稿件；编辑已有稿 → 保存并置顶', (tester) async {
    final (store, repo) = await makeDeps();
    usePhoneSurface(tester);
    await pumpApp(tester, store, repo);
    await tester.tap(find.byKey(const Key('tabScripts')));
    await tester.pumpAndSettle();
    final countBefore = repo.items.length;

    // 新建 → 取消：草稿被丢弃
    await tester.tap(find.byKey(const Key('libraryAddMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建空白文稿'));
    await tester.pumpAndSettle();
    expect(find.text('编辑稿件'), findsOneWidget);
    expect(find.byKey(const Key('editorTitle')), findsOneWidget);
    expect(find.byKey(const Key('editorContent')), findsOneWidget);
    expect(find.byKey(const Key('editorStartPrompt')), findsOneWidget);
    await tester.tap(find.byKey(const Key('editorCancel')));
    await tester.pumpAndSettle();
    expect(find.text('编辑稿件'), findsNothing);
    expect(repo.items.length, countBefore, reason: '新建后取消：草稿删除');

    // 新建 → 只写正文 → 保存：标题回落「未命名稿件」
    await tester.tap(find.byKey(const Key('libraryAddMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建空白文稿'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('editorContent')), '第一句话。第二句话。');
    await tester.pump();
    expect(find.text('10 字 · 分段以空行分隔'), findsOneWidget);
    await tester.tap(find.byKey(const Key('editorSave')));
    await tester.pumpAndSettle();
    expect(find.text('编辑稿件'), findsNothing);
    expect(repo.items.length, countBefore + 1);
    expect(repo.items.first.title, '未命名稿件');
    expect(repo.items.first.content, '第一句话。第二句话。');
    expect(find.text('未命名稿件'), findsOneWidget);

    // 编辑已有稿（点整行进编辑页）
    await tester.tap(find.byKey(const Key('scriptRow')).first);
    await tester.pumpAndSettle();
    expect(find.text('编辑稿件'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('editorTitle')), '我的新稿');
    await tester.enterText(find.byKey(const Key('editorContent')), '改过的正文内容。');
    await tester.pump();
    await tester.tap(find.byKey(const Key('editorSave')));
    await tester.pumpAndSettle();
    expect(repo.items.first.title, '我的新稿');
    expect(repo.items.first.content, '改过的正文内容。');
    expect(find.text('我的新稿'), findsOneWidget);
  });

  testWidgets('文稿页：行尾「▶ 提词」设为当前稿并切到拍摄页（底栏三键仍在）', (tester) async {
    final (store, repo) = await makeDeps();
    usePhoneSurface(tester);
    await pumpApp(tester, store, repo);
    await tester.tap(find.byKey(const Key('tabScripts')));
    await tester.pumpAndSettle();
    final first = repo.items.first;
    await tester.tap(find.byKey(const Key('scriptRowPrompt')).first);
    await tester.pumpAndSettle();
    expect(store.lastScriptID, first.id);
    expect(find.byKey(const Key('jumpUp')), findsOneWidget);
    expect(find.byKey(const Key('menuBeauty')), findsOneWidget);
    expect(find.byKey(const Key('recordButton')), findsOneWidget);
    expect(find.byKey(const Key('menuLayout')), findsOneWidget);
    expect(find.byKey(const Key('moreButton')), findsOneWidget);
    expect(find.byKey(const Key('panelHandle')), findsOneWidget);
    expect(find.byKey(const Key('editScriptButton')), findsOneWidget);
    expect(find.byKey(const Key('voiceToggle')), findsOneWidget);
    expect(find.byKey(const Key('tabShoot')), findsOneWidget, reason: '拍摄页底栏可见');
  });

  testWidgets('编辑页「▶ 开始提词」：保存并直接进场拍摄', (tester) async {
    final (store, repo) = await makeDeps();
    usePhoneSurface(tester);
    await pumpApp(tester, store, repo);
    await tester.tap(find.byKey(const Key('tabScripts')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('scriptRow')).first);
    await tester.pumpAndSettle();
    expect(find.text('编辑稿件'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('editorContent')), '直接用这篇开始提词。');
    await tester.pump();
    await tester.tap(find.byKey(const Key('editorStartPrompt')));
    await tester.pumpAndSettle();
    expect(find.text('编辑稿件'), findsNothing);
    expect(store.lastScriptID, repo.items.first.id);
    expect(repo.items.first.content, '直接用这篇开始提词。');
    expect(find.byKey(const Key('jumpUp')), findsOneWidget);
  });

  testWidgets('删除正在提词的稿：清掉 lastScriptID，拍摄页回落选稿引导', (tester) async {
    final (store, repo) = await makeDeps();
    usePhoneSurface(tester);
    await pumpApp(tester, store, repo);
    await tester.tap(find.byKey(const Key('tabScripts')));
    await tester.pumpAndSettle();
    // 先进入拍摄（选中第一篇）
    await tester.tap(find.byKey(const Key('scriptRowPrompt')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('jumpUp')), findsOneWidget);
    final active = repo.items.first;
    // 回到文稿页，长按该行 → 删除
    await tester.tap(find.byKey(const Key('tabScripts')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const Key('scriptRow')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(repo.byId(active.id), isNull);
    expect(store.lastScriptID, '');
    await tester.tap(find.byKey(const Key('tabShoot')));
    await tester.pumpAndSettle();
    expect(find.text('选择一篇文稿开始提词'), findsOneWidget);
  });

  testWidgets('设置页：字号滑杆 / 镜像开关 / 倒计时分段 / 版本号与历史更新记录', (tester) async {
    final (store, repo) = await makeDeps();
    usePhoneSurface(tester);
    await pumpApp(tester, store, repo);
    await tester.tap(find.byKey(const Key('tabSettings')));
    await tester.pumpAndSettle();

    final settingsList = find.descendant(of: find.byType(SettingsPage), matching: find.byType(Scrollable));

    // 字号滑杆：18…44，默认 33
    final slider = tester.widget<Slider>(find.byKey(const Key('slider-字号')));
    expect(slider.min, 18);
    expect(slider.max, 44);
    expect(slider.value, 33);
    slider.onChanged!(40);
    await tester.pump();
    expect(store.fontSize, 40);

    // 水平镜像开关
    await tester.scrollUntilVisible(find.byKey(const Key('toggle-水平镜像')), 150, scrollable: settingsList);
    await tester.tap(find.byKey(const Key('toggle-水平镜像')));
    await tester.pump();
    expect(store.mirrorH, true);
    await tester.tap(find.byKey(const Key('toggle-垂直镜像')));
    await tester.pump();
    expect(store.mirrorV, true);

    // 倒计时分段：关闭 / 3 / 5 / 7 秒
    await tester.scrollUntilVisible(find.byKey(const Key('countdown-5')), 150, scrollable: settingsList);
    await tester.tap(find.byKey(const Key('countdown-5')));
    await tester.pump();
    expect(store.recordCountdown, 5);
    await tester.tap(find.byKey(const Key('countdown-0')));
    await tester.pump();
    expect(store.recordCountdown, 0);
    await tester.tap(find.byKey(const Key('countdown-3')));
    await tester.pump();
    expect(store.recordCountdown, 3);

    // 版本号
    await tester.scrollUntilVisible(find.text('当前版本 V0.0.049'), 200, scrollable: settingsList);
    expect(find.text('当前版本 V0.0.049'), findsOneWidget);

    // 历史更新记录：默认折叠，点开显示 V0.0.049 条目
    await tester.scrollUntilVisible(find.byKey(const Key('updateLogDisclosure')), 200, scrollable: settingsList);
    await tester.tap(find.byKey(const Key('updateLogDisclosure')));
    await tester.pumpAndSettle();
    expect(find.text('V0.0.049'), findsOneWidget);
  });
}
