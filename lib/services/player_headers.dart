/// HTTP headers sent by the video player to media CDNs.
///
/// Deliberately contains NO login cookie: CDN URLs are pre-signed by the
/// playurl API (which is called with the cookie). Sending SESSDATA to every
/// CDN / PCDN node would leak the session to third-party edge hosts.
const Map<String, String> kPlayerHttpHeaders = {
  'User-Agent':
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36',
  'Referer': 'https://www.bilibili.com/',
  'Origin': 'https://www.bilibili.com',
};
