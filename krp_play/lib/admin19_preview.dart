import 'package:flutter/material.dart';
import 'screens/admin/admin_inbox.dart';

void main(){
  final key=GlobalKey<AdminInboxState>();
  runApp(MaterialApp(debugShowCheckedModeBanner:false,theme:ThemeData(colorSchemeSeed:const Color(0xff173f32)),
    home:Builder(builder:(ctx)=>Scaffold(
      appBar:AppBar(title:const Text('KRP PLAY · Offline preview'),actions:[
        AdminInbox(key:key,preview:true,open:(kind,id)=>showDialog<void>(context:ctx,builder:(d)=>AlertDialog(
          title:Text('Preview · $kind'),content:Text('Example record $id'),
          actions:[TextButton(onPressed:()=>Navigator.pop(d),child:const Text('Close'))]))),
      ]),
      body:Center(child:Wrap(spacing:12,runSpacing:12,children:[
        FilledButton(onPressed:()=>key.currentState?.simulate('report'),child:const Text('New report')),
        FilledButton(onPressed:()=>key.currentState?.simulate('booking'),child:const Text('Confirmed booking')),
      ])),
    ))));
}
