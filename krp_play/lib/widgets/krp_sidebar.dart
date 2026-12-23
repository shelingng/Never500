import 'package:flutter/material.dart';

// One sidebar for students and admins, so both menus look the same.

const _green = Color(0xFF173F32);
const _lime = Color(0xFFD2F865);
const _muted = Color(0xFFA6BBB1);

class KrpSidebarItem {
  final IconData icon;
  final String title;
  final bool selected;
  final VoidCallback onTap;

  const KrpSidebarItem({
    required this.icon,
    required this.title,
    required this.onTap,
    this.selected = false,
  });
}

class KrpSidebar extends StatelessWidget {
  final String sectionLabel; // e.g. ADMIN CONSOLE
  final List<KrpSidebarItem> items;
  final Widget? footer; // shown above Log out
  final VoidCallback? onLogout;

  const KrpSidebar({
    super.key,
    required this.sectionLabel,
    required this.items,
    this.footer,
    this.onLogout,
  });

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    return Drawer(
      width: screenWidth < 400 ? screenWidth * 0.88 : 340.0,
      backgroundColor: _green,
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Logo(),
            const Divider(height: 1, color: Color(0xFF315648)),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 28, 16, 16),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 0, 22),
                    child: Text(
                      sectionLabel,
                      style: const TextStyle(
                        color: Color(0xFF78968A),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 2.5,
                      ),
                    ),
                  ),
                  for (final item in items) _Item(item),
                ],
              ),
            ),
            if (footer != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: footer,
              ),
            if (onLogout != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  leading: const Icon(Icons.logout, color: _muted, size: 25),
                  title: const Text(
                    'Log out',
                    style: TextStyle(color: _muted, fontSize: 16),
                  ),
                  onTap: onLogout,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// "Facing a problem?" box with a button that opens the report form.
class SidebarReportBox extends StatelessWidget {
  final VoidCallback onReport;

  const SidebarReportBox({super.key, required this.onReport});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF214C3E),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Facing a problem?',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Tell KRP and the admin will look into it.',
            style: TextStyle(color: _muted, fontSize: 13),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: onReport,
            style: FilledButton.styleFrom(
              backgroundColor: _lime,
              foregroundColor: _green,
              minimumSize: const Size.fromHeight(42),
            ),
            icon: const Icon(Icons.flag_outlined, size: 18),
            label: const Text('Make a report'),
          ),
        ],
      ),
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 42, 24, 32),
      child: Row(
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: _lime,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(Icons.sports_tennis, color: _green, size: 31),
          ),
          const SizedBox(width: 16),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'KRP PLAY',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
                SizedBox(height: 5),
                Text(
                  'SPORTS HUB',
                  style: TextStyle(
                    color: _muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Item extends StatelessWidget {
  final KrpSidebarItem item;

  const _Item(this.item);

  @override
  Widget build(BuildContext context) {
    final foreground = item.selected ? _green : _muted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: item.selected ? _lime : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: ListTile(
          selected: item.selected,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 8,
          ),
          leading: Icon(item.icon, color: foreground, size: 26),
          title: Text(
            item.title,
            style: TextStyle(
              color: foreground,
              fontSize: 16,
              fontWeight: item.selected ? FontWeight.w700 : FontWeight.w600,
            ),
          ),
          onTap: item.onTap,
        ),
      ),
    );
  }
}
