import 'package:google_mobile_ads/google_mobile_ads.dart';
import '../theme/app_colors.dart';
import 'package:flutter/material.dart';
import '../services/points_service.dart';

/// Full-page "Earn Points" screen.
///
/// Layout:
///  ┌─────────────────────────────┐
///  │  Your Balance   [1 234 pts] │
///  │  Progress bar               │
///  ├─────────────────────────────┤
///  │  Monthly free 200 pts (✓)   │
///  │  [Watch small ad  +2 pts]   │
///  │  [Watch big   ad +11 pts]   │
///  │  [Buy me a coffee +10k pts] │
///  ├─────────────────────────────┤
///  │  How points are spent       │
///  │  View files …… 0.5 / view   │
///  │  Archive ops …… 2 / action  │
///  │  Merge / Split …… 7         │
///  │  Convert doc …… 10          │
///  │  Cloud / Net API …… 20      │
///  └─────────────────────────────┘
class EarnPointsScreen extends StatefulWidget {
  const EarnPointsScreen({super.key});

  @override
  State<EarnPointsScreen> createState() => _EarnPointsScreenState();
}

class _EarnPointsScreenState extends State<EarnPointsScreen> {
  bool _watchingSmall = false;
  bool _watchingBig = false;

  @override
  void initState() {
    super.initState();
    PointsService.instance.addListener(_onPoints);
  }

  @override
  void dispose() {
    PointsService.instance.removeListener(_onPoints);
    super.dispose();
  }

  void _onPoints() => setState(() {});

  // ── AdMob implementation ──────────────
  Future<void> _loadAndShowRewardedAd({
    required String adUnitId,
    required VoidCallback onReward,
    required VoidCallback onComplete,
  }) async {
    RewardedAd.load(
      adUnitId: adUnitId,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
          ad.fullScreenContentCallback = FullScreenContentCallback(
            onAdShowedFullScreenContent: (ad) {},
            onAdImpression: (ad) {},
            onAdFailedToShowFullScreenContent: (ad, err) {
              ad.dispose();
              onComplete();
              _toast('Failed to show ad: ${err.message}');
            },
            onAdDismissedFullScreenContent: (ad) {
              ad.dispose();
              onComplete();
            },
            onAdClicked: (ad) {},
          );

          ad.show(
            onUserEarnedReward: (AdWithoutView ad, RewardItem rewardItem) {
              // User finished watching the ad.
              onReward();
            },
          );
        },
        onAdFailedToLoad: (LoadAdError error) {
          onComplete();
          _toast('Failed to load ad: ${error.message}');
        },
      ),
    );
  }

  Future<void> _watchSmallAd() async {
    if (_watchingSmall) return;
    setState(() => _watchingSmall = true);

    await _loadAndShowRewardedAd(
      adUnitId: 'ca-app-pub-8111347450226500/3890898643', // Short Ad Unit
      onReward: () async {
        await PointsService.instance.earnSmallAd();
        if (mounted) _toast('+2 points earned! 🎉');
      },
      onComplete: () {
        if (mounted) setState(() => _watchingSmall = false);
      },
    );
  }

  Future<void> _watchBigAd() async {
    if (_watchingBig) return;
    setState(() => _watchingBig = true);

    await _loadAndShowRewardedAd(
      adUnitId: 'ca-app-pub-8111347450226500/7735784049', // Full Ad Unit
      onReward: () async {
        await PointsService.instance.earnBigAd();
        if (mounted) _toast('+11 points earned! 🔥');
      },
      onComplete: () {
        if (mounted) setState(() => _watchingBig = false);
      },
    );
  }

    void _openCoffee() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.appBgDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Buy Me a Coffee ☕',
                  style: TextStyle(
                    color: context.appFg,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),
                _buildCoffeeTier(ctx, '\$3', 'Base amount', '+5,300 pts', PointsService.instance.earnCoffeeBase),
                _buildCoffeeTier(ctx, '\$5', 'Multiplier up to 3×', '+15,900 pts', PointsService.instance.earnCoffeeMid),
                _buildCoffeeTier(ctx, '\$8', 'Multiplier 5.3×', '+28,090 pts', PointsService.instance.earnCoffeeHigh),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCoffeeTier(BuildContext ctx, String price, String desc, String reward, Future<void> Function() onBuy) {
    return ListTile(
      leading: const Icon(Icons.coffee, color: Color(0xFFFFAB40)),
      title: Text('$price - $desc', style: TextStyle(color: ctx.appFg)),
      trailing: Text(reward, style: const TextStyle(color: Color(0xFFFFAB40), fontWeight: FontWeight.bold)),
      onTap: () async {
        Navigator.pop(ctx); // close bottom sheet first
        // Show confirmation dialog with the donation link
        await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            backgroundColor: const Color(0xFF2C2C2C),
            title: const Text('Support SwordForge ☕', style: TextStyle(color: Colors.white)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'To donate $price, please visit:',
                  style: const TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  'buymeacoffee.com/swordforge',
                  style: const TextStyle(
                    color: Color(0xFF61AFEF),
                    decoration: TextDecoration.underline,
                    fontFamily: 'monospace',
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Thank you for supporting the development of SwordForge! Note: Donations are optional and do not grant in-app points.',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close', style: TextStyle(color: Colors.white54)),
              ),
            ],
          ),
        );
      },
    );
  }


  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: context.appGreen,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ps = PointsService.instance;
    return Scaffold(
      backgroundColor: context.appBg,
      appBar: AppBar(
        backgroundColor: context.appBgDark,
        title: const Text('Earn Points'),
        foregroundColor: context.appFg,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildBalanceCard(ps),
          const SizedBox(height: 20),
          _sectionHeader('Ways to Earn'),
          _buildRewardItem('Daily Free Grant', '20 points given automatically each day!', '+20 pts', Icons.today, context.appGreen),
          const SizedBox(height: 8),
          _buildRewardItem('Monthly Free Grant', '200 points given automatically each month!', '+200 pts', Icons.calendar_month, context.appGreen),
          const SizedBox(height: 8),
          _buildRewardItem('First-Time Use Bonus', 'Awarded once upon first launch', '+530 pts', Icons.star, context.appAmber),
          const SizedBox(height: 8),
          _buildAdCard(
            icon: Icons.play_circle_outline,
            color: context.appCyan,
            title: 'Watch a Short Ad',
            subtitle: '~5 seconds',
            reward: '+2 pts',
            loading: _watchingSmall,
            onTap: _watchSmallAd,
          ),
          const SizedBox(height: 8),
          _buildAdCard(
            icon: Icons.video_library,
            color: context.appCyan,
            title: 'Watch a Full Ad',
            subtitle: '~30 seconds',
            reward: '+11 pts',
            loading: _watchingBig,
            onTap: _watchBigAd,
          ),
          const SizedBox(height: 8),
          _buildAdCard(
            icon: Icons.coffee,
            color: const Color(0xFFFFAB40),
            title: 'Buy Me a Coffee ☕',
            subtitle: 'One-time support',
            reward: '+10,000 pts',
            loading: false,
            onTap: _openCoffee,
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildBalanceCard(PointsService ps) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            context.appCyan.withValues(alpha: 0.7),
            context.appCyan.withValues(alpha: 0.7),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: context.appCyan.withValues(alpha: 0.3),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.stars, color: Colors.white, size: 20),
              const SizedBox(width: 8),
              Text(
                'Your Balance',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${ps.displayPoints} pts',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 36,
              fontWeight: FontWeight.bold,
              letterSpacing: -1,
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (ps.points % 200) / 200,
              backgroundColor: Colors.white.withValues(alpha: 0.2),
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              minHeight: 6,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${(200 - (ps.points % 200)).toStringAsFixed(0)} pts until next tier',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAdCard({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required String reward,
    required bool loading,
    required VoidCallback onTap,
  }) {
    return Material(
      color: context.appBgDark,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: loading ? null : onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: loading
                    ? SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          color: color,
                          strokeWidth: 2,
                        ),
                      )
                    : Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: context.appFg,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(color: context.appFgDim, fontSize: 11),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  reward,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        title,
        style: TextStyle(
          color: context.appFgDim,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  Widget _buildRewardItem(String title, String subtitle, String reward, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: context.appFg,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(color: context.appFgDim, fontSize: 12),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              reward,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }

}
