import 'dart:convert';
import 'dart:typed_data';

import 'package:fast_gbk/fast_gbk.dart';

/// 导入文稿的编码自动识别（对应 iOS `LibraryView.decode`）：
/// BOM → 无 BOM UTF-16 → UTF-8（严格）→ GB18030（GBK 超集）；都解不开返回 null。
String? decodeScriptBytes(List<int> bytes) {
  if (bytes.isEmpty) return '';
  final data = Uint8List.fromList(bytes);

  // 1) BOM 优先
  if (data.length >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF) {
    return _tryUtf8(data.sublist(3));
  }
  if (data.length >= 2 && data[0] == 0xFF && data[1] == 0xFE) {
    return _decodeUtf16(data.sublist(2), littleEndian: true);
  }
  if (data.length >= 2 && data[0] == 0xFE && data[1] == 0xFF) {
    return _decodeUtf16(data.sublist(2), littleEndian: false);
  }

  // 2) 无 BOM 的 UTF-16：ASCII 为主时每隔一个字节是 0x00
  final bomless = _decodeBomlessUtf16(data);
  if (bomless != null) return bomless;

  // 3) UTF-8（非法序列返回 null，严格）
  final utf8Text = _tryUtf8(data);
  if (utf8Text != null) return utf8Text;

  // 4) GB18030（GBK 超集）兜底
  try {
    return gbk.decode(data);
  } catch (_) {
    return null;
  }
}

String? _tryUtf8(List<int> data) {
  try {
    return utf8.decode(data);
  } catch (_) {
    return null;
  }
}

String? _decodeUtf16(List<int> data, {required bool littleEndian}) {
  if (data.length.isOdd) return null;
  final units = Uint16List(data.length ~/ 2);
  for (var i = 0; i < units.length; i++) {
    final lo = data[i * 2];
    final hi = data[i * 2 + 1];
    units[i] = littleEndian ? (lo | (hi << 8)) : ((lo << 8) | hi);
  }
  try {
    return String.fromCharCodes(units);
  } catch (_) {
    return null;
  }
}

/// 无 BOM 的 UTF-16 粗判：采样前 4KB，看偶数 / 奇数位置上的 0x00 哪边占多数
String? _decodeBomlessUtf16(Uint8List data) {
  if (data.length < 2 || data.length.isOdd) return null;
  final sampleLen = data.length < 4096 ? data.length : 4096;
  var evenZero = 0;
  var oddZero = 0;
  for (var i = 0; i < sampleLen; i++) {
    if (data[i] == 0) {
      if (i.isEven) {
        evenZero++;
      } else {
        oddZero++;
      }
    }
  }
  final pairs = sampleLen ~/ 2;
  if (pairs == 0) return null;
  // UTF-16LE：ASCII 字符低字节在前，0x00 落在奇数位；UTF-16BE 反之
  if (oddZero * 2 >= pairs && oddZero > evenZero * 4) {
    return _decodeUtf16(data, littleEndian: true);
  }
  if (evenZero * 2 >= pairs && evenZero > oddZero * 4) {
    return _decodeUtf16(data, littleEndian: false);
  }
  return null;
}
