import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'points_service.dart';
import '../theme/app_colors.dart';
import '../screens/paywall_screen.dart';

class AdManager {
  /// Gate a feature with points.
  /// If the user can afford the cost, it deducts the points and runs `onSuccess`.
  /// If they cannot, it shows a dialog offering them to watch an ad to bypass the cost.
  static Future<void> gateFeature({
    required BuildContext context,
    required double cost,
    required String actionName,
    required Future<bool> Function() spendAction,
    required VoidCallback onSuccess,
  }) async {
    final ps = PointsService.instance;
    if (ps.canAfford(cost)) {
      if (await spendAction()) {
        onSuccess();
      }
      return;
    }

    // Not enough points - Show Premium unlock dialog
    _showUnlockDialog(context, cost, actionName, onSuccess);
  }

  static void _showUnlockDialog(
    BuildContext context,
    double cost,
    String actionName,
    VoidCallback onSuccess,
  ) {
    bool isChecking = false;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          return AlertDialog(
            backgroundColor: ctx.appBgDark,
            title: Row(
              children: [
                Icon(Icons.stars, color: ctx.appAmber, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Premium Feature', style: TextStyle(color: ctx.appFg)),
                ),
              ],
            ),
            content: isChecking
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      Text(
                        'Loading Ad...',
                        style: TextStyle(color: ctx.appFgDim),
                      ),
                    ],
                  )
                : Text(
                    'This feature costs ${cost.toStringAsFixed(0)} points.\n'
                    'You have ${PointsService.instance.displayPoints} pts.\n\n'
                    'Watch a short ad to unlock this feature for free right now!',
                    style: TextStyle(color: ctx.appFgDim, fontSize: 13),
                  ),
            actions: isChecking
                ? []
                : [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFE5C07B),
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          icon: const Icon(Icons.diamond, size: 18),
                          label: const Text('UPGRADE TO PRO', style: TextStyle(fontWeight: FontWeight.bold)),
                          onPressed: () {
                            Navigator.pop(ctx);
                            Navigator.push(context, MaterialPageRoute(builder: (_) => const PaywallScreen()));
                          },
                        ),
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: ctx.appCyan,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          icon: const Icon(Icons.play_circle_filled, size: 18),
                          label: const Text('Watch Ad to Unlock'),
                          onPressed: () {
                            setState(() => isChecking = true);

                            RewardedAd.load(
                              adUnitId: 'ca-app-pub-8111347450226500/7735784049',
                              request: const AdRequest(),
                              rewardedAdLoadCallback: RewardedAdLoadCallback(
                                onAdLoaded: (ad) {
                                  ad.fullScreenContentCallback = FullScreenContentCallback(
                                    onAdFailedToShowFullScreenContent: (ad, err) {
                                      ad.dispose();
                                      Navigator.pop(ctx);
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Failed to show ad: ${err.message}')),
                                      );
                                    },
                                    onAdDismissedFullScreenContent: (ad) {
                                      ad.dispose();
                                    },
                                  );

                                  Navigator.pop(ctx);
                                  ad.show(
                                    onUserEarnedReward: (AdWithoutView ad, RewardItem rewardItem) {
                                      onSuccess();
                                    },
                                  );
                                },
                                onAdFailedToLoad: (LoadAdError error) {
                                  Navigator.pop(ctx);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Failed to load ad: ${error.message}')),
                                  );
                                },
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 4),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: Text('Not now', style: TextStyle(color: ctx.appFgDim)),
                        ),
                      ],
                    ),
                  ],
          );
        },
      ),
    );
  }
}
