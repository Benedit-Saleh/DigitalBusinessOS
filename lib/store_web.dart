import 'dart:convert';
import 'dart:html' as html;

Future<Map<String, dynamic>> readStore() async {
  final value = html.window.localStorage['business_os'];
  return value == null
      ? {}
      : Map<String, dynamic>.from(jsonDecode(value) as Map);
}

Future<void> writeStore(Map<String, dynamic> data) async {
  html.window.localStorage['business_os'] = jsonEncode(data);
}
