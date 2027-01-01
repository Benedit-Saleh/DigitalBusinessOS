import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital/main.dart';

void main() {
  testWidgets('Le panier calcule le total et produit une vente',
      (tester) async {
    Map<String, dynamic>? result;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () async {
                        result = await showDialog<Map<String, dynamic>>(
                            context: context,
                            builder: (_) => const SaleDialog(products: [
                                  {'id': 1, 'name': 'Riz', 'sale_price': '4.00'}
                                ]));
                      },
                      child: const Text('Ouvrir')),
                ))));
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ajouter au panier'));
    await tester.pumpAndSettle();
    expect(find.text('Total estimé : 4.00'), findsOneWidget);
    await tester.tap(find.text('Valider la vente'));
    await tester.pumpAndSettle();
    expect(result?['lines'], [
      {'product': 1, 'quantity': 1, 'unit_price': '4.00'}
    ]);
  });

  testWidgets('Le formulaire impose les champs requis', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: EntryDialog(
      fields: [FieldSpec('name', 'Nom')],
    ))));
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Champ obligatoire'), findsOneWidget);
  });
}
