import 'package:flutter/widgets.dart';

/// 以列表 index 為 key 的 FocusNode 集合（網格卡片用）。
///
/// 列表重新整理、切換分類或變短時，呼叫 [reset]／[trim] 把用不到的節點
/// 釋放掉，避免只增不減，也避免不同分類共用同一個 index 的節點。
///
/// 被丟棄的節點此刻可能還掛在即將重建的卡片上，所以延到這一幀畫完
/// 之後才真正 dispose。
class IndexedFocusNodes {
  final Map<int, FocusNode> _nodes = {};
  bool _disposed = false;

  /// 取得（必要時建立）第 [index] 個節點。
  FocusNode operator [](int index) =>
      _nodes.putIfAbsent(index, () => FocusNode());

  int get length => _nodes.length;

  /// 丟棄 index >= [length] 的節點。
  void trim(int length) {
    if (_nodes.isEmpty) return;
    final dead = <FocusNode>[];
    _nodes.removeWhere((index, node) {
      if (index < length) return false;
      dead.add(node);
      return true;
    });
    _disposeLater(dead);
  }

  /// 丟棄全部節點（重新整理、切換分類時用）。
  void reset() => trim(0);

  /// State.dispose 時呼叫：立即釋放全部節點。
  void dispose() {
    _disposed = true;
    for (final node in _nodes.values) {
      node.dispose();
    }
    _nodes.clear();
  }

  void _disposeLater(List<FocusNode> dead) {
    if (dead.isEmpty) return;
    if (_disposed) {
      for (final node in dead) {
        node.dispose();
      }
      return;
    }
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      for (final node in dead) {
        node.dispose();
      }
    });
    binding.ensureVisualUpdate();
  }
}
