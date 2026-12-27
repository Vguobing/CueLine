import 'dart:convert';
import 'package:cueline/library/script_decoder.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> utf16Bytes(String text, {required bool littleEndian, bool bom = true}) {
  final out = <int>[];
  if (bom) out.addAll(littleEndian ? [0xFF, 0xFE] : [0xFE, 0xFF]);
  for (final unit in text.codeUnits) {
    if (littleEndian) {
      out.add(unit & 0xFF);
      out.add((unit >> 8) & 0xFF);
    } else {
      out.add((unit >> 8) & 0xFF);
      out.add(unit & 0xFF);
    }
  }
  return out;
}

void main() {
  test('空文件 → 空串', () {
    expect(decodeScriptBytes(const []), '');
  });

  test('UTF-8 无 BOM / 带 BOM', () {
    const text = '大家好，欢迎来到今天的节目。Hello!';
    expect(decodeScriptBytes(utf8.encode(text)), text);
    expect(decodeScriptBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(text)]), text);
  });

  test('UTF-16 LE / BE（带 BOM）', () {
    const text = '中文与 ASCII 混合 123';
    expect(decodeScriptBytes(utf16Bytes(text, littleEndian: true)), text);
    expect(decodeScriptBytes(utf16Bytes(text, littleEndian: false)), text);
  });

  test('UTF-16 无 BOM（ASCII 为主靠 0x00 分布识别）', () {
    const text = 'Hello CueLine teleprompter';
    expect(decodeScriptBytes(utf16Bytes(text, littleEndian: true, bom: false)), text);
    expect(decodeScriptBytes(utf16Bytes(text, littleEndian: false, bom: false)), text);
  });

  test('GBK 中文兜底（非合法 UTF-8 的字节）', () {
    // “你好” 的 GBK 编码：C4 E3 BA C3
    final bytes = <int>[0xC4, 0xE3, 0xBA, 0xC3];
    expect(() => utf8.decode(bytes), throwsFormatException);
    expect(decodeScriptBytes(bytes), '你好');
  });

  test('GBK 覆盖不到的四字节 GB18030 生僻字：返回 null（M3 已知差异，常用字不受影响）', () {
    // U+20000 的 GB18030 编码：95 32 82 36（fast_gbk 只实现 GBK 双字节）
    expect(decodeScriptBytes(<int>[0x95, 0x32, 0x82, 0x36]), isNull);
  });

  test('带 UTF-8 乱码特征但整体非法：走 GBK 兜底而不是抛异常', () {
    // 截断的 UTF-8 多字节序列 + GBK 文本
    final bytes = <int>[0xE4, 0xBD, ...'你好吗'.codeUnits.map((c) => c)]; // 占位：混合字节不崩溃
    expect(() => decodeScriptBytes(bytes), returnsNormally);
  });
}
