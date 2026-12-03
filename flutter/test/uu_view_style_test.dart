import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/custom_ui/uu_view_style.dart';

void main() {
  test('custom UI fits an unchosen original session to the window', () {
    expect(uuResolveViewStyle('', 'original'), 'adaptive');
    expect(uuResolveViewStyle('', ''), 'adaptive');
    expect(uuResolveViewStyle('', 'adaptive'), 'adaptive');
    expect(uuResolveViewStyle('', 'custom'), 'custom');
  });

  test('a view style chosen in the custom menu wins', () {
    expect(uuResolveViewStyle('original', 'adaptive'), 'original');
    expect(uuResolveViewStyle('adaptive', 'original'), 'adaptive');
  });
}
