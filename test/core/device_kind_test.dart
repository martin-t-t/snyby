import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/device_kind.dart';

void main() {
  tearDown(() => DeviceKind.debugOs = null);

  test('an iPhone is a phone and Apple', () {
    DeviceKind.debugOs = DeviceOs.ios;
    expect(DeviceKind.isPhone, isTrue);
    expect(DeviceKind.isApple, isTrue);
    expect(DeviceKind.isAndroid, isFalse);
    expect(DeviceKind.here, 'this iPhone');
    expect(DeviceKind.system, 'iOS');
    expect(DeviceKind.downloadsWhen, 'while SnyBy is open');
  });

  test('Android (phones, the AYN Thor) is a phone, not Apple', () {
    DeviceKind.debugOs = DeviceOs.android;
    expect(DeviceKind.isPhone, isTrue);
    expect(DeviceKind.isApple, isFalse);
    expect(DeviceKind.isAndroid, isTrue);
    expect(DeviceKind.here, 'this device');
    expect(DeviceKind.noun, 'device');
    expect(DeviceKind.system, 'Android');
    expect(DeviceKind.downloadsWhen, 'even when you leave SnyBy');
  });

  test('Windows is the desktop', () {
    DeviceKind.debugOs = DeviceOs.windows;
    expect(DeviceKind.isPhone, isFalse);
    expect(DeviceKind.isDesktop, isTrue);
    expect(DeviceKind.here, 'this PC');
    expect(DeviceKind.system, 'Windows');
  });
}
