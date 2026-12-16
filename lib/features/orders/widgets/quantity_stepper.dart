import 'package:flutter/material.dart';

import '../../student/theme/what2eat_theme.dart';

/// A compact "−  2  +" control. A null callback disables that button.
class QuantityStepper extends StatelessWidget {
  const QuantityStepper({
    super.key,
    required this.quantity,
    this.onDecrease,
    this.onIncrease,
    this.compact = false,
  });

  final int quantity;
  final VoidCallback? onDecrease, onIncrease;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final size = compact ? 34.0 : 40.0;
    return Container(
      decoration: BoxDecoration(
        color: What2EatTheme.creamBackground,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: What2EatTheme.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _button(
            icon: Icons.remove_rounded,
            tooltip: 'Decrease quantity',
            onPressed: onDecrease,
            size: size,
          ),
          ConstrainedBox(
            constraints: BoxConstraints(minWidth: compact ? 24 : 32),
            child: Text(
              '$quantity',
              textAlign: TextAlign.center,
              semanticsLabel: 'Quantity $quantity',
              style: TextStyle(
                fontSize: compact ? 14 : 16,
                fontWeight: FontWeight.w700,
                color: What2EatTheme.darkGreenText,
              ),
            ),
          ),
          _button(
            icon: Icons.add_rounded,
            tooltip: 'Increase quantity',
            onPressed: onIncrease,
            size: size,
          ),
        ],
      ),
    );
  }

  Widget _button({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    required double size,
  }) => SizedBox(
    width: size,
    height: size,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      iconSize: compact ? 18 : 20,
      color: What2EatTheme.forestGreen,
      disabledColor: What2EatTheme.hintText,
      icon: Icon(icon),
    ),
  );
}
