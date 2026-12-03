import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/custom_ui/xia_server_address.dart';

void main() {
  test('the built-in server is the official https address', () {
    expect(xiaOfficialServerHost, 'flashdesk.xiashisong.cn');
    expect(xiaDefaultServerAddress, 'https://flashdesk.xiashisong.cn');
    expect(xiaIsOfficialServerHost(xiaOfficialServerHost), isTrue);
    expect(xiaIsOfficialServerHost('FlashDesk.XiaShiSong.CN'), isTrue);
    expect(xiaIsOfficialServerHost('example.com'), isFalse);
  });

  test('a bare host becomes an https api url with the same host', () {
    final parsed = xiaParseServerAddress('FlashDesk.XiaShiSong.CN/');
    expect(parsed, isNotNull);
    expect(parsed!.apiServer, 'https://flashdesk.xiashisong.cn');
    expect(parsed.host, 'flashdesk.xiashisong.cn');
  });

  test('an api port stays in the api url but not in the rendezvous host', () {
    final parsed = xiaParseServerAddress('http://192.168.1.10:21114/');
    expect(parsed, isNotNull);
    expect(parsed!.apiServer, 'http://192.168.1.10:21114');
    expect(parsed.host, '192.168.1.10');
  });

  test('invalid addresses are rejected', () {
    expect(xiaParseServerAddress('  '), isNull);
    expect(xiaParseServerAddress('ftp://example.com'), isNull);
    expect(xiaParseServerAddress('https://'), isNull);
    expect(xiaParseServerAddress('https://user:pass@example.com'), isNull);
    expect(xiaParseServerAddress('https://example.com/?a=1'), isNull);
  });
}
