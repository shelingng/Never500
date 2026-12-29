import 'package:flutter/material.dart';

/// A photo thumbnail that opens on tap, or with Tab then Enter.
/// Shows a thick green ring when it has keyboard focus, because the normal
/// focus highlight is hidden behind the photo.
class PhotoThumbButton extends StatefulWidget {
  const PhotoThumbButton({
    super.key,
    required this.child,
    required this.onTap,
    this.radius = 11,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double radius;

  @override
  State<PhotoThumbButton> createState() => _PhotoThumbButtonState();
}

class _PhotoThumbButtonState extends State<PhotoThumbButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.radius);
    return InkWell(
      onTap: widget.onTap,
      borderRadius: radius,
      onFocusChange: (value) => setState(() => _focused = value),
      child: Container(
        foregroundDecoration: _focused
            ? BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: const Color(0xFF2E7D32), width: 3),
              )
            : null,
        child: ClipRRect(borderRadius: radius, child: widget.child),
      ),
    );
  }
}
