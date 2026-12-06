import 'package:flutter_test/flutter_test.dart';
import 'package:ridelingo/ride_settings.dart';

void main() {
  test('settings survive a serialized round trip', () {
    const settings = RideSettings(
      sourceCode: 'de-DE',
      targetCode: 'bn-BD',
      level: 'C1-C2',
      attemptSeconds: 45,
      breakSeconds: 30,
    );

    final restored = RideSettings.fromMap(settings.toMap());

    expect(restored.source.code, 'de-DE');
    expect(restored.target.code, 'bn-BD');
    expect(restored.level, 'C1-C2');
    expect(restored.attemptSeconds, 45);
    expect(restored.breakSeconds, 30);
  });

  test('all three supported languages can be selected', () {
    expect(
      RideLanguage.all.map((language) => language.code),
      containsAll(['bn-BD', 'de-DE', 'en-US']),
    );
  });
}
