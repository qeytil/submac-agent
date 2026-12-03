import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:agent/config.dart';

// The version drift trap: pubspec.yaml moved from 1.13.79 to 1.13.141 while
// AppConfig.version stayed at '1.13.79', so Settings (and anything reading
// AppConfig before the platform's versionName loads) showed a stale version.
// This test makes the two files move together.
void main() {
  test('AppConfig.version matches pubspec.yaml', () {
    final lines = File('pubspec.yaml').readAsLinesSync();
    final line = lines.firstWhere((l) => l.startsWith('version:'));
    final pubspec = line.split(':')[1].trim().split('+').first;
    expect(
      AppConfig.version,
      pubspec,
      reason: 'lib/config.dart AppConfig.version must stay in step with pubspec.yaml',
    );
  });
}
