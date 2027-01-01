# DIGITAL BUSINESS OS

Application Flutter de gestion commerciale avec API Django et validations Django REST Framework. Le projet contient les sources des six plateformes, les migrations et les fichiers de développement Docker.

## Démarrage local

Prérequis Python 3.10 ou supérieur et Flutter.

Depuis la racine du projet, dans PowerShell

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r backend\requirements.txt
.\.venv\Scripts\python.exe backend\manage.py migrate
.\.venv\Scripts\python.exe backend\manage.py runserver 127.0.0.1:8000
```

Sous macOS et Linux, utiliser `.venv/bin/python`.

Pour l’interface Web locale, construire avec `flutter build web` puis ouvrir `http://127.0.0.1:8000/`. Les fichiers compilés ne sont pas inclus.

Pour une application native, exécuter `flutter pub get` puis `flutter run -d windows`, ou sélectionner une autre cible disponible sur la machine. Le bouton de réglage permet de modifier l’adresse du service pendant la session. Android Emulator utilise `http://10.0.2.2:8000`. Un appareil physique nécessite une adresse accessible depuis cet appareil.

## Fonctions

- Produits modifiables, variantes, codes-barres, URL d’image et seuils.
- Stocks par établissement, mouvements, transferts et lots avec expiration. La vente consomme d’abord les lots utilisables dont l’expiration est la plus proche. Les lots expirés ne sont pas vendus.
- Achats fournisseurs, réception en stock, paiements et soldes fournisseurs.
- Caisse, panier, remises, taxes, paiements déclarés simples ou mixtes, ventes à crédit et encaissements. Ouverture et clôture de caisse avec montant attendu et montant compté.
- Remboursements intégraux, remise en stock des lots et factures PDF téléchargeables.
- Contacts modifiables, dépenses, tableaux de bord, rapports CSV copiables.
- Tarifs, essais, abonnements mensuels ou annuels, renouvellement manuel, factures SaaS PDF et paiements déclarés.
- Notifications de stock, expiration, échéance et demandes de paiement. Administration métier DIGITAL MINDS et demandes Mobile Money à configurer.
- Cache local et file persistante. Les opérations sont reprises pendant l’utilisation de l’application, après reconnexion ou synchronisation manuelle. Les refus restent visibles et peuvent être corrigés dans la file.

## Architecture et limites

Les répertoires `lib/` et `backend/operations/` contiennent l’interface et les opérations métier. SQLite est utilisé par défaut côté serveur. Les variables `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_HOST` et `POSTGRES_PORT` permettent de sélectionner PostgreSQL. `BUSINESS_CURRENCY` vaut CDF par défaut.

Le cache client est stocké en JSON sur les plateformes natives et dans le stockage du navigateur sur le Web. Les données hors ligne peuvent être anciennes. Les références créées hors ligne ne sont pas disponibles dans les sélecteurs avant synchronisation. La synchronisation périodique fonctionne lorsque l’application est active.

Les demandes M-Pesa, Orange Money et Airtel Money restent « À configurer ». Aucun paiement externe n’est initié ni confirmé. La valorisation des ventes utilise le prix d’achat de référence du produit.

Cette version reste un outil local. L’authentification, les permissions et l’isolation des entreprises ne sont pas présentes. Le serveur ne doit pas être exposé sur Internet. Les fonctions d’administration affichent les données de l’espace local.

## Vérifications

```powershell
.\.venv\Scripts\python.exe backend\manage.py test operations
flutter analyze
flutter test
flutter build web
```

## Conteneurs de développement

Définir `POSTGRES_PASSWORD` dans l’environnement du terminal puis exécuter `docker compose up --build`. Le fichier Compose démarre PostgreSQL et l’API locale sur le port 8000. Docker et PostgreSQL restent à vérifier sur une machine disposant de ces outils.

Consulter `RAPPORT.md` pour les résultats et les éléments encore nécessaires.
