import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import 'xia_defaults.dart';
import 'xia_server_address.dart';

/// Address to show in the single-address server form, derived the same way as
/// the Rust side when only a rendezvous server was configured.
String xiaCurrentServerAddress() {
  final api = bind.mainGetOptionSync(key: 'api-server').trim();
  if (api.isNotEmpty) return api;
  final rendezvous =
      bind.mainGetOptionSync(key: 'custom-rendezvous-server').trim();
  if (rendezvous.isEmpty) return xiaDefaultServerAddress;
  return _apiServerFromRendezvous(rendezvous) ?? rendezvous;
}

/// Key to prefill in the optional key field. The built-in key is applied
/// automatically and is never shown.
String xiaEditableServerKey() {
  final key = bind.mainGetOptionSync(key: 'key').trim();
  return key == xiaDefaultServerKey ? '' : key;
}

/// Applies one server for the API, rendezvous and relay endpoints. On the
/// official host the built-in key always wins, so the default setup needs no
/// second field.
Future<bool> xiaApplyServerAddress(XiaServerAddress address, {String key = ''}) {
  final official = xiaIsOfficialServerHost(address.host);
  return setServerConfig(
    null,
    null,
    ServerConfig(
      idServer: address.host,
      relayServer: address.host,
      apiServer: address.apiServer,
      key: official ? xiaDefaultServerKey : key.trim(),
    ),
  );
}

String? _apiServerFromRendezvous(String rendezvous) {
  final uri = Uri.tryParse('http://$rendezvous');
  if (uri == null || uri.host.isEmpty) return null;
  if (xiaIsOfficialServerHost(uri.host)) return xiaDefaultServerAddress;
  final host = uri.host.contains(':') && !uri.host.startsWith('[')
      ? '[${uri.host}]'
      : uri.host;
  if (!uri.hasPort) return 'http://$host:21114';
  if (uri.port <= 2) return null;
  return 'http://$host:${uri.port - 2}';
}
