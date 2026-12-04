import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/custom_ui/xia_view_style.dart';

void main() {
  test('custom UI fits an unchosen original session to the window', () {
    expect(xiaInitialViewStyle('original'), 'adaptive');
    expect(xiaInitialViewStyle(''), 'adaptive');
    expect(xiaInitialViewStyle('adaptive'), 'adaptive');
    expect(xiaInitialViewStyle('custom'), 'custom');
  });
}
