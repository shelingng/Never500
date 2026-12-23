import 'package:flutter/material.dart';

// Shared by the student and admin Profile pages so both look the same.

const _ink = Color(0xFF1A332C);
const _muted = Color(0xFF66756D);
const _iconGreen = Color(0xFF173F32);
const _logoutRed = Color(0xFFB13D35);

/// White card holding the account details.
class ProfileDetailsCard extends StatelessWidget {
  final String title;
  final Widget? badge; // e.g. "Full access"
  final List<Widget> children;

  const ProfileDetailsCard({
    super.key,
    required this.title,
    this.badge,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE3E8E5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              ?badge,
            ],
          ),
          const SizedBox(height: 6),
          ...children,
        ],
      ),
    );
  }
}

/// One line of the details card: icon, small label, value.
class ProfileDetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool last;

  const ProfileDetailRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) {
    final shown = value.trim().isEmpty ? 'Not provided' : value;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 13),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF4EF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: _iconGreen, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(color: _muted, fontSize: 12),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      shown,
                      style: const TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (!last) const Divider(height: 1, color: Color(0xFFE8ECEA)),
      ],
    );
  }
}

/// The red Log out button at the bottom of Profile.
class ProfileLogoutButton extends StatelessWidget {
  final VoidCallback onPressed;

  const ProfileLogoutButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: _logoutRed,
        backgroundColor: Colors.white,
        side: const BorderSide(color: _logoutRed),
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      icon: const Icon(Icons.logout, size: 20),
      label: const Text('Log out'),
    );
  }
}
