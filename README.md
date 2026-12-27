# Mes NAS

Application mobile personnelle (Android + iPhone) pour consulter et alimenter
vos NAS **QNAP** et **Synology**, directement en **SMB 2/3**, depuis chez vous
comme depuis l'extérieur grâce à **Tailscale**. Aucun serveur intermédiaire,
aucun port ouvert sur la box, aucun store.

---

## Sommaire

1. [Ce que fait l'appli](#1-ce-que-fait-lappli)
2. [Structure du projet](#2-structure-du-projet)
3. [Préparer les NAS](#3-préparer-les-nas)
4. [Configurer Tailscale](#4-configurer-tailscale)
5. [Installer les outils sur le PC Windows](#5-installer-les-outils-sur-le-pc-windows)
6. [Compiler et installer l'APK Android](#6-compiler-et-installer-lapk-android)
7. [Produire l'IPA iPhone avec GitHub Actions](#7-produire-lipa-iphone-avec-github-actions)
8. [Installer l'IPA avec Sideloadly (et le renouveler tous les 7 jours)](#8-installer-lipa-avec-sideloadly)
9. [Premier lancement](#9-premier-lancement)
10. [Limites techniques connues](#10-limites-techniques-connues)
11. [Dépannage](#11-dépannage)

---

## 1. Ce que fait l'appli

| Domaine | Fonctions |
|---|---|
| Accueil | Deux gros boutons **QNAP** / **Synology**, état *En ligne / Hors ligne*, bouton *Ouvrir Tailscale* si aucun NAS ne répond |
| Consultation | Partages et dossiers, tri (nom/date/taille), recherche (dossier courant + sous-dossiers), favoris |
| Aperçu | Photos (HEIC compris), PDF, vidéos **en streaming** (sans téléchargement complet) |
| Téléchargement | Vers *Téléchargements/Mes NAS* (Android) ou *Fichiers › Mes NAS* (iPhone), avec progression et reprise |
| Envoi | Un ou plusieurs fichiers/photos vers le dossier ouvert, création de dossier, menu **Partager** d'Android, progression, annulation, reprise |
| Sécurité de l'envoi | Envoi sous un nom temporaire `.xxxx.mesnas-part`, vérification de la taille, **puis** renommage. Si le nom existe : *Renommer / Remplacer / Annuler*, jamais d'écrasement sans confirmation |
| Sécurité | Identifiants chiffrés (Android Keystore / Trousseau iOS), exclus des sauvegardes, jamais dans les logs. Verrouillage par empreinte / Face ID avec le code du téléphone en secours |
| Réseau | SMB 2.0.2 à 3.1.1 uniquement (SMB1 n'existe pas dans les bibliothèques utilisées), reconnexion automatique après coupure ou passage Wi-Fi ↔ 4G/5G |

Pas de suppression de fichiers dans cette version (l'appli ne supprime que ses
propres fichiers temporaires `.mesnas-part` quand vous annulez un envoi).

---

## 2. Structure du projet

```
mes_nas/
├─ lib/                         Code Dart (commun Android + iOS)
│  ├─ main.dart                 Démarrage, thèmes clair/sombre, verrouillage
│  ├─ core/                     Réglages (favoris, tri…), messages d'erreur, formats
│  ├─ services/
│  │  ├─ nas_status.dart        En ligne / hors ligne, reconnexion réseau
│  │  ├─ transfers.dart         Téléchargements, envois (file d'attente, reprise)
│  │  ├─ stream_server.dart     Mini-serveur HTTP local pour le streaming vidéo
│  │  ├─ preview_cache.dart     Cache des aperçus photo/PDF
│  │  ├─ app_lock.dart          Empreinte / Face ID / code
│  │  ├─ local_files.dart       Sélecteurs de fichiers et photos
│  │  └─ shared_inbox.dart      Fichiers reçus via « Partager » (Android)
│  └─ ui/                       Écrans
├─ packages/nas_smb/            Plugin natif : UNE interface Dart, deux moteurs SMB
│  ├─ lib/nas_smb.dart          Interface Dart commune
│  ├─ android/…/kotlin/         smbj + BouncyCastle, Keystore, WorkManager, PDF, HEIC
│  └─ ios/nas_smb/              AMSMB2 (Swift Package), Trousseau, PDFKit
├─ android/                     Projet Android (manifeste, règles de sauvegarde…)
├─ ios/                         Projet iOS (Info.plist : Face ID, app Fichiers…)
└─ .github/workflows/ios.yml    Compilation iOS sur Mac GitHub → IPA non signé
```

**Conflit BouncyCastle / Android** : Android embarque une version amputée de
BouncyCastle sous le nom de fournisseur « BC » (sans MD4, indispensable à
l'authentification NTLM). L'appli embarque sa propre copie de BouncyCastle et
configure smbj avec `BCSecurityProvider`, qui l'utilise **directement**, sans
passer par le fournisseur système. On ne remplace jamais le fournisseur « BC »
d'Android, ce qui casserait le Keystore et TLS.

---

## 3. Préparer les NAS

### 3.1 Créer un compte dédié, NON administrateur (sur chaque NAS)

Ne mettez jamais un compte administrateur dans un téléphone.

**Synology (DSM 7)**
1. *Panneau de configuration › Utilisateur et groupe › Utilisateur › Créer*.
2. Nom par exemple `mobile`, mot de passe long et unique.
3. Groupe : laissez **users** uniquement (pas *administrators*).
4. *Attribuer des permissions aux dossiers partagés* : **Lecture/Écriture**
   seulement sur les dossiers voulus (ex. `photo`, `Documents`), *Pas d'accès*
   sur le reste.
5. *Permissions des applications* : refusez tout sauf **SMB**.

**QNAP (QTS / QuTS hero)**
1. *Panneau de configuration › Privilège › Utilisateurs › Créer un utilisateur*.
2. Ne cochez pas le groupe *administrators*.
3. *Modifier les autorisations de dossiers partagés* : Lecture/Écriture sur les
   dossiers voulus uniquement.
4. *Modifier les privilèges d'application* : uniquement **Microsoft Networking (SMB)**.

### 3.2 Forcer SMB 2/3 (jamais SMB1)

- **Synology** : *Panneau de configuration › Services de fichiers › SMB ›
  Paramètres avancés* : protocole minimum **SMB2**, maximum **SMB3**.
- **QNAP** : *Panneau de configuration › Réseau et services de fichiers ›
  Win/Mac/NFS/WebDAV › Microsoft Networking › Options avancées* :
  version la plus basse **SMB 2.1**, la plus haute **SMB 3**.

---

## 4. Configurer Tailscale

Tailscale crée un réseau privé chiffré entre vos appareils. Chaque appareil reçoit
une adresse fixe `100.x.y.z`, joignable partout **sans ouvrir de port sur la box**.

### 4.1 Compte et NAS

1. Créez un compte gratuit sur <https://tailscale.com> (avec Google, Microsoft…).
2. **Synology** : *Centre de paquets* › cherchez **Tailscale** › Installer ›
   Ouvrir › connectez-vous avec votre compte.
   **QNAP** : *App Center* › **Tailscale** › Installer › Ouvrir › connectez-vous.
3. Dans la console <https://login.tailscale.com/admin/machines> :
   - notez l'adresse **100.x.y.z** de chaque NAS (et son nom MagicDNS) ;
   - pour **chaque NAS** : menu `…` › **Disable key expiry** (désactiver
     l'expiration de la clé). Sinon le NAS se déconnecte de Tailscale au bout de
     180 jours et devient injoignable de l'extérieur.
4. MagicDNS (onglet *DNS* de la console) : laissez-le **activé** si vous voulez
   saisir un nom (ex. `synology`) au lieu de l'adresse 100.x.y.z.

### 4.2 Téléphones

**Galaxy A52 (Android)**
1. Installez **Tailscale** depuis le Play Store, connectez-vous avec le même compte.
2. **VPN permanent** : *Paramètres › Connexions › Plus de paramètres de connexion
   › VPN* › roue dentée à côté de **Tailscale** › activez **VPN permanent**.
   Tailscale se relance alors tout seul (redémarrage, coupure…).
   N'activez pas « Bloquer les connexions sans VPN » si vous voulez garder
   Internet quand Tailscale est en pause.

**iPhone 17 (iOS)**
1. Installez **Tailscale** depuis l'App Store, connectez-vous avec le même compte.
2. **VPN On Demand** : dans l'appli Tailscale › *Settings* › **VPN On Demand** ›
   activez-le (règle « Toujours » / *Always*). L'iPhone rétablit alors Tailscale
   automatiquement dès qu'il en a besoin.

> **Une seule adresse par NAS** : dans *Mes NAS*, saisissez l'adresse Tailscale
> (100.x.y.z) ou le nom MagicDNS. Elle fonctionne chez vous comme à l'extérieur,
> tant que Tailscale est actif sur le téléphone.
>
> Pour un **premier test chez vous** sans Tailscale, l'adresse locale du NAS
> (ex. `192.168.1.102` pour le Synology) fonctionne aussi, mais **uniquement**
> sur votre Wi-Fi. Remplacez-la ensuite par l'adresse 100.x.y.z.

---

## 5. Installer les outils sur le PC Windows

> Sur le PC où le projet a été créé, tout est **déjà installé** :
> Git, JDK 17 (Temurin), Flutter dans `C:\dev\flutter`, SDK Android dans
> `%LOCALAPPDATA%\Android\Sdk`. Cette section sert pour un autre PC.

Dans **PowerShell** :

```powershell
# 1. Git et Java 17
winget install --id Git.Git -e
winget install --id EclipseAdoptium.Temurin.17.JDK -e

# 2. Flutter (dans C:\dev\flutter)
mkdir C:\dev
git clone -b stable https://github.com/flutter/flutter.git C:\dev\flutter
```

3. SDK Android **sans** Android Studio :
   - téléchargez « Command line tools only » (Windows) sur
     <https://developer.android.com/studio#command-line-tools-only> ;
   - décompressez pour obtenir
     `%LOCALAPPDATA%\Android\Sdk\cmdline-tools\latest\bin\sdkmanager.bat`.
4. Variables d'environnement (*Paramètres › Système › Informations système ›
   Paramètres avancés › Variables d'environnement*, partie **utilisateur**) :
   - `JAVA_HOME` = `C:\Program Files\Eclipse Adoptium\jdk-17…`
   - `ANDROID_HOME` = `%LOCALAPPDATA%\Android\Sdk`
   - ajoutez à `Path` : `C:\dev\flutter\bin`,
     `%LOCALAPPDATA%\Android\Sdk\cmdline-tools\latest\bin`,
     `%LOCALAPPDATA%\Android\Sdk\platform-tools`
5. **Fermez et rouvrez** PowerShell, puis :

```powershell
sdkmanager --licenses            # répondez y à tout
sdkmanager "platform-tools" "platforms;android-36" "build-tools;35.0.0"
flutter config --android-sdk "$env:LOCALAPPDATA\Android\Sdk"
flutter doctor
```

`flutter doctor` doit afficher ✓ pour *Flutter* et *Android toolchain*.
La ligne *Visual Studio* en ✗ est normale (elle ne sert qu'aux applis Windows).

---

## 6. Compiler et installer l'APK Android

```powershell
cd C:\Users\<vous>\mes_nas
flutter pub get
flutter build apk --release
```

La toute première compilation prend 10 à 20 minutes (téléchargement de Gradle et
des bibliothèques). Les suivantes prennent 1 à 3 minutes.

Résultat : `build\app\outputs\flutter-apk\app-release.apk` (~60 Mo).

**Installer sur le Galaxy A52**, au choix :

- **Par câble USB** (recommandé) :
  1. Sur le téléphone : *Paramètres › À propos du téléphone › Informations sur le
     logiciel* › touchez 7 fois **Numéro de version** → les *Options de
     développement* apparaissent ; activez **Débogage USB**.
  2. Branchez le téléphone, acceptez l'empreinte RSA, puis :
     ```powershell
     adb install -r build\app\outputs\flutter-apk\app-release.apk
     ```
- **Sans câble** : copiez l'APK sur le téléphone (Google Drive, câble…), ouvrez-le
  depuis *Mes fichiers*, autorisez « Installer des applis inconnues » pour cette
  source.

Pour les mises à jour, recompilez et réinstallez par-dessus (`-r`) : vos réglages
sont conservés.

---

## 7. Produire l'IPA iPhone avec GitHub Actions

Sans Mac, la compilation iOS se fait sur un Mac **loué gratuitement par GitHub**.

1. Créez un compte sur <https://github.com>.
2. Créez un dépôt **privé** vide (bouton *New*), par ex. `mes_nas`, sans README.
3. Dans PowerShell, depuis le dossier du projet :
   ```powershell
   git init -b main
   git add .
   git commit -m "Mes NAS"
   git remote add origin https://github.com/<votre-compte>/mes_nas.git
   git push -u origin main
   ```
   (Git ouvre une fenêtre de connexion GitHub la première fois.)
4. Sur GitHub, onglet **Actions** › *IPA iOS (non signé)* › **Run workflow**.
   Chaque `git push` sur `main` relance aussi la compilation.
5. Au bout de 10 à 20 minutes (pastille verte), ouvrez l'exécution › section
   **Artifacts** › téléchargez **MesNAS-ipa** (un .zip contenant
   `MesNAS-unsigned.ipa`) et décompressez-le.

> Les minutes macOS sont décomptées de votre quota GitHub gratuit (environ
> 200 minutes macOS par mois pour un dépôt privé). Une compilation en consomme
> environ 15. Un dépôt **public** n'est pas décompté, mais votre code serait visible.

---

## 8. Installer l'IPA avec Sideloadly

Le projet n'utilise **aucune** fonction iOS qui exige un compte développeur
payant : un identifiant Apple gratuit suffit.

### 8.1 Installation

1. Sur le PC, installez **iTunes** et **iCloud** en version *téléchargement
   direct depuis apple.com*, pas celle du Microsoft Store (Sideloadly en a besoin).
2. Installez **Sideloadly** depuis <https://sideloadly.io>.
3. Branchez l'iPhone en USB, déverrouillez-le, touchez **Se fier à cet ordinateur**.
4. Sideloadly : glissez `MesNAS-unsigned.ipa`, saisissez votre identifiant Apple,
   cliquez **Start**. (Conseil : utilisez un identifiant Apple secondaire si vous
   préférez ne pas saisir votre identifiant principal dans un outil tiers.)
5. Sur l'iPhone :
   - *Réglages › Général › VPN et gestion de l'appareil* › votre identifiant ›
     **Faire confiance** ;
   - *Réglages › Confidentialité et sécurité › **Mode développeur*** › activer,
     puis redémarrer l'iPhone (obligatoire depuis iOS 16 pour les applis installées
     ainsi).

### 8.2 Renouvellement tous les 7 jours

Avec un identifiant Apple **gratuit**, la signature expire au bout de **7 jours** :
l'appli refuse alors de s'ouvrir (vos réglages restent conservés).

- Avant l'échéance : rebranchez l'iPhone et relancez Sideloadly avec le même IPA
  et le même identifiant (**Start**). L'appli est re-signée pour 7 jours, sans
  perte de données.
- Option : dans Sideloadly, cochez l'**actualisation automatique** (*Auto-refresh*,
  via le Wi-Fi quand le PC et l'iPhone sont sur le même réseau et que Sideloadly
  tourne en arrière-plan).
- Limites Apple pour un compte gratuit : 3 applis installées de cette façon en
  même temps, 10 identifiants d'appli par semaine.

---

## 9. Premier lancement

1. Ouvrez **Mes NAS** et déverrouillez-vous (empreinte / Face ID / code).
2. Touchez la roue dentée de **Synology** (ou le bouton lui-même) :
   - **Adresse** : `100.x.y.z` ou le nom MagicDNS (pour un test chez vous :
     `192.168.1.102`) ;
   - **Utilisateur / Mot de passe** : le compte dédié créé à l'étape 3 ;
   - **Domaine** : laissez vide.
3. **Enregistrer et tester** : « Connexion réussie » doit s'afficher.
4. Retour à l'accueil : le bouton indique **En ligne**. Touchez-le pour voir les
   partages.
5. Faites de même pour le **QNAP** quand il sera installé.

Utilisation :
- Toucher un dossier : l'ouvrir. Toucher une photo / un PDF / une vidéo : l'aperçu.
- `⋮` ou appui long : *Télécharger*, *Ajouter aux favoris*.
- Bouton `+` (en bas à droite, accessible au pouce) : *Photos et vidéos*,
  *Fichiers*, *Nouveau dossier*.
- Android : dans n'importe quelle appli, *Partager › Mes NAS*, puis choisissez
  le NAS et le dossier, puis *Envoyer ici*.
- Icône ⇅ : transferts en cours, reprise après échec, annulation.

---

## 10. Limites techniques connues

Ces points ne sont **pas** contournés en silence :

1. **Code iOS non compilé ni testé sur ce PC.** Sans Mac, la partie iOS
   (Swift + AMSMB2) n'est compilée que par GitHub Actions. Les appels AMSMB2 ont été
   écrits d'après son API publique ; si la compilation GitHub échoue sur une
   signature de fonction, le journal de l'étape *Compilation iOS* indique la
   ligne à corriger.
2. **Envoi en arrière-plan sur iPhone** : sans compte développeur payant,
   iOS n'accorde qu'environ 30 secondes après la sortie de l'appli. Un envoi long
   est donc suspendu, puis **reprend automatiquement** à votre retour dans
   l'appli, à partir de ce qui a déjà été envoyé. Sur Android, WorkManager
   poursuit l'envoi en arrière-plan avec une notification.
3. **Envois en arrière-plan sur Android** : pour éviter la déclaration
   « service de premier plan » exigée par Google Play, les envois sont des tâches
   WorkManager ordinaires (avec notification de progression). Android les
   interrompt au bout d'environ 10 minutes ; l'appli les relance aussitôt et
   elles reprennent là où elles en étaient. Si l'appli reste longtemps inutilisée,
   Android peut retarder cette relance : rouvrir l'appli la déclenche tout de suite.
4. **Vidéos** : la lecture passe par le lecteur du système. MP4/MOV (H.264/HEVC)
   marchent partout. MKV/AVI : souvent sur Android, **pas sur iPhone**
   (AVPlayer ne lit pas ces formats). Dans ce cas, téléchargez le fichier.
5. **Photos HEIC** : décodées par le système (Android 9+ et iOS). Le Galaxy A52
   (Android 13/14) est compatible. Sur Android 8, les HEIC ne s'affichent pas.
6. **Bouton « Ouvrir Tailscale » sur iPhone** : Tailscale ne publie pas de lien
   d'ouverture officiel. L'appli essaie `tailscale://`, sinon ouvre la fiche App
   Store. Ouvrez alors Tailscale manuellement.
7. **Liste des partages** : obtenue par l'appel RPC *NetShareEnum*. Si un NAS le
   refuse, un message propose **Ajouter un partage à la main** (bouton en haut
   à droite de la liste des partages).
8. **Téléchargements sur iPhone** : rangés dans *Fichiers › Sur mon iPhone ›
   Mes NAS › Téléchargements* (pas directement dans Photos). Depuis Fichiers,
   *Partager › Enregistrer l'image* pour les mettre dans Photos.
9. **Android 8 et 9** : les téléchargements vont dans le dossier de l'appli
   (`Android/data/fr.mesnas.mes_nas/files/Download`) faute de permission
   simple d'écriture dans *Téléchargements*. Android 10+ (dont le A52) : dans
   *Téléchargements/Mes NAS*.
10. **Signature Android** : APK et AAB sont signés avec la clé
    `%USERPROFILE%\cles_android\mes_nas-upload.jks` (via
    `android\key.properties`, jamais versionné). Sans ce fichier (autre PC,
    GitHub), la compilation retombe sur la clé de debug. La version installée
    depuis Google Play est re-signée par Google : on ne peut pas passer d'un APK
    installé à la main à la version Play sans désinstaller.
11. **Google Play** : voir `store\GUIDE-GOOGLE-PLAY.md` (publication en test fermé).

---

## 11. Dépannage

| Symptôme | Solution |
|---|---|
| « NAS injoignable » | Tailscale actif sur le téléphone ? NAS allumé et connecté dans la console Tailscale ? Clé expirée (voir 4.1) ? |
| « Mot de passe refusé » | Vérifiez le compte dans le NAS ; un compte désactivé ou bloqué après trop d'essais donne la même erreur |
| « Accès interdit » | Le compte dédié n'a pas la permission sur ce dossier partagé (voir 3.1) |
| « Espace insuffisant » | Libérez de la place ou vérifiez le quota du compte sur le NAS |
| Aucun partage listé | Bouton *Ajouter un partage à la main* et saisissez son nom exact (ex. `photo`) |
| L'appli iPhone ne s'ouvre plus | Signature expirée (7 jours) : relancez Sideloadly (8.2) |
| `flutter` introuvable | Fermez et rouvrez PowerShell après avoir modifié `Path` |
| Pas de notification d'envoi (Android) | *Paramètres › Applications › Mes NAS › Notifications* : autorisez-les |
