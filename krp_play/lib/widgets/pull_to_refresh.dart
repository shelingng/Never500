import 'dart:ui';

import 'package:flutter/material.dart';

/// Pull down to reload, instead of a refresh button. Also works by dragging
/// with a mouse, which Flutter web does not allow by default.
class PullToRefresh extends StatelessWidget {
  final Future<void> Function() onRefresh;
  final Widget child;

  const PullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    color: const Color(0xFF173F32),
    onRefresh: onRefresh,
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: PointerDeviceKind.values.toSet(),
      ),
      child: child,
    ),
  );
}
