import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Animated, Galaxy-inspired primary button.
///
/// Gradient fill + soft glow shadow that "lifts" on press, mirroring the
/// Uiverse glass/gradient button grammar.
class SfPrimaryButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final double height;
  final Color? base;

  const SfPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 46,
    this.base,
  });

  @override
  State<SfPrimaryButton> createState() => _SfPrimaryButtonState();
}

class _SfPrimaryButtonState extends State<SfPrimaryButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final base = widget.base ?? context.appAccent;
    final dark = Color.lerp(base, Colors.black, 0.30)!;
    final glow = base.withValues(alpha: 0.45);

    return Opacity(
      opacity: enabled ? 1.0 : 0.55,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onPressed,
        child: AnimatedScale(
          scale: _pressed ? 0.96 : 1.0,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: widget.height,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [base, dark],
              ),
              borderRadius: BorderRadius.circular(14),
              boxShadow: enabled
                  ? [
                      BoxShadow(
                        offset: _pressed
                            ? const Offset(0, 1)
                            : const Offset(0, 3),
                        blurRadius: _pressed ? 8 : 14,
                        color: glow,
                      ),
                    ]
                  : const [],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.icon != null) ...[
                  Icon(widget.icon, size: 18, color: Colors.white),
                  const SizedBox(width: 7),
                ],
                Text(
                  widget.label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Glassmorphism secondary button (subtle fill + hairline accent border,
/// brighter gradient sheen on press).
class SfGlassButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final double height;
  final Color? accent;

  const SfGlassButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 46,
    this.accent,
  });

  @override
  State<SfGlassButton> createState() => _SfGlassButtonState();
}

class _SfGlassButtonState extends State<SfGlassButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final accent = widget.accent ?? context.appAccent;

    return Opacity(
      opacity: enabled ? 1.0 : 0.55,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: widget.height,
          decoration: BoxDecoration(
            gradient: _pressed
                ? LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      accent.withValues(alpha: 0.14),
                      accent.withValues(alpha: 0.26),
                    ],
                  )
                : null,
            color: _pressed
                ? null
                : context.isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.white.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _pressed
                  ? accent.withValues(alpha: 0.62)
                  : context.appBorder,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (widget.icon != null)
                Icon(widget.icon, size: 18, color: context.appFg),
              if (widget.icon != null) const SizedBox(width: 7),
              Text(
                widget.label,
                style: TextStyle(
                  color: context.appFg,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Realistic glow toggle — animated thumb slide with a green/red LED glow
/// (Galaxy "light-jellyfish" switch pattern).
class SfGlowSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final double width;
  final double height;

  const SfGlowSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.width = 56,
    this.height = 32,
  });

  @override
  Widget build(BuildContext context) {
    const onColor = Color(0xFF3BC774);
    const offColor = Color(0xFFE5533C);
    final thumbX = value ? width - height : 0.0;

    return Semantics(
      value: value ? 'on' : 'off',
      child: GestureDetector(
        onTap: () => onChanged(!value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          width: width,
          height: height,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: context.isDark
                ? Colors.black.withValues(alpha: 0.45)
                : const Color(0xFF232830),
            borderRadius: BorderRadius.circular(height),
            border: Border.all(
              color: context.appBorder.withValues(alpha: 0.35),
            ),
          ),
          child: Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                left: thumbX,
                width: height - 8,
                top: 0,
                bottom: 0,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: context.isDark
                          ? const [Color(0xFF2A2F38), Color(0xFF1A1E26)]
                          : const [Color(0xFFF2F4F8), Color(0xFFE2E6ED)],
                    ),
                    borderRadius: BorderRadius.circular(height),
                    boxShadow: [
                      BoxShadow(
                        offset: const Offset(0, 2),
                        blurRadius: 4,
                        color: Colors.black.withValues(alpha: 0.35),
                      ),
                    ],
                  ),
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 260),
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: value ? onColor : offColor,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            blurRadius: 6,
                            spreadRadius: value ? 2 : 1,
                            color: (value ? onColor : offColor)
                                .withValues(alpha: 0.85),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pulsing tri-dot loader (Galaxy loaders grammar) — replaces a plain
/// CircularProgressIndicator for convert/transfer flows.
class SfPulseLoader extends StatefulWidget {
  final Color? color;
  final double size;

  const SfPulseLoader({super.key, this.color, this.size = 10});

  @override
  State<SfPulseLoader> createState() => _SfPulseLoaderState();
}

class _SfPulseLoaderState extends State<SfPulseLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _dot(BuildContext context, int index) {
    final color = widget.color ?? context.appAccent;
    final t = _controller.value * 3.0 - index * 0.5;
    final phase = t < 0 || t > 1 ? 0.0 : (1 - (t * 2 - 1).abs());

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => Container(
        width: widget.size * (0.55 + 0.45 * phase),
        height: widget.size * (0.55 + 0.45 * phase),
        margin: const EdgeInsets.symmetric(horizontal: 2.5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.35 + 0.6 * phase),
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              blurRadius: 6 * phase,
              spreadRadius: 2 * phase,
              color: color.withValues(alpha: 0.45 * phase),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      _dot(context, 0),
      _dot(context, 1),
      _dot(context, 2),
    ]);
  }
}

/// Card with a soft gradient hairline border + press-lift glow. Used by
/// featured strips and tool mini-cards for the "premium" feel.
class SfGlowCard extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double radius;
  final Color? tint;

  const SfGlowCard({
    super.key,
    required this.child,
    this.onTap,
    this.radius = 16,
    this.tint,
  });

  @override
  State<SfGlowCard> createState() => _SfGlowCardState();
}

class _SfGlowCardState extends State<SfGlowCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final tint = widget.tint ?? context.appAccent;

    return GestureDetector(
      onTapDown:
          widget.onTap != null ? (_) => setState(() => _pressed = true) : null,
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 130),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            color: context.appBgDark,
            borderRadius: BorderRadius.circular(widget.radius),
            border: Border.all(
              color: tint.withValues(alpha: _pressed ? 0.55 : 0.28),
            ),
            boxShadow: [
              BoxShadow(
                offset: Offset(0, _pressed ? 2 : 4),
                blurRadius: _pressed ? 6 : 12,
                color: tint.withValues(alpha: _pressed ? 0.32 : 0.16),
              ),
              BoxShadow(
                offset: const Offset(0, 1),
                blurRadius: 2,
                color: Colors.black.withValues(alpha: 0.25),
              ),
            ],
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Animated shimmer number used for score/points displays.
class SfCountUp extends StatefulWidget {
  final num value;
  final TextStyle style;

  const SfCountUp({super.key, required this.value, required this.style});

  @override
  State<SfCountUp> createState() => _SfCountUpState();
}

class _SfCountUpState extends State<SfCountUp>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  num _displayed = 0;
  num _target = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _target = widget.value;
    _displayed = widget.value;
  }

  @override
  void didUpdateWidget(covariant SfCountUp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _start = _displayed;
      _target = widget.value;
      _controller.forward(from: 0);
    }
  }

  late num _start;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        if (_controller.isAnimating) {
          final k = Curves.easeOutCubic.transform(_controller.value);
          _displayed = math.max(0, _start + (_target - _start) * k);
        }
        return Text(_format(_displayed), style: widget.style);
      },
    );
  }

  String _format(num v) {
    if (v == v.roundToDouble()) return v.toInt().toString();
    return v.toStringAsFixed(1);
  }
}
