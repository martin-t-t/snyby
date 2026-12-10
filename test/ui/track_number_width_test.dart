import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/ui/widgets/track_list.dart';

void main() {
  test('the # column grows with the longest number', () {
    expect(numberColumnWidth(1), 28);
    expect(numberColumnWidth(3), 28);
    // 4500 needs room for a fourth digit; 10000 for a fifth.
    expect(numberColumnWidth(4), greaterThanOrEqualTo(36));
    expect(numberColumnWidth(5), greaterThan(numberColumnWidth(4)));
  });
}
