import 'package:flutter_test/flutter_test.dart';
import 'package:mes_nas/core/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('liste des NAS : défaut, ajout, ordre, suppression', () async {
    // Réglages d'une installation 1.3 (avant la liste modifiable).
    SharedPreferences.setMockInitialValues({
      'host_synology': '192.168.1.102',
      'favorites': ['{"nasId":"synology","share":"photo","path":"","isDir":true,"size":0}'],
    });
    final s = Store.instance;
    await s.init();

    // Mise à jour : QNAP + Synology conservés avec leurs identifiants.
    expect(s.nasList.map((n) => n.id), ['qnap', 'synology']);
    expect(s.host('synology'), '192.168.1.102');
    expect(nasDef('synology').brand, NasBrand.synology);
    expect(s.defaultAdminUrl('synology'), 'https://192.168.1.102:5001');

    // Ajout d'un 3e NAS.
    final id = s.newNasId();
    await s.saveNas(NasDef(id: id, label: 'Maison', brand: NasBrand.other, colorIndex: 2));
    await s.setHost(id, '100.64.1.2');
    expect(s.nasList.length, 3);
    expect(s.defaultAdminUrl(id), '');

    // Renommage (mise à jour sans doublon).
    await s.saveNas(nasDef(id).copyWith(label: 'Chalet'));
    expect(s.nasList.length, 3);
    expect(nasDef(id).label, 'Chalet');

    // Réordonner : le nouveau NAS en premier.
    await s.reorderNas(2, 0);
    expect(s.nasList.first.id, id);

    // Suppression du Synology : adresse et favoris effacés, les autres gardés.
    await s.removeNas('synology');
    expect(s.nasList.map((n) => n.id), [id, 'qnap']);
    expect(s.host('synology'), isNull);
    expect(s.favorites, isEmpty);
    expect(nasDef('synology').label, 'NAS supprimé');
  });
}
