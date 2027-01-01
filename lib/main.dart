import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'store.dart' as store;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'transport.dart' as api;

void main() => runApp(const BusinessApp());

class BusinessApp extends StatefulWidget {
  const BusinessApp({super.key});
  @override
  State<BusinessApp> createState() => _BusinessAppState();
}

class _BusinessAppState extends State<BusinessApp> {
  bool dark = false;
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Digital Business OS',
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff176b62)),
          useMaterial3: true,
          scaffoldBackgroundColor: const Color(0xfff4f6f8),
        ),
        darkTheme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xff61c6b4),
            brightness: Brightness.dark,
          ),
          useMaterial3: true,
        ),
        home: Workspace(
          dark: dark,
          toggleTheme: () => setState(() => dark = !dark),
        ),
      );
}

class Section {
  final String title, path;
  final IconData icon;
  const Section(this.title, this.path, this.icon);
}

const sections = [
  Section('Vue générale', 'dashboard', Icons.space_dashboard_outlined),
  Section('Produits', 'products', Icons.inventory_2_outlined),
  Section('Stocks', 'stock', Icons.warehouse_outlined),
  Section('Ventes', 'sales', Icons.point_of_sale_outlined),
  Section('Contacts', 'contacts', Icons.people_outline),
  Section('Dépenses', 'expenses', Icons.account_balance_wallet_outlined),
  Section('Tarifs SaaS', 'plans', Icons.layers_outlined),
  Section('Rapports', 'reports', Icons.bar_chart_outlined),
  Section('Transferts', 'transfers', Icons.swap_horiz),
  Section('Remboursements', 'refunds', Icons.undo),
  Section('Encaissements', 'settlements', Icons.payments_outlined),
  Section('Abonnements', 'subscriptions', Icons.event_repeat),
  Section('Demandes Mobile Money', 'payment-requests', Icons.phone_android),
  Section('Caisses', 'cash-sessions', Icons.storefront_outlined),
  Section('Achats fournisseurs', 'purchases', Icons.shopping_bag_outlined),
  Section(
      'Paiements fournisseurs', 'supplier-payments', Icons.payments_outlined),
  Section('Lots et expirations', 'lots', Icons.event_note_outlined),
  Section('Administration DIGITAL MINDS', 'platform', Icons.business_outlined),
  Section('Facturation SaaS', 'billing', Icons.receipt_long_outlined),
  Section('Notifications', 'notifications', Icons.notifications_outlined),
];

String amount(dynamic value) => '${value ?? '0.00'}';
String csvCell(dynamic v) => '"${(v ?? '').toString().replaceAll('"', '""')}"';

class Workspace extends StatefulWidget {
  final bool dark;
  final VoidCallback toggleTheme;
  const Workspace({super.key, required this.dark, required this.toggleTheme});
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> with WidgetsBindingObserver {
  Timer? retryTimer;
  bool sending = false;
  int selected = 0;
  String endpoint = api.defaultEndpoint;
  bool loading = false;
  String? error;
  dynamic result;
  List<dynamic> products = [];
  String query = '';
  Map<String, dynamic> local = {};
  bool offline = false;
  bool syncing = false;
  bool ready = false;
  List<dynamic> get queue => local['queue'] as List<dynamic>? ?? [];
  Map<String, dynamic> get cache =>
      local.putIfAbsent('cache', () => <String, dynamic>{})
          as Map<String, dynamic>;
  String get cachePrefix => endpoint;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    retryTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted &&
          !sending &&
          !syncing &&
          !queue.any((q) => q['base'] == endpoint && q['error'] != null) &&
          queue.any((q) => q['base'] == endpoint)) synchronize();
    });
    bootstrap();
  }

  @override
  void dispose() {
    retryTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && ready && !sending) load();
  }

  Future<void> bootstrap() async {
    try {
      local = await store.readStore();
    } catch (_) {
      local = {};
    }
    if (!mounted) return;
    ready = true;
    await load();
    if (!offline) await warmCache();
  }

  Future<dynamic> readResource(String path) async {
    final base = endpoint;
    try {
      final data = await api.request(base, path);
      cache['$base/$path'] = data;
      return data;
    } on api.ApiUnavailable {
      final data = cache['$base/$path'];
      if (data == null) rethrow;
      return data;
    }
  }

  Future<void> warmCache() async {
    for (final path in [
      'products',
      'stock',
      'sales',
      'contacts',
      'expenses',
      'plans',
      'transfers',
      'refunds',
      'settlements',
      'subscriptions',
      'payment-requests',
      'cash-sessions',
      'purchases',
      'supplier-payments',
      'lots'
    ]) {
      try {
        await readResource(path);
      } catch (_) {}
    }
    try {
      await persist();
    } catch (_) {}
  }

  Future<void> writes = Future.value();
  Future<void> persist() {
    final snapshot =
        Map<String, dynamic>.from(jsonDecode(jsonEncode(local)) as Map);
    final next = writes.then((_) => store.writeStore(snapshot));
    writes = next.catchError((Object _) {});
    return next;
  }

  Future<void> load({bool resume = true}) async {
    setState(() {
      loading = true;
      error = null;
      result = null;
    });
    final index = selected;
    try {
      final path = index == 7 ? 'dashboard' : sections[index].path;
      final base = endpoint;
      final data = await api.request(base, path);
      if (!mounted || index != selected || base != endpoint) return;
      cache['$base/$path'] = data;
      try {
        await persist();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        result = data;
        loading = false;
        offline = false;
      });
      if (resume &&
          !syncing &&
          !queue.any((q) => q['base'] == base && q['error'] != null) &&
          queue.any((q) => q['base'] == base)) {
        await synchronize();
      }
    } on api.ApiUnavailable catch (_) {
      if (!mounted || index != selected) return;
      final path = index == 7 ? 'dashboard' : sections[index].path;
      final cached = cache['$endpoint/$path'];
      setState(() {
        offline = true;
        loading = false;
        result = cached;
        error = cached == null
            ? 'Service inaccessible et aucune donnée locale pour cette page.'
            : null;
      });
    } catch (e) {
      if (!mounted || index != selected) return;
      setState(() {
        error = e.toString();
        loading = false;
      });
    }
  }

  Future<void> synchronize() async {
    if (syncing || !ready) return;
    setState(() => syncing = true);
    try {
      for (final item in List<dynamic>.from(queue)) {
        if (item['base'] != endpoint) continue;
        try {
          await api.request(item['base'], item['path'],
              Map<String, dynamic>.from(item['payload']));
          queue.remove(item);
          await persist();
        } on api.ApiUnavailable {
          break;
        } catch (e) {
          item['error'] = e.toString();
          await persist();
          message('Synchronisation suspendue : $e');
          break;
        }
      }
    } finally {
      if (mounted) {
        setState(() => syncing = false);
        await load(resume: false);
      }
    }
  }

  Future<void> editQueued(dynamic item) async {
    final controller = TextEditingController(
        text: const JsonEncoder.withIndent('  ').convert(item['payload']));
    String? error;
    final changed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
              builder: (ctx, refresh) => AlertDialog(
                title: const Text('Corriger l’opération refusée'),
                content: SizedBox(
                    width: 500,
                    child: TextField(
                        controller: controller,
                        maxLines: 14,
                        decoration: InputDecoration(
                            labelText: 'Données de l’opération',
                            errorText: error))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Annuler')),
                  FilledButton(
                      onPressed: () {
                        try {
                          final payload = jsonDecode(controller.text);
                          if (payload is! Map<String, dynamic>)
                            throw const FormatException();
                          payload['operation_id'] =
                              item['payload']['operation_id'];
                          item['payload'] = payload;
                          item.remove('error');
                          Navigator.pop(ctx, true);
                        } catch (_) {
                          refresh(() => error = 'Objet JSON invalide');
                        }
                      },
                      child: const Text('Enregistrer')),
                ],
              ),
            ));
    controller.dispose();
    if (changed == true) {
      await persist();
      if (mounted) setState(() {});
    }
  }

  Future<void> showQueue() async {
    await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
              builder: (ctx, refresh) => AlertDialog(
                title: const Text('Opérations en attente'),
                content: SizedBox(
                    width: 440,
                    child: SingleChildScrollView(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                      if (queue.isEmpty)
                        const Text('Aucune opération en attente.'),
                      for (final item in queue)
                        ListTile(
                            title: Text(item['path'].toString()),
                            subtitle: SelectableText(
                                "${item['base']}\n${JsonEncoder.withIndent('  ').convert(item['payload'])}\n${item['error'] ?? ''}"),
                            leading: item['error'] != null
                                ? IconButton(
                                    tooltip: 'Corriger',
                                    icon: const Icon(Icons.edit_outlined),
                                    onPressed: () async {
                                      await editQueued(item);
                                      if (ctx.mounted) refresh(() {});
                                    },
                                  )
                                : null,
                            trailing: IconButton(
                                tooltip: 'Retirer de la file',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () async {
                                  final confirmed = await showDialog<bool>(
                                      context: ctx,
                                      builder: (dialog) => AlertDialog(
                                            title: const Text(
                                                'Retirer cette opération ?'),
                                            content: const Text(
                                                'Elle peut déjà avoir été reçue par le service. Vérifiez son historique avant de la retirer.'),
                                            actions: [
                                              TextButton(
                                                  onPressed: () =>
                                                      Navigator.pop(
                                                          dialog, false),
                                                  child: const Text('Annuler')),
                                              FilledButton(
                                                  onPressed: () =>
                                                      Navigator.pop(
                                                          dialog, true),
                                                  child: const Text('Retirer'))
                                            ],
                                          ));
                                  if (confirmed == true && ctx.mounted) {
                                    queue.remove(item);
                                    await persist();
                                    if (ctx.mounted) refresh(() {});
                                    if (mounted) setState(() {});
                                  }
                                })),
                    ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Fermer')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Synchroniser')),
                ],
              ),
            ));
    if (mounted) await synchronize();
  }

  Future<void> sendOperation(String path, Map<String, dynamic> payload) async {
    final id =
        '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';
    final item = {
      'base': endpoint,
      'path': path,
      'payload': {...payload, 'operation_id': id}
    };
    local['queue'] = [...queue, item];
    await persist();
    sending = true;
    try {
      await api.request(
          endpoint, path, Map<String, dynamic>.from(item['payload'] as Map));
      queue.remove(item);
      await persist();
      if (!mounted) return;
      message('Opération enregistrée');
      await load(resume: false);
    } on api.ApiUnavailable {
      if (mounted) {
        setState(() => offline = true);
        message(
            'Opération conservée localement, en attente de synchronisation');
      }
    } catch (e) {
      queue.remove(item);
      await persist();
      rethrow;
    } finally {
      sending = false;
    }
  }

  void select(int index) {
    if (selected == index) return;
    setState(() {
      selected = index;
      query = '';
    });
    load();
  }

  Future<void> configure() async {
    final c = TextEditingController(text: endpoint);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Adresse du service'),
        content: TextField(
          controller: c,
          decoration: const InputDecoration(labelText: 'URL de base'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              ctx,
              c.text.trim().replaceAll(RegExp(r'/+$'), ''),
            ),
            child: const Text('Appliquer'),
          ),
        ],
      ),
    );
    c.dispose();
    if (value == null || !mounted) return;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      message('Adresse invalide');
      return;
    }
    endpoint = value;
    load();
  }

  void message(String text) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> add() async {
    final index = selected;
    if (index == 3) {
      try {
        products = await readResource('products') as List<dynamic>;
      } catch (e) {
        message(e.toString());
        return;
      }
      if (!mounted) return;
      List<dynamic> contacts;
      try {
        contacts = await readResource('contacts') as List<dynamic>;
      } catch (e) {
        message(e.toString());
        return;
      }
      if (!mounted) return;
      final payload = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => SaleDialog(products: products, contacts: contacts),
      );
      if (payload != null) await submit(index, payload);
      return;
    }
    if (index == 2 || index == 8 || index == 14) {
      try {
        products = await readResource('products') as List<dynamic>;
      } catch (e) {
        message(e.toString());
        return;
      }
      if (!mounted) return;
      if (products.isEmpty) {
        message('Créez d’abord un produit.');
        return;
      }
    }
    final fields = <int, List<FieldSpec>>{
      13: const [
        FieldSpec('location', 'Établissement', initial: 'Principal'),
        FieldSpec('opening', 'Fond de caisse', number: true, initial: '0'),
      ],
      14: [
        FieldSpec('reference', 'Référence achat',
            initial: 'A-${DateTime.now().microsecondsSinceEpoch}'),
        const FieldSpec('location', 'Établissement', initial: 'Principal'),
        const FieldSpec('quantity', 'Quantité', number: true),
        const FieldSpec('unit_cost', 'Coût unitaire', number: true),
        const FieldSpec('lot', 'Code du lot', optional: true),
        const FieldSpec('expires', 'Expiration AAAA-MM-JJ', optional: true),
      ],
      1: const [
        FieldSpec('name', 'Nom'),
        FieldSpec('sku', 'Référence'),
        FieldSpec('category', 'Catégorie', optional: true),
        FieldSpec('purchase_price', "Prix d’achat", number: true),
        FieldSpec('sale_price', 'Prix de vente', number: true),
        FieldSpec('minimum', 'Seuil minimum', number: true, initial: '0'),
        FieldSpec('unit', 'Unité', initial: 'pièce'),
        FieldSpec('barcode', 'Code-barres', optional: true),
        FieldSpec('image_url', 'URL de l’image', optional: true),
        FieldSpec('variant_of_id', 'ID du produit principal',
            number: true, optional: true),
      ],
      2: const [
        FieldSpec('location', 'Établissement', initial: 'Principal'),
        FieldSpec('delta', 'Variation (+ ou −)', number: true),
        FieldSpec('reason', 'Motif', initial: 'Ajustement'),
      ],
      8: const [
        FieldSpec('location', 'Origine', initial: 'Principal'),
        FieldSpec('destination', 'Destination'),
        FieldSpec('quantity', 'Quantité', number: true),
      ],
      11: const [
        FieldSpec('company_name', 'Entreprise'),
        FieldSpec('starts', 'Début (AAAA-MM-JJ)'),
        FieldSpec('ends', 'Fin (AAAA-MM-JJ)'),
        FieldSpec('cycle', 'Périodicité', choices: ['monthly', 'annual']),
        FieldSpec('mode', 'Type', choices: ['Payant', 'Essai']),
      ],
      4: const [
        FieldSpec('name', 'Nom'),
        FieldSpec('kind', 'Type', choices: ['client', 'supplier']),
        FieldSpec('phone', 'Téléphone', optional: true),
        FieldSpec('email', 'E-mail', optional: true),
      ],
      5: const [
        FieldSpec('label', 'Libellé'),
        FieldSpec('amount', 'Montant', number: true),
      ],
      6: const [
        FieldSpec('name', 'Nom du forfait'),
        FieldSpec('monthly_price', 'Prix mensuel', number: true),
        FieldSpec('annual_price', 'Prix annuel', number: true),
        FieldSpec('location_limit', 'Limite établissements', number: true),
      ],
    };
    if (!fields.containsKey(index)) return;
    List<dynamic> plans = [];
    if (index == 11) {
      try {
        plans = await readResource('plans') as List<dynamic>;
      } catch (e) {
        message(e.toString());
        return;
      }
      if (!mounted) return;
      if (plans.isEmpty) {
        message('Créez d’abord un tarif SaaS.');
        return;
      }
    }
    List<dynamic> suppliers = [];
    if (index == 14) {
      try {
        suppliers = (await readResource('contacts') as List<dynamic>)
            .where((c) => c['kind'] == 'supplier')
            .toList();
      } catch (e) {
        message(e.toString());
        return;
      }
      if (!mounted) return;
      if (suppliers.isEmpty) {
        message('Créez d’abord un fournisseur dans Contacts.');
        return;
      }
    }
    final payload = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => EntryDialog(
        fields: fields[index]!,
        suppliers: suppliers,
        products: index == 2 || index == 8 || index == 14
            ? products
            : index == 11
                ? plans
                : const [],
        productKey: index == 11 ? 'plan' : 'product',
      ),
    );
    if (payload != null) await submit(index, payload);
  }

  Future<void> submit(int index, Map<String, dynamic> payload) async {
    await submitPath(sections[index].path, payload);
  }

  Future<void> copyReport() async {
    try {
      final sales = await readResource('sales') as List<dynamic>;
      final rows = [
        ['Référence', 'Établissement', 'Total', 'Coût', 'Date'],
        for (final s in sales)
          [s['reference'], s['location'], s['total'], s['cost'], s['date']],
      ];
      await Clipboard.setData(
        ClipboardData(
          text: rows.map((r) => r.map(csvCell).join(',')).join('\n'),
        ),
      );
      message('Rapport CSV copié dans le presse-papiers');
    } catch (e) {
      message(e.toString());
    }
  }

  Widget navItem(int i, {bool compact = false}) => ListTile(
        selected: selected == i,
        selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: Icon(sections[i].icon),
        title: Text(sections[i].title),
        onTap: () {
          if (compact) Navigator.of(context).pop();
          select(i);
        },
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          return Scaffold(
            appBar: AppBar(
              leading: wide
                  ? null
                  : Builder(
                      builder: (ctx) => IconButton(
                        icon: const Icon(Icons.menu),
                        onPressed: () => Scaffold.of(ctx).openDrawer(),
                      ),
                    ),
              title: Text(sections[selected].title),
              actions: [
                IconButton(
                  tooltip: 'Thème',
                  onPressed: widget.toggleTheme,
                  icon: Icon(
                    widget.dark
                        ? Icons.light_mode_outlined
                        : Icons.dark_mode_outlined,
                  ),
                ),
                IconButton(
                  tooltip: 'Adresse du service',
                  onPressed: configure,
                  icon: const Icon(Icons.tune),
                ),
                IconButton(
                  tooltip: 'Synchroniser les opérations en attente',
                  onPressed: syncing ? null : showQueue,
                  icon: Badge(
                      isLabelVisible: queue.isNotEmpty,
                      label: Text('${queue.length}'),
                      child: const Icon(Icons.sync)),
                ),
                IconButton(
                  tooltip: 'Actualiser',
                  onPressed: load,
                  icon: const Icon(Icons.refresh),
                ),
                const SizedBox(width: 8),
              ],
            ),
            drawer: wide
                ? null
                : Drawer(
                    child: SafeArea(
                      child: ListView(
                        children: [
                          const ListTile(
                            title: Text('DIGITAL BUSINESS OS'),
                            subtitle: Text('Espace de gestion'),
                          ),
                          for (var i = 0; i < sections.length; i++)
                            navItem(i, compact: true),
                        ],
                      ),
                    ),
                  ),
            body: Row(
              children: [
                if (wide)
                  SizedBox(
                    width: 252,
                    child: Column(
                      children: [
                        const Padding(
                          padding: EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.dashboard_customize, size: 36),
                              SizedBox(height: 8),
                              Text(
                                'DIGITAL BUSINESS',
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text('OS  /  Espace de gestion'),
                            ],
                          ),
                        ),
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            children: [
                              for (var i = 0; i < sections.length; i++)
                                navItem(i),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                if (wide) const VerticalDivider(width: 1),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1250),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: content(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );

  Widget content() {
    if (offline && result != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Card(
            child: Padding(
                padding: EdgeInsets.all(12),
                child:
                    Text('Hors ligne · données de la dernière consultation'))),
        const SizedBox(height: 12),
        mainContent(),
      ]);
    }
    return mainContent();
  }

  Widget mainContent() {
    if (loading)
      return const Padding(
        padding: EdgeInsets.all(48),
        child: Center(child: CircularProgressIndicator()),
      );
    if (error != null)
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Icon(Icons.cloud_off_outlined, size: 40),
              const Text('Service indisponible'),
              const SizedBox(height: 8),
              SelectableText(error!),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: configure,
                    child: const Text('Configurer'),
                  ),
                  FilledButton(onPressed: load, child: const Text('Réessayer')),
                ],
              ),
            ],
          ),
        ),
      );
    if (selected == 17) {
      final d = result as Map<String, dynamic>? ?? {};
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Administration DIGITAL MINDS',
            style: Theme.of(context).textTheme.headlineMedium),
        for (final entry in {
          'Entreprises': d['companies'],
          'Abonnements actifs': d['active'],
          'Expirés': d['expired'],
          'Annulés': d['cancelled'],
          'Demandes à configurer': d['pending_payments']
        }.entries)
          Card(
              child: ListTile(
                  title: Text(entry.key),
                  trailing: Text('${entry.value ?? 0}'))),
        const SizedBox(height: 12),
        Wrap(spacing: 12, children: [
          FilledButton(
              onPressed: () => select(6),
              child: const Text('Gérer les tarifs')),
          OutlinedButton(
              onPressed: () => select(11),
              child: const Text('Gérer les abonnements')),
          OutlinedButton(
              onPressed: () => select(12),
              child: const Text('Demandes de paiement')),
        ]),
      ]);
    }
    if (selected == 0 || selected == 7) {
      final d = result as Map<String, dynamic>? ?? {};
      final metrics = [
        ('Chiffre d’affaires', amount(d['revenue']), Icons.trending_up),
        ('Ventes', '${d['sales'] ?? 0}', Icons.receipt_long_outlined),
        (
          'Dépenses',
          amount(d['expenses']),
          Icons.account_balance_wallet_outlined,
        ),
        ('Bénéfice estimé', amount(d['estimated_profit']), Icons.insights),
        ('Créances', amount(d['receivables']), Icons.pending_actions),
        ('Dettes fournisseurs', amount(d['payables']), Icons.account_balance),
        ('Valeur du stock', amount(d['inventory_value']), Icons.inventory),
        ('Produits', '${d['products'] ?? 0}', Icons.inventory_2_outlined),
        ('Stock bas', '${d['low_stock'] ?? 0}', Icons.warning_amber_outlined),
      ];
      final popular = d['popular'] as List<dynamic>? ?? [];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            selected == 0 ? 'Pilotage de l’activité' : 'Rapport commercial',
            style: Theme.of(context)
                .textTheme
                .headlineMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text('Opérations enregistrées · Devise : ${d['currency'] ?? '—'}'),
          if ((d['expiring_lots'] ?? 0) > 0 || (d['expired_lots'] ?? 0) > 0)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                    "Lots expirés ${d['expired_lots']} · À échéance sous 30 jours ${d['expiring_lots']}")),
          if ((d['expiring'] ?? 0) > 0)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                    "${d['expiring']} abonnement(s) arrivent à échéance sous 7 jours.")),
          const SizedBox(height: 24),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final m in metrics)
                SizedBox(
                  width: 218,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            m.$3,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(height: 12),
                          Text(m.$1),
                          const SizedBox(height: 4),
                          Text(
                            m.$2,
                            style: const TextStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            'Produits les plus vendus',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (popular.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Aucune vente enregistrée.'),
            ),
          for (final p in popular)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${p['product__name']}  ·  ${p['quantity']}'),
                  const SizedBox(height: 5),
                  LinearProgressIndicator(
                    value: (p['quantity'] as num) /
                        (popular.first['quantity'] as num),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 20),
          Text('Ventes par établissement',
              style: Theme.of(context).textTheme.titleLarge),
          if ((d['locations'] as List<dynamic>? ?? []).isEmpty)
            const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Aucune vente enregistrée.')),
          for (final l in (d['locations'] as List<dynamic>? ?? []))
            ListTile(
                title: Text(l['location__name'].toString()),
                trailing: Text(l['total'].toString())),
          if (selected == 7) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: copyReport,
              icon: const Icon(Icons.copy),
              label: const Text('Copier le CSV des ventes'),
            ),
          ],
        ],
      );
    }
    final rows = result as List<dynamic>? ?? [];
    final filtered = rows
        .where((r) => jsonEncode(r).toLowerCase().contains(query.toLowerCase()))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 12,
          children: [
            Text(
              sections[selected].title,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            if (selected != 9 &&
                selected != 10 &&
                selected != 12 &&
                selected != 15 &&
                selected != 16 &&
                selected != 17 &&
                selected != 18 &&
                selected != 19)
              FilledButton.icon(
                onPressed: add,
                icon: const Icon(Icons.add),
                label: Text(selected == 3 ? 'Nouvelle vente' : 'Ajouter'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            labelText: 'Rechercher',
            border: OutlineInputBorder(),
          ),
          onChanged: (v) => setState(() => query = v),
        ),
        const SizedBox(height: 16),
        if (filtered.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Aucun enregistrement.'),
          ),
        for (final r in filtered)
          Card(
            child: ListTile(
              leading: CircleAvatar(
                child: Icon(sections[selected].icon, size: 20),
              ),
              title: Text(rowTitle(r)),
              subtitle: Text(rowDetail(r)),
              isThreeLine: true,
              onTap: selected == 3
                  ? () => saleDetails(r)
                  : selected == 1
                      ? () => editProduct(r)
                      : selected == 4
                          ? () => editContact(r)
                          : selected == 11
                              ? () => subscriptionDetails(r)
                              : selected == 13
                                  ? () => closeCash(r)
                                  : selected == 14
                                      ? () => paySupplier(r)
                                      : selected == 18
                                          ? () => billingDetails(r)
                                          : selected == 19
                                              ? () => readNotification(r)
                                              : null,
            ),
          ),
      ],
    );
  }

  Future<void> editContact(dynamic c) async {
    final payload = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => EntryDialog(fields: [
              FieldSpec('name', 'Nom', initial: c['name'].toString()),
              FieldSpec('kind', 'Type', choices: [
                c['kind'].toString(),
                c['kind'] == 'client' ? 'supplier' : 'client'
              ]),
              FieldSpec('phone', 'Téléphone',
                  optional: true, initial: c['phone'].toString()),
              FieldSpec('email', 'E-mail',
                  optional: true, initial: c['email'].toString()),
            ]));
    if (payload == null) return;
    payload['id'] = c['id'];
    await submitPath('contacts', payload);
  }

  Future<void> editProduct(dynamic p) async {
    final payload = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => EntryDialog(fields: [
              for (final f in [
                const FieldSpec('name', 'Nom'),
                const FieldSpec('sku', 'Référence'),
                const FieldSpec('category', 'Catégorie', optional: true),
                const FieldSpec('purchase_price', 'Prix d’achat', number: true),
                const FieldSpec('sale_price', 'Prix de vente', number: true),
                const FieldSpec('minimum', 'Seuil', number: true),
                const FieldSpec('unit', 'Unité'),
                const FieldSpec('barcode', 'Code-barres', optional: true),
                const FieldSpec('image_url', 'URL de l’image', optional: true),
                const FieldSpec('variant_of_id', 'ID produit principal',
                    number: true, optional: true)
              ])
                FieldSpec(f.keyName, f.label,
                    number: f.number,
                    optional: f.optional,
                    initial: (f.keyName == 'variant_of_id'
                                ? p['variant_of']
                                : p[f.keyName])
                            ?.toString() ??
                        ''),
            ]));
    if (payload == null) return;
    payload['id'] = p['id'];
    if (payload['variant_of_id'] == '') payload['variant_of_id'] = null;
    await submitPath('products', payload);
  }

  Future<void> closeCash(dynamic session) async {
    if (session['closed_at'] != null) {
      message('Caisse déjà clôturée');
      return;
    }
    final payload = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => EntryDialog(fields: [
              FieldSpec(
                  'counted', 'Montant compté (attendu ${session['expected']})',
                  number: true),
            ]));
    if (payload == null) return;
    payload['close'] = session['id'];
    await submitPath('cash-sessions', payload);
  }

  Future<void> paySupplier(dynamic purchase) async {
    final payload = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => const EntryDialog(fields: [
              FieldSpec('amount', 'Montant', number: true),
              FieldSpec('method', 'Mode déclaré', initial: 'Espèces'),
            ]));
    if (payload == null) return;
    payload['purchase'] = purchase['id'];
    await submitPath('supplier-payments', payload);
  }

  Future<void> saleDetails(dynamic sale) async {
    final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text('Reçu ${sale['reference']}'),
              content: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('${sale['location']} · ${sale['date']}'),
                    for (final line in sale['lines'] as List<dynamic>)
                      Text(
                          '${line['product']} × ${line['quantity']} · ${line['unit_price']}'),
                    const SizedBox(height: 12),
                    Text(
                        'Remise ${sale['discount_amount']} · Taxe ${sale['tax_amount']}'),
                    Text('Total ${sale['total']} · ${sale['payment_method']}'),
                    if (sale['refunded'] == true) const Text('Remboursée'),
                    if (sale['payment_method'] == 'À crédit')
                      Text('Déjà encaissé : ${sale['paid']}'),
                  ])),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, 'pdf'),
                    child: const Text('Facture PDF')),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, 'copy'),
                    child: const Text('Copier le reçu')),
                if (sale['refunded'] != true) ...[
                  if (sale['payment_method'] == 'À crédit')
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, 'settle'),
                        child: const Text('Encaisser')),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, 'mobile'),
                    child: const Text('Préparer Mobile Money'),
                  ),
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, 'refund'),
                      child: const Text('Rembourser')),
                ],
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Fermer')),
              ],
            ));
    if (!mounted || action == null) return;
    if (action == 'pdf') {
      try {
        message(await api.saveInvoice(endpoint, sale['id'] as int));
      } catch (e) {
        message(e.toString());
      }
      return;
    }
    if (action == 'copy') {
      final lines = (sale['lines'] as List<dynamic>).map(
          (l) => '${l['product']} × ${l['quantity']} à ${l['unit_price']}');
      await Clipboard.setData(ClipboardData(
          text:
              'Reçu ${sale['reference']}\n${lines.join('\n')}\nTotal : ${sale['total']}'));
      message('Reçu copié');
      return;
    }
    if (action == 'mobile') {
      final payload = await showDialog<Map<String, dynamic>>(
          context: context,
          builder: (_) => const EntryDialog(fields: [
                FieldSpec('provider', 'Prestataire',
                    choices: ['M-Pesa', 'Orange Money', 'Airtel Money']),
                FieldSpec('amount', 'Montant à demander', number: true),
              ]));
      if (payload != null) {
        payload['sale'] = sale['id'];
        await submitPath('payment-requests', payload);
      }
      return;
    }
    final fields = action == 'refund'
        ? const [FieldSpec('reason', 'Motif du remboursement')]
        : const [
            FieldSpec('amount', 'Montant', number: true),
            FieldSpec('method', 'Mode déclaré')
          ];
    final payload = await showDialog<Map<String, dynamic>>(
        context: context, builder: (_) => EntryDialog(fields: fields));
    if (payload == null) return;
    payload['sale'] = sale['id'];
    await submitPath(action == 'refund' ? 'refunds' : 'settlements', payload);
  }

  Future<void> subscriptionDetails(dynamic subscription) async {
    final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text(subscription['company_name'].toString()),
              content: Text(
                  "${subscription['plan']} · ${subscription['status']} · ${subscription['ends']}"),
              actions: [
                if (subscription['status'] != 'Annulé') ...[
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, 'renew'),
                      child: const Text('Renouveler')),
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, 'cancel'),
                      child: const Text('Annuler l’abonnement')),
                ],
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Fermer')),
              ],
            ));
    if (action == 'cancel')
      await submitPath('subscriptions', {'cancel': subscription['id']});
    if (action == 'renew')
      await submitPath('renew',
          {'subscription': subscription['id'], 'cycle': subscription['cycle']});
  }

  Future<void> billingDetails(dynamic invoice) async {
    final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text('Facture ${invoice['reference']}'),
              content: Text(
                  "${invoice['company']} · ${invoice['plan']}\nTotal ${invoice['amount']} · Payé ${invoice['paid']}"),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, 'pdf'),
                    child: const Text('PDF')),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, 'pay'),
                    child: const Text('Enregistrer un paiement')),
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Fermer')),
              ],
            ));
    if (!mounted) return;
    if (action == 'pdf') {
      try {
        message(await api.saveInvoice(endpoint, invoice['id'] as int,
            subscription: true));
      } catch (e) {
        message(e.toString());
      }
    }
    if (action == 'pay') {
      final payload = await showDialog<Map<String, dynamic>>(
          context: context,
          builder: (_) => const EntryDialog(fields: [
                FieldSpec('amount', 'Montant déclaré', number: true),
                FieldSpec('method', 'Mode déclaré', initial: 'Espèces'),
              ]));
      if (payload != null) {
        payload['invoice'] = invoice['id'];
        await submitPath('billing', payload);
      }
    }
  }

  Future<void> readNotification(dynamic notification) async {
    if (notification['read'] == true) {
      message('Notification déjà lue');
      return;
    }
    await submitPath('notifications', {'read': notification['key']});
  }

  Future<void> submitPath(String path, Map<String, dynamic> payload) async {
    try {
      await sendOperation(path, payload);
    } catch (e) {
      message(e.toString());
    }
  }

  String rowTitle(dynamic r) => switch (selected) {
        18 => "${r['reference']} · ${r['company']}",
        19 => "${r['read'] == true ? 'Lu' : 'Nouveau'} · ${r['title']}",
        13 => "${r['location']} · Caisse ${r['id']}",
        14 => "${r['reference']} · ${r['supplier']}",
        15 => "${r['reference']} · ${r['amount']}",
        16 => "${r['product']} · ${r['code']}",
        8 => "${r['product']} · ${r['reason']}",
        9 => "${r['reference']} · ${r['amount']}",
        10 => "${r['reference']} · ${r['amount']}",
        12 => "${r['provider']} · ${r['reference']}",
        11 => "${r['company_name']} · ${r['plan']}",
        1 => '${r['name']}  ·  ${r['sku']}',
        2 => '${r['product']}  ·  ${r['reason']}',
        3 => '${r['reference']}',
        4 =>
          '${r['name']}  ·  ${r['kind'] == 'supplier' ? 'Fournisseur' : 'Client'}',
        5 => '${r['label']}',
        6 => '${r['name']}',
        _ => '',
      };
  String rowDetail(dynamic r) => switch (selected) {
        18 =>
          "${r['plan']} · ${r['start']} → ${r['end']} · Total ${r['amount']} · Payé ${r['paid']}",
        19 => r['detail'].toString(),
        13 =>
          "Ouverture ${r['opening']} · Attendu ${r['expected']} · ${r['closed_at'] ?? 'Ouverte'}",
        14 =>
          "${r['product']} × ${r['quantity']} · Total ${r['total']} · Payé ${r['paid']}",
        15 => "${r['method']} · ${r['date']}",
        16 =>
          "${r['location']} · Quantité ${r['quantity']} · Expiration ${r['expires'] ?? '—'}",
        8 => "${r['location']} · ${r['delta']} · ${r['date']}",
        9 => "${r['reason']} · ${r['date']}",
        10 => "${r['method']} · ${r['date']}",
        11 => "${r['starts']} → ${r['ends']} · ${r['status']}",
        12 => "${r['amount']} · ${r['status']}",
        1 =>
          'Prix ${r['sale_price']}  ·  Stock ${r['quantity']}  ·  ${r['category']}',
        2 => '${r['location']}  ·  Variation ${r['delta']}  ·  ${r['date']}',
        3 => '${r['total']}  ·  ${r['location']}  ·  ${r['date']}',
        4 => '${r['phone']}  ·  ${r['email']}',
        5 => '${r['amount']}  ·  ${r['date']}',
        6 =>
          'Mensuel ${r['monthly_price']}  ·  Annuel ${r['annual_price']}  ·  ${r['location_limit']} établissements',
        _ => '',
      };
}

class FieldSpec {
  final String keyName, label;
  final bool number, optional;
  final String initial;
  final List<String>? choices;
  const FieldSpec(
    this.keyName,
    this.label, {
    this.number = false,
    this.optional = false,
    this.initial = '',
    this.choices,
  });
}

class EntryDialog extends StatefulWidget {
  final List<FieldSpec> fields;
  final List<dynamic> products;
  final String productKey;
  final List<dynamic> suppliers;
  const EntryDialog({
    super.key,
    required this.fields,
    this.products = const [],
    this.productKey = 'product',
    this.suppliers = const [],
  });
  @override
  State<EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<EntryDialog> {
  final form = GlobalKey<FormState>();
  final values = <String, String>{};
  int? product;
  int? supplier;
  @override
  void initState() {
    super.initState();
    for (final f in widget.fields) {
      values[f.keyName] = f.choices?.first ?? f.initial;
    }
    if (widget.products.isNotEmpty)
      product = widget.products.first['id'] as int;
    if (widget.suppliers.isNotEmpty)
      supplier = widget.suppliers.first['id'] as int;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Nouvel enregistrement'),
        content: SizedBox(
          width: 420,
          child: Form(
            key: form,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  if (widget.suppliers.isNotEmpty)
                    DropdownButtonFormField<int>(
                      value: supplier,
                      decoration:
                          const InputDecoration(labelText: 'Fournisseur'),
                      items: [
                        for (final c in widget.suppliers)
                          DropdownMenuItem(
                              value: c['id'] as int,
                              child: Text(c['name'].toString()))
                      ],
                      onChanged: (v) => supplier = v,
                    ),
                  if (widget.products.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: DropdownButtonFormField<int>(
                        value: product,
                        decoration: const InputDecoration(labelText: 'Produit'),
                        items: [
                          for (final p in widget.products)
                            DropdownMenuItem(
                              value: p['id'] as int,
                              child: Text(p['name'].toString()),
                            ),
                        ],
                        onChanged: (v) => setState(() => product = v),
                      ),
                    ),
                  for (final f in widget.fields)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: f.choices != null
                          ? DropdownButtonFormField<String>(
                              value: values[f.keyName],
                              decoration: InputDecoration(labelText: f.label),
                              items: [
                                for (final c in f.choices!)
                                  DropdownMenuItem(
                                    value: c,
                                    child: Text(
                                      c == 'monthly'
                                          ? 'Mensuel'
                                          : c == 'annual'
                                              ? 'Annuel'
                                              : c == 'client'
                                                  ? 'Client'
                                                  : c == 'supplier'
                                                      ? 'Fournisseur'
                                                      : c,
                                    ),
                                  ),
                              ],
                              onChanged: (v) => values[f.keyName] = v ?? '',
                            )
                          : TextFormField(
                              initialValue: f.initial,
                              decoration: InputDecoration(
                                labelText: f.label,
                                border: const OutlineInputBorder(),
                              ),
                              keyboardType: f.number
                                  ? const TextInputType.numberWithOptions(
                                      decimal: true,
                                      signed: true,
                                    )
                                  : TextInputType.text,
                              validator: (v) {
                                final s = (v ?? '').trim();
                                if (s.isEmpty && !f.optional)
                                  return 'Champ obligatoire';
                                if (f.number &&
                                    s.isNotEmpty &&
                                    num.tryParse(s.replaceAll(',', '.')) ==
                                        null) return 'Nombre invalide';
                                return null;
                              },
                              onChanged: (v) => values[f.keyName] = v
                                  .trim()
                                  .replaceAll(f.number ? ',' : '\u0000', '.'),
                            ),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              final payload = <String, dynamic>{...values};
              if (product != null) payload[widget.productKey] = product;
              if (supplier != null) payload['supplier'] = supplier;
              if (payload['variant_of_id'] == '')
                payload.remove('variant_of_id');
              Navigator.pop(context, payload);
            },
            child: const Text('Enregistrer'),
          ),
        ],
      );
}

class SaleDialog extends StatefulWidget {
  final List<dynamic> products;
  final List<dynamic> contacts;
  const SaleDialog(
      {super.key, required this.products, this.contacts = const []});
  @override
  State<SaleDialog> createState() => _SaleDialogState();
}

class _SaleDialogState extends State<SaleDialog> {
  final location = TextEditingController(text: 'Principal');
  final quantity = TextEditingController(text: '1');
  final cart = <int, int>{};
  int? selectedProduct;
  int? contact;
  String discount = '0', tax = '0', cash = '';
  String method = 'Espèces';
  String? error;
  late final String reference = 'V-${DateTime.now().microsecondsSinceEpoch}';
  @override
  void initState() {
    super.initState();
    if (widget.products.isNotEmpty)
      selectedProduct = widget.products.first['id'] as int;
  }

  @override
  void dispose() {
    location.dispose();
    quantity.dispose();
    super.dispose();
  }

  dynamic product(int id) => widget.products.firstWhere((p) => p['id'] == id);
  double get subtotal => cart.entries.fold(
        0,
        (sum, e) =>
            sum +
            (double.tryParse(product(e.key)['sale_price'].toString()) ?? 0) *
                e.value,
      );
  double rate(String v) {
    final n = double.tryParse(v.replaceAll(',', '.'));
    return n != null && n.isFinite ? n : -1;
  }

  double cents(double v) => (v * 100).round() / 100;
  double get total {
    final d = cents(subtotal * rate(discount) / 100);
    return subtotal - d + cents((subtotal - d) * rate(tax) / 100);
  }

  void addLine() {
    final q = int.tryParse(quantity.text);
    if (selectedProduct == null || q == null || q < 1) {
      setState(() => error = 'Sélectionnez un produit et une quantité valide.');
      return;
    }
    setState(() {
      cart.update(selectedProduct!, (v) => v + q, ifAbsent: () => q);
      error = null;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Nouvelle vente'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: location,
                  decoration: const InputDecoration(labelText: 'Établissement'),
                ),
                if (widget.products.isEmpty)
                  const Text('Aucun produit disponible.')
                else
                  DropdownButtonFormField<int>(
                    value: selectedProduct,
                    decoration: const InputDecoration(labelText: 'Produit'),
                    items: [
                      for (final p in widget.products)
                        DropdownMenuItem(
                          value: p['id'] as int,
                          child: Text('${p['name']} · ${p['sale_price']}'),
                        ),
                    ],
                    onChanged: (v) => setState(() => selectedProduct = v),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: quantity,
                        keyboardType: TextInputType.number,
                        decoration:
                            const InputDecoration(labelText: 'Quantité'),
                      ),
                    ),
                    IconButton(
                      onPressed: addLine,
                      tooltip: 'Ajouter au panier',
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
                for (final e in cart.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(product(e.key)['name'].toString()),
                    subtitle: Text('Quantité ${e.value}'),
                    trailing: IconButton(
                      onPressed: () => setState(() => cart.remove(e.key)),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                Row(children: [
                  Expanded(
                      child: TextFormField(
                          initialValue: '0',
                          keyboardType: TextInputType.number,
                          decoration:
                              const InputDecoration(labelText: 'Remise %'),
                          onChanged: (v) => setState(() => discount = v))),
                  const SizedBox(width: 12),
                  Expanded(
                      child: TextFormField(
                          initialValue: '0',
                          keyboardType: TextInputType.number,
                          decoration:
                              const InputDecoration(labelText: 'Taxe %'),
                          onChanged: (v) => setState(() => tax = v))),
                ]),
                if (method == 'Mixte')
                  TextField(
                      key: const ValueKey('cash'),
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'Part en espèces'),
                      onChanged: (v) => setState(() => cash = v)),
                if (method == 'À crédit')
                  DropdownButtonFormField<int>(
                    value: contact,
                    decoration: const InputDecoration(labelText: 'Client'),
                    items: [
                      for (final c in widget.contacts
                          .where((c) => c['kind'] == 'client'))
                        DropdownMenuItem(
                            value: c['id'] as int,
                            child: Text(c['name'].toString())),
                    ],
                    onChanged: (v) => setState(() => contact = v),
                  ),
                DropdownButtonFormField<String>(
                  value: method,
                  decoration: const InputDecoration(labelText: 'Mode déclaré'),
                  items: [
                    for (final m in [
                      'Espèces',
                      'Carte',
                      'Mobile Money déclaré',
                      'À crédit',
                      'Mixte',
                    ])
                      DropdownMenuItem(value: m, child: Text(m)),
                  ],
                  onChanged: (v) => setState(() => method = v!),
                ),
                const SizedBox(height: 12),
                Text(
                  'Total estimé : ${total.toStringAsFixed(2)}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (error != null)
                  Text(
                    error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              if (cart.isEmpty ||
                  location.text.trim().isEmpty ||
                  (method == 'À crédit' && contact == null)) {
                setState(() => error =
                    'Ajoutez une ligne, un établissement et un client si nécessaire.');
                return;
              }
              if (rate(discount) < 0 ||
                  rate(discount) > 100 ||
                  rate(tax) < 0 ||
                  rate(tax) > 100 ||
                  (method == 'Mixte' &&
                      (rate(cash) <= 0 || rate(cash) >= total))) {
                setState(() =>
                    error = 'Vérifiez les taux et la répartition du paiement.');
                return;
              }
              Navigator.pop(context, {
                'discount_rate': discount.replaceAll(',', '.'),
                'tax_rate': tax.replaceAll(',', '.'),
                if (method == 'Mixte')
                  'payment_parts': [
                    {
                      'method': 'Espèces',
                      'amount': rate(cash).toStringAsFixed(2)
                    },
                    {
                      'method': 'Carte',
                      'amount': (total - rate(cash)).toStringAsFixed(2)
                    },
                  ],
                'reference': reference,
                'location': location.text.trim(),
                'payment_method': method,
                if (method == 'À crédit') 'contact': contact,
                'lines': [
                  for (final e in cart.entries)
                    {
                      'product': e.key,
                      'quantity': e.value,
                      'unit_price': product(e.key)['sale_price']
                    },
                ],
              });
            },
            child: const Text('Valider la vente'),
          ),
        ],
      );
}
