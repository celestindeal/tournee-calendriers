/// La tournée en cours : une campagne par année.
///
/// Elle est la même sur tous les téléphones : celui qui commence une nouvelle
/// campagne (ou revient à la précédente) l'écrit sur le serveur, les autres
/// suivent. Le choix le plus récent ([choisieLe]) gagne.
class Campagne {
  /// [annee] : par défaut, l'année de début (heure locale).
  /// [numero] : par défaut, l'année (campagnes d'avant décembre 2026).
  /// [choisieLe] : par défaut, la date de début.
  Campagne({required this.debut, required this.versionCarte, int? annee, int? numero, DateTime? choisieLe})
    : annee = annee ?? debut.toLocal().year,
      numero = numero ?? annee ?? debut.toLocal().year,
      choisieLe = choisieLe ?? debut;

  static Campagne? depuisStockage(Map<String, Object?> valeur) {
    final debut = valeur['debut'];
    final version = valeur['versionBatiments'];
    final annee = valeur['annee'];
    final numero = valeur['numero'];
    final choisie = valeur['choisie'];
    if (debut is! int || version is! String) return null;
    return Campagne(
      debut: DateTime.fromMillisecondsSinceEpoch(debut, isUtc: true),
      versionCarte: version,
      // Les campagnes enregistrées avant le 11/11/2026 n'ont pas d'année.
      annee: annee is int ? annee : null,
      // Avant décembre 2026 : ni numéro (= l'année) ni date de choix (= le début).
      numero: numero is int ? numero : null,
      choisieLe: choisie is int ? DateTime.fromMillisecondsSinceEpoch(choisie, isUtc: true) : null,
    );
  }

  /// Date jamais choisie : campagne créée d'office au premier lancement, que
  /// celle des autres téléphones remplace dès la première synchronisation.
  static final jamaisChoisie = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  final DateTime debut;

  /// Année de la campagne (« Campagne 2026 »).
  final int annee;

  /// Numéro de la campagne sur le serveur. Il ne fait qu'augmenter (le
  /// serveur refuse qu'un statut d'une campagne plus ancienne remplace celui
  /// d'une plus récente) : 2026, puis 12027 pour 2027, puis 22026 si l'on
  /// revient à 2026, etc. Les 4 derniers chiffres sont l'année.
  final int numero;

  /// Date à laquelle un téléphone a commencé cette campagne (ou y est revenu).
  final DateTime choisieLe;

  /// Version de la carte (fichier de parcelles) utilisée pendant cette campagne.
  final String versionCarte;

  /// Numéro de la campagne [annee] qui suit (ou remplace) celle-ci.
  int numeroSuivant(int annee) => (numero ~/ 10000 + 1) * 10000 + annee;

  Campagne copie({DateTime? choisieLe}) =>
      Campagne(debut: debut, versionCarte: versionCarte, annee: annee, numero: numero, choisieLe: choisieLe);

  Map<String, Object> versStockage() => {
    'debut': debut.millisecondsSinceEpoch,
    'versionBatiments': versionCarte,
    'annee': annee,
    'numero': numero,
    'choisie': choisieLe.millisecondsSinceEpoch,
  };

  @override
  bool operator ==(Object other) =>
      other is Campagne &&
      other.debut.isAtSameMomentAs(debut) &&
      other.versionCarte == versionCarte &&
      other.annee == annee &&
      other.numero == numero &&
      other.choisieLe.isAtSameMomentAs(choisieLe);

  @override
  int get hashCode =>
      Object.hash(debut.millisecondsSinceEpoch, versionCarte, annee, numero, choisieLe.millisecondsSinceEpoch);
}
