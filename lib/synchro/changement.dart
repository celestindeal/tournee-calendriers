import '../models/memo.dart';
import '../models/statut.dart';

enum TypeChangement { statut, memos }

/// Une modification d'une maison, échangée avec le serveur : le statut d'une
/// campagne, ou les mémos. Comme sur le téléphone : un id, une valeur, une
/// date (RGPD). Entre deux versions, la plus récente ([t]) gagne.
class Changement {
  Changement.statut({required this.parcelleId, required int this.campagne, required Statut statut, required this.t})
    : type = TypeChangement.statut,
      valeur = statut.name;

  /// Mémos de la parcelle et, si les pompiers l'ont corrigé, son nombre de
  /// logements ([logements]), ajouté en « logements=8 » après les mémos (les
  /// versions de l'app qui ne le connaissent pas l'ignorent).
  /// [fusion] : parcelle principale à laquelle celle-ci est rattachée,
  /// ajoutée en « fusion=422340000B1353 ».
  /// [texte] : message écrit par les pompiers, toujours en dernier
  /// (« texte=Code portail 1234 ») car il peut contenir des virgules.
  Changement.memos({
    required this.parcelleId,
    required Set<Memo> memos,
    int? logements,
    String? fusion,
    String? texte,
    required this.t,
  }) : type = TypeChangement.memos,
       campagne = null,
       valeur = [
         ...Memo.versNoms(memos),
         if (logements != null) '$_prefixeLogements$logements',
         if (fusion != null) '$_prefixeFusion$fusion',
         if (texte != null && texte.isNotEmpty) '$_prefixeTexte$texte',
       ].join(',');

  /// La campagne en cours, commune à tous les téléphones : une fiche à part
  /// dans la table des mémos (les versions de l'app qui ne la connaissent pas
  /// l'ignorent, comme une maison absente de leur carte).
  Changement.campagne({required int numero, required int annee, required DateTime debut, required this.t})
    : type = TypeChangement.memos,
      parcelleId = idCampagne,
      campagne = null,
      valeur = 'numero=$numero,annee=$annee,debut=${debut.millisecondsSinceEpoch}';

  /// Identifiant de la fiche de la campagne en cours.
  static const idCampagne = 'campagne';

  /// Vrai pour la fiche de la campagne en cours.
  bool get estCampagne => type == TypeChangement.memos && parcelleId == idCampagne;

  /// Numéro, année et début de la campagne (fiche de la campagne seulement),
  /// ou `null` si illisible.
  ({int numero, int annee, DateTime debut})? get campagneCourante {
    if (!estCampagne) return null;
    final champs = {
      for (final morceau in valeur.split(','))
        if (morceau.split('=') case [final cle, final v]) cle: int.tryParse(v),
    };
    final (numero, annee, debut) = (champs['numero'], champs['annee'], champs['debut']);
    if (numero == null || annee == null || debut == null || numero % 10000 != annee) return null;
    return (numero: numero, annee: annee, debut: DateTime.fromMillisecondsSinceEpoch(debut, isUtc: true));
  }

  static const _prefixeLogements = 'logements=';
  static const _prefixeFusion = 'fusion=';
  static const _prefixeTexte = 'texte=';

  /// Longueur maximale d'un message : avec les mémos, le nombre de logements
  /// et la fusion, la fiche tient dans les 300 caractères du serveur.
  static const texteMax = 140;

  const Changement._(this.type, this.parcelleId, this.campagne, this.valeur, this.t);

  final TypeChangement type;
  final String parcelleId;

  /// Numéro de la campagne (statuts seulement, voir [Campagne.numero]).
  final int? campagne;

  /// Nom du statut, ou noms des mémos séparés par des virgules ('' = aucun).
  final String valeur;

  /// Date de la modification, en millisecondes depuis 1970 (UTC).
  final int t;

  /// Identifie ce qui est modifié (une valeur plus récente remplace l'autre).
  String get cle => type == TypeChangement.statut ? 's:$campagne:$parcelleId' : 'm:$parcelleId';

  /// Statut, ou `null` si le nom est inconnu (version plus récente de l'app).
  Statut? get statut => type == TypeChangement.statut ? Statut.depuisNom(valeur) : null;

  Set<Memo> get memos => _tete.isEmpty ? <Memo>{} : Memo.depuisNoms(_tete.split(','));

  /// Message écrit (mémos seulement), ou `null`.
  String? get texte {
    final i = _debutTexte;
    if (type != TypeChangement.memos || i < 0) return null;
    final t = valeur.substring(i + _prefixeTexte.length);
    return t.isEmpty ? null : t;
  }

  /// Position de « texte=… » dans [valeur], ou -1.
  int get _debutTexte {
    if (valeur.startsWith(_prefixeTexte)) return 0;
    final i = valeur.indexOf(',$_prefixeTexte');
    return i < 0 ? -1 : i + 1;
  }

  /// [valeur] sans le message écrit.
  String get _tete => switch (_debutTexte) {
    < 0 => valeur,
    0 => '',
    final i => valeur.substring(0, i - 1),
  };

  /// Nombre de logements corrigé (mémos seulement), ou `null`.
  int? get logements => switch (_morceau(_prefixeLogements)) {
    final v? => int.tryParse(v),
    null => null,
  };

  /// Parcelle principale à laquelle celle-ci est rattachée (mémos seulement), ou `null`.
  String? get fusion => switch (_morceau(_prefixeFusion)) {
    final v? when v.isNotEmpty => v,
    _ => null,
  };

  String? _morceau(String prefixe) {
    if (type != TypeChangement.memos) return null;
    for (final morceau in _tete.split(',')) {
      if (morceau.startsWith(prefixe)) return morceau.substring(prefixe.length);
    }
    return null;
  }

  DateTime get date => DateTime.fromMillisecondsSinceEpoch(t, isUtc: true);

  Map<String, Object?> versJson() => {
    'type': type.name,
    'id': parcelleId,
    if (campagne != null) 'campagne': campagne,
    'v': valeur,
    't': t,
  };

  /// `null` si l'enregistrement est illisible.
  static Changement? depuisJson(Map<String, Object?> json) {
    final type = TypeChangement.values.asNameMap()[json['type']];
    final id = json['id'];
    final v = json['v'];
    final t = json['t'];
    final campagne = json['campagne'];
    if (type == null || id is! String || v is! String || t is! int) return null;
    if (type == TypeChangement.statut && campagne is! int) return null;
    return Changement._(type, id, campagne as int?, v, t);
  }

  /// Construit un changement reçu du serveur (déjà vérifié par l'appelant).
  factory Changement.recu({
    required TypeChangement type,
    required String parcelleId,
    int? campagne,
    required String valeur,
    required int t,
  }) => Changement._(type, parcelleId, campagne, valeur, t);

  @override
  bool operator ==(Object other) =>
      other is Changement &&
      other.type == type &&
      other.parcelleId == parcelleId &&
      other.campagne == campagne &&
      other.valeur == valeur &&
      other.t == t;

  @override
  int get hashCode => Object.hash(type, parcelleId, campagne, valeur, t);

  @override
  String toString() => 'Changement($cle = $valeur @ $t)';
}
