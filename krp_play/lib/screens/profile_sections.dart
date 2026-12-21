part of 'profile_screen.dart';

final Map<String, List<_ReportPhoto>> prototypePhotoCache = {};

class _ReportPhoto {
  final String name;
  final Uint8List bytes;

  const _ReportPhoto({required this.name, required this.bytes});
}

class _LocalReport {
  final String id;
  final String category;
  final String title;
  final String facility;
  final String dateTime;
  final String description;
  final List<_ReportPhoto> photos;
  final String? samplePhotoAsset;
  final String status;
  final String adminResponse;
  final DateTime? respondedAt;

  const _LocalReport({
    required this.id,
    required this.category,
    required this.title,
    required this.facility,
    required this.dateTime,
    required this.description,
    required this.photos,
    this.samplePhotoAsset,
    this.status = 'Submitted',
    this.adminResponse = '',
    this.respondedAt,
  });
}

abstract class _ProfileSectionsState extends State<ProfileScreen> {
  bool _showReport = false;
  bool _orderListOpen = false;
  String _reportCategory = 'Booking Issue';
  String? _bookingId;
  List<BookingOrder> _orders = []; // one per booking, newest first
  bool _reportOrdersFailed = false;
  final _reportTitle = TextEditingController();
  final _description = TextEditingController();

  final List<_LocalReport> _reports = [];
  bool _isLoadingReports = true;
  bool _isSubmittingReport = false;

  final _draftPhotos = <_ReportPhoto>[];
  final Map<String, List<_ReportPhoto>> _photoCache = {};
  bool _pickingPhoto = false;

  // SCRUM-57: one id per draft, so a retry never makes a second report.
  String _draftRequestId = newReportRequestId();
  // SCRUM-57: saved photos, by report reference.
  Map<String, List<JsonMap>> _storedPhotos = {};

  Future<void> _loadStoredPhotos() async {
    try {
      final photos = await _service.getReportPhotos();
      if (mounted) setState(() => _storedPhotos = photos);
    } catch (_) {
      // Reports still show without their photos.
    }
  }

  static const _maxPhotos = 3;
  static const _maxPhotoBytes = 5 * 1024 * 1024;

  static const _categories = [
    'Booking Issue',
    'Payment Issue',
    'Facility Problem',
    'Account Issue',
    'Other',
  ];

  List<Booking> get _bookings;
  BookingService get _service => widget.bookingService ?? BookingService();

  // SCRUM-58: reload when an admin answers, so every device shows the same.
  RealtimeChannel? _reportsChannel;

  @override
  void initState() {
    super.initState();
    _fetchLiveReports();
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid != null) {
      _reportsChannel = Supabase.instance.client
          // Own name per screen: the app keeps several of these screens open
          // at once, and channels with the same name knock each other out.
          .channel('student-reports-$uid-${identityHashCode(this)}')
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'reports',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: uid,
            ),
            callback: (_) {
              if (mounted) _fetchLiveReports();
            },
          )
          .subscribe();
    }
  }

  Future<void> _fetchLiveReports() async {
    try {
      final results = await _service.getUserReports();
      if (mounted) {
        setState(() {
          _reports.clear();
          for (var row in results) {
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

            _reports.add(
              _LocalReport(
                id:
                    row['report_reference'] ??
                    row['id'].toString().substring(0, 8),
                category: uiCategory,
                title: subj.isNotEmpty ? subj : 'Facility report',
                facility: facilityName,
                dateTime: '${_shortDate(createdAt)} · ${_clockTime(createdAt)}',
                description: desc,
                adminResponse: (row['admin_response'] ?? '').toString().trim(),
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
              ),
            );
          }
          _isLoadingReports = false;
        });
        _loadStoredPhotos();
      }
    } catch (e) {
      if (mounted) setState(() => _isLoadingReports = false);
    }
  }

  @override
  void dispose() {
    if (_reportsChannel != null) {
      Supabase.instance.client.removeChannel(_reportsChannel!);
    }
    _reportTitle.dispose();
    _description.dispose();
    super.dispose();
  }

  Widget _refundRequests() {
    final supabase = Supabase.instance.client;
    final owner = supabase.auth.currentUser?.id;
    if (owner == null) {
      return const Text('Sign in to view your refunds.');
    }
    final bookingsById = {for (final b in _bookings) b.id.toString().trim(): b};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _card(
          color: const Color(0xFFEFF4EF),
          child: const Text(studentRefundPolicy, style: TextStyle(height: 1.4)),
        ),
        const SizedBox(height: 12),
        FutureBuilder<List<dynamic>>(
          future: supabase
              .from('refunds')
              .select(
                '*, bookings!inner(user_id, booking_reference, facility_name, '
                'payments(id, booking_id, status, payment_gateway, '
                'hitpay_payment_method, hitpay_payment_request_id)), '
                'booking_items(time_slots(slot_date,start_time,end_time,facilities(name)))',
              )
              .eq('bookings.user_id', owner)
              .order('created_at', ascending: false),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator(color: _green)),
              );
            }
            if (snapshot.hasError) {
              return _empty(
                Icons.error_outline,
                'Could not load refunds',
                snapshot.error.toString(),
              );
            }
            final rows = snapshot.data ?? const [];
            if (rows.isEmpty) {
              return _empty(
                Icons.receipt_long_outlined,
                'No refund records',
                'Refunds for affected bookings will appear here.',
              );
            }

            return StudentRefundList(
              refunds: rows.map((raw) {
                final r = Map<String, dynamic>.from(raw as Map);
                final bid = (r['booking_id'] ?? '').toString().trim();
                final linkedBooking = bookingsById[bid];
                final refCode = (r['refund_reference'] ?? '').toString().trim();
                final displayId = refCode.isNotEmpty
                    ? refCode
                    : (linkedBooking?.reference ??
                          (bid.isNotEmpty ? bid : 'Refund'));
                final item = r['booking_items'] as Map?;
                final slot = item?['time_slots'] as Map?;
                final order = r['bookings'] as Map?;
                final facilityName =
                    (slot?['facilities'] as Map?)?['name']?.toString() ??
                    order?['facility_name']?.toString() ??
                    linkedBooking?.facilityName ??
                    'Sports Facility';
                final reason = (r['reason'] ?? 'Facility closure or disruption')
                    .toString();
                return RefundCard(
                  reference: displayId,
                  amount: num.tryParse('${r['amount']}') ?? 0,
                  status: (r['status'] ?? '').toString().trim().toLowerCase(),
                  facility: facilityName,
                  session: slot == null
                      ? ''
                      : '${formatKlDate(DateTime.parse('${slot['slot_date']}'))} · '
                            '${formatSessionTime('${slot['start_time']}')} - '
                            '${formatSessionTime('${slot['end_time']}')}',
                  reason: reason,
                  remark: (r['manual_remark'] ?? '').toString().trim(),
                  proofPath: (r['proof_path'] ?? '').toString().trim(),
                  failureReason: (r['failure_reason'] ?? '').toString().trim(),
                  completedAt: DateTime.tryParse('${r['completed_at']}'),
                  hitpayWaiting: HitpayRefund.isWaiting(r),
                  viaHitpay: HitpayRefund.available(r, [
                    for (final p in (order?['payments'] as List? ?? const []))
                      Map<String, dynamic>.from(p as Map),
                  ]),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }

  Widget _myReports() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _card(
        color: const Color(0xFFEFF4EF),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'How can we help?',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _contactBox(
                    Icons.support_agent,
                    'Admin contact',
                    'krp@university.edu',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _contactBox(
                    Icons.location_on_outlined,
                    'Visit us',
                    'KRP Sports Centre',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      const Text(
        'Reports and photo attachments sync to the live database so admins can review details and photos.',
        style: TextStyle(fontSize: 12, color: Colors.black54),
      ),
      const SizedBox(height: 12),
      if (!_showReport)
        FilledButton.icon(
          onPressed: () {
            setState(() => _showReport = true);
            _loadReportOrders();
          },
          icon: const Icon(Icons.add),
          label: const Text('Create Report'),
          style: FilledButton.styleFrom(
            backgroundColor: _green,
            minimumSize: const Size.fromHeight(48),
          ),
        )
      else
        _reportForm(),
      const SizedBox(height: 18),
      const Text(
        'Submitted reports',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
      ),
      const SizedBox(height: 10),
      if (_isLoadingReports)
        const Padding(
          padding: EdgeInsets.all(40),
          child: Center(child: CircularProgressIndicator(color: _green)),
        )
      else if (_reports.isEmpty)
        _empty(
          Icons.description_outlined,
          'No reports submitted',
          'Reports you submit will be listed here.',
        )
      else
        ..._reports.map(_reportCard),
    ],
  );

  List<BookingOrder> get _reportableOrders {
    final now = DateTime.now();
    return _orders.where((order) => order.canReportAt(now)).toList();
  }

  /// The chosen booking, or null if it is no longer offered.
  String? get _linkedBookingId =>
      _reportableOrders.any((order) => order.id == _bookingId)
      ? _bookingId
      : null;

  /// `Badminton Court 01 +1 more · 28 Nov 2026 · Paid & confirmed`
  String _orderSummary(BookingOrder order) {
    final status = order.statusLabelAt(DateTime.now());
    if (order.sessions.isEmpty) return status;
    final first = order.sessions.first;
    final more = order.sessions.length - 1;
    return '${first.facilityName}${more > 0 ? ' +$more more' : ''} · '
        '${formatKlDate(first.date)} · $status';
  }

  Future<void> _loadReportOrders() async {
    try {
      final orders = await _service.getMyOrders();
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _reportOrdersFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _reportOrdersFailed = true);
    }
  }

  Widget _reportForm() {
    final orders = _reportableOrders;
    final bookingValue = _linkedBookingId;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Create a report',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 14),
          const Text('Report category',
            style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          // Inline single selection: no popup route to interfere with navigation.
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final category in _ProfileSectionsState._categories)
                ChoiceChip(
                  key: ValueKey('report-category-$category'),
                  label: Text(category),
                  selected: _reportCategory == category,
                  onSelected: _isSubmittingReport ? null : (selected) {
                    if (!selected || !mounted) return;
                    setState(() => _reportCategory = category);
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          ListTile(
            key: const ValueKey('report-order-toggle'),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: const BorderSide(color: Color(0xff87958e)),
            ),
            title: const Text('Related booking (optional)'),
            subtitle: Text(
              bookingValue == null
                  ? 'None'
                  : orders.where((o) => o.id == bookingValue)
                      .map((o) => '${o.shortReference} · ${_orderSummary(o)}')
                      .firstWhere((_) => true, orElse: () => 'None'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Icon(_orderListOpen ? Icons.expand_less : Icons.expand_more),
            onTap: orders.isEmpty || _isSubmittingReport ? null : () {
              FocusScope.of(context).unfocus();
              setState(() => _orderListOpen = !_orderListOpen);
            },
          ),
          if (_orderListOpen && orders.isNotEmpty) ...[
            ListTile(
              title: const Text('No linked booking'),
              onTap: () => setState(() {
                _bookingId = null;
                _orderListOpen = false;
              }),
            ),
            for (final order in orders)
              ListTile(
                key: ValueKey('report-order-${order.id}'),
                selected: order.id == bookingValue,
                title: Text(order.shortReference),
                subtitle: Text(_orderSummary(order), maxLines: 2,
                  overflow: TextOverflow.ellipsis),
                trailing: order.id == bookingValue ? const Icon(Icons.check) : null,
                onTap: _isSubmittingReport ? null : () => setState(() {
                  _bookingId = order.id;
                  _orderListOpen = false;
                }),
              ),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _reportOrdersFailed
                  ? 'Your bookings could not be loaded. You can still send the report.'
                  : orders.isEmpty
                  ? 'No recent bookings to link.'
                  : 'Shows bookings up to 7 days after the session.',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reportTitle,
            decoration: const InputDecoration(
              labelText: 'Report title',
              hintText: 'e.g., Broken badminton net on Court 01',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _description,
            minLines: 4,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: 'Problem description',
              hintText: 'Tell us what happened...',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Photos (optional)',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Text(
            'Up to 3 JPG or PNG photos, 5 MB each. '
            'Tap a photo to enlarge it.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
          const SizedBox(height: 10),
          if (_draftPhotos.isNotEmpty) ...[
            _photoGrid(_draftPhotos, editable: true),
            const SizedBox(height: 10),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _pickingPhoto || _draftPhotos.length >= _maxPhotos
                  ? null
                  : _pickReportPhoto,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: Text(
                _pickingPhoto
                    ? 'Reading photo...'
                    : 'Add photo (${_draftPhotos.length}/$_maxPhotos)',
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _pickingPhoto || _isSubmittingReport
                ? null
                : _submitReport,
            style: FilledButton.styleFrom(
              backgroundColor: _green,
              minimumSize: const Size.fromHeight(48),
            ),
            child: _isSubmittingReport
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2,
                    ),
                  )
                : const Text('Submit report'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickReportPhoto() async {
    if (_pickingPhoto || _draftPhotos.length >= _maxPhotos) return;
    setState(() => _pickingPhoto = true);

    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png'],
      );
      if (!mounted || file == null) return;

      final extension = file.name.split('.').last.toLowerCase();
      if (!['jpg', 'jpeg', 'png'].contains(extension)) {
        _message('Choose a JPG or PNG photo.');
        return;
      }

      final size = await file.length();
      if (!mounted) return;
      if (size == null || size <= 0 || size > _maxPhotoBytes) {
        _message('Choose a non-empty photo no larger than 5 MB.');
        return;
      }

      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.isEmpty || bytes.length > _maxPhotoBytes) {
        _message('Choose a non-empty photo no larger than 5 MB.');
        return;
      }

      final jpeg =
          bytes.length >= 3 &&
          bytes[0] == 0xFF &&
          bytes[1] == 0xD8 &&
          bytes[2] == 0xFF;
      final png =
          bytes.length >= 8 &&
          listEquals(bytes.sublist(0, 8), [
            0x89,
            0x50,
            0x4E,
            0x47,
            0x0D,
            0x0A,
            0x1A,
            0x0A,
          ]);
      if (!jpeg && !png) {
        _message('This file is not a valid JPG or PNG photo.');
        return;
      }

      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 1,
        targetHeight: 1,
      );
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      if (!mounted) return;
      if (_draftPhotos.any((photo) => listEquals(photo.bytes, bytes))) {
        _message('That photo is already attached.');
        return;
      }
      setState(() {
        _draftPhotos.add(_ReportPhoto(name: file.name, bytes: bytes));
      });
    } catch (_) {
      if (mounted) {
        _message('Could not open this photo. Try another JPG or PNG.');
      }
    } finally {
      if (mounted) setState(() => _pickingPhoto = false);
    }
  }

  void _openPhoto(_ReportPhoto photo) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(photo.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 640,
          height: MediaQuery.sizeOf(dialogContext).height * 0.55,
          child: InteractiveViewer(
            minScale: 1,
            maxScale: 4,
            child: Center(
              child: Image.memory(
                photo.bytes,
                fit: BoxFit.contain,
                cacheWidth: 1600,
                errorBuilder: (_, error, stackTrace) =>
                    const Text('Unable to display this photo.'),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _photoGrid(List<_ReportPhoto> photos, {bool editable = false}) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: photos
          .map(
            (photo) => SizedBox(
              width: 128,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Material(
                      color: _pale,
                      child: InkWell(
                        onTap: () => _openPhoto(photo),
                        child: SizedBox(
                          width: 128,
                          height: 96,
                          child: Image.memory(
                            photo.bytes,
                            fit: BoxFit.cover,
                            cacheWidth: 384,
                            semanticLabel: 'Report photo: ${photo.name}',
                            errorBuilder: (_, error, stackTrace) =>
                                const Icon(Icons.broken_image_outlined),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    photo.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                  if (editable)
                    TextButton.icon(
                      onPressed: _pickingPhoto
                          ? null
                          : () {
                              setState(() => _draftPhotos.remove(photo));
                            },
                      icon: const Icon(Icons.close, size: 16),
                      label: const Text('Remove'),
                    ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }

  void _submitReport() async {
    if (_pickingPhoto || _isSubmittingReport) return;

    final title = _reportTitle.text.trim();
    final description = _description.text.trim();

    if (title.isEmpty) {
      _message('Please enter a report title.');
      return;
    }
    if (description.isEmpty) {
      _message('Please describe the problem.');
      return;
    }

    setState(() => _isSubmittingReport = true);
    _photoCache[description] = List.from(_draftPhotos);

    try {
      prototypePhotoCache[description] = List.from(_draftPhotos);

      await _service.createReport(
        category: _reportCategory,
        bookingId: _linkedBookingId,
        subject: title,
        description: description,
        photos: _draftPhotos
            .map((p) => ReportPhotoUpload(name: p.name, bytes: p.bytes))
            .toList(),
        requestId: _draftRequestId,
      );

      if (!mounted) return;
      _message('Report submitted successfully!');

      await _fetchLiveReports();
      if (!mounted) return;

      setState(() {
        _reportTitle.clear();
        _description.clear();
        _draftPhotos.clear();
        _bookingId = null;
        _draftRequestId = newReportRequestId();
        _reportCategory = _ProfileSectionsState._categories.first;
        _orderListOpen = false;
        _showReport = false;
      });
    } on ReportPhotosIncomplete catch (e) {
      // The report is saved. Keep the draft: Submit again retries the photos.
      if (mounted) _message(e.message);
      await _fetchLiveReports();
    } catch (e) {
      if (mounted) _message(reportSubmitError(e));
    } finally {
      if (mounted) setState(() => _isSubmittingReport = false);
    }
  }

  Widget _reportCard(_LocalReport report) {
    final cachedPhotos =
        prototypePhotoCache[report.description] ?? report.photos;
    final stored = _storedPhotos[report.id] ?? const <JsonMap>[];
    final hasPhoto =
        stored.isNotEmpty ||
        cachedPhotos.isNotEmpty ||
        report.samplePhotoAsset != null;

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 2,
      shadowColor: const Color(0x331A332C),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ReportStatusBanner(status: report.status),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  report.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _green,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
                if (report.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    report.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _muted,
                      fontSize: 14,
                      height: 1.35,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                ReportMetaRow(Icons.sell_outlined, report.category),
                ReportMetaRow(Icons.place_outlined, report.facility),
                ReportMetaRow(
                  Icons.event_note_outlined,
                  'Sent ${report.dateTime}',
                ),
                if (hasPhoto) ...[
                  const SizedBox(height: 12),
                  if (stored.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final photo in stored)
                          _StoredReportPhoto(
                            key: ValueKey(photo['storage_path']),
                            path: (photo['storage_path'] ?? '').toString(),
                            name: (photo['file_name'] ?? 'Report photo')
                                .toString(),
                            loadUrl: _service.reportPhotoUrl,
                          ),
                      ],
                    )
                  else
                  _reportThumbnails(
                    _LocalReport(
                      id: report.id,
                      category: report.category,
                      title: report.title,
                      facility: report.facility,
                      dateTime: report.dateTime,
                      description: report.description,
                      photos: cachedPhotos,
                      samplePhotoAsset: report.samplePhotoAsset,
                      status: report.status,
                    ),
                  ),
                ],
                // SCRUM-75: the response saved by the admin, in full.
                if (report.adminResponse.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  AdminReplyBox(
                    status: report.status,
                    reply: report.adminResponse,
                    repliedAt: report.respondedAt,
                  ),
                ],
                // SCRUM-58: what has happened to the report so far.
                const SizedBox(height: 12),
                ReportTimeline(
                  status: report.status,
                  sentAt: report.dateTime,
                  respondedAt: report.respondedAt,
                ),
                const SizedBox(height: 12),
                Text(
                  'Report ID  ${report.id}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _muted, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _reportThumbnails(_LocalReport report) {
    if (report.photos.isEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: SizedBox(
          width: 96,
          height: 72,
          child: Image.asset(report.samplePhotoAsset!, fit: BoxFit.cover),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: report.photos.map((photo) {
        return GestureDetector(
          onTap: () => _openPhoto(photo),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: SizedBox(
              width: 96,
              height: 72,
              child: Image.memory(
                photo.bytes,
                fit: BoxFit.cover,
                cacheWidth: 288,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _contactBox(IconData icon, String title, String value) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: _green),
        const SizedBox(height: 5),
        Text(
          title,
          style: const TextStyle(fontSize: 11, color: Colors.black54),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          overflow: TextOverflow.ellipsis,
        ),
      ],
    ),
  );

  Widget _info(IconData icon, String title, String value) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Icon(icon, color: const Color(0xFFC5F84B)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    value,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const Divider(height: 1, color: Color(0xFF45635A)),
    ],
  );

  Widget _empty(IconData icon, String title, String subtitle) => _card(
    child: Column(
      children: [
        Icon(icon, color: _green, size: 30),
        const SizedBox(height: 8),
        Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: const TextStyle(color: Colors.black54),
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );

  Widget _card({
    required Widget child,
    Color color = Colors.white,
    EdgeInsets margin = EdgeInsets.zero,
  }) => Card(
    color: color,
    margin: margin,
    elevation: 2,
    shadowColor: const Color(0x221A332C),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  int _start(Booking booking) =>
      booking.timeSlots.map(_minutes).reduce((a, b) => a < b ? a : b);

  int _minutes(String time) {
    try {
      final parts = time.split(' ');
      final clock = parts.first.split(':');
      var hour = int.parse(clock[0]);
      if (parts.last.toUpperCase() == 'PM' && hour != 12) hour += 12;
      if (parts.last.toUpperCase() == 'AM' && hour == 12) hour = 0;
      return hour * 60 + int.parse(clock[1]);
    } catch (_) {
      return 0;
    }
  }

  String _month(int month) => const [
    'JAN',
    'FEB',
    'MAR',
    'APR',
    'MAY',
    'JUN',
    'JUL',
    'AUG',
    'SEP',
    'OCT',
    'NOV',
    'DEC',
  ][month - 1];

  String _shortDate(DateTime date) =>
      '${date.day} ${_month(date.month)} ${date.year}';

  String _clockTime(DateTime date) {
    final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
    final minute = date.minute.toString().padLeft(2, '0');
    return '$hour:$minute ${date.hour < 12 ? 'AM' : 'PM'}';
  }
}

/// One saved report photo. Shows "Photo unavailable" instead of failing when
/// the file is missing or the link cannot be made.
class _StoredReportPhoto extends StatefulWidget {
  final String path;
  final String name;
  final Future<String> Function(String path) loadUrl;

  const _StoredReportPhoto({
    super.key,
    required this.path,
    required this.name,
    required this.loadUrl,
  });

  @override
  State<_StoredReportPhoto> createState() => _StoredReportPhotoState();
}

class _StoredReportPhotoState extends State<_StoredReportPhoto> {
  late final Future<String> _url = widget.loadUrl(widget.path);

  Widget _unavailable() => Container(
    color: const Color(0xFFEFF4EF),
    alignment: Alignment.center,
    padding: const EdgeInsets.all(6),
    child: const Text(
      'Photo unavailable',
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 11, color: Colors.black54),
    ),
  );

  void _open(String url) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(widget.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 640,
        height: MediaQuery.sizeOf(dialogContext).height * 0.55,
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 4,
          child: Center(
            child: Image.network(
              url,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) =>
                  const Text('Unable to display this photo.'),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _url,
    builder: (context, snapshot) {
      final url = snapshot.data;
      final Widget child;
      if (snapshot.hasError) {
        child = _unavailable();
      } else if (url == null) {
        child = const Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      } else {
        child = Image.network(
          url,
          fit: BoxFit.cover,
          cacheWidth: 288,
          errorBuilder: (_, _, _) => _unavailable(),
        );
      }
      return Semantics(
        button: url != null,
        label: widget.name,
        child: GestureDetector(
          onTap: url == null ? null : () => _open(url),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: SizedBox(width: 96, height: 72, child: child),
          ),
        ),
      );
    },
  );
}
