import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:tournee_calendriers/data/tournee_repository.dart';
import 'package:tournee_calendriers/models/commune.dart';
import 'package:tournee_calendriers/models/jeu_parcelles.dart';
import 'package:tournee_calendriers/models/logements.dart';
import 'package:tournee_calendriers/models/parcelle.dart';
import 'package:tournee_calendriers/models/statut.dart';
import 'package:tournee_calendriers/state/tournee_controller.dart';
import 'package:tournee_calendriers/synchro/changement.dart';
import 'package:tournee_calendriers/synchro/serveur_synchro.dart';

/// Immeuble de 3 logements (d'après la carte) et une maison.
const immeuble = '422340000B0001';
const maison = '422340000B0002';

JeuParcelles jeuImmeubles() {
  Parcelle p(String id, double lat) => Parcelle(
        id: id,
        adresse: 'Adresse $id',
        surfaceM2: 500,
        centre: LatLng(lat, 4.38),
        contours: [
          [LatLng(lat, 4.38), LatLng(lat + 0.0003, 4.38), LatLng(lat, 4.3803)],
        ],
        batiments: [
          [LatLng(lat, 4.38), LatLng(lat + 0.0001, 4.38), LatLng(lat, 4.3801)],
        ],
        codeInsee: '42234',
      );
  return JeuParcelles(
    version: 'test-1',
    communes: const [
      Commune(insee: '42234', nom: 'Saint-Héand', sudOuest: LatLng(45.50, 4.34), nordEst: LatLng(45.56, 4.42)),
    ],
    sources: const ['Cadastre'],
    centre: const LatLng(45.53, 4.38),
    sudOuest: const LatLng(45.50, 4.34),
    nordEst: const LatLng(45.56, 4.42),
    parcelles: [p(immeuble, 45.51), p(maison, 45.52)],
  );
}

const logementsCarte = Logements(parParcelle: {immeuble: 3}, source: 'BD TOPO');

Future<(TourneeController, TourneeRepository)> controleur({DatabaseFactory? fabrique}) async {
  final repo = await TourneeRepository.ouvrir(fabrique ?? newDatabaseFactoryMemory());
  final c = TourneeController(repo: repo, jeu: jeuImmeubles(), logements: logementsCarte);
  await c.charger();
  return (c, repo);
}

String l(int n) => Logements.id(immeuble, n);

void main() {
  group('identifiants et statut d\'ensemble', () {
    test('identifiant de logement', () {
      expect(Logements.id(immeuble, 3), '422340000B0001~3');
      expect(Logements.lire('422340000B0001~3'), (parcelleId: immeuble, numero: 3));
      expect(Logements.lire(immeuble), isNull);
      expect(Logements.lire('$immeuble~0'), isNull);
      expect(Logements.lire('bat-u054gtzex~2'), isNull);
      expect(Logements.estPossible('bat-u054gtzex'), isFalse);
    });

    test('un logement à repasser rend tout l\'immeuble « à repasser »', () {
      expect(Logements.statutImmeuble([Statut.achete, Statut.aRepasser, Statut.achete]), Statut.aRepasser);
      expect(Logements.statutImmeuble([Statut.achete, Statut.nonVisite]), Statut.nonVisite);
      expect(Logements.statutImmeuble([Statut.achete, Statut.refus, Statut.nonConcerne]), Statut.achete);
      expect(Logements.statutImmeuble([Statut.refus, Statut.refus]), Statut.refus);
      expect(Logements.statutImmeuble([Statut.nonConcerne, Statut.nonConcerne]), Statut.nonConcerne);
      expect(Logements.statutImmeuble([Statut.nonVisite, Statut.nonVisite]), Statut.nonVisite);
    });

    test('identifiant sur le serveur : 15 caractères, différent pour chaque logement', () {
      String id(String parcelle, int n) => ServeurPocketBase.idEnregistrement(
            Changement.statut(parcelleId: Logements.id(parcelle, n), campagne: 2026, statut: Statut.achete, t: 1),
          );
      final ids = {
        for (final p in ['422340000B0001', '422340000B0002', '42207000AB0123', '42097000AK0064'])
          for (final n in [1, 2, 42, 99]) id(p, n),
      };
      expect(ids, hasLength(16));
      for (final i in ids) {
        expect(i, matches(RegExp(r'^l[a-z0-9]{14}$')));
      }
      // Pas de confusion avec les maisons (« s… ») ni les mémos (« m… »).
      expect(
        ServeurPocketBase.idEnregistrement(
          Changement.statut(parcelleId: immeuble, campagne: 2026, statut: Statut.achete, t: 1),
        ),
        's422340000b0001',
      );
    });

    test('le nombre de logements voyage avec les mémos', () {
      final c = Changement.memos(parcelleId: immeuble, memos: const {}, logements: 8, t: 1);
      expect(c.valeur, 'logements=8');
      expect(c.logements, 8);
      expect(c.memos, isEmpty);
      expect(Changement.memos(parcelleId: immeuble, memos: const {}, t: 1).logements, isNull);
    });
  });

  group('immeuble dans la tournée', () {
    test('chaque logement compte, l\'immeuble suit ses logements', () async {
      final (c, _) = await controleur();
      expect(c.estImmeuble(immeuble), isTrue);
      expect(c.nbLogements(maison), 1);
      expect(c.avancement.total, 4); // 3 logements + 1 maison

      await c.changerStatutLogement(immeuble, 1, Statut.achete);
      expect(c.statutDe(immeuble), Statut.nonVisite); // il en reste à faire
      expect(c.estEnCours(immeuble), isTrue);
      expect(c.avancement.faits, 1);

      await c.changerStatutLogement(immeuble, 2, Statut.aRepasser);
      expect(c.statutDe(immeuble), Statut.aRepasser);
      expect(c.estEnCours(immeuble), isFalse);

      await c.changerStatutLogement(immeuble, 2, Statut.achete);
      await c.changerStatutLogement(immeuble, 3, Statut.refus);
      expect(c.statutDe(immeuble), Statut.achete);
      expect(c.resumeImmeuble(immeuble).texte, '3 faits');
      expect(c.avancement.faits, 3);
      expect(c.avancement.visitees, 3);
    });

    test('un statut donné avant (à toute la parcelle) passe sur chaque logement', () async {
      final fabrique = newDatabaseFactoryMemory();
      final (c, _) = await controleur(fabrique: fabrique);
      await c.changerStatut(immeuble, Statut.achete);
      expect(c.statutsLogements(immeuble), [Statut.achete, Statut.achete, Statut.achete]);
      expect(c.avancement.faits, 3);

      final envoyes = <Changement>[];
      c.surChangementsLocaux = envoyes.addAll;
      await c.changerStatutLogement(immeuble, 2, Statut.aRepasser);
      expect(c.statutsLogements(immeuble), [Statut.achete, Statut.aRepasser, Statut.achete]);
      expect(c.etatDe(immeuble), isNull);
      // Partagé : les 2 autres logements, l'effacement de la parcelle, le logement 2.
      expect(envoyes.map((e) => '${e.parcelleId}=${e.valeur}'), [
        '${l(1)}=achete',
        '${l(2)}=achete',
        '${l(3)}=achete',
        '$immeuble=nonVisite',
        '${l(2)}=aRepasser',
      ]);

      // Relu tel quel au redémarrage.
      final (relu, _) = await controleur(fabrique: fabrique);
      expect(relu.statutsLogements(immeuble), [Statut.achete, Statut.aRepasser, Statut.achete]);
    });

    test('tout l\'immeuble d\'un coup', () async {
      final (c, _) = await controleur();
      await c.changerStatutLogement(immeuble, 1, Statut.achete);
      await c.changerStatutImmeuble(immeuble, Statut.nonConcerne);
      expect(c.statutsLogements(immeuble), everyElement(Statut.nonConcerne));
      expect(c.statutDe(immeuble), Statut.nonConcerne);
      expect(c.avancement.total, 1);
    });

    test('corriger le nombre de logements', () async {
      final fabrique = newDatabaseFactoryMemory();
      final (c, _) = await controleur(fabrique: fabrique);
      final envoyes = <Changement>[];
      c.surChangementsLocaux = envoyes.addAll;

      // Une maison devient un immeuble de 2 logements, puis 4.
      await c.changerStatut(maison, Statut.aRepasser);
      await c.changerNbLogements(maison, 2);
      expect(c.estImmeuble(maison), isTrue);
      expect(c.statutsLogements(maison), [Statut.aRepasser, Statut.aRepasser]);
      await c.changerNbLogements(maison, 4);
      expect(envoyes.last.logements, 4);
      final (relu, _) = await controleur(fabrique: fabrique);
      expect(relu.nbLogements(maison), 4);

      // Revenir au nombre de la carte efface la correction.
      await c.changerNbLogements(immeuble, 5);
      await c.changerNbLogements(immeuble, 3);
      expect(envoyes.last.logements, isNull);

      // Redevenue une maison : elle garde le statut de ses logements.
      await c.changerStatutLogement(maison, 1, Statut.achete);
      await c.changerStatutImmeuble(maison, Statut.achete);
      await c.changerNbLogements(maison, 1);
      expect(c.estImmeuble(maison), isFalse);
      expect(c.statutDe(maison), Statut.achete);
    });

    test('changements reçus des autres téléphones', () async {
      final (c, _) = await controleur();
      await c.appliquerDistants([
        Changement.statut(parcelleId: l(2), campagne: c.campagne!.annee, statut: Statut.aRepasser, t: 10),
        Changement.memos(parcelleId: maison, memos: const {}, logements: 2, t: 10),
      ]);
      expect(c.statutLogement(immeuble, 2), Statut.aRepasser);
      expect(c.statutDe(immeuble), Statut.aRepasser);
      expect(c.nbLogements(maison), 2);
      expect(c.toutPourSynchro().map((e) => e.parcelleId), containsAll([l(2), maison]));
    });

    test('nouvelle campagne : les logements « non concerné » le restent', () async {
      final (c, _) = await controleur();
      await c.changerStatutLogement(immeuble, 1, Statut.nonConcerne);
      await c.changerStatutLogement(immeuble, 2, Statut.achete);
      await c.nouvelleCampagne(c.campagne!.annee + 1);
      expect(c.statutsLogements(immeuble), [Statut.nonConcerne, Statut.nonVisite, Statut.nonVisite]);
      expect(c.statutPrecedentLogement(immeuble, 2), Statut.achete);
      expect(c.statutPrecedent(immeuble)?.statut, Statut.nonVisite);
    });

    test('sauvegarde : logements et nombre corrigé exportés puis réimportés', () async {
      final (source, _) = await controleur();
      await source.changerStatutLogement(immeuble, 3, Statut.refus);
      await source.changerNbLogements(maison, 2);
      final fichier = source.contenuExport(DateTime.utc(2026, 11, 21));

      final (cible, _) = await controleur();
      final resultat = cible.lireImport(fichier);
      expect(resultat.ignores, 0);
      await cible.importer(resultat);
      expect(cible.statutLogement(immeuble, 3), Statut.refus);
      expect(cible.nbLogements(maison), 2);
    });
  });
}
