import 'dart:convert';

import 'package:flutter/services.dart';

import '../journal.dart';
import '../models/logements.dart';

/// Charge le nombre de logements des immeubles embarqué dans l'app.
class LogementsSource {
  LogementsSource({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  /// Doit correspondre à la déclaration `assets:` de pubspec.yaml.
  static const chemin = 'assets/data/logements.json';

  final AssetBundle _bundle;

  /// Fichier absent ou illisible : aucun immeuble (l'app marche quand même,
  /// les pompiers peuvent indiquer les logements à la main).
  Future<Logements> charger() async {
    try {
      return Logements.depuisJson(jsonDecode(await _bundle.loadString(chemin)) as Map<String, dynamic>);
    } catch (e) {
      Journal.instance.ajouter('Logements des immeubles non chargés : $e');
      return const Logements();
    }
  }
}
