import 'package:firebase_auth/firebase_auth.dart' as fa;
import 'package:google_sign_in/google_sign_in.dart';
import '../utils/auth_constants.dart';
import 'package:flutter/services.dart';

/// Wraps firebase_auth to provide a clean service interface for the app.
///
/// Security guarantees:
///   • Passwords are never stored, logged, or inspected by this class.
///   • All network calls go through Firebase SDK which uses HTTPS.
///   • Firebase ID tokens are managed by the SDK; we never read them.
///   • [errorMessage] accepts [Object] (not [Exception]) so a
///     [fa.FirebaseAuthException] is always matched before falling back
///     to the generic message — no important error is silently swallowed.
class AuthService {
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;
  AuthService._internal();

  static String? _initializationError;

  /// Returns the exact error message if Firebase initialization failed, or null if healthy.
  static String? get initializationError => _initializationError;

  fa.FirebaseAuth? get _auth {
    try {
      final auth = fa.FirebaseAuth.instance;
      _initializationError = null;
      return auth;
    } catch (e) {
      _initializationError = e.toString();
      return null;
    }
  }

  /// True when Firebase is initialized and FirebaseAuth instance is available.
  bool get isFirebaseAvailable => _auth != null;

  fa.FirebaseAuth get _requiredAuth {
    final auth = _auth;
    if (auth == null) {
      throw fa.FirebaseAuthException(
        code: 'app-not-initialized',
        message: 'Firebase is not initialized or unavailable.',
      );
    }
    return auth;
  }

  /// Google Sign-In needs an OAuth client whose registered signing
  /// certificate matches the certificate the APK was built with.
  ///
  /// `android/app/google-services.json` carries the `oauth_client` entries the
  /// plugin needs (`client_type: 1` Android + `client_type: 3` Web), and the
  /// Firebase Android app now lists this machine's fingerprints:
  ///   • debug keystore   SHA-1 0700bb70aba9998eea3651554191c8c2f3c6818c
  ///   • swordfm-release  SHA-1 2dd0c80d49241b1177f28efa234fcb5b0e097781
  ///
  /// A build signed with any other key still gets `ApiException: 10`
  /// (DEVELOPER_ERROR), and Play services caches the OAuth config for a while,
  /// so a freshly registered fingerprint may take a few minutes — or a reinstall
  /// plus app restart — before the account chooser appears. No `clientId` is
  /// passed here on purpose: on Android the plugin picks up
  /// `default_web_client_id` from the generated resources.
  /// Email/password auth needs no OAuth client at all.
  static final _googleSignIn = GoogleSignIn(
    scopes: ['email'],
    serverClientId: AuthConstants.serverClientId,
  );

  // ─── State ─────────────────────────────────────────────────────────────────

  /// Stream of the current auth state (null = signed out, empty when Firebase unavailable).
  Stream<fa.User?> get authStateChanges =>
      _auth?.authStateChanges() ?? const Stream.empty();

  /// Current user, or null if not signed in or Firebase is unavailable.
  fa.User? get currentUser => _auth?.currentUser;

  /// Whether the current user has verified their email address.
  bool get isEmailVerified => currentUser?.emailVerified ?? false;

  /// True when the signed-in Firebase user has a Google provider linked.
  bool get isGoogleUser =>
      currentUser?.providerData.any((p) => p.providerId == 'google.com') ??
      false;

  /// The Google account linked to the current Firebase user, if any.
  GoogleSignInAccount? get googleAccount => _googleSignIn.currentUser;

  /// True only when a user is signed in AND has verified their email.
  bool get isAuthenticated => currentUser != null && currentUser!.emailVerified;

  // ─── Sign Up ───────────────────────────────────────────────────────────────

  /// Creates a new account with [email] and [password], then sends a
  /// verification email automatically.
  ///
  /// Throws [fa.FirebaseAuthException] on failure (e.g. email-already-in-use,
  /// weak-password, invalid-email).
  Future<fa.UserCredential> signUp({
    required String email,
    required String password,
  }) async {
    _validateInput(email, password);
    final cred = await _requiredAuth.createUserWithEmailAndPassword(
      email: email,
      password: password,
    );
    // Always send a verification email after creation so the user can
    // confirm ownership before accessing sync features.
    try {
      await cred.user?.sendEmailVerification();
    } catch (_) {
      // Non-fatal: account was created; verification can be re-sent later.
    }
    return cred;
  }

  // ─── Sign In ───────────────────────────────────────────────────────────────

  /// Signs in with [email] and [password].
  ///
  /// Throws [fa.FirebaseAuthException] on failure (e.g. invalid-credential,
  /// user-not-found, user-disabled, too-many-requests).
  Future<fa.UserCredential> signIn({
    required String email,
    required String password,
  }) async {
    _validateInput(email, password);
    return await _requiredAuth.signInWithEmailAndPassword(
      email: email,
      password: password,
    );
  }

  // ─── Google Sign-In ────────────────────────────────────────────────────────

  /// Signs in with Google, linking the Google account to Firebase Auth.
  ///
  /// Returns the [fa.UserCredential] on success.
  /// Throws [fa.FirebaseAuthException] on auth failure.
  /// Returns null if the user cancels the Google sign-in sheet.
  Future<fa.UserCredential?> signInWithGoogle() async {
    // Trigger the Google sign-in flow.
    final googleUser = await _googleSignIn.signIn();
    if (googleUser == null) return null; // user cancelled

    final googleAuth = await googleUser.authentication;
    final credential = fa.GoogleAuthProvider.credential(
      accessToken: googleAuth.accessToken,
      idToken: googleAuth.idToken,
    );

    return await _requiredAuth.signInWithCredential(credential);
  }

  // ─── Sign Out ──────────────────────────────────────────────────────────────

  Future<void> signOut() async {
    await _auth?.signOut();
    try {
      await _googleSignIn.signOut();
    } catch (_) {}
  }

  // ─── Password Reset ────────────────────────────────────────────────────────

  /// Sends a password-reset email to [email].
  Future<void> sendPasswordResetEmail(String email) async {
    await _requiredAuth.sendPasswordResetEmail(email: email);
  }

  // ─── Email Verification ────────────────────────────────────────────────────

  /// Re-sends the verification email to the currently signed-in user.
  Future<void> sendEmailVerification() async {
    await currentUser?.sendEmailVerification();
  }

  /// Reloads the user's profile so [isEmailVerified] reflects the latest state.
  Future<void> reloadUser() async {
    await currentUser?.reload();
  }

  // ─── Account Management ────────────────────────────────────────────────────

  /// Updates the account password.
  Future<void> updatePassword(String newPassword) async {
    final user = currentUser;
    if (user == null) throw StateError('No user is signed in');
    if (newPassword.length < 6) {
      throw ArgumentError('Password must be at least 6 characters');
    }
    await user.updatePassword(newPassword);
  }

  /// Deletes the current account. Signs the user out on success.
  Future<void> deleteAccount() async {
    final user = currentUser;
    if (user == null) throw StateError('No user is signed in');
    await user.delete();
  }

  // ─── Validation ────────────────────────────────────────────────────────────

  static void _validateInput(String email, String password) {
    if (email.isEmpty || !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      throw ArgumentError('Please enter a valid email address');
    }
    if (password.length < 6) {
      throw ArgumentError('Password must be at least 6 characters');
    }
  }

  // ─── Error mapping ─────────────────────────────────────────────────────────

  /// Converts any auth-related error into a user-friendly message.
  ///
  /// Accepts [Object] (not [Exception]) so that [fa.FirebaseAuthException],
  /// [ArgumentError], [StateError], and unknown exceptions are all handled.
  ///
  /// Firebase Auth SDK ≥ 3.x maps `wrong-password` to `invalid-credential`
  /// with a `[firebase_auth/invalid-credential]` code, so we check the
  /// typed [fa.FirebaseAuthException.code] field before falling back to
  /// string matching.
  static String errorMessage(Object e) {
    // ── Typed Firebase exception (preferred path) ──
    if (e is fa.FirebaseAuthException) {
      switch (e.code) {
        case 'email-already-in-use':
          return 'An account with this email already exists. Sign in instead.';
        case 'invalid-email':
          return 'The email address is not valid.';
        case 'weak-password':
          return 'Password is too weak — use at least 6 characters.';
        case 'user-not-found':
          return 'No account found with this email.';
        case 'wrong-password':
          return 'Incorrect password. Try again or reset it below.';
        case 'invalid-credential':
          // Firebase SDK ≥ 3.x: covers wrong-password + invalid-email combos.
          return 'Incorrect email or password.';
        case 'user-disabled':
          return 'This account has been disabled. Contact support.';
        case 'too-many-requests':
          return 'Too many attempts. Wait a moment and try again.';
        case 'network-request-failed':
          return 'Network error — check your internet connection.';
        case 'operation-not-allowed':
          return 'This sign-in method is not enabled. Contact support.';
        case 'requires-recent-login':
          return 'Please sign out and sign back in, then try again.';
        case 'account-exists-with-different-credential':
          return 'An account already exists with a different sign-in method for this email.';
        case 'sign-in-cancelled':
          return 'Sign-in was cancelled.';
        default:
          if (e.message != null && e.message!.isNotEmpty) {
            return '${e.message} (${e.code})';
          }
          break;
      }
    }

    // ── Local validation errors (ArgumentError / StateError) ──
    if (e is ArgumentError || e is StateError) {
      return e.toString().replaceFirst(RegExp(r'^(ArgumentError|StateError): '), '');
    }

    // ── Platform exceptions (e.g. Google Sign-In) ──
    if (e is PlatformException) {
      if (e.code == 'sign_in_canceled') {
        return 'Sign-in was cancelled.';
      } else if (e.code == 'network_error') {
        return 'Network error — check your internet connection.';
      } else if (e.message?.contains('ApiException: 10') == true) {
        return 'Google Sign-In configuration error: Missing SHA-1 fingerprint in Firebase Console.';
      }
      return e.message ?? e.toString();
    }

    // ── String-based fallback for unexpected wrappings ──
    final msg = e.toString().toLowerCase();
    if (msg.contains('network')) return 'Network error — check your internet connection.';
    if (msg.contains('email-already-in-use')) return 'An account with this email already exists.';
    if (msg.contains('invalid-email')) return 'The email address is not valid.';
    if (msg.contains('weak-password')) return 'Password is too weak — use at least 6 characters.';
    if (msg.contains('user-not-found')) return 'No account found with this email.';
    if (msg.contains('wrong-password') || msg.contains('invalid-credential')) {
      return 'Incorrect email or password.';
    }
    if (msg.contains('too-many-requests')) return 'Too many attempts. Wait a moment and try again.';
    if (msg.contains('user-disabled')) return 'This account has been disabled. Contact support.';

    return 'Authentication failed: ${e.toString()}';
  }
}
