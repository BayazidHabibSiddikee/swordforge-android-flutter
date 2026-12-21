import re

with open('lib/screens/earn_points_screen.dart', 'r') as f:
    content = f.read()

# 1. Replace _openCoffee completely but carefully
old_open_coffee_start = "void _openCoffee() {"
# find where _openCoffee ends (it ends right before `  @override\n  Widget build`)
build_start = content.find("  @override\n  Widget build(BuildContext context)")
open_coffee_start_idx = content.find(old_open_coffee_start)

# Replace that block
new_open_coffee = """  void _openCoffee() {
    showModalBottomSheet(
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
                _buildCoffeeTier(ctx, '\\$3', 'Base amount', '+5,300 pts', PointsService.instance.earnCoffeeBase),
                _buildCoffeeTier(ctx, '\\$5', 'Multiplier up to 3×', '+15,900 pts', PointsService.instance.earnCoffeeMid),
                _buildCoffeeTier(ctx, '\\$8', 'Multiplier 5.3×', '+28,090 pts', PointsService.instance.earnCoffeeHigh),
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
        Navigator.pop(ctx);
        await onBuy();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Thanks for the $price coffee!')),
          );
        }
      },
    );
  }

"""

content = content[:open_coffee_start_idx] + new_open_coffee + content[build_start:]


# 2. Modify build to add the new elements
# Add the Reward item to "Ways to Earn"
old_ways = """          _buildMonthlyCard(),
          const SizedBox(height: 8),"""
new_ways = """          _buildMonthlyCard(),
          const SizedBox(height: 8),
          _buildRewardItem('First-Time Use Bonus', 'Awarded once upon first launch', '+530 pts', Icons.star, context.appAmber),
          const SizedBox(height: 8),"""
content = content.replace(old_ways, new_ways)

# Add the Pricing list at the end of the ListView
old_list_end = """          const SizedBox(height: 24),
        ],
      ),"""
new_list_end = """          const SizedBox(height: 24),
          _sectionHeader('Costs & Pricing'),
          _buildCostItem('LAN/Bluetooth operation', '6 pts'),
          _buildCostItem('Scanner operation', '3 pts'),
          _buildCostItem('Cloud/Network API', '20 pts'),
          _buildCostItem('Conversion', '10 pts'),
          _buildCostItem('Merge/Split PDF', '7 pts'),
          _buildCostItem('Settings action', '3 pts'),
          _buildCostItem('Archive op', '2 pts'),
          _buildCostItem('File view', '0.5 pts'),
          const SizedBox(height: 24),
        ],
      ),"""
content = content.replace(old_list_end, new_list_end)

# Add _buildCostItem and _buildRewardItem before the last brace
build_widgets = """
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

  Widget _buildCostItem(String title, String cost) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(title, style: TextStyle(color: context.appFg, fontSize: 13)),
          Text(cost, style: TextStyle(color: context.appRed, fontWeight: FontWeight.bold, fontSize: 13)),
        ],
      ),
    );
  }
}
"""
last_brace_idx = content.rfind("}")
content = content[:last_brace_idx] + build_widgets

with open('lib/screens/earn_points_screen.dart', 'w') as f:
    f.write(content)

print("safely patched earn_points_screen.dart")
