import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/custom_ui/xia_view_style.dart';

void main() {
  test('custom UI fits an unchosen original session to the window', () {
    expect(xiaResolveViewStyle('', 'original'), 'adaptive');
    expect(xiaResolveViewStyle('', ''), 'adaptive');
    expect(xiaResolveViewStyle('', 'adaptive'), 'adaptive');
    expect(xiaResolveViewStyle('', 'custom'), 'custom');
  });

  test('a view style chosen in the custom menu wins', () {
    expect(xiaResolveViewStyle('original', 'adaptive'), 'original');
    expect(xiaResolveViewStyle('adaptive', 'original'), 'adaptive');
  });
}
