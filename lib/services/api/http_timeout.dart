import 'dart:convert';
import 'package:http/http.dart' as http;

/// 所有 B 站 API 請求的統一逾時：網路卡住時不要讓畫面無限轉圈。
const Duration kApiTimeout = Duration(seconds: 10);

Future<http.Response> apiGet(Uri url, {Map<String, String>? headers}) =>
    http.get(url, headers: headers).timeout(kApiTimeout);

Future<http.Response> apiPost(
  Uri url, {
  Map<String, String>? headers,
  Object? body,
  Encoding? encoding,
}) => http
    .post(url, headers: headers, body: body, encoding: encoding)
    .timeout(kApiTimeout);
