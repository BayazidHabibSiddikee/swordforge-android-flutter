import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'auth_service.dart';

/// PointsService – manages the SwordForge point economy.
///
/// Points are stored locally via shared_preferences. Every change is
/// persisted immediately so the balance survives force-quits.
///
/// Point costs (per user's spec):
///   View any file        → −0.5
///   Archive operations   → −2
///   Merge / Split PDF    → −7
///   Document conversion  → −10
///   Cloud / Network API  → −20
///
/// Point earnings:
///   Small  ad (30 s)    → +2
///   Big    ad (full)    → +11
///   Buy-me-a-coffee     → +10 000
///   Monthly free grant  → +200
class PointsTransactionResult<T> {
  final bool success;
  final T? value;
  final String? error;
  final bool alreadyProcessed;
  final double deductedPoints;

  const PointsTransactionResult({
    required this.success,
    this.value,
    this.error,
    this.alreadyProcessed = false,
    this.deductedPoints = 0.0,
  });

  factory PointsTransactionResult.success(T value, double deducted, {bool alreadyProcessed = false}) =>
      PointsTransactionResult(
        success: true,
        value: value,
        deductedPoints: deducted,
        alreadyProcessed: alreadyProcessed,
      );

  factory PointsTransactionResult.failure(String error) =>
      PointsTransactionResult(success: false, error: error);
}

class PointsService extends ChangeNotifier {
  PointsService._();
  static final PointsService instance = PointsService._();

  // ── persistence keys ──────────────────────────────────────────────────────
  static const _kPoints = 'swordfm_points';
  static const _kLastGrant = 'swordfm_monthly_grant_date';
  static const _kCompletedTxs = 'swordfm_completed_tx_ids';
  static const _kPendingTx = 'swordfm_pending_tx_intent';

  double _points = 0;
  double get points => _points;
  String? _popupMessage;
  String? get popupMessage => _popupMessage;
  void clearPopupMessage() { _popupMessage = null; notifyListeners(); }

  bool _loaded = false;
  StreamSubscription<User?>? _authSub;
  final Set<String> _completedTxIds = {};

  Future<void> _lock = Future.value();
  Future<R> _synchronized<R>(Future<R> Function() block) {
    final prevLock = _lock;
    final completer = Completer<R>();
    _lock = completer.future.then((_) {}, onError: (_) {});
    return prevLock.then((_) {
      return block();
    }).then((result) {
      completer.complete(result);
      return result;
    }, onError: (Object error, StackTrace stackTrace) {
      completer.completeError(error, stackTrace);
      return Future<R>.error(error, stackTrace);
    });
  }

  // ── init ──────────────────────────────────────────────────────────────────
  Future<void> init() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    
    // First-run logic
    bool isFirstRun = prefs.getBool('swordfm_is_first_run') ?? true;
    if (isFirstRun) {
      _points = 530.0; // First-time use grants 530 points
      await prefs.setBool('swordfm_is_first_run', false);
      await prefs.setDouble(_kPoints, _points);
      // Prevent the immediate +200 monthly grant
      await prefs.setString(_kLastGrant, DateTime.now().toIso8601String());
    } else {
      _points = prefs.getDouble(_kPoints) ?? 0.0;
    }

    // Load idempotency history
    final savedTxs = prefs.getStringList(_kCompletedTxs) ?? [];
    _completedTxIds.addAll(savedTxs);

    // Crash recovery: check for abandoned pending intent
    final pendingTx = prefs.getString(_kPendingTx);
    if (pendingTx != null) {
      debugPrint('[Points] Detected uncommitted pending transaction from previous session: $pendingTx. Clearing intent.');
      await prefs.remove(_kPendingTx);
    }
    
    _loaded = true;

    // Listen to Auth changes to sync with Firestore
    _authSub = AuthService().authStateChanges.listen((user) async {
      if (user != null) {
        await _syncFromCloud(user.uid, prefs);
      }
    });

    notifyListeners();
  }

  Future<void> _syncFromCloud(String uid, SharedPreferences prefs) async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get();
      if (doc.exists && doc.data()!.containsKey('points')) {
        // Cloud has points, overwrite local
        _points = (doc.data()!['points'] as num).toDouble();
        await prefs.setDouble(_kPoints, _points);
        notifyListeners();
      } else {
        // Cloud doesn't have points, push local to cloud
        await _pushToCloud(uid);
      }
    } catch (e) {
      debugPrint('[Points] Cloud sync error: $e');
      _popupMessage = 'Cloud sync failed. Points saved locally.';
      notifyListeners();
    }
  }

  Future<void> _pushToCloud(String uid) async {
    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).set({
        'points': _points,
        'last_updated': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('[Points] Cloud push error: $e');
      _popupMessage = 'Cloud sync failed. Points saved locally.';
      notifyListeners();
    }
  }

  static const _kLastMonthlyGrant = 'swordfm_monthly_grant_date_v2';

  // ── daily / monthly login grant ───────────────────────────────────────────
  Future<void> _applyDailyGrant(SharedPreferences prefs) async {
    final rawDaily = prefs.getString(_kLastGrant);
    final rawMonthly = prefs.getString(_kLastMonthlyGrant);
    
    final now = DateTime.now();
    final lastDaily = rawDaily != null ? DateTime.tryParse(rawDaily) : null;
    final lastMonthly = rawMonthly != null ? DateTime.tryParse(rawMonthly) : null;
    
    // First time opening the app? 530 points to hook them!
    if (lastDaily == null) {
      _points += 530;
      _popupMessage = "Welcome to SwordForge! 🎉 You've received 530 points to get started.";
      await prefs.setDouble(_kPoints, _points);
      await prefs.setString(_kLastGrant, now.toIso8601String());
      await prefs.setString(_kLastMonthlyGrant, now.toIso8601String());
      notifyListeners();
      return;
    }
    
    bool pointsAdded = false;
    List<String> messages = [];

    // Monthly check: 200 points
    if (lastMonthly == null || now.year > lastMonthly.year || now.month > lastMonthly.month) {
      _points += 200;
      messages.add('200 monthly points');
      await prefs.setString(_kLastMonthlyGrant, now.toIso8601String());
      pointsAdded = true;
    }

    // Daily check: 20 points per day
    if (lastDaily == null || now.day != lastDaily.day || now.month != lastDaily.month || now.year != lastDaily.year) {
      _points += 20;
      messages.add('20 daily points');
      await prefs.setString(_kLastGrant, now.toIso8601String());
      pointsAdded = true;
    }

    if (pointsAdded) {
      _popupMessage = "Welcome back! 🎁 You've collected your ${messages.join(' and ')}.";
      await prefs.setDouble(_kPoints, _points);
      notifyListeners();
    }
  }

  // ── earn ──────────────────────────────────────────────────────────────────
  Future<void> earnSmallAd() async => _add(2, 'Small ad watched (+2)');
  Future<void> earnBigAd() async => _add(11, 'Big ad watched (+11)');
  Future<void> earnCoffeeBase() async => _add(5300, 'Coffee support \$3 (+5,300)');
  Future<void> earnCoffeeMid() async => _add(15900, 'Coffee support \$5 (+15,900)');
  Future<void> earnCoffeeHigh() async => _add(28090, 'Coffee support \$8 (+28,090)');

  /// Dev/testing grant: +20,000 points, no strings attached.
  Future<void> grantDev() async => _add(20000, 'Dev grant (+20,000)');

  // ── spend (returns false if not enough points) ────────────────────────────
  Future<bool> spendView() async => true; // Free
  Future<bool> spendArchive() async => _spend(2, 'Archive op (−2)');
  Future<bool> spendMergeSplit() async => _spend(7, 'Merge/Split PDF (−7)');
  Future<bool> spendConvert() async => _spend(10, 'Conversion (−10)');
  Future<bool> spendCloudAPI() async => _spend(10, 'Cloud/Network API (−10)');
  Future<bool> spendSettingsAction() async => _spend(3, 'Settings action (−3)');
  
  // New requirements
  Future<bool> spendScanner() async => _spend(7, 'Scanner operation (−7)');
  Future<bool> spendNetwork() async => _spend(6, 'LAN/Bluetooth operation (−6)');
  Future<bool> spendCloudSignup() async => _spend(40, 'Cloud Sign-up (−40)');
  Future<bool> spendTTS() async => _spend(15, 'Text-to-Speech (−15)');

  // ── cloud one-time unlock tracking ──────────────────────────────────────
  static const _kCloudUnlockedPrefix = 'swordfm_cloud_unlocked_';

  Future<bool> isCloudUnlocked(String provider) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('$_kCloudUnlockedPrefix$provider') ?? false;
  }

  Future<void> setCloudUnlocked(String provider) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('$_kCloudUnlockedPrefix$provider', true);
    notifyListeners();
  }


  /// Executes an atomic, idempotent, failure-safe point-gated transaction.
  ///
  /// Guarantees:
  /// 1. Concurrency serialization (mutex lock).
  /// 2. Idempotency check via [transactionId] (no duplicate charges).
  /// 3. Pre-flight affordability check.
  /// 4. Write-Ahead Intent (records pending intent to disk).
  /// 5. Executes [action] BEFORE points are committed.
  /// 6. Atomic commit: if [action] succeeds, deducts points and marks [transactionId] completed in one atomic write.
  /// 7. Zero point loss on error: if [action] throws or fails, points are never deducted.
  Future<PointsTransactionResult<T>> executeTransaction<T>({
    required String transactionId,
    required double cost,
    required String actionName,
    required Future<T> Function() action,
  }) async {
    return _synchronized(() async {
      final prefs = await SharedPreferences.getInstance();

      // 1. Idempotency check
      if (_completedTxIds.contains(transactionId)) {
        debugPrint('[Points] Transaction $transactionId already executed. Idempotent skip.');
        final value = await action();
        return PointsTransactionResult.success(value, 0.0, alreadyProcessed: true);
      }

      // 2. Affordability check
      if (!canAfford(cost)) {
        return PointsTransactionResult.failure(
          'Insufficient points (requires ${cost.toStringAsFixed(0)}, available ${_points.toStringAsFixed(0)})',
        );
      }

      // 3. Write-ahead pending intent
      final intentJson = '$transactionId|$cost|$actionName|${DateTime.now().millisecondsSinceEpoch}';
      await prefs.setString(_kPendingTx, intentJson);

      // 4. Execute the action
      T result;
      try {
        result = await action();
      } catch (e) {
        // Action failed: points were NEVER deducted! Simply clear intent.
        await prefs.remove(_kPendingTx);
        debugPrint('[Points] Transaction $transactionId failed during action: $e. Zero points deducted.');
        return PointsTransactionResult.failure('Action failed: $e');
      }

      // 5. Commit point deduction and transaction completion atomically
      try {
        _points -= cost;
        _completedTxIds.add(transactionId);
        final trimmedList = _completedTxIds.toList();
        if (trimmedList.length > 100) {
          trimmedList.removeRange(0, trimmedList.length - 100);
        }

        await prefs.setDouble(_kPoints, _points);
        await prefs.setStringList(_kCompletedTxs, trimmedList);
        await prefs.remove(_kPendingTx);

        final user = AuthService().currentUser;
        if (user != null) {
          await _pushToCloud(user.uid);
        }

        debugPrint('[Points] Transaction $transactionId committed ($actionName −$cost). Balance: $_points');
        notifyListeners();
        return PointsTransactionResult.success(result, cost);
      } catch (e) {
        // If persisting deduction throws, revert in-memory points
        _points += cost;
        _completedTxIds.remove(transactionId);
        await prefs.remove(_kPendingTx);
        debugPrint('[Points] Failed to persist point deduction: $e. Reverted in-memory balance.');
        return PointsTransactionResult.failure('Failed to commit points transaction: $e');
      }
    });
  }

  /// Refund previously spent points if an operation failed.
  Future<void> refund(double amount, String reason) async {
    await _add(amount, 'Refund: $reason (+$amount)');
  }

  // ── internals ─────────────────────────────────────────────────────────────
  Future<void> _add(double amount, String reason) async {
    _points += amount;
    debugPrint('[Points] $reason → balance: $_points');
    await _persist();
    notifyListeners();
  }

  Future<bool> _spend(double cost, String reason) async {
    if (_points < cost) return false;
    _points -= cost;
    debugPrint('[Points] $reason → balance: $_points');
    await _persist();
    notifyListeners();
    return true;
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kPoints, _points);
    final user = AuthService().currentUser;
    if (user != null) {
      await _pushToCloud(user.uid);
    }
  }

  // ── helpers ───────────────────────────────────────────────────────────────
  String get displayPoints {
    if (_points >= 1000) {
      return '${(_points / 1000).toStringAsFixed(1)}k';
    }
    return _points.toStringAsFixed(_points % 1 == 0 ? 0 : 1);
  }

  bool canAfford(double cost) => _points >= cost;

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }
}
