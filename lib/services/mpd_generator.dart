/// DASH MPD generator for Bilibili playurl "dash" payloads.
///
/// Hardening:
/// * every attribute / text value is XML-escaped;
/// * only HTTPS media URLs are emitted (plain-HTTP PCDN nodes are dropped,
///   because the app forbids cleartext traffic except to 127.0.0.1);
/// * representations without any usable HTTPS URL are skipped.
class MpdGenerator {
  /// Escape a value for use inside XML text or a double-quoted attribute.
  static String xmlEscape(Object? value) => (value ?? '')
      .toString()
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  /// Normalise a media URL to HTTPS.
  ///
  /// * https://… and //… are accepted (protocol-relative becomes https);
  /// * http://… on the default port is upgraded to https:// (string-level,
  ///   so signed query strings are not re-encoded);
  /// * http with an explicit non-80 port (typical PCDN node, no TLS there),
  ///   other schemes, relative paths or missing host return null.
  static String? forceHttps(Object? url) {
    if (url is! String || url.isEmpty) return null;
    final s = url.startsWith('//') ? 'https:$url' : url;
    final u = Uri.tryParse(s);
    if (u == null || u.host.isEmpty) return null;
    if (u.scheme == 'https') return s;
    if (u.scheme != 'http') return null;
    // Work on the raw authority so signed path/query stay byte-identical.
    final rest = s.substring('http://'.length);
    final end = rest.indexOf(RegExp(r'[/?#]'));
    final authority = end < 0 ? rest : rest.substring(0, end);
    final tail = end < 0 ? '' : rest.substring(end);
    if (authority.contains('@')) return null;
    var host = authority;
    String? port;
    if (authority.startsWith('[')) {
      final close = authority.indexOf(']');
      if (close < 0) return null;
      host = authority.substring(0, close + 1);
      final after = authority.substring(close + 1);
      if (after.startsWith(':')) port = after.substring(1);
    } else {
      final colon = authority.lastIndexOf(':');
      if (colon >= 0) {
        host = authority.substring(0, colon);
        port = authority.substring(colon + 1);
      }
    }
    if (port != null && port.isNotEmpty && port != '80') return null;
    if (host.isEmpty) return null;
    return 'https://$host$tail';
  }

  static bool _isHttps(Object? url) =>
      url is String && url.startsWith('https://');

  /// Generate a DASH MPD document from [dashData].
  ///
  /// Returns null when no video representation has an HTTPS source, so the
  /// caller can try another codec / quality instead of publishing an empty
  /// manifest. (Audio-less output is allowed.)
  static Future<String?> generate(Map<String, dynamic> dashData) async {
    final videoReps = StringBuffer();
    var videoCount = 0;
    if (dashData['video'] is List) {
      for (final video in dashData['video']) {
        if (video is Map<String, dynamic> &&
            _writeRepresentation(videoReps, video, true)) {
          videoCount++;
        }
      }
    }
    if (videoCount == 0) return null;

    final audioReps = StringBuffer();
    var audioCount = 0;
    if (dashData['audio'] is List) {
      for (final audio in dashData['audio']) {
        if (audio is Map<String, dynamic> &&
            _writeRepresentation(audioReps, audio, false)) {
          audioCount++;
        }
      }
    }

    final buffer = StringBuffer();
    buffer.writeln('<?xml version="1.0" encoding="UTF-8"?>');
    buffer.writeln('<MPD xmlns="urn:mpeg:dash:schema:mpd:2011"');
    buffer.writeln(
      '     profiles="urn:mpeg:dash:profile:isoff-on-demand:2011"',
    );
    buffer.writeln(
      '     minBufferTime="PT${xmlEscape(dashData['minBufferTime'] ?? 1.5)}S"',
    );
    buffer.writeln('     type="static"');
    buffer.writeln(
      '     mediaPresentationDuration="PT${xmlEscape(dashData['duration'])}S">',
    );
    buffer.writeln('  <Period>');
    buffer.writeln(
      '    <AdaptationSet mimeType="video/mp4" contentType="video" subsegmentAlignment="true" subsegmentStartsWithSAP="1">',
    );
    buffer.write(videoReps);
    buffer.writeln('    </AdaptationSet>');
    if (audioCount > 0) {
      buffer.writeln(
        '    <AdaptationSet mimeType="audio/mp4" contentType="audio" subsegmentAlignment="true" subsegmentStartsWithSAP="1">',
      );
      buffer.write(audioReps);
      buffer.writeln('    </AdaptationSet>');
    }
    buffer.writeln('  </Period>');
    buffer.writeln('</MPD>');
    return buffer.toString();
  }

  /// Collect HTTPS URLs (primary first, then backups), de-duplicated.
  static List<String> _httpsUrls(Map<String, dynamic> stream) {
    final urls = <String>[];
    void add(Object? u) {
      if (_isHttps(u) && !urls.contains(u)) urls.add(u as String);
    }

    add(stream['baseUrl'] ?? stream['base_url']);
    final backups = stream['backupUrl'] ?? stream['backup_url'];
    if (backups is List) {
      for (final b in backups) {
        add(b);
      }
    }
    return urls;
  }

  /// Writes one representation; returns false if it had no HTTPS source.
  static bool _writeRepresentation(
    StringBuffer buffer,
    Map<String, dynamic> stream,
    bool isVideo,
  ) {
    final urls = _httpsUrls(stream);
    if (urls.isEmpty) return false; // no secure source for this representation

    final codecs = stream['codecs'] ?? (isVideo ? 'avc1.64001E' : 'mp4a.40.2');
    buffer.write(
      '      <Representation id="${xmlEscape(stream['id'])}"'
      ' codecs="${xmlEscape(codecs)}"'
      ' bandwidth="${xmlEscape(stream['bandwidth'])}"',
    );
    if (isVideo) {
      buffer.write(
        ' width="${xmlEscape(stream['width'])}"'
        ' height="${xmlEscape(stream['height'])}"'
        ' frameRate="${xmlEscape(stream['frameRate'] ?? stream['frame_rate'])}"',
      );
    }
    buffer.writeln('>');

    for (final url in urls) {
      buffer.writeln('        <BaseURL>${xmlEscape(url)}</BaseURL>');
    }

    final seg = stream['SegmentBase'] ?? stream['segment_base'];
    if (seg is Map) {
      final init = seg['Initialization'] ?? seg['initialization'];
      final index = seg['indexRange'] ?? seg['index_range'];
      buffer.writeln('        <SegmentBase indexRange="${xmlEscape(index)}">');
      buffer.writeln('          <Initialization range="${xmlEscape(init)}"/>');
      buffer.writeln('        </SegmentBase>');
    }

    buffer.writeln('      </Representation>');
    return true;
  }
}
