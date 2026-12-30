import 'dart:async';
import 'dart:convert';
import '../../services/admin_overview_metrics.dart';
import 'admin_metric_card.dart';
import 'refunds.dart';
import 'user_reports.dart';
import 'reservations.dart';
import 'package:flutter/material.dart';
import '../../models/booking_order.dart' show shortBookingReference;
import '../../models/refund_policy.dart';
import '../../models/student_category.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../widgets/pull_to_refresh.dart';

class AdminOverviewTab extends StatefulWidget {
  final VoidCallback? onViewAllBookings;
  final VoidCallback? onViewReports;
  final ValueChanged<String>? onViewRefunds;

  const AdminOverviewTab({
    super.key,
    this.onViewAllBookings,
    this.onViewReports,
    this.onViewRefunds,
  });

  @override
  State<AdminOverviewTab> createState() => _AdminOverviewTabState();
}

class _AdminOverviewTabState extends State<AdminOverviewTab>
    with WidgetsBindingObserver {
  bool _visible = false;
  bool _foreground = true;
  bool get _active => mounted && _visible && _foreground;
  String? _snapshot;
  final supabase = Supabase.instance.client;
  String _selectedView = 'Daily';
  bool _isLoading = true;
  bool _hasSnapshot = false;
  bool _reading = false;
  bool _refreshAgain = false;
  String? _refreshError;
  Timer? _refreshTimer;
  Timer? _pollTimer;
  DateTime _statsAt = DateTime.now();

  void _queueRefresh() {
    if (!_active || _refreshTimer?.isActive == true) return;
    _refreshTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _fetchOverviewData();
    });
  }

  RealtimeChannel? _bookingSubscription;

  List _recentReservations = [];
  List _dashboardBookingRows = [];

  Map<String, Map<String, String>> _dashboardStats = {
    'Daily': {
      'bookings': '0',
      'revenue': 'RM 0',
      'active': '0',
      'reports': '0',
      'failed': '0',
    },
    'Weekly': {
      'bookings': '0',
      'revenue': 'RM 0',
      'active': '0',
      'reports': '0',
      'failed': '0',
    },
    'Monthly': {
      'bookings': '0',
      'revenue': 'RM 0',
      'active': '0',
      'reports': '0',
      'failed': '0',
    },
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _setupRealtime();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.of(context);
    if (visible == _visible) return;
    _visible = visible;
    _syncPolling();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (_foreground == foreground) return;
    _foreground = foreground;
    _syncPolling();
  }

  void _syncPolling() {
    _pollTimer?.cancel();
    _refreshTimer?.cancel();
    if (!_active) return;
    _fetchOverviewData();
    _pollTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_active && !_reading) _queueRefresh();
    });
  }

  void _setupRealtime() {
    var channel = supabase.channel('admin-overview');
    for (final table in ['bookings', 'admin19_alerts']) {
      channel = channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) => _queueRefresh(),
      );
    }
    _bookingSubscription = channel.subscribe((state, error) {
      if (state == RealtimeSubscribeStatus.subscribed && _hasSnapshot) {
        _queueRefresh();
      }
    });
  }

  @override
  void dispose() {
    _visible = false;
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _pollTimer?.cancel();
    if (_bookingSubscription != null) {
      supabase.removeChannel(_bookingSubscription!);
    }
    super.dispose();
  }

  Future<List> _readRows(String table, String fields) async {
    const size = 250;
    final rows = <Object, Map>{};
    for (var offset = 0; mounted; offset += size) {
      final base = supabase.from(table).select(fields);
      final query = table == 'refunds' ? base.eq('status', 'failed') : base;
      final page = await query
          .order('id')
          .range(offset, offset + size - 1)
          .timeout(const Duration(seconds: 15));
      for (final row in page) {
        rows[row['id'] as Object] = row;
      }
      if (page.length < size) break;
    }
    return rows.values.toList();
  }

  Future<void> _fetchOverviewData() async {
    if (!_active) return;
    if (_reading) {
      _refreshAgain = true;
      return;
    }
    _refreshTimer?.cancel();
    _reading = true;
    try {
      final data = await Future.wait([
        _readRows(
          'bookings',
          'id, booking_reference, facility_name, booking_date, start_time, '
          'created_at, status, total_amount, is_demo, checkout_payload, '
          'booking_items(status, time_slots(slot_date)), '
          'profiles!booking_user_id_fkey(full_name, matric_number), '
          'payments(status, amount, currency, paid_at, payment_gateway, '
          'transaction_reference, hitpay_payment_request_id)',
        ),
        _readRows('reports', 'id, status'),
        _readRows('refunds', 'id'),
      ]);
      if (!mounted) return;
      final allBookings = data[0];
      final reports = data[1];
      final failedRows = data[2];
      final now = DateTime.now();
      final snapshot = jsonEncode([malaysiaDay(now).toIso8601String(), ...data]);
      if (snapshot == _snapshot && _refreshError == null) return;
      allBookings.sort((a, b) {
        final dateA =
            DateTime.tryParse(a['created_at']?.toString() ?? '') ??
            DateTime(2000);
        final dateB =
            DateTime.tryParse(b['created_at']?.toString() ?? '') ??
            DateTime(2000);
        return dateB.compareTo(dateA);
      });
      final stats = overviewStats(
        bookings: allBookings,
        reports: reports,
        failedRefunds: failedRows.length,
        now: now,
      );
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _refreshError = null;
        _hasSnapshot = true;
        _snapshot = snapshot;
        _statsAt = now;
        _recentReservations = allBookings.where((b) => overviewActive(b)).take(4).toList();
        _dashboardBookingRows = allBookings;
        _dashboardStats = stats;
      });
    } catch (e) {
      debugPrint('Dashboard Error: $e');
      if (mounted && _refreshError == null) {
        setState(
          () => _refreshError =
              'Showing the last saved totals. Pull down to retry.',
        );
      }
    } finally {
      _reading = false;
      if (mounted && _isLoading) setState(() => _isLoading = false);
      if (_refreshAgain) {
        _refreshAgain = false;
        _queueRefresh();
      }
    }
  }

  void _showManualBookingModal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) =>
          _ManualBookingSheet(onBookingAdded: _fetchOverviewData),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF173F32)),
      );
    }

    if (!_hasSnapshot) {
      return Center(
        child: TextButton.icon(
          onPressed: _fetchOverviewData,
          icon: const Icon(Icons.refresh),
          label: const Text('Dashboard unavailable. Tap to retry.'),
        ),
      );
    }
    final currentStats = _dashboardStats[_selectedView]!;
    final window = overviewPeriodLabel(_statsAt, _selectedView);

    return PullToRefresh(
      onRefresh: _fetchOverviewData,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '— ${malaysiaDay(_statsAt).toString().split(' ')[0]}',
                      style: const TextStyle(
                        color: Color(0xFF173F32),
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Admin Dashboard',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0D211A),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '$window · Malaysia time (UTC+8)',
              style: const TextStyle(color: Color(0xFF52655C), fontSize: 14),
            ),
            if (_refreshError != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _refreshError!,
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            const SizedBox(height: 32),

            LayoutBuilder(
              builder: (context, constraints) {
                final isMobile = constraints.maxWidth < 500;
                return Flex(
                  direction: isMobile ? Axis.vertical : Axis.horizontal,
                  children: [
                    Container(
                      width: isMobile ? double.infinity : 200,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey.shade300),
                        borderRadius: BorderRadius.circular(8),
                        color: Colors.white,
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _selectedView,
                          isExpanded: true,
                          items: ['Daily', 'Weekly', 'Monthly']
                              .map(
                                (e) =>
                                    DropdownMenuItem(value: e, child: Text(e)),
                              )
                              .toList(),
                          onChanged: (val) =>
                              setState(() => _selectedView = val!),
                        ),
                      ),
                    ),
                    SizedBox(
                      height: isMobile ? 12 : 0,
                      width: isMobile ? 0 : 16,
                    ),
                    SizedBox(
                      width: isMobile ? double.infinity : null,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF173F32),
                          padding: const EdgeInsets.symmetric(
                            vertical: 18,
                            horizontal: 24,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: _showManualBookingModal,
                        icon: const Icon(Icons.add, color: Colors.white),
                        label: const Text(
                          'Add manual booking',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),

            LayoutBuilder(
              builder: (context, constraints) {
                int columns = constraints.maxWidth > 800
                    ? 3
                    : (constraints.maxWidth > 500 ? 2 : 1);
                double width =
                    (constraints.maxWidth - ((columns - 1) * 16)) / columns;

                return Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: [
                    _buildStatCard(
                      width,
                      Icons.calendar_today,
                      const Color(0xFFE8F5E9),
                      '$_selectedView BOOKINGS'.toUpperCase(),
                      currentStats['bookings']!,
                      'Total bookings in period',
                    ),
                    _buildStatCard(
                      width,
                      Icons.money,
                      const Color(0xFFE3F2FD),
                      '$_selectedView REVENUE'.toUpperCase(),
                      currentStats['revenue']!,
                      'MYR payments before refunds',
                    ),
                    _buildStatCard(
                      width,
                      Icons.people_outline,
                      const Color(0xFFF3E5F5),
                      'ACTIVE RESERVATIONS',
                      currentStats['active']!,
                      'Confirmed orders with active sessions in period',
                    ),
                    _buildStatCard(
                      width,
                      Icons.info_outline,
                      const Color(0xFFFFF3E0),
                      'PENDING USER REPORTS',
                      currentStats['reports']!,
                      currentStats['reports'] == '0'
                          ? 'Inbox clear'
                          : 'All dates',
                    ),
                    _buildStatCard(
                      width,
                      Icons.schedule,
                      const Color(0xFFFFF3E0),
                      'FAILED REFUNDS',
                      currentStats['failed']!,
                      currentStats['failed'] == '0'
                          ? 'No failures'
                          : 'All dates',
                    ),
                  ],
                );
              },
            ),

            const SizedBox(height: 32),

            const Text(
              '— LIVE UPDATES',
              style: TextStyle(
                color: Color(0xFF173F32),
                fontWeight: FontWeight.bold,
                fontSize: 12,
                letterSpacing: 1,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Recent reservations',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
                ),
                TextButton(
                  onPressed: widget.onViewAllBookings,
                  child: const Row(
                    children: [
                      Text(
                        'View all',
                        style: TextStyle(
                          color: Color(0xFF173F32),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Icon(
                        Icons.arrow_forward,
                        color: Color(0xFF173F32),
                        size: 16,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: _recentReservations.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: Text('No bookings found in database.'),
                      ),
                    )
                  : Column(
                      children: _recentReservations.asMap().entries.map((entry) {
                        final index = entry.key;
                        final b = entry.value;
                        final profile = b['profiles'] ?? {};

                        final String rawId = b['id'].toString();
                        final String shortId = rawId.length > 8
                            ? rawId.substring(0, 8).toUpperCase()
                            : rawId.toUpperCase();

                        final rawPayload = b['checkout_payload'];
                        Map<String, dynamic>? firstCartItem;

                        if (rawPayload is List &&
                            rawPayload.isNotEmpty &&
                            rawPayload.first is Map) {
                          firstCartItem = Map<String, dynamic>.from(
                            rawPayload.first as Map,
                          );
                        }

                        final String facility =
                            b['facility_name'] ??
                            firstCartItem?['facility_name'] ??
                            'Facility Not Set';
                        final sessionDays = overviewSessionDays(b);
                        final String bDate = sessionDays.isEmpty
                            ? 'Unavailable'
                            : sessionDays
                                  .map(
                                    (day) =>
                                        day.toIso8601String().split('T').first,
                                  )
                                  .join(', ');

                        String bTime = b['start_time'] ?? 'No Time';
                        if (b['start_time'] == null &&
                            firstCartItem?['start_times'] is List &&
                            (firstCartItem!['start_times'] as List).isNotEmpty) {
                          bTime = (firstCartItem['start_times'] as List).first
                              .toString();
                        }

                        final String displayName =
                            (firstCartItem?['student_name'] ??
                                    profile['full_name'] ??
                                    'Unknown User')
                                .toString();
                        final String displayMatric =
                            (firstCartItem?['matric_number'] ??
                                    profile['matric_number'] ??
                                    'N/A')
                                .toString();

                        return Column(
                          children: [
                            RecentReservationRow(
                              reference:
                                  (b['booking_reference'] ?? '#KRP-$shortId')
                                      .toString(),
                              name: displayName,
                              matric: displayMatric,
                              facility: facility,
                              date: '$bDate\n$bTime',
                            ),
                            if (index != _recentReservations.length - 1)
                              const Divider(height: 1),
                          ],
                        );
                      }).toList(),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatCard(
    double width,
    IconData icon,
    Color iconBgColor,
    String title,
    String value,
    String subtitle,
  ) => AdminMetricCard(
    width: width,
    icon: icon,
    iconBackground: iconBgColor,
    title: title,
    value: value,
    subtitle: subtitle,
    onTap: () => _openStat(title),
  );

  void _openStat(String title) {
    if (title.contains('REPORT')) {
      final action = widget.onViewReports;
      if (action != null) {
        action();
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const Scaffold(
            appBar: null,
            body: SafeArea(child: AdminReportsTab()),
          ),
        ),
      );
      return;
    }
    if (title.contains('REFUND')) {
      _showFailedRefunds();
      return;
    }
    final metric = title.contains('REVENUE')
        ? 'revenue'
        : title.contains('ACTIVE')
        ? 'active'
        : 'bookings';
    final missing = overviewMissingCurrency(
      _dashboardBookingRows,
      _selectedView,
      _statsAt,
    );
    final showExclusions = metric == 'revenue' && missing.isNotEmpty;
    final rows = _dashboardBookingRows
        .where((raw) => overviewMatches(raw, metric, _selectedView, _statsAt))
        .toList();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: const Color(0xFFF7F9F7),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * .72,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF173F32),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close details',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                Text(
                  '${rows.length} reservation${rows.length == 1 ? '' : 's'} · $_selectedView view',
                  style: const TextStyle(color: Color(0xFF5F6E66)),
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: rows.isEmpty && !showExclusions
                      ? const Center(child: Text('No matching reservations.'))
                      : ListView.separated(
                          itemCount: rows.length + (showExclusions ? 1 : 0),
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, index) {
                            if (showExclusions && index == 0) {
                              return Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  icon: const Icon(Icons.info_outline, size: 18),
                                  label: Text(
                                    '${missing.length} paid ${missing.length == 1 ? 'record' : 'records'} '
                                    'excluded · Currency unavailable',
                                    style: const TextStyle(
                                      color: Color(0xFF315C4C),
                                    ),
                                  ),
                                  onPressed: () => showModalBottomSheet<void>(
                                    context: ctx,
                                    showDragHandle: true,
                                    builder: (_) => SafeArea(
                                      child: ListView.builder(
                                        itemCount: missing.length + 1,
                                        itemBuilder: (_, index) {
                                          if (index == 0) {
                                            return const ListTile(
                                              title: Text(
                                                'Missing payment currency',
                                              ),
                                              subtitle: Text(
                                                'Each row is a payment record. A booking '
                                                'can appear more than once. Verify the currency '
                                                'before including any amount in MYR revenue.',
                                              ),
                                            );
                                          }
                                          final item = missing[index - 1];
                                          return ListTile(
                                            title: Text(
                                              shortBookingReference(
                                                item.reference,
                                              ),
                                            ),
                                            subtitle: Text(
                                              '${item.gateway} · Paid ${item.date} MYT',
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }
                            final b = rows[index - (showExclusions ? 1 : 0)];
                            final payment =
                                metric == 'revenue' ? overviewPayment(b) : null;
                            final profile = b['profiles'] is Map
                                ? b['profiles'] as Map
                                : <dynamic, dynamic>{};
                            return Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0xFFE2E8E4),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    shortBookingReference(
                                      (b['booking_reference'] ?? b['id'])
                                          .toString(),
                                    ),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF173F32),
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    (profile['full_name'] ?? 'Student')
                                        .toString(),
                                  ),
                                  Text(
                                    '${b['facility_name'] ?? 'See booking details'} · ${overviewBookingLabel(b)}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF5F6E66),
                                    ),
                                  ),
                                  if (payment != null)
                                    Text(
                                      'Payment date · ${overviewDateLabel(payment['paid_at'])} MYT',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 4,
                                    children: [
                                      Text(
                                        'RM${(num.tryParse((payment?['amount'] ?? b['total_amount'] ?? b['amount'] ?? 0).toString()) ?? 0).toStringAsFixed(2)}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        "Booking · ${b['status'] ?? ''}",
                                        style: const TextStyle(
                                          color: Color(0xFF5F6E66),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      if (widget.onViewAllBookings != null) {
                        widget.onViewAllBookings!();
                      } else {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const Scaffold(
                              body: SafeArea(child: AdminBookingsTab()),
                            ),
                          ),
                        );
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF173F32),
                    ),
                    child: const Text('Open bookings'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showFailedRefunds() {
    final future = supabase
        .from('refunds')
        .select('refund_reference,amount,status,reason')
        .eq('status', 'failed');
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * .65,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Failed refunds',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close details',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: FutureBuilder(
                    future: future,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        return const Center(
                          child: Text(
                            'Could not load failed refunds. Close and try again.',
                          ),
                        );
                      }
                      final rows = snapshot.data as List? ?? [];
                      if (rows.isEmpty) {
                        return const Center(child: Text('No failed refunds.'));
                      }
                      return ListView.separated(
                        itemCount: rows.length,
                        separatorBuilder: (_, __) => const Divider(),
                        itemBuilder: (_, index) {
                          final r = rows[index] as Map;
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              shortRefundReference(
                                (r['refund_reference'] ?? 'Refund').toString(),
                              ),
                            ),
                            subtitle: Text((r['reason'] ?? '').toString()),
                            trailing: Text(
                              'RM${(num.tryParse(r['amount'].toString()) ?? 0).toStringAsFixed(2)}',
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      if (widget.onViewRefunds != null) {
                        widget.onViewRefunds!('Failed');
                      } else {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const Scaffold(
                              body: SafeArea(child: AdminRefundsTab()),
                            ),
                          ),
                        );
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF173F32),
                    ),
                    child: const Text('Open refund management'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class RecentReservationRow extends StatelessWidget {
  final String reference;
  final String name;
  final String matric;
  final String facility;
  final String date;

  const RecentReservationRow({
    super.key,
    required this.reference,
    required this.name,
    required this.matric,
    required this.facility,
    required this.date,
  });

  @override
  Widget build(BuildContext context) {
    Widget line(String text, TextStyle style, {bool end = false}) => Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: end ? TextAlign.right : TextAlign.left,
      style: style,
    );
    const grey = TextStyle(color: Colors.grey, fontSize: 12);
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                line(
                  shortBookingReference(reference),
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                const SizedBox(height: 4),
                line(
                  name,
                  const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                line(matric, grey),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                line(facility, const TextStyle(fontSize: 14), end: true),
                const SizedBox(height: 4),
                line(date, grey, end: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ManualBookingSheet extends StatefulWidget {
  final VoidCallback onBookingAdded;
  const _ManualBookingSheet({required this.onBookingAdded});

  @override
  State<_ManualBookingSheet> createState() => _ManualBookingSheetState();
}

class _ManualBookingSheetState extends State<_ManualBookingSheet> {
  final supabase = Supabase.instance.client;
  bool _isSubmitting = false;
  bool _isCheckingSlots = true;

  final _studentNameController = TextEditingController();
  final _matricOrEmailController = TextEditingController();
  final _dateController = TextEditingController(
    text: DateTime.now().toString().split(' ')[0],
  );

  String _selectedCategory = 'KRP Student';
  String _selectedFacility = 'Badminton Court 01';
  String? _selectedSlot;
  String? _matchedStudentLabel;

  List<String> _openSlots = [];

  static const _facilities = [
    'Badminton Court 01',
    'Badminton Court 02',
    'Ping Pong Table 01',
    'Ping Pong Table 02',
    'Snooker Table',
    'Dart Board',
    'Gym',
  ];

  static const _weekdaySlots = ['5:00 PM', '6:00 PM', '9:00 PM', '10:00 PM'];

  static const _weekendSlots = [
    '10:00 AM',
    '11:00 AM',
    '12:00 PM',
    '3:00 PM',
    '4:00 PM',
    '5:00 PM',
    '6:00 PM',
    '9:00 PM',
    '10:00 PM',
  ];

  List<String> get _operatingSlots {
    final parsed =
        DateTime.tryParse(_dateController.text.trim()) ?? DateTime.now();
    final isWeekend =
        parsed.weekday == DateTime.saturday ||
        parsed.weekday == DateTime.sunday;
    return isWeekend ? _weekendSlots : _weekdaySlots;
  }

  /// Returns true if the slot start time on [dateStr] has already passed.
  bool _isPastSlotForDate(String dateStr, int hour) {
    final parsed = DateTime.tryParse(dateStr);
    if (parsed == null) return false;
    final now = DateTime.now();
    final slotStart = DateTime(parsed.year, parsed.month, parsed.day, hour);
    return !slotStart.isAfter(now);
  }

  @override
  void initState() {
    super.initState();
    _openSlots = List<String>.from(_operatingSlots);
    _selectedSlot = _openSlots.first;
    _fetchAvailableSlots();
  }

  @override
  void dispose() {
    _studentNameController.dispose();
    _matricOrEmailController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  String _normalizeFacilityName(String raw) {
    return raw.trim().toLowerCase().replaceFirstMapped(
      RegExp(r' 0+(\d+)$'),
      (m) => ' ${m[1]}',
    );
  }

  bool _sameFacility(String a, String b) {
    if (a.trim().isEmpty || b.trim().isEmpty) return false;
    final na = _normalizeFacilityName(a);
    final nb = _normalizeFacilityName(b);
    return na == nb || na.contains(nb) || nb.contains(na);
  }

  int? _parseHourFromSlotLabel(String label) {
    final clean = label.trim().toUpperCase();
    final match = RegExp(r'^(\d{1,2}):00\s*(AM|PM)$').firstMatch(clean);
    if (match == null) return null;
    int h = int.tryParse(match.group(1)!) ?? 0;
    final period = match.group(2);
    if (period == 'AM') {
      if (h == 12) h = 0;
    } else {
      if (h != 12) h += 12;
    }
    return h;
  }

  String _endTimeForSlot(String startLabel) {
    final h = _parseHourFromSlotLabel(startLabel);
    if (h == null) return '';
    final endH = (h + 1) % 24;
    final hour12 = endH > 12 ? endH - 12 : (endH == 0 ? 12 : endH);
    final ampm = endH >= 12 ? 'PM' : 'AM';
    return '$hour12:00 $ampm';
  }

  bool _matchesHour(String rawTime, int hour) {
    final t = rawTime.trim().toUpperCase();
    if (t.isEmpty) return false;
    final hour12 = hour > 12 ? hour - 12 : (hour == 0 ? 12 : hour);
    final ampm = hour >= 12 ? 'PM' : 'AM';
    final str24 = '${hour.toString().padLeft(2, '0')}:00';
    final str12 = '$hour12:00 $ampm';
    final hour24Padded = hour.toString().padLeft(2, '0');
    return t.contains(str24) ||
        t.contains(str12.toUpperCase()) ||
        t.startsWith('$hour24Padded:') ||
        t.startsWith('$hour12:00');
  }

  bool _isInactiveStatus(String status) {
    final s = status.trim().toLowerCase();
    return s.contains('cancel') || s.contains('expir') || s.contains('fail');
  }

  bool _bookingMatchesFacilityAndDate(Map b, String dateStr) {
    final topFacility = (b['facility_name'] ?? '').toString().trim();
    final topDate = (b['booking_date'] ?? '').toString().trim();

    bool facilityOk = _sameFacility(topFacility, _selectedFacility);
    bool dateOk = topDate.startsWith(dateStr);

    final rawPayload = b['checkout_payload'];
    if (rawPayload is List) {
      for (final item in rawPayload) {
        if (item is Map) {
          final itemFac = (item['facility_name'] ?? '').toString().trim();
          final itemDate = (item['booking_date'] ?? item['date'] ?? '')
              .toString()
              .trim();
          if (_sameFacility(itemFac, _selectedFacility)) facilityOk = true;
          if (itemDate.startsWith(dateStr)) dateOk = true;
        }
      }
    }

    return facilityOk && dateOk;
  }

  bool _bookingMatchesHour(Map b, int hour) {
    if (_matchesHour((b['start_time'] ?? '').toString(), hour)) return true;

    final rawPayload = b['checkout_payload'];
    if (rawPayload is List) {
      for (final item in rawPayload) {
        if (item is Map) {
          if (_matchesHour((item['start_time'] ?? '').toString(), hour)) {
            return true;
          }
          if (item['start_times'] is List) {
            for (final st in (item['start_times'] as List)) {
              if (_matchesHour(st.toString(), hour)) return true;
            }
          }
        }
      }
    }
    return false;
  }

  Future<void> _fetchAvailableSlots() async {
    final dateStr = _dateController.text.trim();
    if (DateTime.tryParse(dateStr) == null) return;

    setState(() => _isCheckingSlots = true);
    try {
      final rows = await supabase.from('bookings').select();
      final activeBookings = (rows as List)
          .map((r) => Map.from(r as Map))
          .where(
            (b) =>
                _bookingMatchesFacilityAndDate(b, dateStr) &&
                !_isInactiveStatus((b['status'] ?? '').toString()),
          )
          .toList();

      List availabilityRows = [];
      try {
        final rpcRes = await supabase.rpc(
          'slot_availability',
          params: {'p_date': dateStr},
        );
        if (rpcRes is List) {
          availabilityRows = rpcRes;
        }
      } catch (_) {}

      final Set<int> blockedHours = {};
      for (final slotLabel in _operatingSlots) {
        final hour = _parseHourFromSlotLabel(slotLabel);
        if (hour == null) continue;

        final bookedInTable = activeBookings.any(
          (b) => _bookingMatchesHour(b, hour),
        );
        final bookedInRpc = availabilityRows.any((r) {
          final row = r as Map;
          final status = (row['status'] ?? '').toString().toLowerCase();
          if (status == 'available' || _isInactiveStatus(status)) return false;
          final rowFac = (row['facility_name'] ?? '').toString();
          if (!_sameFacility(rowFac, _selectedFacility)) return false;
          return _matchesHour((row['start_time'] ?? '').toString(), hour);
        });

        if (bookedInTable || bookedInRpc || _isPastSlotForDate(dateStr, hour)) {
          blockedHours.add(hour);
        }
      }

      final available = _operatingSlots.where((slotLabel) {
        final h = _parseHourFromSlotLabel(slotLabel);
        return h != null && !blockedHours.contains(h);
      }).toList();

      if (!mounted) return;
      setState(() {
        _openSlots = available;
        if (_openSlots.isEmpty) {
          _selectedSlot = null;
        } else if (_selectedSlot == null ||
            !_openSlots.contains(_selectedSlot)) {
          _selectedSlot = _openSlots.first;
        }
      });
    } catch (e) {
      debugPrint('Error checking slot availability: $e');
      if (mounted) {
        setState(() {
          _openSlots = _operatingSlots.where((slotLabel) {
            final h = _parseHourFromSlotLabel(slotLabel);
            return h != null && !_isPastSlotForDate(dateStr, h);
          }).toList();
          _selectedSlot = _openSlots.isNotEmpty ? _openSlots.first : null;
        });
      }
    } finally {
      if (mounted) setState(() => _isCheckingSlots = false);
    }
  }

  Future _lookupStudentProfile(String query) async {
    final q = query.trim();
    if (q.isEmpty) return null;

    try {
      if (q.contains('@')) {
        return await supabase
            .from('profiles')
            .select('id, full_name, matric_number, student_category')
            .ilike('email', q)
            .limit(1)
            .maybeSingle();
      } else {
        return await supabase
            .from('profiles')
            .select('id, full_name, matric_number, student_category')
            .ilike('matric_number', q)
            .limit(1)
            .maybeSingle();
      }
    } catch (_) {
      return null;
    }
  }

  int get _calculatedPrice => _priceForCategory(_selectedCategory);

  int _priceForCategory(String categoryLabel) {
    final isKRP = StudentCategory.parse(categoryLabel) == StudentCategory.krp;
    if (_selectedFacility.contains('Badminton')) return isKRP ? 6 : 8;
    if (_selectedFacility.contains('Ping Pong')) return isKRP ? 4 : 6;
    if (_selectedFacility.contains('Snooker')) return isKRP ? 10 : 12;
    if (_selectedFacility.contains('Dart')) return isKRP ? 3 : 5;
    if (_selectedFacility == 'Gym') return isKRP ? 3 : 5;
    return 6;
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final initial = DateTime.tryParse(_dateController.text.trim()) ?? today;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(today) ? today : initial,
      firstDate: today, // Allows selecting today (Dec 30)
      lastDate: today.add(const Duration(days: 60)),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: Color(0xFF173F32),
            onPrimary: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      _dateController.text =
          '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
      await _fetchAvailableSlots();
    }
  }

  Future<void> _submitManualBooking() async {
    if (_selectedSlot == null || !_openSlots.contains(_selectedSlot)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No available time slot selected.')),
      );
      return;
    }

    final dateStr = _dateController.text.trim();
    if (DateTime.tryParse(dateStr) == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid date (YYYY-MM-DD).'),
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final adminUser = supabase.auth.currentUser;
      final identifier = _matricOrEmailController.text.trim();
      final matchedProfile = await _lookupStudentProfile(identifier);

      final String? targetUserId =
          matchedProfile?['id']?.toString() ?? adminUser?.id;

      final resolvedName = _studentNameController.text.trim().isNotEmpty
          ? _studentNameController.text.trim()
          : (matchedProfile?['full_name']?.toString() ?? 'Walk-in Student');

      final resolvedMatric = identifier.isNotEmpty && !identifier.contains('@')
          ? identifier.toUpperCase()
          : (matchedProfile?['matric_number']?.toString() ?? 'N/A');

      final profileCategory = StudentCategory.parse(
        matchedProfile?['student_category'],
      );
      final categoryLabel = profileCategory?.label ?? _selectedCategory;
      final price = _priceForCategory(categoryLabel);
      final storedCategory =
          profileCategory?.value ??
          StudentCategory.parse(categoryLabel)?.value ??
          'public';

      final refCode =
          'WALKIN-${DateTime.now().millisecondsSinceEpoch.toString().substring(6)}';
      final endSlot = _endTimeForSlot(_selectedSlot!);

      final payload = <String, dynamic>{
        'user_id': targetUserId,
        'booking_reference': refCode,
        'facility_name': _selectedFacility,
        'booking_date': dateStr,
        'start_time': _selectedSlot,
        'end_time': endSlot,
        'total_amount': price,
        if (storedCategory != 'public') 'customer_category': storedCategory,
        'status': 'confirmed',
        'checkout_payload': [
          {
            'facility_name': _selectedFacility,
            'booking_date': dateStr,
            'date': dateStr,
            'start_time': _selectedSlot,
            'end_time': endSlot,
            'start_times': [_selectedSlot],
            'student_category': storedCategory,
            'student_name': resolvedName,
            'matric_number': resolvedMatric,
            'amount': price,
            'is_manual_walkin': true,
          },
        ],
      };

      try {
        await supabase.from('bookings').insert(payload);
      } catch (e) {
        final msg = e.toString().toLowerCase();
        final fallbackPayload = Map<String, dynamic>.from(payload);
        if (msg.contains('end_time')) {
          fallbackPayload.remove('end_time');
        }
        if (msg.contains('status')) {
          fallbackPayload['status'] = 'Paid';
        }
        await supabase.from('bookings').insert(fallbackPayload);
      }

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              matchedProfile != null
                  ? 'Manual booking ($refCode) linked to ${matchedProfile['full_name']}, '
                        'charged RM$price as $categoryLabel.'
                  : 'Manual booking ($refCode) added, charged RM$price as $categoryLabel.',
            ),
          ),
        );
        widget.onBookingAdded();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error adding booking: $e')));
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.9,
      ),
      padding: EdgeInsets.only(bottom: bottomPadding),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(20.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Add manual booking',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Create a reservation for a walk-in.',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildLabel('Student category'),
                  _buildDropdown(_selectedCategory, [
                    'KRP Student',
                    'Non-KRP Student',
                    'Public',
                  ], (val) => setState(() => _selectedCategory = val!)),
                  const SizedBox(height: 16),

                  _buildLabel(
                    'Student Matric No. or Email (links to student app)',
                  ),
                  TextField(
                    controller: _matricOrEmailController,
                    onChanged: (val) async {
                      final profile = await _lookupStudentProfile(val);
                      if (!mounted) return;
                      setState(() {
                        if (profile != null) {
                          _matchedStudentLabel =
                              'Matched: ${profile['full_name']} (${profile['matric_number'] ?? ''})';
                          if (_studentNameController.text.trim().isEmpty &&
                              profile['full_name'] != null) {
                            _studentNameController.text = profile['full_name']
                                .toString();
                          }
                        } else {
                          _matchedStudentLabel = null;
                        }
                      });
                    },
                    decoration: InputDecoration(
                      hintText: 'e.g. A24CS0285 or student@graduate.utm.my',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                    ),
                  ),
                  if (_matchedStudentLabel != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _matchedStudentLabel!,
                      style: const TextStyle(
                        color: Color(0xFF173F32),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),

                  _buildLabel('Student name (optional)'),
                  TextField(
                    controller: _studentNameController,
                    decoration: InputDecoration(
                      hintText: 'e.g. Ahmad Daniel',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  _buildLabel('Facility'),
                  _buildDropdown(_selectedFacility, _facilities, (val) async {
                    if (val != null) {
                      setState(() => _selectedFacility = val);
                      await _fetchAvailableSlots();
                    }
                  }),
                  const SizedBox(height: 16),

                  _buildLabel('Date (YYYY-MM-DD)'),
                  TextField(
                    controller: _dateController,
                    readOnly: true,
                    onTap: _pickDate,
                    decoration: InputDecoration(
                      suffixIcon: const Icon(Icons.calendar_today, size: 18),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _buildLabel('Available time slot'),
                      if (_isCheckingSlots)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8.0),
                          child: Text(
                            'Checking slots...',
                            style: TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                        ),
                    ],
                  ),
                  if (_openSlots.isEmpty && !_isCheckingSlots)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.red.shade200),
                      ),
                      child: const Text(
                        'No remaining available time slots for this facility and date.',
                        style: TextStyle(color: Colors.red, fontSize: 13),
                      ),
                    )
                  else
                    DropdownButtonFormField<String>(
                      value: _openSlots.contains(_selectedSlot)
                          ? _selectedSlot
                          : (_openSlots.isNotEmpty ? _openSlots.first : null),
                      decoration: InputDecoration(
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                      ),
                      items: _openSlots
                          .map(
                            (slot) => DropdownMenuItem<String>(
                              value: slot,
                              child: Text(slot),
                            ),
                          )
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _selectedSlot = val);
                        }
                      },
                    ),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 10,
                  offset: const Offset(0, -5),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Official $_selectedCategory price',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    Text(
                      'RM $_calculatedPrice.00',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF173F32),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: (_isSubmitting ||
                            _isCheckingSlots ||
                            _openSlots.isEmpty)
                        ? null
                        : _submitManualBooking,
                    child: _isSubmitting
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : const Text(
                            'Confirm booking',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLabel(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8.0),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.bold,
        color: Colors.black87,
      ),
    ),
  );

  Widget _buildDropdown(
    String value,
    List<String> items,
    ValueChanged<String?> onChanged,
  ) {
    return DropdownButtonFormField<String>(
      value: items.contains(value) ? value : items.first,
      decoration: InputDecoration(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      items: items
          .map((e) => DropdownMenuItem(value: e, child: Text(e)))
          .toList(),
      onChanged: onChanged,
    );
  }
}