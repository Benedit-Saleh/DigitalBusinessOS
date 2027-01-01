# Rapport de réalisation

## Dernière livraison

- Facturation des abonnements, essais, renouvellements manuels, paiements déclarés et PDF SaaS.
- Notifications consultables et marquables comme lues.
- 19 tests Django réussis et 2 tests Flutter réussis selon la sortie du lanceur.
- Analyse Dart sans erreur de compilation. Les sources de cette livraison restent à compiler sur les plateformes cibles. L’archive exclut les anciens fichiers compilés.

## Réalisations supplémentaires

- Factures PDF paginées avec lignes, taxes, remise et total.
- Ouverture et clôture des caisses, rapprochement du montant compté avec les espèces enregistrées.
- Produits modifiables, variantes et URL d’image.
- Achats fournisseurs, paiements, soldes, lots et dates d’expiration.
- Allocation des lots à la vente, conservation des lots lors des transferts et remboursements.
- Administration métier DIGITAL MINDS avec statistiques des abonnements et accès aux tarifs.
- Reprise périodique de la file pendant l’utilisation, affichage et correction manuelle des opérations refusées.

## Vérifications exécutées

- 17 tests Django réussis lors de la livraison précédente sur SQLite, dont les factures PDF, clôtures, lots, transferts, achats et paiements fournisseurs.
- 2 tests de widgets Flutter réussis selon le lanceur. Le processus Flutter retourne ensuite un code non nul à l’arrêt dans cet environnement.
- Analyse Dart sans erreur de compilation, avec des avis de dépréciation du SDK.
- La compilation Web de la livraison précédente a produit « Built build/web ». La dernière livraison n’a pas été compilée en Web.

## Plateformes natives

- Windows a été tenté. La stratégie de contrôle des applications a bloqué l’exécutable Flutter `gen_snapshot`. La compilation n’a pas abouti.
- Android a été tenté. Le SDK Android est absent dans l’environnement.
- iOS et macOS nécessitent un hôte macOS. Linux nécessite un hôte Linux. Les commandes ne sont pas disponibles sur cet hôte Windows.
- Docker et PostgreSQL n’ont pas été exécutés.

## Limites

L’authentification et l’isolation multi-entreprises sont absentes. L’administration disponible est une interface métier locale. Les paiements Mobile Money restent des demandes à configurer, faute d’intégration et d’accès officiels. Aucune confirmation externe n’est simulée.

Le client utilise un stockage JSON. Drift et SQLite côté client, Riverpod, GoRouter, Dio, Redis et Celery ne sont pas intégrés. La synchronisation en arrière-plan du système et les conflits complexes entre plusieurs appareils restent à traiter. Les factures PDF produites doivent être validées selon les exigences locales applicables avant usage commercial.
