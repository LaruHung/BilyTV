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

  /// Upgrade an http:// media URL to https://. Returns null for unusable input.
  static String? forceHttps(Object? url) {
    if (url is! String || url.isEmpty) return null;
    if (url.startsWith('//')) return 'https:$url';
    if (url.startsWith('http://')) return 'https://${url.substring(7)}';
    return url;
  }

  static bool _isHttps(Object? url) =>
      url is String && url.startsWith('https://');

  /// Generate a DASH MPD document from [dashData].
  static Future<String> generate(Map<String, dynamic> dashData) async {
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

    if (dashData['video'] is List) {
      buffer.writeln(
        '    <AdaptationSet mimeType="video/mp4" contentType="video" subsegmentAlignment="true" subsegmentStartsWithSAP="1">',
      );
      for (final video in dashData['video']) {
        if (video is Map<String, dynamic>) {
          _writeRepresentation(buffer, video, true);
        }
      }
      buffer.writeln('    </AdaptationSet>');
    }

    if (dashData['audio'] is List) {
      buffer.writeln(
        '    <AdaptationSet mimeType="audio/mp4" contentType="audio" subsegmentAlignment="true" subsegmentStartsWithSAP="1">',
      );
      for (final audio in dashData['audio']) {
        if (audio is Map<String, dynamic>) {
          _writeRepresentation(buffer, audio, false);
        }
      }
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

  static void _writeRepresentation(
    StringBuffer buffer,
    Map<String, dynamic> stream,
    bool isVideo,
  ) {
    final urls = _httpsUrls(stream);
    if (urls.isEmpty) return; // no secure source for this representation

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
  }
}
