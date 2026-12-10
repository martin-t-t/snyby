import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Adds the bundled fonts' SIL OFL licences to the app's licence page.
void registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final (family, file) in const [
      ('Inter', 'assets/fonts/Inter-OFL.txt'),
      ('Cormorant Garamond', 'assets/fonts/CormorantGaramond-OFL.txt'),
    ]) {
      yield LicenseEntryWithLineBreaks(
          [family], await rootBundle.loadString(file));
    }
  });
}
