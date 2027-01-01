import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'transport_types.dart';
export 'transport_types.dart';

String get defaultEndpoint =>
    Platform.isAndroid ? 'http://10.0.2.2:8000' : 'http://127.0.0.1:8000';

Future<dynamic> request(String base, String path,
    [Map<String, dynamic>? data]) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final uri = Uri.parse('$base/api/$path/');
    final req =
        data == null ? await client.getUrl(uri) : await client.postUrl(uri);
    if (data != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(data));
    }
    final response = await req.close().timeout(const Duration(seconds: 15));
    final body = jsonDecode(await utf8.decoder.bind(response).join());
    if (response.statusCode >= 400)
      throw Exception(body['error'] ?? 'Erreur API');
    return body;
  } on SocketException {
    throw ApiUnavailable();
  } on TimeoutException {
    throw ApiUnavailable();
  } finally {
    client.close();
  }
}

Future<String> saveInvoice(String base, int id,
    {bool subscription = false}) async {
  final route = subscription ? 'subscription-invoices/$id/pdf' : 'invoices/$id';
  final filename = subscription ? 'abonnement-$id.pdf' : 'facture-$id.pdf';
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse('$base/api/$route/'));
    final response = await request.close();
    if (response.statusCode != 200) throw Exception('Facture indisponible');
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}${Platform.pathSeparator}$filename');
    await response.pipe(file.openWrite());
    return file.path;
  } finally {
    client.close();
  }
}
