import 'statut.dart';

/// Nombre de logements des parcelles qui en ont plusieurs (immeubles), lu dans
/// `assets/data/logements.json` (généré par tool/preparer_logements.dart à
/// partir de la BD TOPO de l'IGN). Ce n'est qu'une valeur de départ : les
/// pompiers la corrigent dans l'app.
///
/// Chaque logement d'un immeuble a son propre statut, enregistré et partagé
/// comme celui d'une maison, sous l'identifiant « parcelle~numéro »
/// (ex. « 422340000B1353~3 »).
class Logements {
  const Logements({this.parParcelle = const {}, this.source});

  /// Lit `{"format": 1, "source": "…", "logements": {"<parcelle>": 8, …}}`.
  factory Logements.depuisJson(Map<String, dynamic> json) {
    if (json['format'] != 1) throw FormatException('Fichier de logements au format ${json['format']} (attendu : 1)');
    return Logements(
      parParcelle: {
        for (final MapEntry(:key, :value) in (json['logements'] as Map).entries)
          if (value is int && value >= 2 && estPossible(key as String)) key: value.clamp(2, maximum),
      },
      source: json['source'] as String?,
    );
  }

  /// Nombre de logements des parcelles qui en ont au moins 2.
  final Map<String, int> parParcelle;

  /// Mention de la source à afficher, ou `null`.
  final String? source;

  /// Nombre maximal de logements d'une parcelle.
  static const maximum = 99;

  static const _separateur = '~';
  static final _cadastral = RegExp(r'^\d{8}[0-9A-Z]{2}\d{4}$');

  /// Seules les vraies parcelles cadastrales (« 422340000B1353 ») peuvent avoir
  /// plusieurs logements (pas les bâtiments hors parcelle « bat-… »).
  static bool estPossible(String parcelleId) => _cadastral.hasMatch(parcelleId);

  /// Identifiant du logement [numero] (à partir de 1) de la parcelle.
  static String id(String parcelleId, int numero) => '$parcelleId$_separateur$numero';

  /// Parcelle et numéro d'un identifiant de logement, ou `null` si ce n'en est pas un.
  static ({String parcelleId, int numero})? lire(String id) {
    final i = id.indexOf(_separateur);
    if (i <= 0) return null;
    final numero = int.tryParse(id.substring(i + 1));
    final parcelleId = id.substring(0, i);
    if (numero == null || numero < 1 || numero > maximum || !estPossible(parcelleId)) return null;
    return (parcelleId: parcelleId, numero: numero);
  }

  /// Statut d'un immeuble sur la carte, d'après ceux de ses logements :
  /// - un seul logement à repasser suffit : tout l'immeuble est « à repasser » ;
  /// - tous non concernés : « non concerné » ;
  /// - tous faits (ou non concernés) : « acheté » (« refus » si aucun achat) ;
  /// - sinon (commencé, ou rien encore) : « non visité » (il reste à faire).
  static Statut statutImmeuble(Iterable<Statut> statuts) {
    var achat = false, fait = false, reste = false;
    for (final s in statuts) {
      switch (s) {
        case Statut.aRepasser:
          return Statut.aRepasser;
        case Statut.achete:
          achat = fait = true;
        case Statut.refus:
          fait = true;
        case Statut.nonVisite:
          reste = true;
        case Statut.nonConcerne:
          break;
      }
    }
    if (reste) return Statut.nonVisite;
    if (!fait) return Statut.nonConcerne;
    return achat ? Statut.achete : Statut.refus;
  }
}

/// Compte des logements d'un immeuble par statut.
class ResumeImmeuble {
  ResumeImmeuble(Iterable<Statut> statuts) {
    for (final s in statuts) {
      nombre++;
      switch (s) {
        case Statut.achete || Statut.refus:
          faits++;
        case Statut.aRepasser:
          aRepasser++;
        case Statut.nonConcerne:
          nonConcernes++;
        case Statut.nonVisite:
          nonVisites++;
      }
    }
  }

  int nombre = 0;
  int faits = 0;
  int aRepasser = 0;
  int nonConcernes = 0;
  int nonVisites = 0;

  /// Commencé mais pas fini (et rien à repasser) : affiché « en cours » sur la carte.
  bool get enCours => aRepasser == 0 && nonVisites > 0 && nonVisites < nombre;

  /// « 5 faits · 1 à repasser · 2 à faire »
  String get texte => [
        if (faits > 0) '$faits fait${faits > 1 ? 's' : ''}',
        if (aRepasser > 0) '$aRepasser à repasser',
        if (nonVisites > 0) '$nonVisites à faire',
        if (nonConcernes > 0) '$nonConcernes non concerné${nonConcernes > 1 ? 's' : ''}',
      ].join(' · ');
}
