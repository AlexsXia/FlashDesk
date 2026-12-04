import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/custom_ui/uu_view_style.dart';

void main() {
  test('custom UI fits an unchosen original session to the window', () {
    expect(uuInitialViewStyle('original'), 'adaptive');
    expect(uuInitialViewStyle(''), 'adaptive');
    expect(uuInitialViewStyle('adaptive'), 'adaptive');
    expect(uuInitialViewStyle('custom'), 'custom');
  });
}
