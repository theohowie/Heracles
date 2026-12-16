import 'package:test/test.dart';

import '../tool/hsr_local_check.dart' show inconsistentEquations;

void main() {
  test('correct final answers cannot hide inconsistent working', () {
    expect(
      inconsistentEquations([
        '**17 + 25 = 22**\n222 + 25 = 47\n17 + 25 = 42\n9 × 8 = 72',
        '9*8＝**73**',
      ]),
      ['17 + 25 = 22', '222 + 25 = 47', '9*8＝73'],
    );
    expect(inconsistentEquations(['17 ＋ 25 ＝ 42', '9 x 8 = 72']), isEmpty);
  });
}
