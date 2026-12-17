import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:tournee_calendriers/models/memo.dart';
import 'package:tournee_calendriers/state/tournee_controller.dart';
import 'package:tournee_calendriers/synchro/changement.dart';
import 'package:tournee_calendriers/synchro/serveur_synchro.dart';
import 'package:tournee_calendriers/ui/memos.dart';

import 'immeubles_test.dart' show controleur, immeuble, maison, l;

void main() {
  group('message dans la fiche échangée avec le serveur', () {
    test('en dernier, virgules et « fusion= » compris', () {
      final c = Changement.memos(
        parcelleId: maison,
        memos: const {Memo.chien, Memo.soir},
        logements: 4,
        fusion: immeuble,
        texte: 'Sonner fort, chien, fusion=XXX',
        t: 1,
      );
      expect(c.valeur, 'chien,soir,logements=4,fusion=$immeuble,texte=Sonner fort, chien, fusion=XXX');
      final recu = Changement.recu(type: TypeChangement.memos, parcelleId: maison, valeur: c.valeur, t: 1);
      expect(recu.memos, {Memo.chien, Memo.soir});
      expect(recu.logements, 4);
      expect(recu.fusion, immeuble);
      expect(recu.texte, 'Sonner fort, chien, fusion=XXX');
    });

    test('message seul, ou pas de message', () {
      final seul = Changement.memos(parcelleId: l(2), memos: const {}, texte: 'Absent le matin', t: 1);
      expect(seul.valeur, 'texte=Absent le matin');
      expect(seul.memos, isEmpty);
      expect(seul.texte, 'Absent le matin');
      expect(Changement.memos(parcelleId: maison, memos: const {Memo.chien}, t: 1).texte, isNull);
    });

    test('un logement a son enregistrement de mémos sur le serveur', () {
      final c = Changement.memos(parcelleId: l(2), memos: const {}, texte: 'x', t: 1);
      expect(ServeurPocketBase.idEnregistrement(c), hasLength(15));
    });

    test('la fiche la plus longue tient dans les 300 caractères du serveur', () {
      final c = Changement.memos(
        parcelleId: maison,
        memos: Memo.values.toSet(),
        logements: 99,
        fusion: immeuble,
        texte: 'é' * Changement.texteMax,
        t: 1,
      );
      expect(c.valeur.runes.length, lessThanOrEqualTo(300));
    });
  });

  test('message d\'une maison et d\'un logement : enregistré, partagé, relu', () async {
    final fabrique = newDatabaseFactoryMemory();
    final (c, _) = await controleur(fabrique: fabrique);
    final envoyes = <Changement>[];
    c.surChangementsLocaux = envoyes.addAll;

    expect(await c.changerTexte(maison, '  Code portail 1234  '), isTrue);
    expect(c.texteDe(maison), 'Code portail 1234');
    expect(await c.changerTexte(l(2), 'Sonner fort'), isTrue);
    expect(envoyes.map((e) => (e.parcelleId, e.texte)), [(maison, 'Code portail 1234'), (l(2), 'Sonner fort')]);
    expect(c.toutPourSynchro().where((e) => e.texte != null), hasLength(2));

    // Trop long : coupé.
    await c.changerTexte(l(3), 'a' * 500);
    expect(c.texteDe(l(3)), hasLength(Changement.texteMax));

    final (relu, _) = await controleur(fabrique: fabrique);
    expect(relu.texteDe(maison), 'Code portail 1234');
    expect(relu.texteDe(l(2)), 'Sonner fort');

    // Effacé.
    await c.changerTexte(l(2), '');
    expect(c.texteDe(l(2)), '');
  });

  test('messages reçus des autres téléphones', () async {
    final (c, _) = await controleur();
    await c.appliquerDistants([
      Changement.memos(parcelleId: l(1), memos: const {}, texte: 'Interphone en panne', t: 10),
      Changement.memos(parcelleId: maison, memos: const {Memo.chien}, texte: 'Grand portail', t: 10),
    ]);
    expect(c.texteDe(l(1)), 'Interphone en panne');
    expect(c.texteDe(maison), 'Grand portail');
    expect(c.memosDe(maison), {Memo.chien});
    await c.appliquerDistants([Changement.memos(parcelleId: l(1), memos: const {}, t: 20)]);
    expect(c.texteDe(l(1)), '');
  });

  test('sauvegarde : les messages sont exportés puis réimportés', () async {
    final (source, _) = await controleur();
    await source.changerTexte(maison, 'Code 12');
    await source.changerTexte(l(3), 'Au fond du couloir');
    final fichier = source.contenuExport(DateTime.utc(2026, 12, 6));
    final (cible, _) = await controleur();
    await cible.importer(cible.lireImport(fichier));
    expect(cible.texteDe(maison), 'Code 12');
    expect(cible.texteDe(l(3)), 'Au fond du couloir');
  });

  test('sauvegarde modifiée à la main : un message trop long est coupé', () async {
    final (source, _) = await controleur();
    await source.changerTexte(maison, 'court');
    final fichier = source.contenuExport(DateTime.utc(2026, 12, 6)).replaceFirst('court', 'é' * 500);
    final (cible, _) = await controleur();
    await cible.importer(cible.lireImport(fichier));
    expect(cible.texteDe(maison).runes.length, Changement.texteMax);
  });

  testWidgets('écrire un message dans la feuille des mémos', (tester) async {
    late TourneeController c;
    await tester.runAsync(() async => c = (await controleur()).$1);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => ouvrirFeuilleMemos(context, c, l(2), titre: 'logement n°2', etiquettes: false),
              child: const Text('ouvrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-chien')), findsNothing); // logement : message seulement
    await tester.enterText(find.byKey(const Key('champ-message')), 'Sonner deux fois');
    await tester.tap(find.byKey(const Key('memos-termine')));
    await tester.runAsync(() async {
      await tester.pumpAndSettle();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(c.texteDe(l(2)), 'Sonner deux fois');
  });
}
