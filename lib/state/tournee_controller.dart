import 'package:flutter/foundation.dart';

import '../data/export_service.dart';
import '../data/tournee_repository.dart';
import '../journal.dart';
import '../models/archive_campagne.dart';
import '../models/avancement.dart';
import '../models/campagne.dart';
import '../models/etat_parcelle.dart';
import '../models/filtre.dart';
import '../models/jeu_parcelles.dart';
import '../models/logements.dart';
import '../models/memo.dart';
import '../models/parcelle.dart';
import '../models/secteur.dart';
import '../models/statut.dart';
import '../synchro/changement.dart';
import '../synchro/synchro_controller.dart';
import 'migration.dart';

/// État de la tournée affiché par l'interface (docs/ARCHITECTURE.md §5.1).
///
/// Chaque changement met d'abord l'écran à jour (instantané), puis est écrit
/// dans la base. Si l'écriture échoue, l'ancien état est remis et
/// [derniereErreur] est renseignée.
class TourneeController extends ChangeNotifier {
  TourneeController({
    required this._repo,
    required this.jeu,
    this.secteurs = const [],
    this.logements = const Logements(),
    DateTime Function()? horloge,
  }) : _horloge = horloge ?? DateTime.now,
       _parId = {for (final b in jeu.parcelles) b.id: b},
       _secteurDeParcelle = {
         for (final p in jeu.parcelles)
           if (secteurs.where((s) => s.contient(p.centre)).firstOrNull case final s?) p.id: s.numero,
       };

  /// Nombre de campagnes terminées gardées (les plus anciennes sont effacées :
  /// on ne conserve pas l'historique des maisons indéfiniment, RGPD).
  static const campagnesArchiveesGardees = 2;

  final TourneeRepository _repo;
  final DateTime Function() _horloge;
  final Map<String, Parcelle> _parId;

  /// Les parcelles des communes de la tournée (lecture seule).
  final JeuParcelles jeu;

  /// Les tournées des pompiers (contours sur la carte), triées par numéro.
  final List<Secteur> secteurs;

  /// Nombre de logements des immeubles d'après la carte (BD TOPO).
  final Logements logements;

  /// Nombre de logements corrigé par les pompiers (gardé d'une campagne à l'autre).
  final Map<String, int> _logementsCorriges = {};

  /// Mentions des sources des données (cadastre, adresses, logements).
  List<String> get sources => [...jeu.sources, ?logements.source];

  /// Numéro de la tournée de chaque parcelle (absente = hors des tournées).
  final Map<String, int> _secteurDeParcelle;

  /// États enregistrés. Peut contenir des ids absents de [jeu] (ancienne version
  /// de la carte) : ils sont conservés mais pas comptés.
  final Map<String, EtatParcelle> _etats = {};

  /// Mémos par parcelle (gardés d'une campagne à l'autre).
  final Map<String, Set<Memo>> _memos = {};

  /// Date de la dernière modification des mémos de chaque parcelle.
  final Map<String, DateTime> _datesMemos = {};

  /// Synchronisation entre téléphones (null tant qu'elle n'est pas branchée).
  SynchroController? synchro;

  /// Appelé après chaque modification enregistrée sur ce téléphone (pour
  /// l'envoyer aux autres). Pas appelé pour ce qui vient des autres téléphones.
  void Function(List<Changement>)? surChangementsLocaux;

  /// Campagnes terminées, de la plus récente à la plus ancienne.
  List<ArchiveCampagne> _archives = const [];

  String? _selectionId;
  Campagne? _campagne;
  String? _derniereErreur;
  DateTime? _dernierExport;
  bool _peutAnnulerImport = false;
  Filtre _filtre = Filtre.toutes;

  Campagne? get campagne => _campagne;
  List<ArchiveCampagne> get archives => _archives;

  /// Date du dernier export réussi, ou `null` si jamais exporté.
  DateTime? get dernierExport => _dernierExport;

  /// Une copie d'avant le dernier import existe : on peut l'annuler.
  bool get peutAnnulerImport => _peutAnnulerImport;

  /// Nombre de statuts enregistrés (y compris ceux absents de la carte actuelle).
  int get nbEtatsEnregistres => _etats.length;

  /// Statuts enregistrés pour des parcelles absentes de la carte actuelle.
  int get nbEtatsInconnus => _etats.keys.where((id) => !_idConnu(id)).length;

  /// Parcelle de la carte, ou logement d'une parcelle de la carte.
  bool _idConnu(String id) {
    if (_parId.containsKey(id)) return true;
    final logement = Logements.lire(id);
    return logement != null && _parId.containsKey(logement.parcelleId);
  }

  /// Nombre de parcelles qui ont au moins un mémo.
  int get nbParcellesAvecMemos => _memos.length;

  /// Message à afficher une fois (puis appeler [effacerErreur]).
  String? get derniereErreur => _derniereErreur;

  /// Nombre d'anciens statuts (suivi par bâtiment) reportés sur leur parcelle
  /// au dernier chargement (0 en temps normal).
  int get statutsReportes => _statutsReportes;
  int _statutsReportes = 0;

  /// Lit les statuts, mémos et campagnes enregistrés. Crée la campagne au tout
  /// premier lancement. Reporte une fois pour toutes les statuts de l'ancien
  /// suivi par bâtiment sur leur parcelle (une copie est gardée dans la base).
  Future<void> charger() async {
    var etats = await _repo.lireEtats();
    final migration = reporterSurParcelles(
      etats,
      idsParcelles: _parId.keys.toSet(),
      parcelleDeLAncienId: jeu.parcelleDeLAncienId,
    );
    _statutsReportes = migration.reportes;
    if (migration.reportes > 0) {
      await _repo.enregistrerSauvegardeAvantParcelles(
        ExportService.exporter(etats: etats.values, versionCarte: 'suivi-par-batiment', maintenant: _horloge()),
      );
      await _repo.remplacerTout(migration.etats.values);
      etats = migration.etats;
      Journal.instance.ajouter('${migration.reportes} statut(s) de bâtiments reportés sur leur parcelle');
    }
    _etats
      ..clear()
      ..addAll(etats);
    _memos
      ..clear()
      ..addAll(await _repo.lireMemos());
    _datesMemos
      ..clear()
      ..addAll(await _repo.lireDatesMemos());
    _logementsCorriges
      ..clear()
      ..addAll(await _repo.lireNbLogements());
    _fusions
      ..clear()
      ..addAll(await _repo.lireFusions());
    _textes
      ..clear()
      ..addAll(await _repo.lireTextes());
    _archives = await _repo.lireArchives();
    _campagne = await _repo.lireCampagne();
    if (_campagne == null) {
      // Créée d'office : celle des autres téléphones la remplacera.
      _campagne = Campagne(debut: _horloge().toUtc(), versionCarte: jeu.version, choisieLe: Campagne.jamaisChoisie);
      await _repo.enregistrerCampagne(_campagne!);
    }
    _dernierExport = await _repo.lireDernierExport();
    _peutAnnulerImport = await _repo.lireSauvegardeAvantImport() != null;
    final numero = await _repo.lireMaTournee();
    _maTournee = secteurs.where((s) => s.numero == numero).firstOrNull;
    _toutesLesTournees = await _repo.lireToutesLesTournees();
    notifyListeners();
  }

  // --- Ma tournée (secteur affiché) -------------------------------------

  /// La tournée choisie sur ce téléphone, ou `null` (toute la carte).
  /// Sert seulement à l'affichage : on peut cocher les maisons des autres.
  Secteur? get maTournee => _maTournee;
  Secteur? _maTournee;

  Future<void> choisirMaTournee(Secteur? secteur) async {
    _maTournee = secteur;
    notifyListeners();
    await _repo.enregistrerMaTournee(secteur?.numero);
  }

  /// Contours et numéros de toutes les tournées affichés sur la carte
  /// (choix gardé sur ce téléphone).
  bool get toutesLesTournees => _toutesLesTournees;
  bool _toutesLesTournees = false;

  Future<void> afficherToutesLesTournees(bool afficher) async {
    if (afficher == _toutesLesTournees) return;
    _toutesLesTournees = afficher;
    notifyListeners();
    await _repo.enregistrerToutesLesTournees(afficher);
  }

  /// Numéro de la tournée de la parcelle, ou `null` si elle n'est dans aucune.
  int? tourneeDe(String parcelleId) => _secteurDeParcelle[parcelleId];

  /// Vrai si aucune tournée n'est choisie, ou si la parcelle est dans la mienne.
  bool estDansMaTournee(String parcelleId) =>
      _maTournee == null || _secteurDeParcelle[parcelleId] == _maTournee!.numero;

  /// Nombre de maisons de chaque tournée.
  int nbMaisonsDe(Secteur secteur) =>
      _secteurDeParcelle.entries.where((e) => e.value == secteur.numero && !estFusionnee(e.key)).length;

  // --- Statuts ----------------------------------------------------------

  /// Statut d'une maison, ou d'un immeuble d'après ses logements (voir
  /// [Logements.statutImmeuble] : commencé mais pas fini = « non visité »).
  /// Une parcelle rattachée par une fusion a le statut de sa parcelle principale.
  Statut statutDe(String parcelleId) {
    final id = principaleDe(parcelleId);
    return estImmeuble(id) ? Logements.statutImmeuble(statutsLogements(id)) : _etats[id]?.statut ?? Statut.nonVisite;
  }

  // --- Parcelles fusionnées -------------------------------------------------
  //
  // Le cadastre n'est jamais modifié : une fusion dit seulement « cette parcelle
  // est rattachée à celle-là » (ex. deux maisons voisines devenues une seule).
  // Gardée d'une campagne à l'autre et partagée avec les autres téléphones,
  // comme les mémos. On peut toujours défusionner : chaque parcelle retrouve
  // alors son propre statut.

  /// Parcelle rattachée → parcelle principale.
  final Map<String, String> _fusions = {};

  /// La parcelle principale de la fusion (la parcelle elle-même si elle n'est pas rattachée).
  String principaleDe(String parcelleId) {
    final principale = _fusions[parcelleId];
    return principale != null && _parId.containsKey(principale) ? principale : parcelleId;
  }

  /// La parcelle est rattachée à une autre (elle ne compte pas à part).
  bool estFusionnee(String parcelleId) => principaleDe(parcelleId) != parcelleId;

  /// Parcelles rattachées à cette parcelle principale.
  List<String> rattacheesA(String principale) => [
    for (final MapEntry(:key, :value) in _fusions.entries)
      if (value == principale && _parId.containsKey(key)) key,
  ]..sort();

  /// Parcelle principale pour laquelle on attend qu'on touche la voisine à
  /// fusionner, ou `null`.
  String? get fusionEnCours => _fusionEnCours;
  String? _fusionEnCours;

  /// Attend qu'on touche sur la carte la parcelle à rattacher à [parcelleId].
  void commencerFusion(String parcelleId) {
    _fusionEnCours = principaleDe(parcelleId);
    _selectionId = null;
    notifyListeners();
  }

  void annulerFusion() {
    if (_fusionEnCours == null) return;
    _fusionEnCours = null;
    notifyListeners();
  }

  /// Une parcelle touchée sur la carte : on l'ouvre, ou, pendant une fusion,
  /// on la rattache à la parcelle principale.
  Future<void> toucher(String parcelleId) async {
    final principale = _fusionEnCours;
    if (principale == null) return selectionner(parcelleId);
    _fusionEnCours = null;
    await fusionner(principale, parcelleId);
    _selectionId = null;
    selectionner(principale);
    notifyListeners();
  }

  /// Rattache [autre] (et les parcelles déjà rattachées à elle) à [principale].
  /// Si la principale n'a pas encore de statut, elle prend celui de l'autre.
  Future<bool> fusionner(String principale, String autre) async {
    principale = principaleDe(principale);
    autre = principaleDe(autre);
    if (!_parId.containsKey(principale) || !_parId.containsKey(autre) || principale == autre) return false;
    final statutAutre = statutDe(autre);
    final ids = [autre, ...rattacheesA(autre)];
    final avant = {for (final id in ids) id: _fusions[id]};
    for (final id in ids) {
      _fusions[id] = principale;
    }
    notifyListeners();
    final quand = _horloge().toUtc();
    try {
      for (final id in ids) {
        await _enregistrerFiche(id, quand);
      }
    } catch (e) {
      avant.forEach(_appliquerFusion);
      _derniereErreur = 'La fusion n\'a pas pu être enregistrée. Réessayez.';
      Journal.instance.ajouter('Échec de la fusion de $autre avec $principale : $e');
      notifyListeners();
      return false;
    }
    if (statutDe(principale) == Statut.nonVisite && statutAutre != Statut.nonVisite && !estImmeuble(principale)) {
      return changerStatut(principale, statutAutre);
    }
    return true;
  }

  /// Défait la fusion : les parcelles rattachées à [principale] redeviennent
  /// des maisons à part, avec leur propre statut.
  Future<bool> defusionner(String principale) async {
    final ids = rattacheesA(principale);
    if (ids.isEmpty) return false;
    for (final id in ids) {
      _fusions.remove(id);
    }
    notifyListeners();
    final quand = _horloge().toUtc();
    try {
      for (final id in ids) {
        await _enregistrerFiche(id, quand);
      }
      return true;
    } catch (e) {
      for (final id in ids) {
        _fusions[id] = principale;
      }
      _derniereErreur = 'La fusion n\'a pas pu être défaite. Réessayez.';
      Journal.instance.ajouter('Échec de la défusion de $principale : $e');
      notifyListeners();
      return false;
    }
  }

  void _appliquerFusion(String parcelleId, String? principale) {
    _avancement = null;
    if (principale == null) {
      _fusions.remove(parcelleId);
    } else {
      _fusions[parcelleId] = principale;
    }
  }

  /// Écrit la fiche de la parcelle (mémos, logements corrigés, fusion) et la
  /// partage avec les autres téléphones.
  Future<void> _enregistrerFiche(String parcelleId, DateTime quand) async {
    await _repo.enregistrerMemos(
      parcelleId,
      memosDe(parcelleId),
      quand,
      logements: _logementsCorriges[parcelleId],
      fusion: _fusions[parcelleId],
      texte: _textes[parcelleId],
    );
    _datesMemos[parcelleId] = quand;
    _signaler([_changementFiche(parcelleId, quand)]);
  }

  // --- Immeubles (plusieurs logements sur la parcelle) --------------------

  /// Nombre de logements de la parcelle : corrigé par les pompiers, sinon
  /// celui de la carte (BD TOPO), sinon 1.
  int nbLogements(String parcelleId) => _logementsCorriges[parcelleId] ?? logements.parParcelle[parcelleId] ?? 1;

  /// La parcelle a plusieurs logements, suivis un par un.
  bool estImmeuble(String parcelleId) => nbLogements(parcelleId) >= 2;

  /// Statut d'un logement ([numero] à partir de 1). Tant qu'aucun logement n'a
  /// son propre statut, ils ont celui de la parcelle (saisi avant qu'elle
  /// devienne un immeuble).
  Statut statutLogement(String parcelleId, int numero) =>
      (_etats[Logements.id(parcelleId, numero)] ?? _etats[parcelleId])?.statut ?? Statut.nonVisite;

  /// Statuts des logements de l'immeuble, du n°1 au dernier.
  List<Statut> statutsLogements(String parcelleId) => [
    for (var n = 1; n <= nbLogements(parcelleId); n++) statutLogement(parcelleId, n),
  ];

  /// Compte des logements de l'immeuble par statut.
  ResumeImmeuble resumeImmeuble(String parcelleId) => ResumeImmeuble(statutsLogements(parcelleId));

  /// Immeuble commencé mais pas fini, sans rien à repasser (« en cours » sur la carte).
  bool estEnCours(String parcelleId) {
    final id = principaleDe(parcelleId);
    return estImmeuble(id) && resumeImmeuble(id).enCours;
  }

  /// Change le statut d'un logement. La première fois, le statut que la
  /// parcelle avait avant de devenir un immeuble est recopié sur tous ses
  /// logements (puis effacé de la parcelle).
  Future<bool> changerStatutLogement(String parcelleId, int numero, Statut statut) async {
    if (!_parId.containsKey(parcelleId) || numero < 1 || numero > nbLogements(parcelleId)) return false;
    if (!await _repartirSurLogements(parcelleId)) return false;
    return changerStatut(Logements.id(parcelleId, numero), statut);
  }

  /// Donne le même statut à tous les logements de l'immeuble.
  Future<bool> changerStatutImmeuble(String parcelleId, Statut statut) async {
    if (!_parId.containsKey(parcelleId)) return false;
    if (!await _repartirSurLogements(parcelleId)) return false;
    var ok = true;
    for (var n = 1; n <= nbLogements(parcelleId); n++) {
      if (statutLogement(parcelleId, n) != statut) ok = await changerStatut(Logements.id(parcelleId, n), statut) && ok;
    }
    return ok;
  }

  Future<bool> _repartirSurLogements(String parcelleId) async {
    final etat = _etats[parcelleId];
    if (etat == null) return true;
    for (var n = 1; n <= nbLogements(parcelleId); n++) {
      if (_etats.containsKey(Logements.id(parcelleId, n))) continue;
      if (!await changerStatut(Logements.id(parcelleId, n), etat.statut)) return false;
    }
    return changerStatut(parcelleId, Statut.nonVisite);
  }

  /// Corrige le nombre de logements de la parcelle (1 = une maison). Gardé
  /// d'une campagne à l'autre et partagé avec les autres téléphones, comme
  /// les mémos. Un immeuble qui redevient une maison prend le statut de ses
  /// logements.
  Future<bool> changerNbLogements(String parcelleId, int nombre) async {
    if (!_parId.containsKey(parcelleId) || !Logements.estPossible(parcelleId)) return false;
    nombre = nombre.clamp(1, Logements.maximum);
    if (nombre == nbLogements(parcelleId)) return true;
    final statutAvant = statutDe(parcelleId);
    final avant = _logementsCorriges[parcelleId];
    final corrige = nombre == (logements.parParcelle[parcelleId] ?? 1) ? null : nombre;
    _appliquerLogements(parcelleId, corrige);
    notifyListeners();
    final quand = _horloge().toUtc();
    try {
      await _repo.enregistrerMemos(
        parcelleId,
        memosDe(parcelleId),
        quand,
        logements: corrige,
        fusion: _fusions[parcelleId],
        texte: _textes[parcelleId],
      );
      _datesMemos[parcelleId] = quand;
      _signaler([_changementFiche(parcelleId, quand)]);
    } catch (e) {
      _appliquerLogements(parcelleId, avant);
      _derniereErreur = 'Le nombre de logements n\'a pas pu être enregistré. Réessayez.';
      Journal.instance.ajouter('Échec d\'enregistrement des logements de $parcelleId : $e');
      notifyListeners();
      return false;
    }
    if (nombre == 1 && statutAvant != Statut.nonVisite && _etats[parcelleId] == null) {
      return changerStatut(parcelleId, statutAvant);
    }
    return true;
  }

  void _appliquerLogements(String parcelleId, int? corrige) {
    _avancement = null;
    if (corrige == null) {
      _logementsCorriges.remove(parcelleId);
    } else {
      _logementsCorriges[parcelleId] = corrige;
    }
  }

  /// Mémos et nombre de logements corrigé de la parcelle, pour les autres téléphones.
  Changement _changementFiche(String parcelleId, DateTime quand) => Changement.memos(
    parcelleId: parcelleId,
    memos: memosDe(parcelleId),
    logements: _logementsCorriges[parcelleId],
    fusion: _fusions[parcelleId],
    texte: _textes[parcelleId],
    t: quand.millisecondsSinceEpoch,
  );

  /// L'état enregistré (statut et date), ou `null` si non visitée.
  EtatParcelle? etatDe(String parcelleId) => _etats[parcelleId];

  Parcelle? parcelle(String id) => _parId[id];

  /// La parcelle dont le panneau est ouvert, ou `null`.
  Parcelle? get selection => _selectionId == null ? null : _parId[_selectionId];

  /// Une parcelle rattachée ouvre sa parcelle principale.
  void selectionner(String? parcelleId) {
    final id = parcelleId != null && _parId.containsKey(parcelleId) ? principaleDe(parcelleId) : null;
    if (id == _selectionId) return;
    _selectionId = id;
    notifyListeners();
  }

  /// Avancement de ma tournée (ou de toute la carte si aucune n'est choisie).
  /// Chaque logement d'un immeuble compte pour un.
  /// Calculé une fois par changement (lu plusieurs fois à chaque image du
  /// compteur) : toute modification des données passe par [notifyListeners].
  Avancement get avancement => _avancement ??= _calculerAvancement();
  Avancement? _avancement;

  @override
  void notifyListeners() {
    _avancement = null;
    super.notifyListeners();
  }

  Avancement _calculerAvancement() {
    var nombre = 0;
    final statuts = <Statut>[];
    for (final p in jeu.parcelles) {
      if (!estDansMaTournee(p.id) || estFusionnee(p.id)) continue;
      if (estImmeuble(p.id)) {
        final liste = statutsLogements(p.id);
        nombre += liste.length;
        statuts.addAll(liste);
      } else {
        nombre++;
        if (_etats[p.id] case final e?) statuts.add(e.statut);
      }
    }
    return Avancement.calculer(nbParcelles: nombre, statuts: statuts);
  }

  /// Change le statut d'une parcelle et l'enregistre immédiatement (F2, F3, F4).
  /// Renvoie `false` si l'enregistrement a échoué (l'ancien statut est remis).
  /// [parcelleId] peut aussi être l'identifiant d'un logement (voir [Logements.id]).
  Future<bool> changerStatut(String parcelleId, Statut statut) async {
    if (!_idConnu(parcelleId)) return false;
    final ancien = _etats[parcelleId];
    final nouveau = EtatParcelle(parcelleId: parcelleId, statut: statut, modifieLe: _horloge().toUtc());
    _appliquer(parcelleId, nouveau);
    notifyListeners();
    try {
      await _repo.enregistrer(nouveau);
      _signaler([_changementStatut(nouveau)]);
      return true;
    } catch (e) {
      // Ne pas écraser un changement plus récent fait entre-temps.
      if (identical(_etats[parcelleId], nouveau) || (statut == Statut.nonVisite && !_etats.containsKey(parcelleId))) {
        _appliquer(parcelleId, ancien);
      }
      _derniereErreur = 'Le statut n\'a pas pu être enregistré. Réessayez.';
      Journal.instance.ajouter('Échec d\'enregistrement de $parcelleId : $e');
      notifyListeners();
      return false;
    }
  }

  void effacerErreur() => _derniereErreur = null;

  void _appliquer(String parcelleId, EtatParcelle? etat) {
    _avancement = null;
    if (etat == null || etat.statut == Statut.nonVisite) {
      _etats.remove(parcelleId);
    } else {
      _etats[parcelleId] = etat;
    }
  }

  // --- Mémos ------------------------------------------------------------

  Set<Memo> memosDe(String parcelleId) => _memos[parcelleId] ?? const {};

  /// Coche ou décoche un mémo et l'enregistre immédiatement.
  /// Renvoie `false` si l'enregistrement a échoué (l'ancien état est remis).
  Future<bool> basculerMemo(String parcelleId, Memo memo) async {
    if (!_parId.containsKey(parcelleId)) return false;
    final avant = memosDe(parcelleId);
    final apres = {...avant};
    if (!apres.remove(memo)) apres.add(memo);
    _appliquerMemos(parcelleId, apres);
    notifyListeners();
    final quand = _horloge().toUtc();
    try {
      await _repo.enregistrerMemos(
        parcelleId,
        apres,
        quand,
        logements: _logementsCorriges[parcelleId],
        fusion: _fusions[parcelleId],
        texte: _textes[parcelleId],
      );
      _datesMemos[parcelleId] = quand;
      _signaler([_changementFiche(parcelleId, quand)]);
      return true;
    } catch (e) {
      _appliquerMemos(parcelleId, avant);
      _derniereErreur = 'Le mémo n\'a pas pu être enregistré. Réessayez.';
      Journal.instance.ajouter('Échec d\'enregistrement des mémos de $parcelleId : $e');
      notifyListeners();
      return false;
    }
  }

  // --- Messages écrits ----------------------------------------------------

  /// Message écrit par parcelle ou par logement d'immeuble (« parcelle~3 »).
  /// Gardé d'une campagne à l'autre et partagé avec les autres téléphones.
  final Map<String, String> _textes = {};

  /// Message écrit de la parcelle ou du logement ('' = aucun).
  String texteDe(String id) => _textes[id] ?? '';

  /// Enregistre le message écrit ('' l'efface). Coupé à [Changement.texteMax] caractères.
  Future<bool> changerTexte(String id, String texte) async {
    if (!_idConnu(id)) return false;
    texte = String.fromCharCodes(texte.trim().runes.take(Changement.texteMax));
    final avant = _textes[id];
    if ((avant ?? '') == texte) return true;
    _appliquerTexte(id, texte);
    notifyListeners();
    try {
      await _enregistrerFiche(id, _horloge().toUtc());
      return true;
    } catch (e) {
      _appliquerTexte(id, avant);
      _derniereErreur = 'Le message n\'a pas pu être enregistré. Réessayez.';
      Journal.instance.ajouter('Échec d\'enregistrement du message de $id : $e');
      notifyListeners();
      return false;
    }
  }

  void _appliquerTexte(String id, String? texte) {
    if (texte == null || texte.isEmpty) {
      _textes.remove(id);
    } else {
      _textes[id] = texte;
    }
  }

  void _appliquerMemos(String parcelleId, Set<Memo> memos) {
    if (memos.isEmpty) {
      _memos.remove(parcelleId);
    } else {
      _memos[parcelleId] = memos;
    }
  }

  // --- Filtre d'affichage (F9) --------------------------------------------

  Filtre get filtre => _filtre;

  void changerFiltre(Filtre filtre) {
    if (filtre == _filtre) return;
    _filtre = filtre;
    // La maison sélectionnée peut disparaître de la carte : on ferme le panneau.
    if (_selectionId != null && !_filtre.garde(statutDe(_selectionId!))) _selectionId = null;
    notifyListeners();
  }

  /// Vrai si la parcelle est affichée avec le filtre actuel.
  bool estVisible(String parcelleId) => _filtre.garde(statutDe(parcelleId));

  // --- Campagnes (F11) ----------------------------------------------------

  /// Statut de la parcelle lors de la dernière campagne terminée, ou `null`.
  ({int annee, Statut statut})? statutPrecedent(String parcelleId) {
    if (_archives.isEmpty) return null;
    final derniere = _archives.first;
    var statut = derniere.statuts[parcelleId];
    // Immeuble suivi logement par logement l'an dernier : son statut d'ensemble.
    if (statut == null && estImmeuble(parcelleId)) {
      final logements = [
        for (var n = 1; n <= nbLogements(parcelleId); n++)
          derniere.statuts[Logements.id(parcelleId, n)] ?? Statut.nonVisite,
      ];
      if (logements.any((s) => s != Statut.nonVisite)) statut = Logements.statutImmeuble(logements);
    }
    return statut == null ? null : (annee: derniere.annee, statut: statut);
  }

  /// Statut du logement lors de la dernière campagne terminée, ou `null`.
  Statut? statutPrecedentLogement(String parcelleId, int numero) =>
      _archives.isEmpty ? null : _archives.first.statuts[Logements.id(parcelleId, numero)];

  /// Termine la campagne en cours et en commence une nouvelle pour [annee] :
  /// les statuts sont archivés (consultables : « en 2026 : acheté »), puis
  /// les maisons repassent en « non visité », sauf les « non concerné » (garage,
  /// local vide…) qui le restent. Les mémos sont gardés.
  /// Seules les [campagnesArchiveesGardees] dernières archives sont conservées.
  /// Les autres téléphones passent à la nouvelle campagne à leur prochaine
  /// synchronisation ; on peut y revenir ([revenirACampagnePrecedente]).
  Future<void> nouvelleCampagne(int annee) async {
    final actuelle = _campagne;
    if (actuelle != null && annee <= actuelle.annee) {
      throw ArgumentError('La nouvelle campagne doit être postérieure à ${actuelle.annee}.');
    }
    final maintenant = _horloge().toUtc();
    final nouvelle = Campagne(
      debut: maintenant,
      versionCarte: jeu.version,
      annee: annee,
      numero: actuelle?.numeroSuivant(annee),
      choisieLe: maintenant,
    );
    final gardes = await _passerA(nouvelle, dateDesGardes: maintenant);
    // Partagés avec les autres téléphones : la campagne, puis les « non concerné ».
    _signaler([_changementCampagne(nouvelle), for (final e in gardes) _changementStatut(e)]);
    notifyListeners();
  }

  /// Archive la campagne en cours, puis commence [nouvelle] avec seulement les
  /// « non concerné » (datés de [dateDesGardes]). Renvoie ces derniers.
  Future<List<EtatParcelle>> _passerA(Campagne nouvelle, {required DateTime dateDesGardes}) async {
    final actuelle = _campagne;
    // Une campagne créée d'office où rien n'a été coché ne vaut pas une archive.
    final vide = _etats.isEmpty && actuelle?.choisieLe == Campagne.jamaisChoisie;
    if (actuelle != null && !vide) {
      await _repo.enregistrerArchive(
        ArchiveCampagne(
          annee: actuelle.annee,
          debut: actuelle.debut,
          fin: _horloge().toUtc(),
          versionCarte: actuelle.versionCarte,
          statuts: {for (final e in _etats.values) e.parcelleId: e.statut},
        ),
      );
    }
    var archives = await _repo.lireArchives();
    for (final ancienne in archives.skip(campagnesArchiveesGardees)) {
      await _repo.supprimerArchive(ancienne.annee);
    }
    archives = archives.take(campagnesArchiveesGardees).toList();

    // Les maisons « non concerné » (garage, local vide…) le restent d'une
    // année sur l'autre : pas besoin de les refaire. Tout le reste repart à zéro.
    final gardes = [
      for (final e in _etats.values)
        if (e.statut == Statut.nonConcerne)
          EtatParcelle(parcelleId: e.parcelleId, statut: Statut.nonConcerne, modifieLe: dateDesGardes),
    ];
    await _repo.remplacerTout(gardes);
    // La copie d'avant import concerne l'ancienne campagne : on ne doit plus pouvoir la restaurer.
    await _repo.effacerSauvegardeAvantImport();
    _campagne = nouvelle;
    await _repo.enregistrerCampagne(nouvelle);

    _archives = archives;
    _remplacerEnMemoire(gardes);
    _peutAnnulerImport = false;
    return gardes;
  }

  /// Campagne à laquelle on peut revenir (la dernière archivée), ou `null`.
  ArchiveCampagne? get campagnePrecedente => _archives.firstOrNull;

  /// En cas d'erreur (nouvelle campagne commencée trop tôt) : abandonne la
  /// campagne en cours et reprend la précédente, avec le statut de chaque
  /// maison tel qu'il était. Ce qui a été coché pendant la campagne abandonnée
  /// est perdu ; les mémos et messages ne changent pas. Tous les téléphones
  /// reviennent en arrière à leur prochaine synchronisation.
  Future<void> revenirACampagnePrecedente() async {
    final archive = campagnePrecedente;
    final actuelle = _campagne;
    if (archive == null || actuelle == null) throw StateError('Aucune campagne précédente.');
    final maintenant = _horloge().toUtc();
    final reprise = Campagne(
      debut: archive.debut,
      versionCarte: archive.versionCarte,
      annee: archive.annee,
      numero: actuelle.numeroSuivant(archive.annee),
      choisieLe: maintenant,
    );
    final etats = await _reprendreArchive(archive, reprise, modifieLe: maintenant);
    // Ce téléphone fait foi : il renvoie tous les statuts repris.
    _signaler([_changementCampagne(reprise), for (final e in etats) _changementStatut(e)]);
    notifyListeners();
  }

  /// Remplace la campagne en cours par [reprise], avec les statuts de
  /// [archive] (datés de [modifieLe]), et retire cette archive.
  Future<List<EtatParcelle>> _reprendreArchive(
    ArchiveCampagne? archive,
    Campagne reprise, {
    required DateTime modifieLe,
  }) async {
    final etats = [
      if (archive != null)
        for (final MapEntry(:key, :value) in archive.statuts.entries)
          if (value != Statut.nonVisite) EtatParcelle(parcelleId: key, statut: value, modifieLe: modifieLe),
    ];
    await _repo.remplacerTout(etats);
    if (archive != null) await _repo.supprimerArchive(archive.annee);
    await _repo.effacerSauvegardeAvantImport();
    _campagne = reprise;
    await _repo.enregistrerCampagne(reprise);
    _archives = [
      for (final a in _archives)
        if (a.annee != archive?.annee) a,
    ];
    _remplacerEnMemoire(etats);
    _peutAnnulerImport = false;
    return etats;
  }

  /// Campagne choisie sur un autre téléphone (plus récente que celle d'ici) :
  /// ce téléphone la suit. Ce qui y a été coché arrive ensuite du serveur.
  Future<void> _suivreCampagne(Changement c) async {
    final distante = c.campagneCourante;
    final actuelle = _campagne;
    if (distante == null || actuelle == null) return;
    final campagne = Campagne(
      debut: distante.debut,
      versionCarte: jeu.version,
      annee: distante.annee,
      numero: distante.numero,
      choisieLe: c.date,
    );
    // Juste avant le choix : ce que l'autre téléphone a envoyé l'emporte.
    final avant = c.date.subtract(const Duration(milliseconds: 1));
    if (distante.numero == actuelle.numero) {
      _campagne = actuelle.copie(choisieLe: c.date);
      await _repo.enregistrerCampagne(_campagne!);
    } else if (distante.annee > actuelle.annee) {
      Journal.instance.ajouter('Campagne ${distante.annee} commencée sur un autre téléphone');
      await _passerA(campagne, dateDesGardes: avant);
    } else if (distante.annee < actuelle.annee) {
      Journal.instance.ajouter('Retour à la campagne ${distante.annee} décidé sur un autre téléphone');
      final archive = _archives.where((a) => a.annee == distante.annee).firstOrNull;
      await _reprendreArchive(archive, campagne, modifieLe: avant);
    } else {
      // Même année, autre numéro (campagne créée d'office ici, par exemple) :
      // on garde ce qui est coché ici, renvoyé sous le bon numéro.
      _campagne = campagne;
      await _repo.enregistrerCampagne(campagne);
      _signaler([for (final e in _etats.values) _changementStatut(e)]);
    }
  }

  // --- Export / import (F8) ---------------------------------------------

  /// Contenu du fichier d'export. Synchrone : l'interface peut ouvrir la
  /// feuille de partage dans la foulée du toucher (ARCHITECTURE §7.7).
  String contenuExport(DateTime maintenant) => ExportService.exporter(
    etats: _etats.values,
    versionCarte: jeu.version,
    campagne: _campagne,
    maintenant: maintenant,
    memos: _memos,
    logements: _logementsCorriges,
    fusions: _fusions,
    textes: _textes,
  );

  Future<void> noterExport(DateTime quand) async {
    _dernierExport = quand.toUtc();
    notifyListeners();
    await _repo.enregistrerDernierExport(_dernierExport!);
  }

  /// Lit un fichier d'export sans rien modifier.
  /// Lève une [FormatException] au message lisible si le fichier est refusé.
  /// Un export fait avant le passage aux parcelles est reporté sur les parcelles.
  ResultatImport lireImport(String texte) => ExportService.lire(
    texte,
    idsConnus: _parId.keys.toSet(),
    versionCarte: jeu.version,
    correspondances: jeu.parcelleDeLAncienId,
  );

  /// Remplace tous les statuts (et les mémos, si le fichier en contient) par
  /// ceux du fichier. Une copie de la tournée actuelle est gardée d'abord,
  /// pour pouvoir annuler ([annulerDernierImport]).
  Future<void> importer(ResultatImport resultat) async {
    await _repo.enregistrerSauvegardeAvantImport(contenuExport(_horloge()));
    await _appliquerImport(resultat);
    _peutAnnulerImport = true;
    _signaler(toutPourSynchro());
    notifyListeners();
  }

  /// Remet la tournée telle qu'elle était juste avant le dernier import.
  Future<void> annulerDernierImport() async {
    final sauvegarde = await _repo.lireSauvegardeAvantImport();
    if (sauvegarde == null) return;
    final resultat = ExportService.lire(
      sauvegarde,
      idsConnus: null,
      versionCarte: jeu.version,
      correspondances: jeu.parcelleDeLAncienId,
    );
    await _appliquerImport(resultat);
    await _repo.effacerSauvegardeAvantImport();
    _peutAnnulerImport = false;
    _signaler(toutPourSynchro());
    notifyListeners();
  }

  Future<void> _appliquerImport(ResultatImport resultat) async {
    await _repo.remplacerTout(resultat.etats);
    _remplacerEnMemoire(resultat.etats);
    final memos = resultat.memos;
    if (memos != null) {
      final quand = _horloge().toUtc();
      final corriges = resultat.logements ?? const <String, int>{};
      final fusions = resultat.fusions ?? const <String, String>{};
      final textes = resultat.textes ?? const <String, String>{};
      await _repo.remplacerMemos(memos, quand, logements: corriges, fusions: fusions, textes: textes);
      _textes
        ..clear()
        ..addAll(textes);
      _logementsCorriges
        ..clear()
        ..addAll(corriges);
      _fusions
        ..clear()
        ..addAll(fusions);
      _memos
        ..clear()
        ..addAll({
          for (final e in memos.entries)
            if (e.value.isNotEmpty) e.key: e.value,
        });
      _datesMemos
        ..clear()
        ..addAll({
          for (final id in {..._memos.keys, ...corriges.keys, ...fusions.keys, ...textes.keys}) id: quand,
        });
    }
  }

  void _remplacerEnMemoire(Iterable<EtatParcelle> etats) {
    _avancement = null;
    _selectionId = null;
    _etats
      ..clear()
      ..addAll({for (final e in etats) e.parcelleId: e});
  }
  // --- Synchronisation entre téléphones -----------------------------------

  void _signaler(List<Changement> changements) {
    if (changements.isNotEmpty) surChangementsLocaux?.call(changements);
  }

  Changement _changementStatut(EtatParcelle e) => Changement.statut(
    parcelleId: e.parcelleId,
    campagne: _campagne!.numero,
    statut: e.statut,
    t: e.modifieLe.millisecondsSinceEpoch,
  );

  /// Campagne créée d'office et aucune sur le serveur (équipe toute neuve) :
  /// ce téléphone annonce la sienne. Renvoie le changement à envoyer, ou `null`.
  Future<Changement?> annoncerCampagneCreeeDOffice() async {
    final c = _campagne;
    if (c == null || c.choisieLe.isAfter(Campagne.jamaisChoisie)) return null;
    _campagne = c.copie(choisieLe: c.debut);
    await _repo.enregistrerCampagne(_campagne!);
    return changementCampagne;
  }

  /// La campagne en cours, à partager, ou `null` si elle a été créée d'office.
  Changement? get changementCampagne => switch (_campagne) {
    final c? when c.choisieLe.isAfter(Campagne.jamaisChoisie) => _changementCampagne(c),
    _ => null,
  };

  Changement _changementCampagne(Campagne c) =>
      Changement.campagne(numero: c.numero, annee: c.annee, debut: c.debut, t: c.choisieLe.millisecondsSinceEpoch);

  /// La campagne en cours, tous ses statuts et tous les mémos, pour un
  /// premier envoi au serveur (le serveur garde ce qui est le plus récent).
  /// Une campagne créée d'office n'est pas envoyée : celle des autres l'emporte.
  List<Changement> toutPourSynchro() => [
    ?changementCampagne,
    if (_campagne != null)
      for (final e in _etats.values)
        if (_idConnu(e.parcelleId)) _changementStatut(e),
    for (final id in {..._memos.keys, ..._logementsCorriges.keys, ..._fusions.keys, ..._textes.keys})
      if (_idConnu(id)) _changementFiche(id, _datesMemos[id] ?? DateTime.utc(2000)),
  ];

  /// Date (ms) de ce que ce téléphone connaît pour ce changement, ou `null`.
  int? dateLocale(Changement c) => switch (c.type) {
    TypeChangement.statut =>
      c.campagne == _campagne?.numero ? _etats[c.parcelleId]?.modifieLe.millisecondsSinceEpoch : null,
    TypeChangement.memos when c.estCampagne => _campagne?.choisieLe.millisecondsSinceEpoch,
    TypeChangement.memos => _datesMemos[c.parcelleId]?.millisecondsSinceEpoch,
  };

  /// Applique des changements reçus des autres téléphones (déjà reconnus plus
  /// récents). Ignore les maisons inconnues de la carte et les statuts d'une
  /// autre campagne. Suit la campagne choisie ailleurs.
  Future<void> appliquerDistants(List<Changement> changements) async {
    var modifie = false;
    // La campagne d'abord : les statuts reçus en même temps peuvent en dépendre.
    for (final c in changements.where((c) => c.estCampagne)) {
      await _suivreCampagne(c);
      modifie = true;
    }
    for (final c in changements) {
      if (c.estCampagne || !_idConnu(c.parcelleId)) continue;
      switch (c.type) {
        case TypeChangement.statut:
          final statut = c.statut;
          if (statut == null || c.campagne != _campagne?.numero) continue;
          final etat = EtatParcelle(parcelleId: c.parcelleId, statut: statut, modifieLe: c.date);
          await _repo.enregistrer(etat);
          _appliquer(c.parcelleId, etat);
          if (_selectionId == c.parcelleId && !_filtre.garde(statut)) _selectionId = null;
        case TypeChangement.memos:
          // Un logement d'immeuble n'a qu'un message écrit.
          final parcelle = _parId.containsKey(c.parcelleId);
          final memos = parcelle ? c.memos : const <Memo>{};
          final logements = parcelle ? c.logements : null;
          final fusion = !parcelle || c.fusion == c.parcelleId ? null : c.fusion;
          final texte = c.texte;
          await _repo.enregistrerMemos(c.parcelleId, memos, c.date, logements: logements, fusion: fusion, texte: texte);
          _appliquerFusion(c.parcelleId, fusion);
          _appliquerTexte(c.parcelleId, texte);
          _appliquerMemos(c.parcelleId, memos);
          _appliquerLogements(c.parcelleId, logements);
          if (memos.isEmpty && logements == null && fusion == null && texte == null) {
            _datesMemos.remove(c.parcelleId);
          } else {
            _datesMemos[c.parcelleId] = c.date;
          }
      }
      modifie = true;
    }
    if (modifie) notifyListeners();
  }
}
