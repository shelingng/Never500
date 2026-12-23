import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../firebase_options.dart';
import '../models/booking_order.dart' show shortenReferences;
import '../models/refund_policy.dart' show krpContact;
import '../platform/foreground_push.dart';
import '../services/student_push_service.dart';

typedef StudentAlert = Map<String, dynamic>;

const studentAdmin19Kinds = [
  'refund_cancelled',
  'report_resolved',
  'refund_completed',
  'refund_delayed',
];

class StudentInbox extends StatefulWidget {
  final void Function(String kind, String sourceId) open;
  const StudentInbox({super.key, required this.open});

  @override
  StudentInboxState createState() => StudentInboxState();
}

class StudentInboxState extends State<StudentInbox>
    with WidgetsBindingObserver {
  final rows = ValueNotifier<List<StudentAlert>>([]);
  final status = ValueNotifier<String>('');
  final subs = <StreamSubscription<dynamic>>[];

  SupabaseClient get db => Supabase.instance.client;
  String? uid;
  Timer? timer;
  RealtimeChannel? alertChannel;
  RealtimeChannel? notifChannel;
  bool signingOut = false;
  bool ready = false, loading = false, again = false, disposed = false;
  bool _notifiersDisposed = false;
  final _foregroundSeen = <String>{};
  final _seenRows = <String>{};
  bool get active =>
      !disposed &&
      !signingOut &&
      uid != null &&
      db.auth.currentUser?.id == uid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    try {
      uid = db.auth.currentUser?.id;
    } catch (_) {
      return;
    }
    if (uid == null) return;

    // 监听队友做的 refund_cancelled (admin19_alerts)
    alertChannel = db
        .channel('student-admin19-$uid')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'admin19_alerts',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient',
            value: uid!,
          ),
          callback: (_) => load(),
        )
        .subscribe((state, error) {
      if (state == RealtimeSubscribeStatus.subscribed) load();
    });

    // 监听你的 booking 和 reminder_30m (notifications)
    notifChannel = db
        .channel('student-notifs-$uid')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: uid!,
          ),
          callback: (_) => load(),
        )
        .subscribe((state, error) {
      if (state == RealtimeSubscribeStatus.subscribed) load();
    });

    timer = Timer.periodic(const Duration(seconds: 45), (_) => load());
    load();
    prepare();
  }

  Future<void> prepare() async {
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      }
      if (!active) return;
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        await FirebaseMessaging.instance
            .setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      }
      if (!active) return;
      subs.add(FirebaseMessaging.onMessage.listen(foreground));
      subs.add(FirebaseMessaging.onMessageOpenedApp.listen(handle));
      final m = await FirebaseMessaging.instance.getInitialMessage();
      if (active && m != null) handle(m);
      if (!active) return;
    } catch (_) {}
  }

  Future<void> foreground(RemoteMessage m) async {
    if (!active) return;
    if (m.data.containsKey('admin19')) {
      final id = m.data['admin19'];
      try {
        final row = await db
            .from('admin19_alerts')
            .select()
            .eq('recipient', uid!)
            .eq('id', id)
            .maybeSingle();
        if (active &&
            row != null &&
            row['is_read'] == false &&
            studentAdmin19Kinds.contains(row['kind']) &&
            _foregroundSeen.add(id.toString())) {
          showForegroundPush(
            id.toString(),
            'KRP PLAY · ${title(row)}',
            detail(row) ?? 'Open your notification inbox for details.',
          );
        }
      } catch (_) {}
    }
    if (active) load();
  }

  Future<void> handle(RemoteMessage m) async {
    final id = m.data['admin19'];
    if (!active || id == null) return;
    try {
      final row = await db
          .from('admin19_alerts')
          .select()
          .eq('recipient', uid!)
          .eq('id', id)
          .maybeSingle();
      if (active && row != null && studentAdmin19Kinds.contains(row['kind'])) {
        open({...row, '_source': 'admin19_alerts'});
      }
    } catch (_) {
      if (active) load();
    }
  }

  Future<void> disablePush() async {
    signingOut = true;
    await StudentPushService.instance.unregisterOnLogout();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) load();
  }

  Future<void> load() async {
    if (!active) return;
    if (loading) {
      again = true;
      return;
    }
    loading = true;
    try {
      final next = <StudentAlert>[];

      // 1. 拉取 refund_cancelled (admin19_alerts)
      for (int i = 0;; i += 200) {
        final page = await db
            .from('admin19_alerts')
            .select()
            .eq('recipient', uid!)
            .inFilter('kind', studentAdmin19Kinds)
            .order('created_at', ascending: false)
            .order('id')
            .range(i, i + 199);
        if (!active) return;
        next.addAll(page.map((r) => {...r, '_source': 'admin19_alerts'}));
        if (page.length < 200) break;
      }

      // 2. 拉取 booking & reminder_30m (public.notifications)
      try {
        final studentRows = await db
            .from('notifications')
            .select()
            .eq('user_id', uid!)
            .inFilter('notification_type', ['booking', 'reminder_30m'])
            .order('created_at', ascending: false)
            .limit(100);
        if (!active) return;
        for (final r in studentRows) {
          next.add({
            'id': r['id'],
            'kind': r['notification_type'] ?? 'booking',
            'source_id': r['booking_id'] ?? r['id'] ?? '',
            'title': r['title'],
            'message': r['message'],
            'created_at': r['created_at'],
            'is_read': r['is_read'] ?? false,
            '_source': 'notifications',
          });
        }
      } catch (e) {
        debugPrint('[KRP student inbox] notifications load error: $e');
      }

      // 按时间倒序合并排序
      next.sort((a, b) {
        final da = DateTime.tryParse(a['created_at']?.toString() ?? '') ??
            DateTime(1970);
        final dbTime = DateTime.tryParse(b['created_at']?.toString() ?? '') ??
            DateTime(1970);
        return dbTime.compareTo(da);
      });

      String key(StudentAlert row) => "${row['_source']}:${row['id']}";
      final unique = {for (final r in next) key(r): r}.values.toList();
      final fresh = unique.where((r) => _seenRows.add(key(r)) &&
          r['is_read'] == false).toList();
      if (ready) {
        for (final row in fresh.reversed) {
          if (active) popup(row);
        }
      }
      if (!disposed && !_notifiersDisposed) {
        rows.value = unique;
        status.value = '';
      }
      ready = true;
    } catch (_) {
      if (!disposed && !_notifiersDisposed) {
        status.value = 'Cannot refresh. Check your connection.';
      }
    } finally {
      loading = false;
      if (again) {
        again = false;
        load();
      }
    }
  }

  String title(StudentAlert r) {
    final kind = r['kind']?.toString() ?? '';
    if (r['title'] != null && r['title'].toString().trim().isNotEmpty) {
      return r['title'].toString();
    }
    if (kind == 'report_resolved') return 'Report resolved';
    if (kind == 'refund_completed') return 'Refund completed';
    if (kind == 'refund_delayed') return 'Refund delayed';
    if (kind == 'refund_cancelled') return 'Reserved session cancelled';
    if (kind == 'reminder_30m') return 'Session in 30 minutes';
    return 'Booking confirmed';
  }

  String? detail(StudentAlert r) {
    if (r['message'] != null && r['message'].toString().trim().isNotEmpty) {
      return shortenReferences(r['message'].toString());
    }
    if (r['kind'] == 'report_resolved') {
      return 'Your report has been resolved by management. Open Reports to view the response.';
    }
    if (r['kind'] == 'refund_completed') {
      return 'Your money has been sent back.';
    }
    if (r['kind'] == 'refund_delayed') {
      return 'Contact KRP to get your money back. $krpContact';
    }
    if (r['kind'] == 'refund_cancelled') {
      return 'KRP cancelled your session. Your refund is on the way.';
    }
    return null;
  }

  /// The bottom popup: short enough to read at a glance. Full text is in the
  /// notification list.
  String popupText(StudentAlert r) => switch (r['kind']) {
    'refund_completed' => 'Refund completed. Tap View.',
    'refund_delayed' => 'Refund delayed. Please contact KRP.',
    'refund_cancelled' => 'KRP cancelled your session. Tap View.',
    'report_resolved' => 'Your report is resolved. Tap View.',
    'reminder_30m' => 'Your session starts in 30 minutes.',
    _ => title(r),
  };

  ({IconData icon, Color bgColor, Color iconColor}) _iconStyle(String kind) {
    switch (kind) {
      case 'report_resolved':
        return (
          icon: Icons.task_alt,
          bgColor: const Color(0xFF173F32),
          iconColor: const Color(0xFFD2F865),
        );
      case 'refund_completed':
        return (
          icon: Icons.payments_outlined,
          bgColor: const Color(0xFF173F32),
          iconColor: const Color(0xFFD2F865),
        );
      case 'refund_delayed':
        return (
          icon: Icons.schedule,
          bgColor: const Color(0xFFD97706),
          iconColor: Colors.white,
        );
      case 'refund_cancelled':
        return (
          icon: Icons.event_busy,
          bgColor: const Color(0xFFDC2626),
          iconColor: Colors.white,
        );
      case 'reminder_30m':
        return (
          icon: Icons.alarm,
          bgColor: const Color(0xFFD97706),
          iconColor: Colors.white,
        );
      default:
        return (
          icon: Icons.event_available,
          bgColor: const Color(0xFF173F32),
          iconColor: const Color(0xFFD2F865),
        );
    }
  }

  void popup(StudentAlert row) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(popupText(row)),
        action: SnackBarAction(
          label: 'View',
          onPressed: () {
            if (active) open(row);
          },
        ),
      ),
    );
  }

  Future<void> mark([StudentAlert? row]) async {
    final currentUid = db.auth.currentUser?.id ?? uid;
    debugPrint(
        '[StudentInbox] mark clicked: active=$active, disposed=$disposed, signingOut=$signingOut, currentUid=$currentUid, rowId=${row?['id']}, source=${row?['_source']}');
    if (currentUid == null) return;

    // 1. 立即更新界面（底色变白、字体变细、右边变成箭头 >）
    if (!disposed && !_notifiersDisposed) {
      rows.value = rows.value.map((r) {
        if (row == null || r['id'].toString() == row['id'].toString()) {
          return {...r, 'is_read': true};
        }
        return r;
      }).toList();
    }

    // 2. 同步写入 Supabase 数据库
    try {
      if (row == null) {
        final res1 = await db
            .from('admin19_alerts')
            .update({'is_read': true})
            .eq('recipient', currentUid)
            .inFilter('kind', studentAdmin19Kinds)
            .eq('is_read', false)
            .select();
        debugPrint('[StudentInbox] admin19_alerts updated: ${res1.length} rows');

        final res2 = await db
            .from('notifications')
            .update({'is_read': true})
            .eq('user_id', currentUid)
            .eq('is_read', false)
            .select();
        debugPrint('[StudentInbox] notifications updated: ${res2.length} rows');
      } else {
        final source = row['_source'] ?? 'notifications';
        if (source == 'notifications') {
          final res = await db
              .from('notifications')
              .update({'is_read': true})
              .eq('user_id', currentUid)
              .eq('id', row['id'])
              .select();
          debugPrint(
              '[StudentInbox] single notification updated: ${res.length} rows');
        } else {
          final res = await db
              .from('admin19_alerts')
              .update({'is_read': true})
              .eq('recipient', currentUid)
              .eq('id', row['id'])
              .select();
          debugPrint(
              '[StudentInbox] single admin19_alert updated: ${res.length} rows');
        }
      }
      await load();
    } catch (e) {
      debugPrint('[StudentInbox] mark ERROR: $e');
      if (!disposed && !_notifiersDisposed) {
        status.value = 'Could not save. Try again.';
      }
    }
  }

  void open(StudentAlert row) {
    if (disposed) return;
    unawaited(mark(row));
    widget.open(row['kind'] as String, row['source_id']?.toString() ?? '');
  }

  Future<void> sheet() async {
    if (disposed) return;
    // 复制一份当前列表给弹窗自己管理，不受底层 dispose 影响
    List<StudentAlert> localList = List<StudentAlert>.from(rows.value);

    final result = await showModalBottomSheet<
        ({String kind, String sourceId, StudentAlert row})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: 0.78,
          child: StatefulBuilder(
            builder: (ctx, setSheetState) {
              return Column(
                children: [
                  ListTile(
                    title: const Text(
                      'Notifications',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 21,
                      ),
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      if (!active) return;
                      try {
                        await StudentPushService.instance.registerForCurrentUser(requestPermission: true);
                        if (ctx.mounted && active) {
                          ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Push enabled')));
                        }
                      } catch (_) {
                        if (ctx.mounted && active) {
                          ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Push unavailable. Check your notification permissions.')));
                        }
                      }
                    },
                    icon: const Icon(Icons.notifications_active_outlined),
                    label: const Text('Enable push'),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: TextButton(
                        onPressed: localList.any((r) => r['is_read'] == false)
                            ? () async {
                                // 1. 立即把弹窗里所有项变成白色已读
                                setSheetState(() {
                                  localList = localList
                                      .map((r) => {...r, 'is_read': true})
                                      .toList();
                                });
                                // 2. 同步写入 Supabase
                                await mark();
                              }
                            : null,
                        child: const Text('Mark all as read'),
                      ),
                    ),
                  ),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: () async {
                        await load();
                        if (ctx.mounted) {
                          setSheetState(() {
                            localList = List<StudentAlert>.from(rows.value);
                          });
                        }
                      },
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount: localList.isEmpty ? 1 : localList.length,
                        itemBuilder: (_, i) {
                          if (localList.isEmpty) {
                            return const Center(
                              child: Padding(
                                padding: EdgeInsets.all(32),
                                child: Text('No notifications yet'),
                              ),
                            );
                          }
                          final r = localList[i];
                          final unread = r['is_read'] == false;
                          final kind = r['kind']?.toString() ?? 'booking';
                          final style = _iconStyle(kind);
                          final rawDate = r['created_at']?.toString();
                          final parsedDate = rawDate == null
                              ? null
                              : DateTime.tryParse(rawDate)?.toLocal();
                          final dateStr = parsedDate != null
                              ? parsedDate.toString().substring(0, 16)
                              : '';
                          final desc = detail(r);
                          final shortId = (r['source_id'] ?? '')
                              .toString()
                              .split('-')
                              .first;
                          return ListTile(
                            tileColor:
                                unread ? const Color(0xFFEFF8E2) : null,
                            leading: CircleAvatar(
                              backgroundColor: style.bgColor,
                              child: Icon(
                                style.icon,
                                color: style.iconColor,
                              ),
                            ),
                            title: Text(
                              title(r),
                              style: TextStyle(
                                fontWeight: unread
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                            subtitle: Text(
                              desc == null
                                  ? '$dateStr${shortId.isNotEmpty ? ' · $shortId' : ''}'
                                  : '$desc${dateStr.isNotEmpty ? '\n$dateStr' : ''}',
                            ),
                            trailing: unread
                                ? IconButton(
                                    tooltip: 'Mark as read',
                                    icon: const Icon(
                                        Icons.mark_email_read_outlined),
                                    onPressed: () async {
                                      // 1. 立即把点中的这一条变白、箭头变 >
                                      setSheetState(() {
                                        localList = localList.map((item) {
                                          if (item['id'].toString() ==
                                              r['id'].toString()) {
                                            return {...item, 'is_read': true};
                                          }
                                          return item;
                                        }).toList();
                                      });
                                      // 2. 同步写入 Supabase
                                      await mark(r);
                                    },
                                  )
                                : const Icon(Icons.chevron_right),
                            onTap: () {
                              final kind = r['kind']?.toString() ?? 'booking';
                              final sourceId = r['source_id']?.toString() ?? '';
                              debugPrint(
                                  '[StudentInbox] TAP -> kind=$kind sourceId=$sourceId');
                              Navigator.pop(
                                  ctx, (kind: kind, sourceId: sourceId, row: r));
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    if (result != null) {
      unawaited(mark(result.row));
      widget.open(result.kind, result.sourceId);
    }
  }

  void _disposeNotifiers() {
    if (_notifiersDisposed) return;
    _notifiersDisposed = true;
    rows.dispose();
    status.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<StudentAlert>>(
        valueListenable: rows,
        builder: (_, list, child) {
          final count = list.where((r) => r['is_read'] == false).length;
          return IconButton(
            tooltip: 'Notifications ($count unread)',
            onPressed: sheet,
            icon: Badge(
              isLabelVisible: count > 0,
              label: Text(count > 99 ? '99+' : '$count'),
              child: const Icon(Icons.notifications_none),
            ),
          );
        },
      );

  @override
  void dispose() {
    disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    for (final s in subs) {
      s.cancel();
    }
    if (alertChannel != null) db.removeChannel(alertChannel!);
    if (notifChannel != null) db.removeChannel(notifChannel!);
    // 等下一帧再安全释放，避免弹窗还开着时被提前 dispose 报错
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _disposeNotifiers();
    });
    super.dispose();
  }
}