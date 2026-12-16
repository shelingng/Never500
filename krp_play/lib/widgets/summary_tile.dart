import 'package:flutter/material.dart';

/// A box with a count that also works as a filter. Dark when selected.
class SummaryTile extends StatelessWidget {
  final int count;
  final String label;
  final IconData icon;
  final Color tint;
  final Color accent;
  final bool selected;
  final VoidCallback onTap;

  const SummaryTile({
    super.key,
    required this.count,
    required this.label,
    required this.icon,
    required this.tint,
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  static const _green = Color(0xFF1A332C);

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? _green : Colors.white,
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? _green : const Color(0xFFE2E9E4),
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: selected ? const Color(0xFFC5F84B) : tint,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: selected ? _green : accent),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$count',
                    style: TextStyle(
                      color: selected ? Colors.white : _green,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected
                          ? Colors.white70
                          : const Color(0xFF66756D),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
