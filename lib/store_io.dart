import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

Future<File> _file() async {
  final directory = await getApplicationSupportDirectory();
  await directory.create(recursive: true);
  return File('${directory.path}${Platform.pathSeparator}business_os.json');
}

Future<Map<String, dynamic>> readStore() async {
  final file = await _file();
  if (!await file.exists()) return {};
  return Map<String, dynamic>.from(
      jsonDecode(await file.readAsString()) as Map);
}

Future<void> writeStore(Map<String, dynamic> data) async {
  final file = await _file();
  final temporary = File('${file.path}.tmp');
  await temporary.writeAsString(jsonEncode(data), flush: true);
  await temporary.rename(file.path);
}
