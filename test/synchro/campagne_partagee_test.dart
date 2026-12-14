import 'package:flutter_test/flutter_test.dart';
import 'package:tournee_calendriers/models/campagne.dart';
import 'package:tournee_calendriers/models/memo.dart';
import 'package:tournee_calendriers/models/statut.dart';
import 'package:tournee_calendriers/synchro/changement.dart';
import 'package:tournee_calendriers/synchro/serveur_synchro.dart';
import 'package:tournee_calendriers/synchro/synchro_controller.dart';

import 'synchro_test.dart' show FauxPocketBase, Telephone;

/// La campagne est la même sur tous les téléphones (décembre 2026) : celui
/// qui en commence une nouvelle, ou revient à la précédente, est suivi.
void main() {
  late FauxPocketBase serveur;
  late DateTime maintenant;
  DateTime horloge() => maintenant;
  void avancer([Duration d = const Duration(minutes: 1)]) => maintenant = maintenant.add(d);

  setUp(() {
    serveur = FauxPocketBase();
    maintenant = DateTime.utc(2026, 11, 15, 9);
  });

  /// Deux téléphones branchés, qui ont coché la même campagne 2026.
  Future<(Telephone, Telephone)> deuxTelephones() async {
    final telephone = await Telephone.creer(serveur, horloge);
    final ordi = await Telephone.creer(serveur, horloge);
    await telephone.brancher();
    await ordi.brancher();
    await telephone.tournee.changerStatut('a', Statut.achete);
    await telephone.tournee.changerStatut('b', Statut.nonConcerne);
    await ordi.tournee.basculerMemo('c', Memo.chien);
    await telephone.synchro.synchroniser();
    await ordi.synchro.synchroniser();
    await telephone.synchro.synchroniser();
    expect(ordi.tournee.statutDe('a'), Statut.achete);
    avancer(const Duration(days: 20));
    return (telephone, ordi);
  }

  test('nouvelle campagne sur le téléphone : l\'ordinateur y passe aussi', () async {
    final (telephone, ordi) = await deuxTelephones();
    await telephone.tournee.nouvelleCampagne(2027);
    await telephone.synchro.synchroniser();
    avancer();
    await ordi.synchro.synchroniser();

    expect(ordi.tournee.campagne!.annee, 2027);
    expect(ordi.tournee.campagne!.numero, telephone.tournee.campagne!.numero);
    expect(ordi.tournee.statutDe('a'), Statut.nonVisite);
    expect(ordi.tournee.statutDe('b'), Statut.nonConcerne); // gardé d'une année sur l'autre
    expect(ordi.tournee.memosDe('c'), {Memo.chien}); // mémos gardés
    expect(ordi.tournee.statutPrecedent('a')?.statut, Statut.achete); // archive de 2026
    expect(ordi.synchro.etat, EtatSynchro.aJour);

    // La suite de la tournée 2027 passe d'un appareil à l'autre.
    await ordi.tournee.changerStatut('a', Statut.refus);
    await ordi.synchro.synchroniser();
    await telephone.synchro.synchroniser();
    expect(telephone.tournee.statutDe('a'), Statut.refus);
  });

  test('revenir à la campagne précédente : partout, statuts de 2026 retrouvés', () async {
    final (telephone, ordi) = await deuxTelephones();
    await telephone.tournee.nouvelleCampagne(2027);
    await telephone.synchro.synchroniser();
    await ordi.synchro.synchroniser();
    // Coché par erreur pendant la campagne 2027.
    avancer();
    await ordi.tournee.changerStatut('c', Statut.aRepasser);
    await ordi.synchro.synchroniser();

    avancer();
    expect(telephone.tournee.campagnePrecedente?.annee, 2026);
    await telephone.tournee.revenirACampagnePrecedente();
    expect(telephone.tournee.campagne!.annee, 2026);
    expect(telephone.tournee.statutDe('a'), Statut.achete);
    expect(telephone.tournee.campagnePrecedente, isNull);
    await telephone.synchro.synchroniser();
    avancer();
    await ordi.synchro.synchroniser();

    expect(ordi.tournee.campagne!.annee, 2026);
    expect(ordi.tournee.campagne!.numero, telephone.tournee.campagne!.numero);
    expect(ordi.tournee.statutDe('a'), Statut.achete);
    expect(ordi.tournee.statutDe('b'), Statut.nonConcerne);
    expect(ordi.tournee.statutDe('c'), Statut.nonVisite); // coché en 2027 : perdu
    expect(ordi.tournee.campagnePrecedente, isNull);

    // La tournée 2026 continue normalement, dans les deux sens, même sur une
    // maison que le serveur avait déjà en 2027.
    avancer();
    await ordi.tournee.changerStatut('b', Statut.achete);
    await ordi.synchro.synchroniser();
    await telephone.synchro.synchroniser();
    expect(telephone.tournee.statutDe('b'), Statut.achete);
    expect(ordi.synchro.etat, EtatSynchro.aJour);

    // Et l'on peut recommencer 2027 plus tard.
    avancer(const Duration(days: 30));
    await ordi.tournee.nouvelleCampagne(2027);
    await ordi.synchro.synchroniser();
    await telephone.synchro.synchroniser();
    expect(telephone.tournee.campagne!.annee, 2027);
    expect(telephone.tournee.statutDe('a'), Statut.nonVisite);
    expect(telephone.tournee.statutPrecedent('b')?.statut, Statut.achete);
  });

  test('campagne commencée avant le branchement : elle part au branchement', () async {
    final ordi = await Telephone.creer(serveur, horloge);
    await ordi.brancher();
    final telephone = await Telephone.creer(serveur, horloge);
    await telephone.tournee.changerStatut('a', Statut.achete);
    avancer();
    await telephone.tournee.nouvelleCampagne(2027);
    await telephone.brancher();
    await ordi.synchro.synchroniser();
    expect(ordi.tournee.campagne!.annee, 2027);
  });

  test('campagne commencée avec l\'ancienne version de l\'app : partagée à la mise à jour', () async {
    final (telephone, ordi) = await deuxTelephones();
    // Ancienne version : la nouvelle campagne reste sur le téléphone.
    telephone.tournee.surChangementsLocaux = null;
    await telephone.tournee.nouvelleCampagne(2027);
    await telephone.repo.ecrireReglageSynchro('campagnePartagee', null);

    // Mise à jour de l'app : la synchro redémarre et envoie la campagne une fois.
    final synchro = SynchroController(
      repo: telephone.repo,
      tournee: telephone.tournee,
      horloge: horloge,
      intervalle: const Duration(days: 1),
      attenteApresModif: const Duration(days: 1),
      fabriqueServeur: (c) => ServeurPocketBase(
        adresse: c.adresse,
        cle: c.cle,
        prefixeTables: '',
        appareil: c.appareil,
        client: serveur.client(),
      ),
    );
    await synchro.charger();
    await synchro.synchroniser();
    avancer();
    await ordi.synchro.synchroniser();
    expect(ordi.tournee.campagne!.annee, 2027);
    expect(ordi.tournee.statutDe('a'), Statut.nonVisite);
    synchro.dispose();
  });

  test('un téléphone neuf prend la campagne de l\'équipe, pas l\'année du calendrier', () async {
    final (telephone, _) = await deuxTelephones();
    // Janvier 2027, l'équipe est toujours en 2026 : le téléphone neuf crée
    // d'office une campagne 2027…
    maintenant = DateTime.utc(2027, 1, 10, 12);
    final neuf = await Telephone.creer(serveur, horloge);
    expect(neuf.tournee.campagne!.annee, 2027);
    await neuf.tournee.changerStatut('c', Statut.refus); // coché avant la première synchro
    await neuf.brancher();
    // … mais suit celle de l'équipe.
    expect(neuf.tournee.campagne!.annee, 2026);
    expect(neuf.tournee.statutDe('a'), Statut.achete);
    expect(neuf.tournee.archives, isEmpty);
    await telephone.synchro.synchroniser();
    expect(telephone.tournee.campagne!.annee, 2026);
    expect(telephone.tournee.statutDe('c'), Statut.nonVisite);
  });

  test('ordinateur hors ligne pendant le changement : il suit au retour, sans erreur', () async {
    final (telephone, ordi) = await deuxTelephones();
    serveur.enPanne = true;
    await ordi.tournee.changerStatut('c', Statut.achete); // en attente, campagne 2026
    await ordi.synchro.synchroniser();
    serveur.enPanne = false;
    avancer();
    await telephone.tournee.nouvelleCampagne(2027);
    await telephone.synchro.synchroniser();
    avancer();
    await ordi.synchro.synchroniser();
    expect(ordi.synchro.etat, EtatSynchro.aJour);
    expect(ordi.synchro.nbEnAttente, 0);
    expect(ordi.tournee.campagne!.annee, 2027);
    expect(ordi.tournee.statutDe('c'), Statut.nonVisite);
    expect(ordi.tournee.statutPrecedent('c')?.statut, Statut.achete);
  });

  test('numéros de campagne : toujours croissants, l\'année au bout', () {
    final c2026 = Campagne(debut: DateTime.utc(2026, 11), versionCarte: 'v', annee: 2026);
    expect(c2026.numero, 2026);
    expect(c2026.numeroSuivant(2027), 12027);
    final c2027 = Campagne(debut: DateTime.utc(2026, 12), versionCarte: 'v', annee: 2027, numero: 12027);
    expect(c2027.numeroSuivant(2026), 22026);
    // Relue telle qu'enregistrée par les versions d'avant décembre 2026.
    final ancienne = Campagne.depuisStockage({'debut': 5, 'versionBatiments': 'v', 'annee': 2026})!;
    expect((ancienne.numero, ancienne.choisieLe.millisecondsSinceEpoch), (2026, 5));

    final c = Changement.campagne(numero: 22026, annee: 2026, debut: DateTime.utc(2026, 11), t: 9);
    expect(ServeurPocketBase.idEnregistrement(c), hasLength(15));
    final recu = Changement.recu(type: TypeChangement.memos, parcelleId: c.parcelleId, valeur: c.valeur, t: 9);
    expect(recu.campagneCourante, (numero: 22026, annee: 2026, debut: DateTime.utc(2026, 11)));
  });
}
