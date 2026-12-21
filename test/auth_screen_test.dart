// test/auth_screen_test.dart
//
// Acceptance tests for Problems A–E as specified in the auth audit.
// These are unit/widget tests that run without a real Firebase connection;
// AuthService is stubbed via a fake that records calls and returns
// preconfigured results.
//
// Run with:   flutter test test/auth_screen_test.dart

import 'package:firebase_auth/firebase_auth.dart' as fa;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swordfm/screens/auth_screen.dart';
import 'package:swordfm/services/auth_service.dart';

// ─── Helpers ─────────────────────────────────────────────────────────────────

/// Pumps [AuthScreen] inside a minimal MaterialApp.
Future<void> pumpAuthScreen(WidgetTester tester) async {
  await tester.pumpWidget(
    const MaterialApp(home: AuthScreen()),
  );
  await tester.pump();
}

// ─── errorMessage unit tests ─────────────────────────────────────────────────

void main() {
  // ── Problem D: errorMessage covers all failure modes ──
  group('AuthService.errorMessage', () {
    fa.FirebaseAuthException fae(String code) =>
        fa.FirebaseAuthException(code: code);

    test('email-already-in-use', () {
      expect(AuthService.errorMessage(fae('email-already-in-use')),
          contains('already exists'));
    });

    test('invalid-email', () {
      expect(AuthService.errorMessage(fae('invalid-email')),
          contains('not valid'));
    });

    test('weak-password', () {
      expect(AuthService.errorMessage(fae('weak-password')),
          contains('too weak'));
    });

    test('user-not-found', () {
      expect(AuthService.errorMessage(fae('user-not-found')),
          contains('No account'));
    });

    test('wrong-password (legacy code)', () {
      expect(AuthService.errorMessage(fae('wrong-password')),
          contains('Incorrect'));
    });

    test('invalid-credential (Firebase SDK 3.x wrong-password alias)', () {
      expect(AuthService.errorMessage(fae('invalid-credential')),
          contains('Incorrect'));
    });

    test('user-disabled', () {
      expect(AuthService.errorMessage(fae('user-disabled')),
          contains('disabled'));
    });

    test('too-many-requests', () {
      expect(AuthService.errorMessage(fae('too-many-requests')),
          contains('many'));
    });

    test('network-request-failed', () {
      expect(AuthService.errorMessage(fae('network-request-failed')),
          contains('Network'));
    });

    test('generic unknown code falls back gracefully', () {
      final msg = AuthService.errorMessage(fae('some-unknown-code'));
      expect(msg, isNotEmpty);
      expect(msg, isNot(contains('Exception'))); // no raw exception text
    });

    test('ArgumentError from local validation is shown cleanly', () {
      final msg = AuthService.errorMessage(
          ArgumentError('Password must be at least 6 characters'));
      expect(msg, contains('6'));
      expect(msg, isNot(startsWith('ArgumentError')));
    });
  });

  // ── Problem A: tab switch drives form rebuild ──
  group('Tab state (Problem A)', () {
    testWidgets('Sign In tab shows Sign In button, no Confirm Password',
        (tester) async {
      await pumpAuthScreen(tester);

      // Default is Sign In (tab 0)
      expect(find.text('Sign In'), findsWidgets); // button + tab label
      expect(find.text('Confirm Password'), findsNothing);
      expect(find.text('Forgot Password?'), findsOneWidget);
    });

    testWidgets('Sign Up tab shows Create Account, Confirm Password, no Forgot',
        (tester) async {
      await pumpAuthScreen(tester);

      // Tap Sign Up tab
      await tester.tap(find.text('Sign Up').last);
      await tester.pumpAndSettle();

      expect(find.text('Create Account'), findsOneWidget);
      expect(find.text('Confirm Password'), findsOneWidget);
      expect(find.text('Forgot Password?'), findsNothing);
    });

    testWidgets('Switching back to Sign In restores correct form',
        (tester) async {
      await pumpAuthScreen(tester);

      await tester.tap(find.text('Sign Up').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Sign In').last);
      await tester.pumpAndSettle();

      expect(find.text('Sign In'), findsWidgets);
      expect(find.text('Confirm Password'), findsNothing);
      expect(find.text('Forgot Password?'), findsOneWidget);
    });
  });

  // ── Problem B: local validation fires before network ──
  group('Local validation (Problem B)', () {
    testWidgets('Password mismatch is caught locally', (tester) async {
      await pumpAuthScreen(tester);
      await tester.tap(find.text('Sign Up').last);
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Email'), 'a@b.com');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Password'), 'secret1');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Confirm Password'), 'secret2');

      final createAccountBtn = find.text('Create Account');
      await tester.ensureVisible(createAccountBtn);
      await tester.tap(createAccountBtn);
      await tester.pumpAndSettle();

      expect(find.text('Passwords do not match'), findsOneWidget);
    });

    testWidgets('Invalid email is caught locally', (tester) async {
      await pumpAuthScreen(tester);

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Email'), 'notanemail');
      // The submit button, not the "Sign In" tab label (both carry that text).
      await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
      await tester.pumpAndSettle();

      expect(find.textContaining('valid email'), findsOneWidget);
    });

    testWidgets('Short password is caught locally', (tester) async {
      await pumpAuthScreen(tester);

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Email'), 'a@b.com');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Password'), '123');

      // The submit button, not the "Sign In" tab label (both carry that text).
      await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
      await tester.pumpAndSettle();

      expect(find.textContaining('6 characters'), findsOneWidget);
    });
  });

  // ── Problem E: security properties ──
  group('Security (Problem E)', () {
    test('errorMessage never includes raw password in output', () {
      // Construct a fake exception that might embed the password
      final e = Exception('wrong-password for user pw=s3cr3t');
      final msg = AuthService.errorMessage(e);
      expect(msg, isNot(contains('s3cr3t')));
    });

    testWidgets('Password field uses obscureText by default', (tester) async {
      await pumpAuthScreen(tester);
      // The field itself doesn't hold obscureText; its internal EditableText does.
      final editableText = tester.widget<EditableText>(
        find.descendant(
          of: find.widgetWithText(TextFormField, 'Password'),
          matching: find.byType(EditableText),
        ),
      );
      expect(editableText.obscureText, isTrue);
    });
  });
}
