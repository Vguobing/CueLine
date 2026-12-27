import 'package:cueline/data/sample_scripts.dart';
import 'package:cueline/data/script_repository.dart';
import 'package:cueline/models/script_item.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ScriptRepository> repoWith([Map<String, Object> initial = const {}]) async {
  SharedPreferences.setMockInitialValues(initial);
  final prefs = await SharedPreferences.getInstance();
  return ScriptRepository(prefs);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('首次启动预置两篇示例稿（只预置一次）', () async {
    final repo = await repoWith();
    expect(repo.items, isEmpty);
    repo.seedSamplesIfNeeded();
    expect(repo.items.length, kSampleScripts.length);
    expect(repo.items.first.title, kSampleScripts.first.$1);
    repo.seedSamplesIfNeeded();
    expect(repo.items.length, kSampleScripts.length, reason: '已有文稿不再重复预置');
  });

  test('add 新建并置顶；空标题回落「未命名稿件」', () async {
    final repo = await repoWith();
    repo.seedSamplesIfNeeded();
    final item = repo.add(title: '', content: '新内容');
    expect(item.title, '未命名稿件');
    expect(repo.items.first.id, item.id, reason: '新建的排在最前（updatedAt 倒序）');
  });

  test('save 更新内容与 updatedAt 并置顶，删除后消失', () async {
    final repo = await repoWith();
    repo.seedSamplesIfNeeded();
    final target = repo.items.last;
    final before = target.updatedAt;
    target.title = '改过的标题';
    target.content = '改过的正文';
    await Future<void>.delayed(const Duration(milliseconds: 2));
    repo.save(target);
    expect(repo.items.first.id, target.id);
    expect(target.updatedAt.isAfter(before), true);
    expect(repo.byId(target.id)?.title, '改过的标题');
    repo.delete(target);
    expect(repo.byId(target.id), isNull);
  });

  test('持久化：重新打开仓库数据还在（JSON 往返）', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = ScriptRepository(prefs);
    repo.seedSamplesIfNeeded();
    final added = repo.add(title: '英文稿', content: 'Hello world. 你好世界。');
    final reopened = ScriptRepository(prefs);
    expect(reopened.items.length, kSampleScripts.length + 1);
    final restored = reopened.byId(added.id);
    expect(restored, isNotNull);
    expect(restored!.title, '英文稿');
    expect(restored.content, 'Hello world. 你好世界。');
  });

  test('坏数据不致命：当作空库', () async {
    final repo = await repoWith({'cueline.scripts.v1': '{not json'});
    expect(repo.items, isEmpty);
  });

  test('ScriptItem 往返 JSON 保留全部字段', () {
    final item = ScriptItem(title: '标题', content: '正文');
    final back = ScriptItem.fromJson(item.toJson());
    expect(back.id, item.id);
    expect(back.title, '标题');
    expect(back.content, '正文');
    expect(back.revision, 1);
    expect(back.isArchived, false);
    expect(back.id.length, 36, reason: 'UUID v4 格式');
  });
}
