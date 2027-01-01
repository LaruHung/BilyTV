import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'app_log.dart';

/// Loopback-only MPD server used by the video player.
///
/// The former LAN management API / Web UI on 0.0.0.0:3322
/// has been removed. This server:
/// * binds to 127.0.0.1 only, on an OS-assigned ephemeral port;
/// * serves only unguessable per-playback token paths (".mpd"); at most a few
///   at once (main player + card preview), each released independently;
/// * accepts only GET / HEAD and a matching Host header (anti DNS-rebinding);
/// * sends no CORS headers and marks responses no-store.
class LocalServer {
  static final LocalServer _instance = LocalServer._internal();
  static LocalServer get instance => _instance;

  LocalServer._internal();

  HttpServer? _server;
  /// token → MPD 內容（正片與卡片預覽各一份；最多保留 [_maxDocs] 份）
  final Map<String, String> _docs = {};
  static const int _maxDocs = 4;
  final Random _rng = Random.secure();

  int get port => _server?.port ?? 0;

  String _urlFor(String token) => 'http://127.0.0.1:$port/$token.mpd';

  Future<void> start() async {
    if (_server != null) return;
    try {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server!.listen(_handleRequest, onError: (_) {});
      AppLog.i('LocalServer: loopback MPD server started');
    } catch (e) {
      AppLog.e('LocalServer: start failed', e);
    }
  }

  String _newToken() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(24, (_) => chars[_rng.nextInt(chars.length)]).join();
  }

  /// Publish a new MPD and return its URL (null if the server is unavailable).
  ///
  /// Each call rotates the token, so a stale URL can never read a newer MPD.
  Future<String?> publish(String content) async {
    if (_server == null) await start(); // retry a failed bind once
    if (_server == null) {
      AppLog.e('LocalServer: unavailable, MPD not published');
      return null;
    }
    final token = _newToken();
    _docs[token] = content;
    // 保險：萬一有漏釋放的，丟掉最舊的
    while (_docs.length > _maxDocs) {
      _docs.remove(_docs.keys.first);
    }
    return _urlFor(token);
  }

  /// Release the MPD published at [url]. Other published MPDs are untouched.
  void release(String? url) {
    if (url == null) return;
    final path = Uri.tryParse(url)?.path ?? '';
    if (!path.startsWith('/') || !path.endsWith('.mpd')) return;
    _docs.remove(path.substring(1, path.length - 4));
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final res = request.response;
    try {
      final method = request.method;
      final host = request.headers.value(HttpHeaders.hostHeader);
      final okHost = host == '127.0.0.1:$port' || host == '127.0.0.1';
      final path = request.uri.path;
      final token = path.startsWith('/') && path.endsWith('.mpd')
          ? path.substring(1, path.length - 4)
          : '';
      final content = token.isEmpty ? null : _docs[token];
      final remoteOk =
          request.connectionInfo?.remoteAddress.isLoopback ?? false;

      if (!remoteOk || !okHost) {
        res.statusCode = HttpStatus.forbidden;
      } else if (method != 'GET' && method != 'HEAD') {
        res.statusCode = HttpStatus.methodNotAllowed;
        res.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
      } else if (content == null) {
        res.statusCode = HttpStatus.notFound;
      } else {
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType(
          'application',
          'dash+xml',
          charset: 'utf-8',
        );
        res.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        if (method == 'GET') res.write(content);
      }
    } catch (e) {
      res.statusCode = HttpStatus.internalServerError;
      AppLog.e('LocalServer: request failed', e);
    } finally {
      await res.close();
    }
  }
}
