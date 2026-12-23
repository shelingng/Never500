import 'package:flutter/material.dart';

/// The app's button look: pill shaped and 48 high, like the payment result
/// page. Filled = dark green main action, outlined = white second action.
ButtonStyle krpPillButton({required bool filled}) {
  const green = Color(0xFF103B2B);
  const shape = StadiumBorder();
  const text = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);
  const size = Size(64, 48);
  const padding = EdgeInsets.symmetric(horizontal: 22);
  return filled
      ? FilledButton.styleFrom(
          backgroundColor: green,
          foregroundColor: Colors.white,
          disabledBackgroundColor: green.withValues(alpha: 0.45),
          disabledForegroundColor: Colors.white70,
          minimumSize: size,
          padding: padding,
          shape: shape,
          textStyle: text,
          elevation: 0,
        )
      : OutlinedButton.styleFrom(
          // No fill: some sit on dark headers with white text.
          foregroundColor: green,
          side: const BorderSide(color: Color(0xFFC9D3CD)),
          minimumSize: size,
          padding: padding,
          shape: shape,
          textStyle: text,
        );
}
