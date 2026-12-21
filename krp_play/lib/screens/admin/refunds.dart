import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/booking_order.dart' show formatKlDate, formatSessionTime;
import '../../models/refund_policy.dart';
import '../../services/hitpay_refund.dart';
import '../../services/refund_proof.dart';
import '../../widgets/refund_card.dart';
import 'hitpay_refund_dialog.dart';
import 'refund_record_dialog.dart';
import '../../widgets/pull_to_refresh.dart';

typedef JsonMap = Map<String, dynamic>;

class AdminRefundsTab extends StatefulWidget {
  const AdminRefundsTab({super.key});

  @override
  State<AdminRefundsTab> createState() => _AdminRefundsTabState();
}

class _AdminRefundsTabState extends State<AdminRefundsTab> {
  static const _green = Color(0xFF173F32);
  static const _lime = Color(0xFFD2F865);
  final supabase = Supabase.instance.client;

  bool _isLoading = true;
  bool _refundFetchInFlight = false;
  Timer? _refundRefreshTimer;
  String _selectedFilter = 'All';
  List<JsonMap> _refunds = [];

  /// Refunds HitPay could not take just now, e.g. it is down. The admin may then
  /// pay by hand. The database still blocks a refund HitPay already has.
  final _hitpayTrouble = <String>{};

  /// When each refund was last checked by itself, so HitPay is not asked too often.
  final _hitpayChecked = <String, DateTime>{};
  bool _hitpayChecking = false;

  @override
  void initState() {
    super.initState();
    _fetchRefunds();
    _refundRefreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted && !_refundFetchInFlight) {
        _fetchRefunds(showLoader: false);
      }
    });
  }

  @override
  void dispose() {
    _refundRefreshTimer?.cancel();
    super.dispose();
  }

  double _parseAmount(dynamic raw) {
    if (raw == null) return 0;
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw.toString()) ?? 0;
  }

  Future<List<JsonMap>> _loadBookingsWithSlots() async {
    try {
      final rows = await supabase
          .from('bookings')
          .select(
            '*, booking_items(id, price, status, '
            'time_slots(id, slot_date, start_time, end_time, facilities(name)))',
          );
      return [for (final r in (rows as List)) JsonMap.from(r as Map)];
    } catch (_) {
      final rows = await supabase.from('bookings').select();
      return [for (final r in (rows as List)) JsonMap.from(r as Map)];
    }
  }

  JsonMap _extractBookingDetails(JsonMap? b, JsonMap profile, JsonMap refund) {
    JsonMap? firstCartItem;
    final rawPayload = b?['checkout_payload'];
    if (rawPayload is List &&
        rawPayload.isNotEmpty &&
        rawPayload.first is Map) {
      firstCartItem = JsonMap.from(rawPayload.first as Map);
    }

    String slotFacility = '';
    String slotDate = '';
    final slotTimes = <String>[];

    final rawItems = b?['booking_items'];
    if (rawItems is List) {
      for (final rawItem in rawItems) {
        if (rawItem is! Map) continue;
        final slot = rawItem['time_slots'];
        if (slot is! Map) continue;
        final fac = slot['facilities'];
        if (slotFacility.isEmpty && fac is Map && fac['name'] != null) {
          slotFacility = fac['name'].toString().trim();
        }
        if (slotDate.isEmpty && slot['slot_date'] != null) {
          slotDate = slot['slot_date'].toString().trim();
        }
        if (slot['start_time'] != null) {
          slotTimes.add(slot['start_time'].toString().trim());
        }
      }
    }
    slotTimes.sort();

    final facility = (b?['facility_name'] ??
            firstCartItem?['facility_name'] ??
            (slotFacility.isNotEmpty ? slotFacility : null) ??
            refund['facility_name'] ??
            '')
        .toString()
        .trim();

    final date = (b?['booking_date'] ??
            firstCartItem?['booking_date'] ??
            firstCartItem?['date'] ??
            (slotDate.isNotEmpty ? slotDate : null) ??
            refund['booking_date'] ??
            '')
        .toString()
        .trim();

    String time = (b?['start_time'] ??
            firstCartItem?['start_time'] ??
            (slotTimes.isNotEmpty ? slotTimes.join(', ') : null) ??
            refund['start_time'] ??
            '')
        .toString()
        .trim();
    if (time.isEmpty &&
        firstCartItem?['start_times'] is List &&
        (firstCartItem!['start_times'] as List).isNotEmpty) {
      time = (firstCartItem['start_times'] as List).join(', ');
    }

    final studentName = (profile['full_name'] ??
            b?['student_name'] ??
            b?['full_name'] ??
            refund['student_name'] ??
            'Unknown Student')
        .toString()
        .trim();
    final matric = (profile['matric_number'] ??
            b?['matric_number'] ??
            refund['matric_number'] ??
            '')
        .toString()
        .trim();

    return {
      'studentName': studentName.isNotEmpty ? studentName : 'Unknown Student',
      'matric': matric,
      'facility': facility.isNotEmpty ? facility : 'Unknown Facility',
      'date': date.isNotEmpty ? date : '-',
      'time': time.isNotEmpty ? time : '-',
    };
  }

  Future<void> _fetchRefunds({bool showLoader = true}) async {
    if (_refundFetchInFlight) return;
    _refundFetchInFlight = true;
    if (showLoader && mounted) setState(() => _isLoading = true);
    try {
      final bookingsRows = await _loadBookingsWithSlots();

      // Refunds are created atomically by the server closure RPC.

      final rows = await supabase
          .from('refunds')
          .select()
          .order('created_at', ascending: false);

      final bookingById = <String, JsonMap>{};
      final userIds = <String>{};

      for (final b in bookingsRows) {
        final id = b['id']?.toString().trim() ?? '';
        if (id.isNotEmpty) bookingById[id] = b;

        final uid = (b['user_id'] ?? b['student_id'] ?? '').toString().trim();
        if (uid.isNotEmpty) userIds.add(uid);
      }

      for (final rawR in (rows as List)) {
        final r = rawR as Map;
        final uid = (r['user_id'] ?? r['student_id'] ?? '').toString().trim();
        if (uid.isNotEmpty) userIds.add(uid);
      }

      final profileById = <String, JsonMap>{};
      if (userIds.isNotEmpty) {
        try {
          final profRows = await supabase
              .from('profiles')
              .select('id, full_name, matric_number')
              .inFilter('id', userIds.toList());
          for (final rawP in (profRows as List)) {
            final p = JsonMap.from(rawP as Map);
            final pid = p['id']?.toString().trim() ?? '';
            if (pid.isNotEmpty) profileById[pid] = p;
          }
        } catch (_) {}
      }

      final enriched = (rows as List).map((rawR) {
        final r = JsonMap.from(rawR as Map);
        final bid = r['booking_id']?.toString().trim() ?? '';
        final b = bookingById[bid];
        final uid = (b?['user_id'] ??
                b?['student_id'] ??
                r['user_id'] ??
                r['student_id'] ??
                '')
            .toString()
            .trim();
        final profile = uid.isNotEmpty
            ? (profileById[uid] ?? <String, dynamic>{})
            : <String, dynamic>{};
        final details = _extractBookingDetails(b, profile, r);

        return <String, dynamic>{
          ...r,
          '_details': details,
        };
      }).toList();

      var payments = <JsonMap>[];
      try {
        payments = await HitpayRefund.loadPayments(enriched);
      } catch (_) {
        // The page still works with manual refunds only.
      }
      for (final r in enriched) {
        r['_hitpay'] = HitpayRefund.available(r, payments);
      }

      const priority = {
        'awaiting_action': 0,
        'processing': 1,
        'failed': 2,
        'refunded': 3,
      };
      enriched.sort((a, b) {
        final aStatus = a['status']?.toString().toLowerCase();
        final bStatus = b['status']?.toString().toLowerCase();
        final byStatus = (priority[aStatus] ?? 4).compareTo(
          priority[bStatus] ?? 4,
        );
        if (byStatus != 0) return byStatus;
        return (b['created_at'] ?? '').toString().compareTo(
          (a['created_at'] ?? '').toString(),
        );
      });
      if (mounted) {
        setState(() => _refunds = enriched);
        unawaited(_continueHitpayRefunds());
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error loading refunds: $e')));
      }
    } finally {
      _refundFetchInFlight = false;
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _refundWithHitpay(
    JsonMap refund, {
    required String student,
    required String session,
  }) async {
    final id = refund['id'].toString();
    final status = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => HitpayRefundDialog(
        refundReference: shortRefundReference(
          (refund['refund_reference'] ?? id).toString(),
        ),
        amount: 'RM ${_parseAmount(refund['amount']).toStringAsFixed(2)}',
        student: student,
        session: session,
        onSend: () => _sendHitpay(id),
      ),
    );
    if (!mounted) return;
    if (status != null) _showHitpayResult(status);
    // Also after Cancel: a failed try may have changed the refund.
    await _fetchRefunds();
  }

  Future<String> _sendHitpay(String id) async {
    try {
      return await HitpayRefund.send(id);
    } catch (_) {
      _hitpayTrouble.add(id);
      rethrow;
    }
  }

  /// Finishes refunds that only need time: ones HitPay has not confirmed, and ones
  /// whose payment was too new. This tab stays alive while an admin is signed in.
  Future<void> _continueHitpayRefunds() async {
    if (_hitpayChecking) return;
    _hitpayChecking = true;
    try {
      final now = DateTime.now();
      for (final refund in _refunds.toList()) {
        if (!mounted) return;
        final id = refund['id'].toString();
        final retryAt = DateTime.tryParse('${refund['hitpay_retry_at']}');
        final due =
            HitpayRefund.isWaiting(refund) ||
            (HitpayRefund.isLater(refund) &&
                refund['_hitpay'] == true &&
                retryAt != null &&
                retryAt.isBefore(now));
        final last = _hitpayChecked[id];
        if (!due ||
            (last != null &&
                now.difference(last) < const Duration(minutes: 2))) {
          continue;
        }
        _hitpayChecked[id] = now;
        try {
          await HitpayRefund.send(id);
        } catch (_) {
          // The card still offers the buttons.
        }
      }
    } finally {
      _hitpayChecking = false;
    }
  }

  /// Asks about a refund that was already sent. Nothing new to confirm.
  Future<void> _checkHitpayRefund(JsonMap refund) async {
    setState(() => _isLoading = true);
    try {
      final status = await HitpayRefund.send(refund['id'].toString());
      if (mounted) _showHitpayResult(status);
    } on HitpayRefundException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) await _fetchRefunds();
    }
  }

  void _showHitpayResult(String status) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          status == 'refunded'
              ? 'HitPay confirmed the refund.'
              : status == 'later'
              ? 'This payment is too new for HitPay. The app will try again.'
              : 'HitPay has not confirmed the refund yet. Check it again soon.',
        ),
      ),
    );
  }

  Future<String?> _askTextInput({
    required String title,
    required String prompt,
    required String label,
    required String initialValue,
    required String confirmLabel,
  }) async {
    final controller = TextEditingController(text: initialValue);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(prompt, style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLines: 2,
              autofocus: true,
              decoration: InputDecoration(
                labelText: label,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _green,
              foregroundColor: _lime,
            ),
            onPressed: () {
              final trimmed = controller.text.trim();
              if (trimmed.isEmpty) return;
              Navigator.pop(ctx, trimmed);
            },
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    // The closing animation still shows the text field for a moment.
    Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
    return result;
  }

  Future<void> _updateStatus(JsonMap refund, String newStatus) async {
    final id = refund['id'];
    if (id == null) return;

    final refCode = shortRefundReference(
      (refund['refund_reference'] ?? refund['id'] ?? 'REF').toString(),
    );

    String? failureReason;

    if (newStatus == 'refunded') {
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => RefundRecordDialog(
          refundReference: refCode,
          amount: 'RM ${_parseAmount(refund['amount']).toStringAsFixed(2)}',
          onSave: (remark, photo) async {
            final path = await RefundProof.upload(id.toString(), photo);
            await _saveStatus(
              refund,
              newStatus,
              manualRemark: remark,
              proofPath: path,
            );
          },
        ),
      );
      if (saved != true || !mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Refund recorded.')));
      await _fetchRefunds();
      return;
    } else if (newStatus == 'failed') {
      failureReason = await _askTextInput(
        title: 'Could not refund',
        prompt: 'Why could $refCode not be paid back? The student can see this.',
        label: 'Reason',
        initialValue:
            (refund['failure_reason'] ?? '').toString(),
        confirmLabel: 'Save',
      );
      if (failureReason == null || failureReason.isEmpty) return;
    }

    setState(() => _isLoading = true);
    try {
      await _saveStatus(refund, newStatus, failureReason: failureReason);
      await _fetchRefunds();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saved as could not refund.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to update refund: $e')));
        setState(() => _isLoading = false);
      }
    }
  }

  /// Saves the new status. Throws when the refund itself was not saved.
  Future<void> _saveStatus(
    JsonMap refund,
    String newStatus, {
    String? manualRemark,
    String? failureReason,
    String? proofPath,
  }) async {
      final id = refund['id'];
      final previousStatus = refund['status']?.toString();
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final adminId = supabase.auth.currentUser?.id;

      final updateMap = <String, dynamic>{
        'status': newStatus,
        'updated_at': nowIso,
        if (adminId != null) 'processed_by': adminId,
        if (newStatus == 'processing') 'initiated_at': nowIso,
        if (newStatus == 'refunded') ...{
          'manual_remark': manualRemark,
          'proof_path': proofPath,
          'completed_at': nowIso,
        },
        if (newStatus == 'failed') 'failure_reason': failureReason,
      };

      // Nothing is returned when the row is missing or not allowed.
      final updated = await supabase
          .from('refunds')
          .update(updateMap)
          .eq('id', id)
          .select('id');
      if (updated.isEmpty) throw StateError('Refund was not updated.');

      final bookingId = refund['booking_id']?.toString().trim();
      if (newStatus == 'refunded' &&
          bookingId != null &&
          bookingId.isNotEmpty) {
        try {
          final existingBooking = await supabase
              .from('bookings')
              .select('status')
              .eq('id', bookingId)
              .maybeSingle();
          final currentBookingStatus = (existingBooking?['status'] ?? '')
              .toString()
              .trim()
              .toLowerCase();
          final isAlreadyClosed =
              currentBookingStatus.contains('closed') ||
              currentBookingStatus.contains('maintenance');

          // SCRUM-32: refunding one session must not end the whole booking.
          final items = await supabase
              .from('booking_items')
              .select('status')
              .eq('booking_id', bookingId);
          final otherRefunds = await supabase
              .from('refunds')
              .select('status')
              .eq('booking_id', bookingId)
              .neq('id', id);
          final fullyRefunded = isBookingFullyRefunded(
            sessionStatuses: items.map((i) => '${i['status']}'),
            otherRefundStatuses: otherRefunds.map((r) => '${r['status']}'),
          );

          if (!isAlreadyClosed && fullyRefunded) {
            await supabase
                .from('bookings')
                .update({'status': 'Refunded'})
                .eq('id', bookingId);
          }
        } catch (_) {}
      }

      try {
        await supabase.from('refund_events').insert({
          'refund_id': id.toString(),
          'event_type': 'status_updated',
          'previous_status': previousStatus,
          'new_status': newStatus,
          'note':
              manualRemark ??
              failureReason ??
              'Refund status changed to $newStatus by admin',
          if (adminId != null) 'performed_by': adminId,
        });
      } catch (_) {}

  }

  /// `16 Dec 2026 · 9:00 PM` from database values.
  String _sessionLabel(String date, String times) {
    final day = DateTime.tryParse(date);
    final dbTime = RegExp(r'\d{2}:\d{2}:\d{2}');
    return [
      if (day != null) formatKlDate(day) else if (date != '-') date,
      if (times.isNotEmpty && times != '-')
        times.replaceAllMapped(dbTime, (m) => formatSessionTime(m[0]!)),
    ].join(' · ');
  }

  List<JsonMap> _getFilteredRefunds() {
    final statuses = refundFilters[_selectedFilter] ?? const [];
    if (statuses.isEmpty) return _refunds;
    return _refunds
        .where(
          (r) => statuses.contains(
            (r['status'] ?? '').toString().trim().toLowerCase(),
          ),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final visibleList = _getFilteredRefunds();
    final filters = refundFilters.keys;

    return PullToRefresh(
      onRefresh: () => _fetchRefunds(showLoader: false),
      child: SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'REFUNDS',
                      style: TextStyle(
                        color: _green,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                        letterSpacing: 1.4,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Refund Management',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                        color: _green,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'HitPay payments are refunded automatically when you close a session. Use a manual refund only when HitPay cannot do it.',
                      style: TextStyle(fontSize: 13.5, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: filters.map((f) {
              final active = _selectedFilter == f;
              return ChoiceChip(
                label: Text(f),
                showCheckmark: false,
                selected: active,
                selectedColor: _green,
                backgroundColor: Colors.white,
                labelStyle: TextStyle(
                  color: active ? Colors.white : const Color(0xFF2C3E34),
                  fontWeight: FontWeight.w600,
                  fontSize: 12.5,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(
                    color: active ? _green : const Color(0xFFDCE4DF),
                  ),
                ),
                onSelected: (_) => setState(() => _selectedFilter = f),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),
          if (_isLoading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(48),
                child: CircularProgressIndicator(color: _green),
              ),
            )
          else if (visibleList.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(40),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8E3)),
              ),
              child: const Column(
                children: [
                  Icon(
                    Icons.receipt_long_outlined,
                    size: 36,
                    color: Colors.grey,
                  ),
                  SizedBox(height: 10),
                  Text(
                    'No refund records found.',
                    style: TextStyle(color: Colors.grey, fontSize: 15),
                  ),
                ],
              ),
            )
          else
            ...visibleList.map((refund) {
              final details = refund['_details'] is Map
                  ? JsonMap.from(refund['_details'] as Map)
                  : <String, dynamic>{};
              String text(Map from, String key) =>
                  (from[key] ?? '').toString().trim();
              final matric = text(details, 'matric');
              final name = text(details, 'studentName');
              final student = matric.isEmpty ? name : '$name · $matric';
              final session = _sessionLabel(
                text(details, 'date'),
                text(details, 'time'),
              );
              final status = text(refund, 'status').toLowerCase();
              final waiting = HitpayRefund.isWaiting(refund);
              final viaHitpay = refund['_hitpay'] == true;
              // Only one button: manual appears once HitPay cannot do it.
              final hitpayFirst =
                  viaHitpay &&
                  status != 'failed' &&
                  !_hitpayTrouble.contains(refund['id'].toString());

              return RefundCard(
                reference: (refund['refund_reference'] ?? refund['id'] ?? 'REF')
                    .toString(),
                amount: _parseAmount(refund['amount']),
                status: status,
                student: student,
                facility: text(details, 'facility'),
                session: session,
                reason: text(refund, 'reason'),
                remark: text(refund, 'manual_remark'),
                proofPath: text(refund, 'proof_path'),
                failureReason: text(refund, 'failure_reason'),
                createdAt: DateTime.tryParse(text(refund, 'created_at')),
                completedAt: DateTime.tryParse(text(refund, 'completed_at')),
                onRecord: hitpayFirst
                    ? null
                    : () => _updateStatus(refund, 'refunded'),
                onFailed: viaHitpay
                    ? null
                    : () => _updateStatus(refund, 'failed'),
                viaHitpay: viaHitpay,
                adminNote: text(refund, 'admin_note'),
                hitpayRefundId: text(refund, 'hitpay_refund_id'),
                hitpayWaiting: waiting,
                hitpayLater: HitpayRefund.isLater(refund),
                onHitpay: waiting
                    ? () => _checkHitpayRefund(refund)
                    : viaHitpay
                    ? () => _refundWithHitpay(
                        refund,
                        student: student,
                        session: session,
                      )
                    : null,
              );
            }),
        ],
      ),
    ),
    );
  }
}