import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// A large button that triggers [onStep] once on tap and repeats while held.
///
/// After [initialDelay] (default 500 ms), [onStep] repeats every
/// [repeatInterval] (default 100 ms) until released or disabled.
class HoldRepeatButton extends StatefulWidget {
  const HoldRepeatButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onStep,
    this.subLabel,
    this.tooltip,
    this.enabled = true,
    this.backgroundColor,
    this.foregroundColor,
    this.initialDelay = const Duration(milliseconds: 500),
    this.repeatInterval = const Duration(milliseconds: 100),
  });

  final String label;
  final String? subLabel;
  final String? tooltip;
  final IconData icon;
  final VoidCallback? onStep;
  final bool enabled;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final Duration initialDelay;
  final Duration repeatInterval;

  @override
  State<HoldRepeatButton> createState() => _HoldRepeatButtonState();
}

class _HoldRepeatButtonState extends State<HoldRepeatButton> {
  Timer? _initialTimer;
  Timer? _repeatTimer;
  bool _isPressed = false;

  bool get _isInteractive => widget.enabled && widget.onStep != null;

  @override
  void didUpdateWidget(covariant HoldRepeatButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isInteractive) {
      _stopTimers();
    }
  }

  @override
  void dispose() {
    _stopTimers();
    super.dispose();
  }

  void _handleTapDown(TapDownDetails details) {
    if (!_isInteractive) {
      return;
    }
    _stopTimers();
    setState(() {
      _isPressed = true;
    });

    widget.onStep?.call();

    _initialTimer = Timer(widget.initialDelay, () {
      if (!mounted || !_isInteractive || !_isPressed) {
        return;
      }
      widget.onStep?.call();
      _repeatTimer = Timer.periodic(widget.repeatInterval, (_) {
        if (!mounted || !_isInteractive || !_isPressed) {
          _stopTimers();
          return;
        }
        widget.onStep?.call();
      });
    });
  }

  void _stopTimers() {
    _initialTimer?.cancel();
    _initialTimer = null;
    _repeatTimer?.cancel();
    _repeatTimer = null;
    if (_isPressed && mounted) {
      setState(() {
        _isPressed = false;
      });
    } else {
      _isPressed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final effectiveBg = _isInteractive
        ? (widget.backgroundColor ?? colors.primaryContainer)
        : colors.surfaceContainerHighest;
    final effectiveFg = _isInteractive
        ? (widget.foregroundColor ?? colors.onPrimaryContainer)
        : colors.onSurface.withValues(alpha: 0.38);

    final button = Semantics(
      button: true,
      enabled: _isInteractive,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: _isInteractive ? _handleTapDown : null,
        onTapUp: _isInteractive ? (_) => _stopTimers() : null,
        onTapCancel: _isInteractive ? _stopTimers : null,
        child: AnimatedScale(
          scale: _isPressed ? 0.97 : 1.0,
          duration: const Duration(milliseconds: 60),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            constraints: const BoxConstraints(minHeight: 112),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            decoration: BoxDecoration(
              color: _isPressed
                  ? Color.alphaBlend(
                      effectiveFg.withValues(alpha: 0.12),
                      effectiveBg,
                    )
                  : effectiveBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: _isInteractive
                    ? effectiveFg.withValues(alpha: 0.25)
                    : colors.outlineVariant,
                width: 1.5,
              ),
              boxShadow: _isInteractive && !_isPressed
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(widget.icon, size: 40, color: effectiveFg),
                const SizedBox(height: 8),
                Text(
                  widget.label,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: effectiveFg,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (widget.subLabel != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    widget.subLabel!,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: effectiveFg.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    final tooltip = widget.tooltip;
    if (tooltip != null && tooltip.isNotEmpty) {
      return Tooltip(
        message: tooltip,
        child: button,
      );
    }
    return button;
  }
}
