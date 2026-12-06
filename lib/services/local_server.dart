import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'app_log.dart';

/// Loopback-only MPD server used by the video player.
///
/// The former LAN management API / Web UI on 0.0.0.0:3322
/// has been removed. This server:
/// * binds to 127.0.0.1 only, on an OS-assigned ephemeral port;
/// * serves exactly one path, an unguessable per-playback token path (".mpd");
/// * accepts only GET / HEAD and a matching Host header (anti DNS-rebinding);
/// * sends no CORS headers and marks responses no-store.
class LocalServer {
  static final LocalServer _instance = LocalServer._internal();
  static LocalServer get instance => _instance;

  LocalServer._internal();

  HttpServer? _server;
  String? _currentMpdContent;
  String _token = '';
  final Random _rng = Random.secure();

  bool get isRunning => _server != null;

  int get port => _server?.port ?? 0;

  /// URL the player should open for the current MPD.
  String get mpdUrl => 'http://127.0.0.1:$port/$_token.mpd';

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

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _currentMpdContent = null;
  }

  String _newToken() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(24, (_) => chars[_rng.nextInt(chars.length)]).join();
  }

  /// Publish a new MPD; rotates the URL token.
  void setMpdContent(String content) {
    _token = _newToken();
    _currentMpdContent = content;
  }

  /// Drop the current MPD (called when the player is disposed / switched).
  void clearMpdContent() {
    _currentMpdContent = null;
    _token = '';
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final res = request.response;
    try {
      final method = request.method;
      final host = request.headers.value(HttpHeaders.hostHeader);
      final okHost = host == '127.0.0.1:$port' || host == '127.0.0.1';
      final okPath =
          _token.isNotEmpty && request.uri.path == '/$_token.mpd';
      final remoteOk = request.connectionInfo?.remoteAddress.isLoopback ?? false;

      if (!remoteOk || !okHost) {
        res.statusCode = HttpStatus.forbidden;
      } else if (method != 'GET' && method != 'HEAD') {
        res.statusCode = HttpStatus.methodNotAllowed;
        res.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
      } else if (!okPath || _currentMpdContent == null) {
        res.statusCode = HttpStatus.notFound;
      } else {
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType('application', 'dash+xml',
            charset: 'utf-8');
        res.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        if (method == 'GET') res.write(_currentMpdContent);
      }
    } catch (e) {
      res.statusCode = HttpStatus.internalServerError;
      AppLog.e('LocalServer: request failed', e);
    } finally {
      await res.close();
    }
  }
}
