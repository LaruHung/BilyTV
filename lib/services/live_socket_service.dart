import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/status.dart' as status;
import 'package:brotli/brotli.dart';
import 'dart:math'; // For random buvid
import 'api/live_api.dart';
import 'package:bili_tv_app/services/app_log.dart';
import 'auth_service.dart'; // Import AuthService

/// 直播彈幕 Socket 服務
///
/// 斷線時會自動重連：退避 2/4/8/16/30 秒，連續最多 [maxReconnectAttempts] 次。
/// 連線穩定（收到心跳回覆）後次數歸零。
class LiveSocketService {
  static const int maxReconnectAttempts = 5;
  static const List<int> _reconnectDelaySeconds = [2, 4, 8, 16, 30];
  static const Duration _connectTimeout = Duration(seconds: 10);

  WebSocketChannel? _channel;
  StreamSubscription? _channelSubscription;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  final StreamController<Map<String, dynamic>> _msgController =
      StreamController.broadcast();

  Stream<Map<String, dynamic>> get messageStream => _msgController.stream;

  // 注意：熱路徑（每個封包、每則彈幕）呼叫前要先判斷 AppLog.verbose，
  // 否則關閉詳細日誌時仍會白做字串插值。
  void _log(String msg) {
    AppLog.d(msg);
  }

  /// 目前要連的房間；null 表示已手動斷開，不再重連
  int? _roomId;

  /// 連線序號。每次開新連線或斷開就 +1，舊連線的回呼據此作廢
  int _connectSeq = 0;
  int _reconnectAttempts = 0;
  bool _isConnecting = false;
  bool _disposed = false;

  bool _isConnected = false;
  bool get isConnected => _isConnected;

  /// 已連線、連線中、或已排定重連。為 false 時才需要再呼叫 [connect]
  bool get isActive =>
      _isConnected || _isConnecting || (_reconnectTimer?.isActive ?? false);

  void _emit(Map<String, dynamic> msg) {
    if (!_msgController.isClosed) _msgController.add(msg);
  }

  /// 連線直播間（重連次數歸零）
  Future<void> connect(int roomId) async {
    if (_disposed) return;
    _roomId = roomId;
    _reconnectAttempts = 0;
    _reconnectTimer?.cancel();
    await _open(roomId, isReconnect: false);
  }

  bool _isStaleConnect(int seq) => _disposed || seq != _connectSeq;

  Future<WebSocket> _connectSocket(String wssUrl) {
    final future = WebSocket.connect(
      wssUrl,
      headers: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        'Origin': 'https://live.bilibili.com',
        'Referer': 'https://live.bilibili.com/',
      },
    );
    return future.timeout(
      _connectTimeout,
      onTimeout: () {
        // 逾時後才連上的 socket 直接關掉，避免殘留
        future.then((s) => s.close(), onError: (_) {});
        throw TimeoutException('WebSocket connect timeout');
      },
    );
  }

  Future<void> _open(int roomId, {required bool isReconnect}) async {
    _closeChannel(); // 先斷開舊連線
    final seq = ++_connectSeq;
    _isConnecting = true;
    String? failure;

    try {
      // 1. 獲取彈幕伺服器配置
      final conf = await LiveApi.getDanmakuConf(roomId);
      if (_isStaleConnect(seq)) return;

      final hostList = conf == null ? null : conf['host_list'] as List?;
      if (conf == null || hostList == null || hostList.isEmpty) {
        failure = '獲取彈幕配置失敗';
      } else {
        final token = conf['token'];

        // 優先使用 wss
        final hostInfo = hostList.firstWhere(
          (h) => h['wss_port'] != null,
          orElse: () => hostList.first,
        );
        final host = hostInfo['host'];
        final port = hostInfo['wss_port'] ?? hostInfo['port'];
        final wssUrl = 'wss://$host:$port/sub';

        _log('🔌 Connecting to Live WS: $wssUrl');

        // 2. 建立連線
        WebSocket? socket;
        try {
          socket = await _connectSocket(wssUrl);
        } catch (e) {
          _log('WS Handshake Error: $e');
          failure = '握手失敗: $e';
        }

        if (_isStaleConnect(seq)) {
          // 等待期間已被取代或已離開：剛連上的也要關掉
          socket?.close();
          return;
        }

        if (socket != null) {
          final ws = socket;
          ws.pingInterval = const Duration(seconds: 10);
          final channel = IOWebSocketChannel(ws);
          _channel = channel;
          _isConnected = true;
          _isConnecting = false;
          _log('🚀 WS Connected & Channel Ready');

          // 5. 監聽訊息 (先監聽，再傳送)
          _channelSubscription = channel.stream.listen(
            (message) {
              if (seq != _connectSeq) return;
              try {
                _handleMessage(message);
              } catch (e) {
                _log('Message Handle Error: $e');
              }
            },
            onError: (error) {
              if (seq != _connectSeq) return;
              _log('WS Error: $error');
              _onConnectionLost(message: '連線中斷: $error', notify: false);
            },
            onDone: () {
              if (seq != _connectSeq) return;
              _log(
                'WS Closed (Code: ${ws.closeCode}, Reason: ${ws.closeReason})',
              );
              _onConnectionLost(message: '連線已關閉', notify: false);
            },
          );

          // 3. 傳送進房認證包
          _sendAuth(roomId, token);

          // 4. 開啟心跳
          _startHeartbeat();
          return;
        }
      }
    } catch (e) {
      _log('Connect Error: $e');
      failure = '連線失敗: $e';
    }

    if (_isStaleConnect(seq)) return;
    _isConnecting = false;
    // 第一次連線失敗照舊提示；自動重連中的失敗不重複提示
    _onConnectionLost(message: failure, notify: !isReconnect);
  }

  /// 連線失敗或中斷：以退避方式排定重連，最多 [maxReconnectAttempts] 次
  void _onConnectionLost({String? message, required bool notify}) {
    _closeChannel();
    _isConnecting = false;
    final roomId = _roomId;
    if (_disposed || roomId == null) return;

    if (_reconnectAttempts >= maxReconnectAttempts) {
      _log('Live WS: give up after $_reconnectAttempts reconnect attempts');
      _emit({'type': 'error', 'msg': '連線中斷，已重試 $maxReconnectAttempts 次仍無法恢復'});
      return;
    }

    if (notify && message != null) {
      _emit({'type': 'error', 'msg': message});
    }

    final delay = Duration(seconds: _reconnectDelaySeconds[_reconnectAttempts]);
    _reconnectAttempts++;
    _log(
      'Live WS: reconnect $_reconnectAttempts/$maxReconnectAttempts in ${delay.inSeconds}s (${message ?? ''})',
    );
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () {
      if (_disposed || _roomId != roomId) return;
      _open(roomId, isReconnect: true);
    });
  }

  /// 關閉目前的連線（不影響重連計畫）
  void _closeChannel() {
    _channelSubscription?.cancel();
    _channelSubscription = null;
    _channel?.sink.close(status.goingAway);
    _channel = null;
    _heartbeatTimer?.cancel();
    _isConnected = false;
  }

  /// 手動斷開：取消重連，進行中的連線作廢
  void disconnect() {
    _roomId = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _connectSeq++;
    _isConnecting = false;
    _closeChannel();
  }

  void _sendAuth(int roomId, String token) {
    final uid = AuthService.isLoggedIn ? (AuthService.mid ?? 0) : 0;
    final buvid = _generateBuvid();

    _log(
      '🔐 Sending Auth (Room: $roomId, UID: $uid, Proto: 2, Buvid: $buvid)...',
    );
    if (token.isEmpty) _log('⚠️ Warning: Token is empty');

    final body = jsonEncode({
      'uid': uid,
      'roomid': roomId,
      'protover': 2,
      'buvid': buvid,
      'platform': 'web',
      'type': 2,
      'key': token,
    });

    _sendPacket(1, 7, utf8.encode(body));
  }

  String _generateBuvid() {
    final random = Random();
    final buf = StringBuffer();
    for (var i = 0; i < 32; i++) {
      final digit = random.nextInt(16);
      buf.write(digit.toRadixString(16).toUpperCase());
    }
    buf.write('infoc');
    return buf.toString();
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    // 每 30 秒傳送一次心跳
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 30), (timer) {
      if (_isConnected) {
        // Bilibili quirk: server expects "[object Object]" as heartbeat body
        // to return correct popularity. Empty body returns 1.
        _sendPacket(
          1,
          2,
          utf8.encode('[object Object]'),
        ); // Opcode 2 = Heartbeat
        // debugPrint('💓 Heartbeat sent');
      }
    });
  }

  /// 封包併傳送
  /// Total Len (4) | Header Len (2) | Proto Ver (2) | Opcode (4) | Seq (4) | Body
  void _sendPacket(int ver, int op, List<int> body) {
    final headerLen = 16;
    final totalLen = headerLen + body.length;
    final buffer = ByteData(totalLen);

    buffer.setUint32(0, totalLen);
    buffer.setUint16(4, headerLen);
    buffer.setUint16(6, ver);
    buffer.setUint32(8, op);
    buffer.setUint32(12, 1); // Seq, always 1

    for (var i = 0; i < body.length; i++) {
      buffer.setUint8(16 + i, body[i]);
    }

    _channel?.sink.add(buffer.buffer.asUint8List());
  }

  /// 處理接收到的二進位制資料
  void _handleMessage(dynamic message) {
    if (message is! List<int>) return;

    final data = Uint8List.fromList(message);
    var offset = 0;

    while (offset < data.length) {
      if (data.length - offset < 16) break;

      final view = ByteData.sublistView(data, offset);
      final totalLen = view.getUint32(0);
      final ver = view.getUint16(6);
      final op = view.getUint32(8);

      if (totalLen < 16) break; // Invalid packet

      // Ensure we have the full packet
      if (data.length - offset < totalLen) break;

      final body = data.sublist(offset + 16, offset + totalLen);

      if (AppLog.verbose) {
        AppLog.d('RX: Op=$op Ver=$ver Len=$totalLen'); // Verbose debug
      }

      if (op == 5) {
        // Notification
        if (ver == 0) {
          // JSON Plain Text
          try {
            final jsonStr = utf8.decode(body);
            // debugPrint('JSON: $jsonStr');
            _parseCommand(jsonDecode(jsonStr));
          } catch (e) {
            AppLog.w('JSON decode error: $e');
          }
        } else if (ver == 2) {
          // Zlib Compressed
          try {
            final decompressed = zlib.decode(body);
            // debugPrint('Zlib Decompressed: ${decompressed.length}');
            _handleMessage(decompressed); // Recursive parse
          } catch (e) {
            AppLog.w('Zlib decode error: $e');
          }
        } else if (ver == 3) {
          // Brotli Compressed
          try {
            final decompressed = brotli.decode(body);
            if (AppLog.verbose) {
              AppLog.d('Brotli Decompressed: ${decompressed.length}');
            }
            _handleMessage(decompressed); // Recursive parse
          } catch (e) {
            AppLog.w('Brotli decode error: $e');
          }
        }
      } else if (op == 3) {
        // Heartbeat Reply
        final viewers = ByteData.sublistView(body).getUint32(0);
        // debugPrint('Heartbeat Reply: $viewers');
        // 收到心跳回覆 = 連線穩定，重連次數歸零
        _reconnectAttempts = 0;
        _emit({'type': 'popularity', 'count': viewers});
      } else if (op == 8) {
        // Auth Reply
        _log('✅ Live WS Auth Success');
      }

      offset += totalLen;
    }
  }

  void _parseCommand(Map<String, dynamic> json) {
    if (!json.containsKey('cmd')) return;
    final cmd = json['cmd'] as String;
    // _log('CMD: $cmd'); // Enable debug to see traffic

    try {
      if (cmd == 'DANMU_MSG') {
        final info = json['info'] as List;
        final content = info[1] as String;
        final user = info[2] as List;
        final userName = user[1] as String;

        if (AppLog.verbose) _log('💬 Danmaku: $content');

        // Parse color
        int color = 16777215; // White
        try {
          if (info.isNotEmpty && info[0] is List && info[0].length > 3) {
            color = info[0][3];
          }
        } catch (e) {
          // ignore
        }

        _emit({
          'type': 'danmaku',
          'content': content,
          'user': userName,
          'color': color,
        });
      } else if (cmd == 'SEND_GIFT') {
        // Gift
      } else if (cmd == 'INTERACT_WORD') {
        // Entry / Follow
      }
    } catch (e) {
      _log('Error Parse CMD: $cmd\nData: $json\nError: $e');
    }
  }

  void dispose() {
    _disposed = true;
    disconnect();
    _msgController.close();
  }
}
