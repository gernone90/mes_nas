# Politique de confidentialité — Mes NAS

*Dernière mise à jour : 27 décembre 2026*

Mes NAS est une application à usage personnel et familial qui permet de
consulter et d'envoyer des fichiers vers ses propres serveurs de stockage (NAS)
via le protocole SMB.

## Données collectées

**Aucune.** L'application ne collecte, ne transmet et ne vend aucune donnée
personnelle au développeur ni à des tiers. Elle ne contient ni publicité, ni
outil d'analyse, ni traceur.

## Données stockées sur l'appareil

- L'adresse des NAS, le nom d'utilisateur et le mot de passe saisis par
  l'utilisateur sont stockés **uniquement sur le téléphone**, chiffrés par le
  système (Android Keystore / Trousseau iOS), et exclus des sauvegardes.
- Les réglages (favoris, tri, thème) sont stockés localement sur le téléphone.

## Communications réseau

L'application communique **uniquement** avec les NAS configurés par
l'utilisateur, directement (protocole SMB 2/3, chiffré en SMB 3), le cas échéant
à travers le réseau privé Tailscale de l'utilisateur. Aucun serveur du
développeur n'est utilisé.

## Permissions

- Réseau : se connecter aux NAS.
- Notifications : afficher la progression des envois.
- Biométrie : verrouiller l'accès à l'application.
- Fichiers/photos : uniquement ceux que l'utilisateur choisit d'envoyer.

## Suppression des données

Désinstaller l'application supprime toutes ses données du téléphone. Le bouton
« Oublier ce NAS » efface l'adresse et les identifiants d'un NAS.

## Contact

Pour toute question : [votre adresse e-mail].
