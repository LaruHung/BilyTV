import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/plugin/plugin_types.dart';
import '../models/video.dart';
import 'package:bili_tv_app/services/app_log.dart';

class AdFilterPlugin extends FeedPlugin {
  @override
  String get id => 'ad_filter';

  @override
  String get name => '去廣告增強';

  @override
  String get description => '過濾廣告、拉黑UP主、遮蔽關鍵詞';

  @override
  String get version => '2.0.0';

  @override
  String get author => 'YangY (Ported)';

  @override
  IconData? get icon => Icons.block_outlined;

  AdFilterConfig _config = AdFilterConfig();

  @override
  bool get hasSettings => true;

  @override
  Widget? get settingsWidget => _AdFilterSettings(plugin: this);

  // 🔥 內建廣告關鍵詞
  static const List<String> _adKeywords = [
    // 商业合作类
    '商业合作', '恰饭', '推广', '广告', '赞助', '植入',
    '合作推广', '品牌合作', '本期合作', '本视频由',
    // 平台推广类
    '官方活动', '官方推荐', '平台活动', '创作激励',
    // 淘宝/电商类
    '淘宝', '天猫', '京东', '拼多多', '双十一', '双11',
    '优惠券', '领券', '限时优惠', '好物推荐', '种草',
    // 游戏推广类
    '新游推荐', '游戏推广', '首发', '公测', '不删档',
  ];

  // 🔥 標題黨關鍵詞
  static const List<String> _clickbaitKeywords = [
    '震惊',
    '惊呆了',
    '太厉害了',
    '绝了',
    '离谱',
    '疯了',
    '价值几万',
    '价值百万',
    '价值千万',
    '一定要看',
    '必看',
    '看哭了',
    '泪目',
    '破防了',
    'DNA动了',
    'YYDS',
    '封神',
    '炸裂',
    '神作',
    '预定年度',
    '史诗级',
    '99%的人不知道',
    '你一定不知道',
    '居然是这样',
    '原来是这样',
    '真相了',
    '曝光',
    '揭秘',
    '独家',
  ];

  // 🔥 簡繁體轉換表
  static const Map<String, String> _simplifiedToTraditional = {
    '说': '說',
    '话': '話',
    '语': '語',
    '请': '請',
    '让': '讓',
    '这': '這',
    '时': '時',
    '间': '間',
    '门': '門',
    '网': '網',
    '电': '電',
    '视': '視',
    '频': '頻',
    '机': '機',
    '会': '會',
    '员': '員',
    '学': '學',
    '习': '習',
    '写': '寫',
    '画': '畫',
    '图': '圖',
    '书': '書',
    '读': '讀',
    '听': '聽',
    '见': '見',
    '现': '現',
    '发': '發',
    '开': '開',
    '关': '關',
    '头': '頭',
    '脑': '腦',
    '乐': '樂',
    '欢': '歡',
    '爱': '愛',
    '国': '國',
    '华': '華',
    '东': '東',
    '车': '車',
    '马': '馬',
    '鸟': '鳥',
  };

  // 繁體→簡體對照（由上表反轉，只建立一次）
  static final Map<String, String> _traditionalToSimplified = {
    for (final entry in _simplifiedToTraditional.entries)
      entry.value: entry.key,
  };

  // 內建關鍵詞的小寫版本（只算一次）
  static final List<String> _adKeywordsLower = [
    for (final k in _adKeywords) k.toLowerCase(),
  ];
  static final List<String> _clickbaitKeywordsLower = [
    for (final k in _clickbaitKeywords) k.toLowerCase(),
  ];

  // 拉黑名稱正規化後的快取；設定變更（saveConfig／_loadConfig）時作廢
  List<String>? _normalizedBlockedNames;

  @override
  Future<void> onEnable() async {
    await _loadConfig();
    AppLog.d('✅ 去廣告增強v2.0已啟用');
    AppLog.d(
      '📋 拉黑UP主: ${_config.blockedUpNames.length}個, 遮蔽關鍵詞: ${_config.blockedKeywords.length}個',
    );
  }

  @override
  Future<void> onDisable() async {
    AppLog.d('🔴 去廣告增強已禁用');
  }

  Future<void> _loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = prefs.getString('plugin_config_$id');
    if (jsonStr != null) {
      try {
        _config = AdFilterConfig.fromJson(jsonDecode(jsonStr));
        _normalizedBlockedNames = null;
      } catch (e) {
        AppLog.w('Error loading config', e.runtimeType);
      }
    }
  }

  Future<void> saveConfig(AdFilterConfig config) async {
    _config = config;
    _normalizedBlockedNames = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('plugin_config_$id', jsonEncode(config.toJson()));
  }

  // 新增遮蔽關鍵詞
  void addKeyword(String keyword) {
    if (!_config.blockedKeywords.contains(keyword)) {
      _config.blockedKeywords.add(keyword);
      saveConfig(_config);
    }
  }

  // 移除遮蔽關鍵詞
  void removeKeyword(String keyword) {
    if (_config.blockedKeywords.contains(keyword)) {
      _config.blockedKeywords.remove(keyword);
      saveConfig(_config);
    }
  }

  // 獲取遮蔽關鍵詞列表 (API 使用)
  List<String> getKeywords() => List.unmodifiable(_config.blockedKeywords);

  // 獲取遮蔽的UP主MID列表 (API 使用)
  List<int> getBlockedMids() => List.unmodifiable(_config.blockedMids);

  // 獲取遮蔽的UP主名稱列表 (API 使用)
  List<String> getBlockedUpNames() => List.unmodifiable(_config.blockedUpNames);

  // 遮蔽 UP 主 (按名稱和MID)
  void blockUploader(String name, int mid) {
    bool changed = false;
    if (name.isNotEmpty && !_config.blockedUpNames.contains(name)) {
      _config.blockedUpNames.add(name);
      changed = true;
    }
    if (mid > 0 && !_config.blockedMids.contains(mid)) {
      _config.blockedMids.add(mid);
      changed = true;
    }
    if (changed) {
      saveConfig(_config);
      AppLog.d('ad_filter: uploader added to block list');
    }
  }

  // 取消遮蔽 UP 主 (按MID)
  void unblockUploader(int mid) {
    if (_config.blockedMids.contains(mid)) {
      _config.blockedMids.remove(mid);
      saveConfig(_config);
    }
  }

  // 取消遮蔽 UP 主 (按名稱)
  void unblockUploaderByName(String name) {
    if (_config.blockedUpNames.contains(name)) {
      _config.blockedUpNames.remove(name);
      saveConfig(_config);
    }
  }

  // 新增UP主名稱到黑名單
  void addBlockedUpName(String name) {
    if (name.isNotEmpty && !_config.blockedUpNames.contains(name)) {
      _config.blockedUpNames.add(name);
      saveConfig(_config);
    }
  }

  // 獲取配置 (API 使用)
  AdFilterConfig getConfig() => _config;

  // 設定過濾開關
  void setFilterSponsored(bool value) {
    _config.filterSponsored = value;
    saveConfig(_config);
  }

  void setFilterClickbait(bool value) {
    _config.filterClickbait = value;
    saveConfig(_config);
  }

  void setFilterLowQuality(bool value) {
    _config.filterLowQuality = value;
    saveConfig(_config);
  }

  void setMinViewCount(int value) {
    _config.minViewCount = value;
    saveConfig(_config);
  }

  /// 🔥 檢查UP主名稱是否在拉黑列表中 (支援簡繁體)
  bool _isUpNameBlocked(String upName) {
    final names = _config.blockedUpNames;
    if (names.isEmpty) return false;

    // 黑名單的正規化結果只算一次（長度不符表示名單被直接改過，重算）
    var normalizedNames = _normalizedBlockedNames;
    if (normalizedNames == null || normalizedNames.length != names.length) {
      normalizedNames = [
        for (final name in names) _normalizeChineseChars(name.toLowerCase()),
      ];
      _normalizedBlockedNames = normalizedNames;
    }

    final normalizedUpName = _normalizeChineseChars(upName.toLowerCase());

    return normalizedNames.any((normalizedBlocked) {
      // 精確匹配或模糊匹配
      return normalizedUpName == normalizedBlocked ||
          normalizedUpName.contains(normalizedBlocked) ||
          normalizedBlocked.contains(normalizedUpName);
    });
  }

  /// 將繁體字轉換為簡體字 (用於比較)
  String _normalizeChineseChars(String text) {
    final buffer = StringBuffer();
    for (final char in text.characters) {
      buffer.write(_traditionalToSimplified[char] ?? char);
    }
    return buffer.toString();
  }

  @override
  bool shouldShowItem(dynamic item) {
    if (item is! Video) return true;

    final titleLower = item.title.toLowerCase(); // 只轉一次
    final upName = item.ownerName;
    final upMid = item.ownerMid;
    final viewCount = item.view;

    // 1️⃣ 檢查UP主拉黑列表（按名稱）- 支援模糊匹配和簡繁體
    if (_isUpNameBlocked(upName)) {
      AppLog.d('ad_filter: hidden (blocked uploader name)');
      return false;
    }

    // 2️⃣ 檢查UP主拉黑列表（按MID）
    if (_config.blockedMids.contains(upMid)) {
      AppLog.d('ad_filter: hidden (blocked uploader id)');
      return false;
    }

    // 3️⃣ 檢測廣告/推廣關鍵詞
    if (_config.filterSponsored) {
      for (final keyword in _adKeywordsLower) {
        if (titleLower.contains(keyword)) {
          AppLog.d('ad_filter: hidden (sponsored keyword)');
          return false;
        }
      }
    }

    // 4️⃣ 檢測標題黨
    if (_config.filterClickbait) {
      for (final keyword in _clickbaitKeywordsLower) {
        if (titleLower.contains(keyword)) {
          AppLog.d('ad_filter: hidden (clickbait keyword)');
          return false;
        }
      }
    }

    // 5️⃣ 檢測自定義遮蔽關鍵詞
    for (final keyword in _config.blockedKeywords) {
      if (keyword.isNotEmpty && titleLower.contains(keyword.toLowerCase())) {
        AppLog.d('ad_filter: hidden (custom keyword)');
        return false;
      }
    }

    // 6️⃣ 過濾低質量影片（播放量過低）
    if (_config.filterLowQuality &&
        viewCount > 0 &&
        viewCount < _config.minViewCount) {
      AppLog.d('ad_filter: hidden (low view count)');
      return false;
    }

    return true;
  }
}

/// 去廣告配置 v2.0
class AdFilterConfig {
  // 基礎過濾開關
  bool filterSponsored; // 過濾廣告推廣
  bool filterClickbait; // 過濾標題黨
  bool filterLowQuality; // 過濾低質量
  int minViewCount; // 最低播放量

  // UP主拉黑
  List<String> blockedUpNames; // 拉黑UP主名稱
  List<int> blockedMids; // 拉黑UP主MID

  // 自定義關鍵詞
  List<String> blockedKeywords; // 自定義遮蔽詞

  AdFilterConfig({
    this.filterSponsored = true,
    this.filterClickbait = true,
    this.filterLowQuality = false,
    this.minViewCount = 1000,
    List<String>? blockedUpNames,
    List<int>? blockedMids,
    List<String>? blockedKeywords,
  }) : blockedUpNames = blockedUpNames ?? [],
       blockedMids = blockedMids ?? [],
       blockedKeywords = blockedKeywords ?? [];

  factory AdFilterConfig.fromJson(Map<String, dynamic> json) {
    return AdFilterConfig(
      filterSponsored: json['filterSponsored'] ?? true,
      filterClickbait: json['filterClickbait'] ?? true,
      filterLowQuality: json['filterLowQuality'] ?? false,
      minViewCount: json['minViewCount'] ?? 1000,
      blockedUpNames: List<String>.from(json['blockedUpNames'] ?? []),
      blockedMids: List<int>.from(json['blockedMids'] ?? []),
      blockedKeywords: List<String>.from(
        json['blockedKeywords'] ?? json['keywords'] ?? [],
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'filterSponsored': filterSponsored,
    'filterClickbait': filterClickbait,
    'filterLowQuality': filterLowQuality,
    'minViewCount': minViewCount,
    'blockedUpNames': blockedUpNames,
    'blockedMids': blockedMids,
    'blockedKeywords': blockedKeywords,
  };
}

class _AdFilterSettings extends StatefulWidget {
  final AdFilterPlugin plugin;
  const _AdFilterSettings({required this.plugin});

  @override
  State<_AdFilterSettings> createState() => _AdFilterSettingsState();
}

class _AdFilterSettingsState extends State<_AdFilterSettings> {
  final TextEditingController _keywordController = TextEditingController();
  final TextEditingController _upNameController = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final config = widget.plugin._config;

    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ========== 過濾開關 ==========
            const Text(
              '過濾開關',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),

            SwitchListTile(
              title: const Text(
                '過濾廣告推廣',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: const Text(
                '隱藏商業合作、恰飯、推廣等內容',
                style: TextStyle(color: Colors.white70),
              ),
              value: config.filterSponsored,
              onChanged: (val) {
                setState(() => widget.plugin.setFilterSponsored(val));
              },
            ),

            SwitchListTile(
              title: const Text('過濾標題黨', style: TextStyle(color: Colors.white)),
              subtitle: const Text(
                '隱藏震驚體、誇張標題影片',
                style: TextStyle(color: Colors.white70),
              ),
              value: config.filterClickbait,
              onChanged: (val) {
                setState(() => widget.plugin.setFilterClickbait(val));
              },
            ),

            SwitchListTile(
              title: const Text(
                '過濾低播放量',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: Text(
                '隱藏播放量低於 ${config.minViewCount} 的影片',
                style: const TextStyle(color: Colors.white70),
              ),
              value: config.filterLowQuality,
              onChanged: (val) {
                setState(() => widget.plugin.setFilterLowQuality(val));
              },
            ),

            const Divider(color: Colors.white24),

            // ========== UP主拉黑 ==========
            const SizedBox(height: 16),
            const Text(
              'UP主拉黑',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _upNameController,
                    decoration: const InputDecoration(
                      hintText: '輸入UP主名稱',
                      border: OutlineInputBorder(),
                      filled: true,
                      fillColor: Colors.white12,
                    ),
                    style: const TextStyle(color: Colors.white),
                    onSubmitted: (_) => _addUpName(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: _addUpName,
                  icon: const Icon(Icons.add, color: Colors.blue),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (config.blockedUpNames.isEmpty)
              const Text(
                '暫無拉黑的UP主',
                style: TextStyle(
                  color: Colors.white38,
                  fontStyle: FontStyle.italic,
                ),
              )
            else
              Wrap(
                spacing: 8,
                children: config.blockedUpNames
                    .map(
                      (name) => Chip(
                        label: Text(name),
                        backgroundColor: Colors.red.withValues(alpha: 0.2),
                        onDeleted: () {
                          setState(() {
                            widget.plugin.unblockUploaderByName(name);
                          });
                        },
                      ),
                    )
                    .toList(),
              ),

            const Divider(color: Colors.white24),

            // ========== 自定義關鍵詞 ==========
            const SizedBox(height: 16),
            const Text(
              '自定義遮蔽關鍵詞',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _keywordController,
                    decoration: const InputDecoration(
                      hintText: '輸入關鍵詞',
                      border: OutlineInputBorder(),
                      filled: true,
                      fillColor: Colors.white12,
                    ),
                    style: const TextStyle(color: Colors.white),
                    onSubmitted: (_) => _addKeyword(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: _addKeyword,
                  icon: const Icon(Icons.add, color: Colors.blue),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (config.blockedKeywords.isEmpty)
              const Text(
                '暫無自定義遮蔽詞',
                style: TextStyle(
                  color: Colors.white38,
                  fontStyle: FontStyle.italic,
                ),
              )
            else
              Wrap(
                spacing: 8,
                children: config.blockedKeywords
                    .map(
                      (k) => Chip(
                        label: Text(k),
                        onDeleted: () {
                          setState(() {
                            widget.plugin.removeKeyword(k);
                          });
                        },
                      ),
                    )
                    .toList(),
              ),

            const SizedBox(height: 24),
            const Text(
              '已遮蔽UP主 (MID)',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            if (config.blockedMids.isEmpty)
              const Text(
                '暫無透過MID遮蔽的UP主',
                style: TextStyle(
                  color: Colors.white38,
                  fontStyle: FontStyle.italic,
                ),
              )
            else
              Wrap(
                spacing: 8,
                children: config.blockedMids
                    .map(
                      (mid) => Chip(
                        label: Text(mid.toString()),
                        backgroundColor: Colors.red.withValues(alpha: 0.2),
                        onDeleted: () {
                          setState(() {
                            widget.plugin.unblockUploader(mid);
                          });
                        },
                      ),
                    )
                    .toList(),
              ),
          ],
        ),
      ),
    );
  }

  void _addKeyword() {
    final text = _keywordController.text.trim();
    if (text.isNotEmpty) {
      setState(() {
        widget.plugin.addKeyword(text);
        _keywordController.clear();
      });
    }
  }

  void _addUpName() {
    final text = _upNameController.text.trim();
    if (text.isNotEmpty) {
      setState(() {
        widget.plugin.addBlockedUpName(text);
        _upNameController.clear();
      });
    }
  }
}
