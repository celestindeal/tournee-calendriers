import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:sembast_web/sembast_web.dart';

import 'app.dart';
import 'config.dart';
import 'data/logements_source.dart';
import 'data/parcelles_source.dart';
import 'data/secteurs_source.dart';
import 'data/tournee_repository.dart';
import 'journal.dart';
import 'platform/gps.dart';
import 'platform/navigateur.dart';
import 'platform/systeme.dart';
import 'state/position_controller.dart';
import 'state/tournee_controller.dart';
import 'synchro/serveur_synchro.dart';
import 'synchro/synchro_controller.dart';

void main() {
  // Toutes les erreurs vont dans le journal de la page Diagnostic.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    Journal.instance.ajouter(details.exceptionAsString(), details.stack);
  };
  PlatformDispatcher.instance.onError = (erreur, pile) {
    Journal.instance.ajouter(erreur, pile);
    return false;
  };

  final plateforme = PlateformeNavigateur();
  // iPhone ou Android : adapte les explications et les choix proposés.
  systemeCourant = Systeme.detecter(plateforme.navigateur);

  runApp(
    TourneeApp(
      demarrer: _demarrer,
      plateforme: plateforme,
      position: PositionController(source: fluxGeolocator),
    ),
  );
}

Future<TourneeController> _demarrer() async {
  // Sans attendre : la réponse ne bloque pas le démarrage.
  demanderStockagePersistant();

  final jeu = await ParcellesSource().charger();
  // IndexedDB du navigateur (sur l'iPhone : propre à l'app de l'écran d'accueil).
  // Base séparée pour l'environnement de test (voir config.dart).
  final repo = await TourneeRepository.ouvrir(databaseFactoryWeb, nom: nomBase);
  // Contours des tournées des pompiers (assets/data/tournees.json).
  final secteurs = await SecteursSource().charger();
  // Nombre de logements des immeubles (assets/data/logements.json, BD TOPO).
  final logements = await LogementsSource().charger();
  final controller = TourneeController(repo: repo, jeu: jeu, secteurs: secteurs, logements: logements);
  await controller.charger();
  // Synchronisation entre téléphones, intégrée à l'app quand GitHub la construit
  // avec l'adresse du serveur et la clé (voir config.dart).
  // Tables séparées pour l'environnement de test.
  final synchro = SynchroController(
    repo: repo,
    tournee: controller,
    fabriqueServeur: (c) => ServeurPocketBase(
      adresse: c.adresse,
      cle: c.cle,
      prefixeTables: estProduction ? '' : 'test_',
      appareil: c.appareil,
    ),
  );
  await synchro.charger(integree: synchroIntegree ? (adresse: synchroAdresse, cle: synchroCle) : null);
  return controller;
}
