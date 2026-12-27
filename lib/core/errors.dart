import 'package:nas_smb/nas_smb.dart';

/// Messages d'erreur clairs, en français, pour l'utilisateur.
String errorMessage(Object e) {
  final code = SmbException.from(e).code;
  switch (code) {
    case SmbErrorCode.unreachable:
      return 'NAS injoignable. Vérifiez que Tailscale est connecté sur le '
          'téléphone et que le NAS est allumé.';
    case SmbErrorCode.authFailed:
      return 'Mot de passe refusé (ou nom d\'utilisateur inconnu).';
    case SmbErrorCode.accessDenied:
      return 'Accès interdit : ce compte n\'a pas les droits sur cet emplacement.';
    case SmbErrorCode.noSpace:
      return 'Espace insuffisant sur le NAS.';
    case SmbErrorCode.notFound:
      return 'Élément introuvable (déplacé, renommé ou partage inexistant).';
    case SmbErrorCode.exists:
      return 'Un fichier portant ce nom existe déjà.';
    case SmbErrorCode.noCredentials:
      return 'Ce NAS n\'est pas encore configuré.';
    case SmbErrorCode.sizeMismatch:
      return 'Le fichier reçu par le NAS est incomplet. Réessayez.';
    case SmbErrorCode.cancelled:
      return 'Annulé.';
    case SmbErrorCode.unsupported:
      return 'Opération non prise en charge.';
    default:
      return 'Erreur inattendue. Réessayez.';
  }
}

String errorCodeOf(Object e) => SmbException.from(e).code;
