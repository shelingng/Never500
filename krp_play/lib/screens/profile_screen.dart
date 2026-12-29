import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../widgets/photo_thumb_button.dart';
import '../widgets/profile_parts.dart';
import '../models/booking.dart';
import '../models/booking_order.dart';
import '../models/refund_policy.dart';
import '../models/profile_edit.dart';
import '../models/student_category.dart';
import '../models/student_report.dart';
import '../services/booking_service.dart';
import '../services/hitpay_refund.dart';
import '../services/auth_service.dart'; // SCRUM-36
import '../widgets/booking_history.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/refund_card.dart';
import '../widgets/report_status.dart';
import '../widgets/report_timeline.dart';
import '../widgets/student_refund_list.dart';

part 'profile_sections.dart';

const _green = Color(0xFF1A332C);
const _lime = Color(0xFFC5F84B);
const _pale = _lime;
const _muted = Color(0xFF5F6E66);
const _divider = Color(0xFFE2E9E4);

class ProfileScreen extends StatefulWidget {
  final String email;
  final String? fullName;
  final String? contact;
  final String? matric;
  final String? category;
  final int initialTab;
  final int jumpCount; // changes when a notification asks to open initialTab
  final int reportFormCount; // changes when the menu asks for the report form
  final bool navigationSection;
  final BookingService? bookingService; // overridable for tests
  final VoidCallback? onLogout; // shows a Log out button under the details

  const ProfileScreen({
    super.key,
    required this.email,
    this.fullName,
    this.contact,
    this.matric,
    this.category,
    this.initialTab = 0,
    this.jumpCount = 0,
    this.reportFormCount = 0,
    this.navigationSection = false,
    this.bookingService,
    this.onLogout,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends _ProfileSectionsState {
  late int _tab = widget.initialTab;
  bool _editing = false, _verified = false;

  String _category = StudentCategory.notSetLabel;
  final _name = TextEditingController();
  final _contact = TextEditingController();
  final _matric = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  List<Booking> _cachedBookings = [];
  Timer? _studentRefundTimer;

  @override
  void initState() {
    super.initState();
    _name.text = widget.fullName ?? 'Ng She Ling';
    _contact.text = widget.contact ?? '';
    _matric.text = widget.matric ?? '';
    // SCRUM-38: show the label for the stored value; never assume KRP.
    _category = StudentCategory.labelFor(widget.category);

    _loadLiveBookings();
    _loadLiveReports();
    _studentRefundTimer = Timer.periodic(const Duration(seconds: 5), (t) {
      if (!mounted) return;
      if (_tab == 2) setState(() {});
      // Bookings also change while open (e.g. KRP closes a session), so
      // reload them quietly every 15 seconds.
      if (_tab == 1 && t.tick % 3 == 0) _history.currentState?.reload();
    });
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.jumpCount != widget.jumpCount) {
      _history.currentState?.reload(); // a notification: show the latest
    }
    if (oldWidget.reportFormCount != widget.reportFormCount) {
      _openReportForm();
    }
    if (oldWidget.initialTab != widget.initialTab ||
        oldWidget.jumpCount != widget.jumpCount) {
      setState(() {
        _tab = widget.initialTab;
      });
    }
  }

  _loadLiveBookings() async {
    final results = await BookingService().getUserBookings();
    if (mounted) {
      setState(() {
        _cachedBookings = List<Booking>.from(results);
        _cachedBookings.sort((a, b) {
          final date = a.date.compareTo(b.date);
          return date == 0 ? _start(a).compareTo(_start(b)) : date;
        });
      });
    }
  }

  void _loadLiveReports() async {
    try {
      final results = await _service.getUserReports();
      if (mounted) {
        setState(() {
          _reports.clear();

          _reports.addAll(
            results
                .map((row) {
                  String facilityName = 'General inquiry';
                  if (row['related_booking_id'] != null) {
                    try {
                      facilityName = _bookings
                          .firstWhere((b) => b.id == row['related_booking_id'])
                          .facilityName;
                    } catch (_) {
                      facilityName = 'Linked Booking';
                    }
                  }

                  String uiCategory = 'Other';
                  if (row['category'] == 'booking_issue')
                    uiCategory = 'Booking Issue';
                  if (row['category'] == 'payment_issue')
                    uiCategory = 'Payment Issue';
                  if (row['category'] == 'facility_problem') {
                    uiCategory = 'Facility Problem';
                  }
                  if (row['category'] == 'account_issue')
                    uiCategory = 'Account Issue';

                  final createdAt = row['created_at'] != null
                      ? DateTime.parse(row['created_at'].toString()).toLocal()
                      : DateTime.now();

                  final desc = (row['description'] ?? '').toString();
                  final subj = (row['subject'] ?? '').toString().trim();

                  return _LocalReport(
                    id:
                        row['report_reference'] ??
                        row['id'].toString().substring(0, 8),
                    category: uiCategory,
                    title: subj.isNotEmpty ? subj : 'Facility report',
                    facility: facilityName,
                    dateTime:
                        '${_shortDate(createdAt)} · ${_clockTime(createdAt)}',
                    description: desc,
                    adminResponse: (row['admin_response'] ?? '')
                        .toString()
                        .trim(),
                    respondedAt: DateTime.tryParse(
                      (row['reviewed_at'] ?? '').toString(),
                    ),
                    photos: prototypePhotoCache[desc] ?? const [],
                    status: row['status'] == 'submitted'
                        ? 'Submitted'
                        : row['status'] == 'under_review'
                        ? 'Under Review'
                        : row['status'] == 'resolved'
                        ? 'Resolved'
                        : 'Rejected',
                  );
                })
                .toList()
                .cast<_LocalReport>(),
          );

          _isLoadingReports = false;
        });
        _loadStoredPhotos(); // SCRUM-57
      }
    } catch (e) {
      if (mounted) setState(() => _isLoadingReports = false);
    }
  }

  @override
  List<Booking> get _bookings {
    return _cachedBookings;
  }

  @override
  void dispose() {
    _studentRefundTimer?.cancel();
    _name.dispose();
    _contact.dispose();
    _matric.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.navigationSection) {
      return ColoredBox(
        color: const Color(0xFFF4F6F4),
        child: PullToRefresh(
          onRefresh: _refreshSection,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
            children: [
              if (widget.initialTab == 0) ...[
                _header(),
                const SizedBox(height: 20),
                _personalDetails(),
                if (widget.onLogout != null) ...[
                  const SizedBox(height: 20),
                  ProfileLogoutButton(onPressed: widget.onLogout!),
                ],
              ],
              if (widget.initialTab == 1 || widget.initialTab == 2) ...[
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _tabButton('Bookings', 1),
                      _tabButton('Refund status', 2),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                if (_tab == 1) _myBookings(),
                if (_tab == 2) _refundRequests(),
              ],
              if (widget.initialTab == 3) _myReports(),
            ],
          ),
        ),
      );
    }
    return ColoredBox(
      color: const Color(0xFFF4F6F4),
      child: PullToRefresh(
        onRefresh: _refreshSection,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            _header(),
            const SizedBox(height: 18),
            SizedBox(
              height: 44,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _tabButton('Personal details', 0),
                    _tabButton('My bookings', 1),
                    _tabButton('Refund status', 2),
                    _tabButton('My reports', 3),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (_tab == 0) _personalDetails(),
            if (_tab == 1) _myBookings(),
            if (_tab == 2) _refundRequests(),
            if (_tab == 3) _myReports(),
          ],
        ),
      ),
    );
  }

  Widget _header() => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: const Color(0xFF23433A),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 64,
              height: 64,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _lime,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _name.text
                    .trim()
                    .split(RegExp(r'\s+'))
                    .where((part) => part.isNotEmpty)
                    .take(2)
                    .map((part) => part[0].toUpperCase())
                    .join(),
                style: const TextStyle(
                  color: _green,
                  fontWeight: FontWeight.bold,
                  fontSize: 20,
                ),
              ),
            ),
            const Spacer(),
            OutlinedButton(
              onPressed: () => setState(() {
                _tab = 0;
                _editing = true;
              }),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white70),
              ),
              child: const Text('Edit profile'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Text(
          'STUDENT ACCOUNT',
          style: TextStyle(
            color: Colors.white70,
            fontSize: 11,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          _name.text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 4),
        Text(_category, style: const TextStyle(color: Colors.white70)),
      ],
    ),
  );

  Widget _tabButton(String title, int index, [String? badge]) => InkWell(
    onTap: () {
      setState(() {
        _tab = index;
        _editing = false;
        if (index == 1) {
          _loadLiveBookings();
        }
        if (index == 3) {
          _isLoadingReports = true;
          _loadLiveReports();
        }
      });
    },
    child: Container(
      margin: const EdgeInsets.only(right: 20),
      decoration: BoxDecoration(
        color: _tab == index ? _lime : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: TextStyle(
              color: _tab == index ? _green : _muted,
              fontWeight: _tab == index ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          if (badge != null) ...[
            const SizedBox(width: 5),
            CircleAvatar(
              radius: 9,
              backgroundColor: const Color(0xFFE8F1EB),
              child: Text(
                badge,
                style: const TextStyle(fontSize: 10, color: _green),
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _personalDetails() => !_editing
      ? ProfileDetailsCard(
          title: 'Personal details',
          children: [
            ProfileDetailRow(
              icon: Icons.person_outline,
              label: 'Full name',
              value: _name.text,
            ),
            ProfileDetailRow(
              icon: Icons.phone_outlined,
              label: 'Contact number',
              value: _contact.text,
            ),
            ProfileDetailRow(
              icon: Icons.badge_outlined,
              label: 'Matric number',
              value: _matric.text,
            ),
            ProfileDetailRow(
              icon: Icons.school_outlined,
              label: 'Category',
              value: _category,
            ),
            ProfileDetailRow(
              icon: Icons.email_outlined,
              label: 'Email',
              value: widget.email,
              last: true,
            ),
          ],
        )
      : _card(
    child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Personal details',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              _input(_name, 'Full name', Icons.person_outline),
              _input(
                _contact,
                'Contact number',
                Icons.phone_outlined,
                keyboard: TextInputType.phone,
              ),
              _input(_matric, 'Matric number', Icons.badge_outlined),
              TextFormField(
                initialValue: _category,
                readOnly: true,
                enabled: false,
                decoration: const InputDecoration(
                  labelText: 'Student category (Managed by Admin)',
                  prefixIcon: Icon(Icons.school_outlined),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: widget.email,
                readOnly: true,
                decoration: const InputDecoration(
                  labelText: 'Email address',
                  prefixIcon: Icon(Icons.email_outlined),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              _input(_password, 'Password', Icons.lock_outline, obscure: true),
              _input(
                _confirm,
                'Confirm password',
                Icons.lock_outline,
                obscure: true,
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _verified,
                onChanged: (value) =>
                    setState(() => _verified = value ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text(
                  'I confirm that the information provided is accurate.',
                  style: TextStyle(fontSize: 13),
                ),
              ),
              FilledButton(
                onPressed: _saveProfile,
                style: FilledButton.styleFrom(
                  backgroundColor: _lime,
                  foregroundColor: _green,
                  minimumSize: const Size.fromHeight(50),
                ),
                child: const Text('Save profile'),
              ),
            ],
          ),
  );

  bool _savingProfile = false;

  /// SCRUM-36: save to the database, then change the password if one was
  /// typed. Each message says what really happened.
  void _saveProfile() async {
    if (_savingProfile) return;
    if (!_verified) {
      _message('Please confirm your information first.');
      return;
    }
    final changePassword = _password.text.isNotEmpty || _confirm.text.isNotEmpty;
    final problem =
        validateProfile(
          fullName: _name.text,
          contact: _contact.text,
          matric: _matric.text,
        ) ??
        (changePassword
            ? validateNewPassword(_password.text, _confirm.text)
            : null);
    if (problem != null) {
      _message(problem);
      return;
    }

    setState(() => _savingProfile = true);
    final auth = AuthService();
    try {
      final saved = await auth.updateProfile(
        fullName: _name.text,
        contact: _contact.text,
        matric: _matric.text,
      );
      if (!mounted) return;
      setState(() {
        _name.text = (saved['full_name'] ?? '').toString();
        _contact.text = (saved['phone_number'] ?? '').toString();
        _matric.text = (saved['matric_number'] ?? '').toString();
      });
    } catch (e) {
      debugPrint('Profile save failed: ${AuthService.logSummary(e)}');
      if (mounted) {
        setState(() => _savingProfile = false);
        _message(AuthService.messageForError(e));
      }
      return;
    }

    if (changePassword) {
      try {
        await auth.updatePassword(_password.text, _confirm.text);
      } catch (e) {
        debugPrint('Password change failed: ${AuthService.logSummary(e)}');
        if (mounted) {
          setState(() => _savingProfile = false);
          _message(
            'Profile saved, but the password was not changed: '
            '${AuthService.messageForError(e)}',
          );
        }
        return;
      }
    }

    if (!mounted) return;
    setState(() {
      _savingProfile = false;
      _editing = false;
      _verified = false;
      _password.clear();
      _confirm.clear();
    });
    _message(changePassword ? 'Profile and password saved.' : 'Profile saved.');
  }

  Widget _input(
    TextEditingController controller,
    String label,
    IconData icon, {
    bool obscure = false,
    TextInputType? keyboard,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboard,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: _muted),
        prefixIconColor: _lime,
        enabledBorder: const OutlineInputBorder(
          borderSide: BorderSide(color: _divider),
        ),
        focusedBorder: const OutlineInputBorder(
          borderSide: BorderSide(color: _lime, width: 2),
        ),
        hintStyle: const TextStyle(color: _muted),
        prefixIcon: Icon(icon),
        border: const OutlineInputBorder(
          borderSide: BorderSide(color: _divider),
        ),
      ),
      style: const TextStyle(color: _green),
    ),
  );

  // SCRUM-48: saved orders with every session and payment, grouped into
  // upcoming / pending / past / cancelled (lib/widgets/booking_history.dart).
  final _history = GlobalKey<BookingHistoryViewState>();

  Widget _myBookings() => BookingHistoryView(key: _history);

  /// Pull down: reload what this page shows.
  Future<void> _refreshSection() async {
    if (_tab == 3) return _fetchLiveReports();
    await _history.currentState?.reload();
    await _loadLiveBookings();
    if (mounted) setState(() {}); // the refund list loads again
  }
}
