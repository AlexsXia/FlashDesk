import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/custom_ui/uu_server_address.dart';

void main() {
  test('the built-in server is the official https address', () {
    expect(uuOfficialServerHost, 'flashdesk.xiashisong.cn');
    expect(uuDefaultServerAddress, 'https://flashdesk.xiashisong.cn');
    expect(uuIsOfficialServerHost(uuOfficialServerHost), isTrue);
    expect(uuIsOfficialServerHost('FlashDesk.XiaShiSong.CN'), isTrue);
    expect(uuIsOfficialServerHost('example.com'), isFalse);
  });

  test('a bare host becomes an https api url with the same host', () {
    final parsed = uuParseServerAddress('FlashDesk.XiaShiSong.CN/');
    expect(parsed, isNotNull);
    expect(parsed!.apiServer, 'https://flashdesk.xiashisong.cn');
    expect(parsed.host, 'flashdesk.xiashisong.cn');
  });

  test('an api port stays in the api url but not in the rendezvous host', () {
    final parsed = uuParseServerAddress('http://192.168.1.10:21114/');
    expect(parsed, isNotNull);
    expect(parsed!.apiServer, 'http://192.168.1.10:21114');
    expect(parsed.host, '192.168.1.10');
  });

  test('invalid addresses are rejected', () {
    expect(uuParseServerAddress('  '), isNull);
    expect(uuParseServerAddress('ftp://example.com'), isNull);
    expect(uuParseServerAddress('https://'), isNull);
    expect(uuParseServerAddress('https://user:pass@example.com'), isNull);
    expect(uuParseServerAddress('https://example.com/?a=1'), isNull);
  });
}
