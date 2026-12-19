import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../firebase_options.dart';
import '../../platform/foreground_push.dart';

typedef Alert = Map<String,dynamic>;

// Keep a session baseline even if a reconnect briefly returns a partial list.
class InboxChanges {
  final _seen = <Object>{};
  bool _initialized = false;

  List<Alert> accept(Iterable<Alert> snapshot) {
    final fresh = <Alert>[];
    for (final row in snapshot) {
      final id = row['id'];
      if (id != null && _seen.add(id) && _initialized && row['is_read'] == false) {
        fresh.add(row);
      }
    }
    _initialized = true;
    return fresh;
  }
}

class AdminInbox extends StatefulWidget {
  final void Function(String,String) open;
  final bool preview;
  final bool student;
  const AdminInbox({super.key, required this.open, this.preview=false, this.student=false});
  @override
  AdminInboxState createState()=>AdminInboxState();
}

class AdminInboxState extends State<AdminInbox> with WidgetsBindingObserver {
  final rows=ValueNotifier<List<Alert>>([]);
  final status=ValueNotifier<String>('');
  final push=ValueNotifier<String>('Enable push');
  final subs=<StreamSubscription<dynamic>>[];
  SupabaseClient get db=>Supabase.instance.client;
  String? uid,token;
  Timer? timer;
  RealtimeChannel? channel;
  bool signingOut=false;
  final _changes = InboxChanges();
  bool ready=false,loading=false,again=false,disposed=false;
  StreamSubscription<String>? refresh;
  ModalBottomSheetRoute<void>? _sheetRoute;
  bool _notifiersDisposed=false;
  bool _enablingPush=false;
  // Firebase Web Push public key. Override for a different deployment.
  static const vapid = String.fromEnvironment(
    'KRP_VAPID',
    defaultValue: 'BPJIdl7j0vVBsn1uaDbtTa1xDSdOfrK4B4ZvoZoWBRD4RsLUHn7JvgMlKx1aDj706E6DQHMKaMvgXEXgt0vqrbc',
  );
  bool get active=>!disposed && !signingOut && (widget.preview || (uid!=null && db.auth.currentUser?.id==uid));

  @override
  void initState(){
    super.initState();
    if(widget.preview){
      simulate('booking');
      simulate('report');
      ready=true;
      return;
    }
    WidgetsBinding.instance.addObserver(this);
    try { uid=db.auth.currentUser?.id; } catch (_) { return; }
    if(uid==null) return;
    channel=db.channel('admin19-$uid').onPostgresChanges(
      event:PostgresChangeEvent.all,schema:'public',table:'admin19_alerts',
      filter:PostgresChangeFilter(type:PostgresChangeFilterType.eq,column:'recipient',value:uid!),
      callback:(_)=>load(),
    ).subscribe((state,error){
      if(state==RealtimeSubscribeStatus.subscribed) load();
    });
    timer=Timer.periodic(const Duration(seconds:45),(_)=>load());
    load();
    prepare();
  }

  Future<void> prepare() async {
    try{
      if(Firebase.apps.isEmpty){
        await Firebase.initializeApp(options:DefaultFirebaseOptions.currentPlatform);
      }
      if(!active)return;
      if(!kIsWeb && defaultTargetPlatform==TargetPlatform.iOS){
        await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(alert:true,badge:true,sound:true);
      }
      if(!active)return;
      subs.add(FirebaseMessaging.onMessage.listen(foreground));
      subs.add(FirebaseMessaging.onMessageOpenedApp.listen((m)=>handle(m)));
      final m=await FirebaseMessaging.instance.getInitialMessage();
      if(active && m!=null)handle(m);
      if(!active)return;
      final permission=await FirebaseMessaging.instance.getNotificationSettings();
      if(active && permission.authorizationStatus==AuthorizationStatus.authorized){
        await enablePush(ask:false);
      }
    } catch(_){if(active)push.value='Push unavailable';}
  }

  Future<void> foreground(RemoteMessage m) async {
    if (!active || !m.data.containsKey('admin19')) return;
    final id=m.data['admin19'];
    try {
      final row=await db.from('admin19_alerts').select().eq('recipient',uid!).eq('id',id).maybeSingle();
      if(active && row!=null && row['is_read']==false &&
          widget.student == (row['kind']=='refund_cancelled')) {
        showForegroundPush(id.toString(), 'KRP PLAY · ${title(row)}',
          detail(row) ?? 'Open your notification inbox for details.');
      }
    } catch (_) {}
    if(active) load();
  }

  Future<void> handle(RemoteMessage m)async{
    final id=m.data['admin19'];
    if(!active || id==null)return;
    try{
      final row=await db.from('admin19_alerts').select().eq('recipient',uid!).eq('id',id).maybeSingle();
      if(active && row!=null && (widget.student == (row['kind']=='refund_cancelled')))open(row);
    }catch(_){if(active)load();}
  }

  Future<void> saveToken(String t) async{
    if(!active)return;
    final old=token;
    await db.rpc('admin19_device',params:{'t':t,'enabled':true});
    if(!active)return;
    token=t;
    if(old!=null && old!=t)await db.rpc('admin19_device',params:{'t':old,'enabled':false});
  }

  Future<void> enablePush({bool ask=true}) async{
    if(!active || widget.preview || _enablingPush)return;
    if(kIsWeb && vapid.isEmpty){push.value='VAPID key missing';return;}
    _enablingPush=true;
    push.value='Enabling push…';
    var stage='permission';
    try{
      final f=FirebaseMessaging.instance;
      if(ask){
        final p=await f.requestPermission();
        if(!active)return;
        if(p.authorizationStatus!=AuthorizationStatus.authorized){push.value='Check permissions';return;}
      }
      stage='Firebase token';
      final t=await f.getToken(vapidKey:kIsWeb?vapid:null)
          .timeout(const Duration(seconds:25));
      if(!active)return;
      if(t==null)throw StateError('Token unavailable');
      stage='device registration';
      await saveToken(t);
      if(!active)return;
      await refresh?.cancel();
      if(!active)return;
      refresh=f.onTokenRefresh.listen((t)async{
        try{await saveToken(t);}catch(_){if(active)push.value='Retry push';}
      });
      push.value='Push enabled';
    }catch(e){
      final code=e is FirebaseException ? e.code : e.runtimeType.toString();
      debugPrint('[KRP push] $stage failed: $code');
      if(active)push.value='Retry push ($stage)';
    }finally{
      _enablingPush=false;
    }
  }

  Future<void> disablePush()async{
    signingOut=true;
    await refresh?.cancel();
    final t=token;
    token=null;
    if(t==null)return;
    try{await db.rpc('admin19_device',params:{'t':t,'enabled':false}).timeout(const Duration(seconds:3));}catch(_){}
    try{await FirebaseMessaging.instance.deleteToken().timeout(const Duration(seconds:3));}catch(_){}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed)load();
  }

  Future<void> load()async{
    if(!active || widget.preview)return;
    if(loading){again=true;return;}
    loading=true;
    try{
      final next=<Alert>[];
      for(int i=0;;i+=200){
        final page=await db.from('admin19_alerts').select().eq('recipient',uid!)
          .order('created_at',ascending:false).order('id').range(i,i+199);
        if(!active)return;
        next.addAll(page.where((r)=>widget.student == (r['kind']=='refund_cancelled')));
        if(page.length<200)break;
      }
      final unique={for(final r in next) r['id']:r}.values.toList();
      final fresh = _changes.accept(unique);
      for (final row in fresh.reversed) {
        popup(row);
      }
      rows.value=unique;
      status.value='';
      ready=true;
    }catch(_){if(active)status.value='Cannot refresh. Check your connection or inbox setup.';}
    finally{loading=false;if(again){again=false;load();}}
  }

  String title(Alert r)=>r['kind']=='refund_cancelled'?'Reserved session cancelled':r['kind']=='report'?'New student report':'Booking confirmed';
  String? detail(Alert r)=>r['kind']=='refund_cancelled'
      ? 'A reserved session was cancelled by management. Your refund request was created and will be processed as soon as possible. Check Booking Records for updates.'
      : null;
  void popup(Alert row){
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(detail(row) == null ? title(row) : '${title(row)} · ${detail(row)}'),
      action:SnackBarAction(label:'View',onPressed:(){if(active)open(row);})));
  }

  void simulate(String kind){
    if(!widget.preview)return;
    final now=DateTime.now();
    final row=<String,dynamic>{'id':now.microsecondsSinceEpoch.toString()+kind,'kind':kind,
      'source_id':'DEMO-01','created_at':now.toIso8601String(),'is_read':false};
    rows.value=[row,...rows.value];
    if(ready)popup(row);
  }

  Future<void> mark([Alert? row])async{
    if(!active)return;
    if(widget.preview){
      rows.value=[for(final r in rows.value) if(row==null||row['id']==r['id']) {...r,'is_read':true} else r];
      return;
    }
    try{
      final q=db.from('admin19_alerts').update({'is_read':true}).eq('recipient',uid!).eq('is_read',false);
      if(row==null){await q;}else{await q.eq('id',row['id']);}
      await load();
    }catch(_){if(active)status.value='Could not save. Try again.';}
  }

  void open(Alert row){
    if(!active)return;
    mark(row);
    widget.open(row['kind'] as String,row['source_id'] as String);
  }

  void sheet(){
    if(!active || _sheetRoute!=null)return;
    final navigator=Navigator.of(context);
    // Keep the route identity and the same Listenable for the entire overlay.
    final animation=Listenable.merge([rows,status,push]);
    final route=ModalBottomSheetRoute<void>(
      isScrollControlled:true,useSafeArea:true,showDragHandle:true,
      capturedThemes:InheritedTheme.capture(from:context,to:navigator.context),
      barrierLabel:MaterialLocalizations.of(context).modalBarrierDismissLabel,
      builder:(ctx)=>SafeArea(child:FractionallySizedBox(heightFactor:.78,
      child:AnimatedBuilder(animation:animation,builder:(_,child){
        if(disposed || !active)return const SizedBox.shrink();
        final list=rows.value;
        return Column(children:[
          ListTile(title:Text(widget.preview?'Preview · Notifications':'Notifications',
            style:const TextStyle(fontWeight:FontWeight.bold,fontSize:21)),
            trailing:IconButton(icon:const Icon(Icons.close),onPressed:()=>Navigator.pop(ctx))),
          Wrap(children:[
            if(!widget.preview)TextButton.icon(onPressed:()=>enablePush(),icon:const Icon(Icons.notifications_active_outlined),label:Text(push.value)),
            TextButton(onPressed:list.any((r)=>r['is_read']==false)?()=>mark():null,child:const Text('Mark all as read')),
          ]),
          if(status.value.isNotEmpty)TextButton(onPressed:load,child:Text('${status.value} Retry')),
          Expanded(child:RefreshIndicator(onRefresh:load,child:ListView.builder(
            physics:const AlwaysScrollableScrollPhysics(),itemCount:list.isEmpty?1:list.length,
            itemBuilder:(_,i){
              if(list.isEmpty)return const Center(child:Padding(padding:EdgeInsets.all(32),child:Text('No notifications yet')));
              final r=list[i];
              final unread=r['is_read']==false;
              final report=r['kind']=='report';
              final date=DateTime.parse(r['created_at'] as String).toLocal();
              return ListTile(tileColor:unread?const Color(0xffeff8e2):null,
                leading:CircleAvatar(backgroundColor:const Color(0xff173f32),
                  child:Icon(r['kind']=='refund_cancelled'?Icons.payments_outlined:report?Icons.flag_outlined:Icons.event_available,color:const Color(0xffd2f865))),
                title:Text(title(r),style:TextStyle(fontWeight:unread?FontWeight.w700:FontWeight.w400)),
                subtitle:Text(detail(r) == null
                    ? '${date.toString().substring(0,16)} · ${r["source_id"].toString().split("-").first}'
                    : '${detail(r)}\n${date.toString().substring(0,16)}'),
                trailing:unread?IconButton(tooltip:'Mark as read',icon:const Icon(Icons.mark_email_read_outlined),
                  onPressed:()=>mark(r)):const Icon(Icons.chevron_right),
                onTap:(){Navigator.pop(ctx);open(r);});
            }))),
        ]);
      }))));
    _sheetRoute=route;
    // The pop result completes before the reverse animation. Wait for the
    // overlay to be removed before disposing anything it listens to.
    route.completed.then((_){
      if(identical(_sheetRoute,route))_sheetRoute=null;
      if(disposed)_disposeNotifiers();
    });
    navigator.push(route);
  }

  void _disposeNotifiers(){
    if(_notifiersDisposed)return;
    _notifiersDisposed=true;
    rows.dispose();status.dispose();push.dispose();
  }

  @override
  Widget build(BuildContext context)=>ValueListenableBuilder<List<Alert>>(valueListenable:rows,builder:(_,list,child){
    final count=list.where((r)=>r['is_read']==false).length;
    return IconButton(tooltip:'Notifications ($count unread)',onPressed:sheet,
      icon:Badge(isLabelVisible:count>0,label:Text(count>99?'99+':'$count'),child:const Icon(Icons.notifications_none)));
  });

  @override
  void dispose(){
    disposed=true;
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    for(final s in subs){s.cancel();}
    refresh?.cancel();
    if(channel!=null)db.removeChannel(channel!);
    final route=_sheetRoute;
    if(route==null){
      _disposeNotifiers();
    }else{
      // Never pop another screen. Retire only our own modal after this frame.
      // Notifiers remain alive until route.completed (including exit animation).
      WidgetsBinding.instance.addPostFrameCallback((_){
        final navigator=route.navigator;
        if(navigator!=null && navigator.mounted && route.isActive){
          navigator.removeRoute(route);
        }
      });
    }
    super.dispose();
  }
}
