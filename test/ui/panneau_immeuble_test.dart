import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tournee_calendriers/models/statut.dart';
import 'package:tournee_calendriers/state/tournee_controller.dart';
import 'package:tournee_calendriers/ui/panneau_immeuble.dart';
import 'package:tournee_calendriers/ui/panneau_statut.dart';

import '../state/immeubles_test.dart' show controleur, immeuble, maison;

void main() {
  Future<TourneeController> afficher(WidgetTester tester, String id) async {
    late TourneeController c;
    await tester.runAsync(() async => (c, _) = await controleur());
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: ListenableBuilder(
            listenable: c,
            builder: (context, _) => c.estImmeuble(id)
                ? PanneauImmeuble(key: const Key('immeuble'), controller: c, parcelle: c.parcelle(id)!)
                : PanneauStatut(controller: c, parcelle: c.parcelle(id)!),
          ),
        ),
      ),
    ));
    return c;
  }

  Color couleurCase(WidgetTester tester, int n) {
    final boite = tester.widget<Container>(
      find.descendant(of: find.byKey(Key('logement-$n')), matching: find.byType(Container)),
    );
    return (boite.decoration! as BoxDecoration).color!;
  }

  testWidgets('une case par logement ; le statut passe au logement suivant', (tester) async {
    final c = await afficher(tester, immeuble);
    expect(find.byKey(const Key('logement-3')), findsOneWidget);
    expect(find.byKey(const Key('logement-4')), findsNothing);
    expect(find.textContaining('Logement n°1 :', findRichText: true), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('bouton-achete')));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(c.statutLogement(immeuble, 1), Statut.achete);
    expect(couleurCase(tester, 1), Statut.achete.couleur);
    // Le panneau reste ouvert, sur le logement 2.
    expect(find.textContaining('Logement n°2 :', findRichText: true), findsOneWidget);

    // Choisir le logement 3 et le mettre à repasser.
    await tester.tap(find.byKey(const Key('logement-3')));
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('bouton-aRepasser')));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(c.statutDe(immeuble), Statut.aRepasser);
    expect(find.textContaining('1 fait · 1 à repasser · 1 à faire'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('+ et − changent le nombre de logements', (tester) async {
    final c = await afficher(tester, immeuble);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('logements-plus')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(c.nbLogements(immeuble), 4);
    expect(find.byKey(const Key('logement-4')), findsOneWidget);
  });

  testWidgets('une maison peut devenir un immeuble', (tester) async {
    final c = await afficher(tester, maison);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('bouton-plusieurs-logements')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(c.nbLogements(maison), 2);
    expect(find.byKey(const Key('immeuble')), findsOneWidget);
    expect(find.byKey(const Key('logement-2')), findsOneWidget);
  });
}
