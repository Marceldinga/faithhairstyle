// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

import 'package:faithhairstyle/main.dart';

void main() {
  test('Faith Hair Style configuration is present', () {
    expect(supabaseUrl, isNotEmpty);
    expect(supabaseAnonKey, isNotEmpty);
    expect(whatsappNumber, isNotEmpty);
  });

  test('Follow-up migration contains consent and scheduling safeguards', () {
    final migration =
        File('supabase/migrations/20261222020000_customer_followups.sql')
            .readAsStringSync();
    expect(migration, contains('consent_followup'));
    expect(migration, contains('unsubscribed_at'));
    expect(migration, contains('schedule_customer_followups'));
    expect(migration, contains('three-week-followups'));
  });

  test('Live follow-up delivery is disabled by default', () {
    final scheduler = File(
      'supabase/functions/follow-up-scheduler/index.ts',
    ).readAsStringSync();
    expect(
      scheduler,
      contains('FOLLOWUP_LIVE_MESSAGING_ENABLED'),
    );
    expect(
      scheduler,
      contains('Live messaging is disabled until a provider is configured'),
    );
  });
}
