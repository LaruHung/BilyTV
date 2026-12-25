import 'package:flutter/material.dart';
import 'plugin.dart';

// 這裡的 VideoItem 和 DanmakuItem 需要根據實際專案中的模型進行調整
// 暫時使用 dynamic 或者定義簡單的介面，後續整合時替換為真實型別

/// 首頁/推薦流過濾外掛介面
abstract class FeedPlugin extends Plugin {
  /// 是否顯示該影片/動態
  /// 返回 false 表示過濾掉
  bool shouldShowItem(dynamic item);
}

/// 彈幕外掛介面
abstract class DanmakuPlugin extends Plugin {
  /// 過濾彈幕
  /// 返回 null 表示過濾掉，否則返回處理後的彈幕（或原彈幕）
  dynamic filterDanmaku(dynamic item);

  /// 彈幕樣式自定義
  /// 返回自定義樣式，null 表示使用預設樣式
  DanmakuStyle? styleDanmaku(dynamic item);
}

/// 彈幕樣式定義
class DanmakuStyle {
  final Color? borderColor;
  final Color? backgroundColor;
  final bool bold;

  const DanmakuStyle({
    this.borderColor,
    this.backgroundColor,
    this.bold = false,
  });
}
