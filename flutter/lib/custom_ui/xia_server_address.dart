/// Public host of the built-in FlashDesk server.
const xiaOfficialServerHost = 'flashdesk.xiashisong.cn';

/// Built-in server address shown to users who have not configured one.
const xiaDefaultServerAddress = 'https://flashdesk.xiashisong.cn';

/// One server address split into what the client actually needs.
class XiaServerAddress {
  const XiaServerAddress({required this.apiServer, required this.host});

  /// Base URL of the account API, without a trailing slash.
  final String apiServer;

  /// Host for the rendezvous and relay servers. It never carries the API
  /// port, and an IPv6 literal keeps its brackets.
  final String host;
}

/// Parses a user-entered server address such as `flashdesk.xiashisong.cn`
/// or `http://192.168.1.10:21114`. A missing scheme means `https://`.
/// Returns null for anything that is not an http(s) address with a host.
XiaServerAddress? xiaParseServerAddress(String input) {
  var text = input.trim();
  if (text.isEmpty) return null;
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.tryParse(text);
  final scheme = uri?.scheme.toLowerCase();
  if (uri == null ||
      (scheme != 'http' && scheme != 'https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  var apiServer = uri.toString();
  while (apiServer.endsWith('/')) {
    apiServer = apiServer.substring(0, apiServer.length - 1);
  }
  if (apiServer.isEmpty) return null;
  final rawHost = uri.host;
  final host = rawHost.contains(':') && !rawHost.startsWith('[')
      ? '[$rawHost]'
      : rawHost;
  return XiaServerAddress(apiServer: apiServer, host: host);
}

bool xiaIsOfficialServerHost(String? host) =>
    host != null && host.toLowerCase() == xiaOfficialServerHost;
