# Coffre

Coffre-fort numérique pour iPhone (iOS 17 ou plus, SwiftUI, aucune dépendance) : photos, vidéos, fichiers et documents scannés, chiffrés, derrière une porte blindée animée.

## Mettre l'app sur l'iPhone (TestFlight)

1. Créer un dépôt GitHub `coffre-crix` et y mettre tout le contenu de ce dossier (y compris le dossier caché `.github`).
   En public, les minutes de build sont gratuites ; le code ne contient aucun secret.
2. Dans le dépôt : Settings > Secrets and variables > Actions, créer `ASC_KEY_ID`, `ASC_ISSUER_ID` et `ASC_KEY_P8_BASE64` (les mêmes valeurs que pour Coucou).
3. Sur developer.apple.com : Identifiers > + > App IDs > App, identifiant `com.crix.coffre`.
4. Sur appstoreconnect.apple.com : Apps > + > Nouvelle app iOS, avec cet identifiant. Le nom doit être unique sur l'App Store : si « Coffre » est pris, mettre par exemple « Coffre Crix » (le nom sous l'icône reste « Coffre »).
5. Onglet Actions > « Envoi sur TestFlight » > Run workflow. L'app arrive dans TestFlight environ 15 minutes plus tard.

Avec un Mac récent : `brew install xcodegen && xcodegen generate && open Coffre.xcodeproj`.

## Sécurité

| Quoi | Comment |
|---|---|
| Fichiers, noms, vignettes | AES-256-GCM, une clé par élément. Toute modification d'un fichier est détectée. |
| Code à 6 chiffres | PBKDF2 (300 000 tours), mélangé à un secret aléatoire gardé dans le trousseau de cet iPhone. |
| Trop d'essais | Après 3 erreurs : 30 s d'attente, puis 1 min, 5 min, 15 min, 1 h. Changer l'heure ou redémarrer n'y change rien. |
| Face ID | iOS ne libère la clé que pour les visages enregistrés à l'activation. Un visage ajouté ensuite l'annule. |
| App quittée | Verrouillage immédiat (réglable) et contenu caché dans le sélecteur d'apps. |
| Copies en clair | Seulement pendant un ajout, un aperçu ou un export, puis effacées. |
| Internet | Aucun code réseau : `ci/controle-reseau.sh` fait échouer le build s'il en apparaît. |

## À savoir absolument

- **Un code oublié ne se retrouve pas**, par personne. Seul recours : si Face ID est actif, entrer avec, puis Réglages > Changer le code (Face ID remplace alors l'ancien code).
- **Supprimer l'app détruit les fichiers.** La sauvegarde iCloud de l'iPhone ne les contient pas. Faire régulièrement Réglages > Sauvegarder le coffre et ranger le fichier `.coffre` sur le NAS.
- Une sauvegarde demande, pendant sa création, autant d'espace libre que la taille du coffre.
- Une Live Photo est enregistrée comme photo fixe : garder l'original si l'animation compte.
- Les fichiers ajoutés depuis l'app Fichiers restent aussi à leur emplacement d'origine ; pour les photos, l'app propose de supprimer les originaux.

## Organisation

- `Coffre/Core` : chiffrement, code, stockage, sauvegarde (testable hors iPhone).
- `Coffre/Scene` : la porte. Déroulé et durées dans `DoorScene.Opening`, dessin et couleurs dans `DoorRenderer`.
- `Coffre/App`, `Coffre/Services`, `Coffre/Views` : logique de l'app, accès à iOS, écrans.
- `CoffreTests` : tests, lancés avant chaque envoi.

## Dépannage

- **« Secrets … manquants »** : étape 2.
- **Le contrôle « Clé API et app chez Apple » est rouge** : son message dit quoi corriger (secret, clé ou app à créer, étape 4).
- **Face ID n'apparaît plus** : un visage a été ajouté ou modifié. Entrer le code, puis le réactiver dans les Réglages.
- **L'ajout s'est arrêté** : l'app a été quittée pendant le chiffrement. Les fichiers déjà passés sont bien dans le coffre ; relancer pour les autres.
