# Publier Mes NAS sur Google Play en « test fermé »

> **Chemin le plus rapide : le TEST INTERNE.** *Tester et publier › Tests ›
> **Tests internes*** › *Testeurs* : créez la liste (Gmail perso de votre papa +
> le vôtre) › *Créer une version* › importez `app-release.aab` › *Publier*.
> La version est disponible pour les testeurs en **quelques minutes**, sans
> l'examen de plusieurs jours du test fermé. Copiez ensuite le **lien
> d'invitation** (onglet *Testeurs*) et suivez l'étape 7 ci-dessous.
> Faites quand même les étapes 2 à 5 quand vous aurez le temps : Google peut
> les réclamer avant la première publication.

L'appli ne sera **pas publique** : seules les adresses Gmail de la liste de
testeurs peuvent la trouver et l'installer.

## Fichiers prêts (dossier `store/` et `build/`)

| Élément | Fichier |
|---|---|
| Appli à envoyer | `build\app\outputs\bundle\release\app-release.aab` |
| Icône 512 × 512 | `store\icone-512.png` |
| Bannière 1024 × 500 | `store\banniere-1024x500.png` |
| Politique de confidentialité | `store\politique-confidentialite.md` |
| Clé de signature | `%USERPROFILE%\cles_android\` (**à sauvegarder !**) |

> ⚠️ **Sauvegardez le dossier `cles_android`** (clé USB, gestionnaire de mots de
> passe). Le mot de passe est dans `LISEZ-MOI.txt`. Sans cette clé, impossible de
> publier une mise à jour (récupération possible seulement via le support Google,
> procédure longue). Ne la mettez jamais sur GitHub.

---

## Étape 1 — Compte développeur (une seule fois)

1. <https://play.google.com/console> › connectez-vous avec un compte Google.
2. Type de compte : **Personnel** (*Yourself*).
3. Payez les **25 $** (une seule fois) et faites la **vérification d'identité**
   (pièce d'identité ; le titulaire doit être **majeur**).
4. Attendez la validation (de quelques heures à quelques jours).

## Étape 2 — Mettre la politique de confidentialité en ligne

Google exige une adresse web publique.

1. Ouvrez <https://docs.google.com> › nouveau document › collez le contenu de
   `store\politique-confidentialite.md` (remplacez `[votre adresse e-mail]`).
2. *Fichier › Partager › **Publier sur le Web*** › *Publier* › copiez le lien.

## Étape 3 — Créer l'appli

*Console › **Créer une application*** :
- Nom : **Mes NAS**
- Langue par défaut : **Français – fr-FR**
- Application ou jeu : **Application** — Gratuite ou payante : **Gratuite**
- Cochez les deux déclarations › *Créer*.

## Étape 4 — « Configurer votre application » (tableau de bord)

| Rubrique | Réponse |
|---|---|
| **Règles de confidentialité** | Collez le lien de l'étape 2 |
| **Accès à l'application** | *Toutes les fonctionnalités ou certaines sont limitées* › ajoutez une instruction : « L'application se connecte au NAS personnel de l'utilisateur (Synology/QNAP) via SMB. Aucun compte n'est fourni par le développeur : elle n'est utilisable qu'avec son propre NAS. Application destinée à un usage familial privé (test fermé). » (nom d'utilisateur / mot de passe : laissez « sans objet ») |
| **Annonces** | **Non**, pas de publicité |
| **Classification du contenu** | Catégorie *Tous les autres types d'applications* › répondez **Non** à toutes les questions (violence, sexe, jeux d'argent, échanges entre utilisateurs, etc.) |
| **Public cible** | **18 ans et plus** uniquement |
| **Sécurité des données** | *Votre appli collecte-t-elle ou partage-t-elle des données ?* **Non**. (Les identifiants restent sur le téléphone et les fichiers vont directement au NAS de l'utilisateur, jamais au développeur.) |
| **Applis gouvernementales** | Non |
| **Fonctionnalités financières** | Aucune |
| **Santé** | Aucune |
| **Actualités** | Non |

## Étape 5 — Fiche Play Store (*Croissance › Présence sur le Store › Fiche principale*)

- **Nom** : `Mes NAS`
- **Description courte** (80 car. max) :
  `Accédez à vos NAS Synology et QNAP partout, en direct et en toute sécurité.`
- **Description complète** :

```
Mes NAS vous donne accès à vos NAS Synology et QNAP depuis votre téléphone, chez vous comme à l'extérieur, sans serveur intermédiaire.

• Navigation dans les dossiers partagés, tri, recherche et favoris
• Aperçu des photos (HEIC compris) et des PDF
• Vidéos lues en streaming, sans téléchargement complet
• Téléchargement sur le téléphone avec progression
• Envoi de fichiers et de photos, y compris depuis le menu « Partager »
• Envoi sécurisé : nom temporaire, vérification de la taille, jamais d'écrasement sans confirmation
• Reprise automatique après une coupure réseau
• Verrouillage par empreinte ou code du téléphone
• Identifiants chiffrés sur le téléphone, jamais envoyés ailleurs
• Thèmes clair et sombre

Connexion directe en SMB 2/3. Pour un accès depuis l'extérieur, utilisez Tailscale (non fourni) sur le téléphone et le NAS : aucun port à ouvrir sur la box.

Aucune publicité, aucune collecte de données.
```

- **Icône** : `store\icone-512.png`
- **Image de présentation** : `store\banniere-1024x500.png`
- **Captures d'écran du téléphone** : **au moins 2** (exigé). Faites-les sur
  le téléphone où l'appli est installée (bouton marche + volume bas) : accueil,
  liste de fichiers, aperçu photo…
- Catégorie : **Outils** — E-mail de contact : le vôtre.

## Étape 6 — Créer le test fermé et envoyer l'appli

1. *Tester et publier › Tests › **Tests fermés*** › *Créer un canal* (ou utilisez
   le canal « Alpha » proposé).
2. **Pays** : ajoutez **France**.
3. **Testeurs** › *Créer une liste d'adresses e-mail* (ex. « Famille ») ›
   ajoutez le **Gmail perso de votre papa** et le vôtre › enregistrez et cochez
   la liste.
4. **Versions** › *Créer une version* :
   - Signature : acceptez **« Signature d'application Play »** (Google garde la clé
     finale ; votre clé sert de clé d'importation).
   - Importez `app-release.aab`.
   - Notes de version : `Première version.`
5. *Suivant › Enregistrer › **Envoyer pour examen*** (depuis *Vue d'ensemble de
   la publication*).
6. Attendez l'examen de Google : en général **1 à 3 jours** pour une première
   version (parfois jusqu'à 7).

## Étape 7 — Installer sur le téléphone de votre papa

1. Dans *Tests fermés › Testeurs*, copiez le **lien « Rejoindre sur Android »**.
2. Votre papa ouvre ce lien **côté perso** (navigateur perso, connecté à son Gmail
   perso, le même que dans la liste) › *Devenir testeur*.
3. Lien « Télécharger sur Google Play » › **Installer**, depuis le Play Store de
   l'onglet **Perso**.
4. Installez aussi **Tailscale** côté perso (même compte Tailscale que le NAS).

> Si l'APK de test a été installé sur un téléphone, **désinstallez-le d'abord** :
> la version Play est signée différemment, Android refuserait la mise à jour.

## Mises à jour plus tard

1. Dans `pubspec.yaml`, augmentez la version : `version: 1.0.1+2` (le nombre
   après `+` doit **toujours augmenter**).
2. `flutter build appbundle --release`
3. Console › Tests fermés › *Créer une version* › importez le nouveau `.aab`.
   Les testeurs reçoivent la mise à jour par le Play Store.

## Si Google refuse l'appli

- **« Impossible d'accéder à l'appli »** : précisez dans *Accès à l'application*
  qu'elle nécessite le NAS personnel de l'utilisateur et qu'il s'agit d'un test
  fermé familial. Au besoin, on peut ajouter un petit mode démonstration.
- Pour toute autre raison, copiez le message de refus : on corrigera ensemble.
