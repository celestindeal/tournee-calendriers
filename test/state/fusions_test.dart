import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:tournee_calendriers/data/tournee_repository.dart';
import 'package:tournee_calendriers/models/statut.dart';
import 'package:tournee_calendriers/state/tournee_controller.dart';
import 'package:tournee_calendriers/synchro/changement.dart';
import 'package:tournee_calendriers/ui/fusion.dart';

import '../outils.dart';

/// Contrôleur sur le petit jeu de test (parcelles « a », « b », « c »).
Future<TourneeController> controleur(DatabaseFactory fabrique) async {
  final c = TourneeController(repo: await TourneeRepository.ouvrir(fabrique), jeu: jeuDeTest());
  await c.charger();
  return c;
}

void main() {
  test('deux parcelles fusionnées : une seule maison, une seule couleur', () async {
    final fabrique = newDatabaseFactoryMemory();
    final c = await controleur(fabrique);
    final envoyes = <Changement>[];
    c.surChangementsLocaux = envoyes.addAll;
    expect(c.avancement.total, 3);

    await c.changerStatut('b', Statut.achete);
    expect(await c.fusionner('a', 'b'), isTrue);
    expect(c.estFusionnee('b'), isTrue);
    expect(c.rattacheesA('a'), ['b']);
    // La principale prend le statut de la parcelle rattachée (elle n'en avait pas).
    expect(c.statutDe('a'), Statut.achete);
    expect(c.statutDe('b'), Statut.achete);
    expect(c.avancement.total, 2);
    expect(c.avancement.faits, 1);
    // Toucher la parcelle rattachée ouvre la principale.
    c.selectionner('b');
    expect(c.selection?.id, 'a');
    // Partagé avec les autres téléphones, comme les mémos.
    expect(envoyes.where((e) => e.parcelleId == 'b').last.fusion, 'a');

    // Relu au redémarrage.
    final relu = await controleur(fabrique);
    expect(relu.rattacheesA('a'), ['b']);
    expect(relu.avancement.total, 2);
  });

  test('défusionner : chaque parcelle retrouve son propre statut', () async {
    final c = await controleur(newDatabaseFactoryMemory());
    await c.changerStatut('a', Statut.aRepasser);
    await c.changerStatut('b', Statut.refus);
    await c.fusionner('a', 'b');
    expect(c.statutDe('b'), Statut.aRepasser);
    expect(await c.defusionner('a'), isTrue);
    expect(c.estFusionnee('b'), isFalse);
    expect(c.statutDe('b'), Statut.refus);
    expect(c.statutDe('a'), Statut.aRepasser);
    expect(c.avancement.total, 3);
  });

  test('fusionner un groupe déjà fusionné : tout passe sur la nouvelle principale', () async {
    final c = await controleur(newDatabaseFactoryMemory());
    await c.fusionner('a', 'b');
    await c.fusionner('c', 'b'); // « b » désigne le groupe de « a »
    expect(c.rattacheesA('c'), ['a', 'b']);
    expect(c.avancement.total, 1);
    expect(await c.fusionner('c', 'a'), isFalse); // déjà ensemble
  });

  test('choisir la voisine en la touchant sur la carte', () async {
    final c = await controleur(newDatabaseFactoryMemory());
    c.selectionner('a');
    c.commencerFusion('a');
    expect(c.fusionEnCours, 'a');
    expect(c.selection, isNull);
    await c.toucher('c');
    expect(c.fusionEnCours, isNull);
    expect(c.rattacheesA('a'), ['c']);
    expect(c.selection?.id, 'a');

    c.commencerFusion('b');
    c.annulerFusion();
    await c.toucher('b');
    expect(c.selection?.id, 'b');
    expect(c.rattacheesA('b'), isEmpty);
  });

  test('fusions reçues des autres téléphones, puis défaites', () async {
    final c = await controleur(newDatabaseFactoryMemory());
    await c.appliquerDistants([Changement.memos(parcelleId: 'c', memos: const {}, fusion: 'a', t: 10)]);
    expect(c.rattacheesA('a'), ['c']);
    await c.appliquerDistants([Changement.memos(parcelleId: 'c', memos: const {}, t: 20)]);
    expect(c.estFusionnee('c'), isFalse);
  });

  test('sauvegarde : les fusions sont exportées puis réimportées', () async {
    final source = await controleur(newDatabaseFactoryMemory());
    await source.fusionner('a', 'c');
    final fichier = source.contenuExport(DateTime.utc(2026, 12, 6));
    final cible = await controleur(newDatabaseFactoryMemory());
    await cible.importer(cible.lireImport(fichier));
    expect(cible.rattacheesA('a'), ['c']);
  });

  testWidgets('menu de la fiche : fusionner puis défusionner', (tester) async {
    late TourneeController c;
    await tester.runAsync(() async => c = await controleur(newDatabaseFactoryMemory()));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (context, _) => Column(
            children: [
              MenuParcelle(controller: c, parcelleId: 'a'),
              if (c.fusionEnCours case final p?) BandeauFusion(controller: c, principale: p),
              Text(texteFusion(c, 'a') ?? 'seule'),
            ],
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('menu-parcelle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('defusionner')), findsNothing);
    await tester.tap(find.byKey(const Key('fusionner')));
    await tester.pumpAndSettle();
    expect(c.fusionEnCours, 'a');
    expect(find.textContaining('Touchez la maison à fusionner'), findsOneWidget);

    await tester.runAsync(() => c.toucher('b'));
    await tester.pumpAndSettle();
    expect(find.text('fusionnée avec 1 parcelle'), findsOneWidget);

    await tester.tap(find.byKey(const Key('menu-parcelle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('defusionner')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('confirmer-defusion')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(c.rattacheesA('a'), isEmpty);
    expect(find.text('seule'), findsOneWidget);
  });
}
