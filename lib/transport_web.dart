import 'dart:convert';
import 'dart:html' as html;
import 'transport_types.dart';
export 'transport_types.dart';

String get defaultEndpoint => Uri.base.origin;

Future<dynamic> request(String base, String path,
    [Map<String, dynamic>? data]) async {
  final xhr = html.HttpRequest();
  xhr.open(data == null ? 'GET' : 'POST', '$base/api/$path/');
  xhr.timeout = 15000;
  if (data != null) xhr.setRequestHeader('Content-Type', 'application/json');
  final done = xhr.onLoadEnd.first;
  xhr.send(data == null ? null : jsonEncode(data));
  await done;
  if (xhr.status == null || xhr.status == 0) throw ApiUnavailable();
  final body = jsonDecode(xhr.responseText ?? 'null');
  if (xhr.status! >= 400) throw Exception(body['error'] ?? 'Erreur API');
  return body;
}

Future<String> saveInvoice(String base, int id,
    {bool subscription = false}) async {
  final route = subscription ? 'subscription-invoices/$id/pdf' : 'invoices/$id';
  final filename = subscription ? 'abonnement-$id.pdf' : 'facture-$id.pdf';
  final anchor = html.AnchorElement(href: '$base/api/$route/')
    ..download = filename
    ..style.display = 'none';
  html.document.body!.append(anchor);
  anchor.click();
  anchor.remove();
  return 'Téléchargement de la facture demandé';
}
