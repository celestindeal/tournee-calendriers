import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/tournee_repository.dart';
import '../journal.dart';
import '../state/tournee_controller.dart';
import 'changement.dart';
import 'serveur_synchro.dart';

/// Où en est la synchronisation (affiché dans le menu et sur la carte).
enum EtatSynchro {
  desactivee('Désactivée'),
  enCours('Synchronisation…'),
  aJour('À jour'),
  horsLigne('Hors ligne'),
  erreur('Erreur');

  const EtatSynchro(this.libelle);
  final String libelle;
}

/// Réglages saisis par l'utilisateur.
class ConfigSynchro {
  const ConfigSynchro({required this.adresse, required this.cle, required this.appareil});

  final String adresse;
  final String cle;

  /// Identifiant aléatoire de ce téléphone (rien de personnel).
  final String appareil;

  Map<String, Object?> versJson() => {'adresse': adresse, 'cle': cle, 'appareil': appareil};

  static ConfigSynchro? depuisJson(Map<String, Object?>? json) {
    final a = json?['adresse'], c = json?['cle'], ap = json?['appareil'];
    if (a is! String || c is! String || ap is! String) return null;
    return ConfigSynchro(adresse: a, cle: c, appareil: ap);
  }
}

/// Synchronisation entre téléphones, par le serveur de la Raspberry Pi.
///
/// Le téléphone reste la référence : tout marche sans réseau. Chaque
/// modification est mise dans une file d'attente (gardée dans la base),
/// envoyée dès que possible ; les modifications des autres téléphones sont
/// récupérées toutes les [intervalle]. Pour une même maison, la modification
/// la plus récente gagne.
class SynchroController extends ChangeNotifier {
  SynchroController({
    required this._repo,
    required this._tournee,
    required this._fabriqueServeur,
    this.intervalle = const Duration(seconds: 30),
    this.attenteApresModif = const Duration(seconds: 2),
    DateTime Function()? horloge,
  }) : _horloge = horloge ?? DateTime.now;

  final TourneeRepository _repo;
  final TourneeController _tournee;
  final ServeurSynchro Function(ConfigSynchro config) _fabriqueServeur;
  final Duration intervalle;
  final Duration attenteApresModif;
  final DateTime Function() _horloge;

  static const _cleConfig = 'config';
  static const _cleDernierSucces = 'dernierSucces';

  ConfigSynchro? _config;
  ServeurSynchro? _serveur;
  EtatSynchro _etat = EtatSynchro.desactivee;
  String? _message;
  DateTime? _dernierSucces;
  final Map<String, Changement> _attente = {};
  final Map<String, int> _versions = {};
  Timer? _minuterie;
  Timer? _envoiProche;
  Future<void>? _enCours;
  bool _relancer = false;

  ConfigSynchro? get config => _config;
  bool get active => _config != null;
  EtatSynchro get etat => _etat;

  /// Explication de la dernière erreur, ou `null`.
  String? get message => _message;
  DateTime? get dernierSucces => _dernierSucces;
  int get nbEnAttente => _attente.length;

  /// Synchronisation intégrée à l'app (adresse et clé fournies à la
  /// construction) : rien à régler sur le téléphone.
  bool get integree => _integree;
  bool _integree = false;

  /// Lit les réglages et la file d'attente ; démarre si la synchro est
  /// configurée. Avec [integree] (adresse et clé intégrées à l'app), la
  /// synchronisation est branchée d'office, même sans réseau.
  Future<void> charger({({String adresse, String cle})? integree}) async {
    _integree = integree != null;
    _tournee.surChangementsLocaux = _surChangementsLocaux;
    _tournee.synchro = this;
    _config = ConfigSynchro.depuisJson(await _repo.lireReglageSynchro(_cleConfig));
    if (await _repo.lireReglageSynchro(_cleDernierSucces) case {'t': final int t}) {
      _dernierSucces = DateTime.fromMillisecondsSinceEpoch(t, isUtc: true);
    }
    _attente.clear();
    for (final json in (await _repo.lireAttente()).values) {
      final c = Changement.depuisJson(json);
      if (c != null) _attente[c.cle] = c;
    }
    _versions
      ..clear()
      ..addAll(await _repo.lireVersions());
    if (integree != null) {
      final adresse = ServeurPocketBase.normaliserAdresse(integree.adresse);
      if (_config?.adresse != adresse || _config?.cle != integree.cle) {
        // Premier lancement, ou serveur changé : toute la tournée de ce
        // téléphone sera proposée au serveur.
        await _brancher(
          ConfigSynchro(adresse: adresse, cle: integree.cle, appareil: _config?.appareil ?? _nouvelIdAppareil()),
        );
        notifyListeners();
        scheduleMicrotask(synchroniser);
        return;
      }
    }
    if (_config != null) {
      await _partagerCampagneUneFois();
      _demarrer();
    }
    notifyListeners();
  }

  static const _cleCampagnePartagee = 'campagnePartagee';

  /// Téléphones branchés avant décembre 2026 : leur campagne n'a jamais été
  /// envoyée au serveur. Elle l'est une fois (la plus récente l'emportera).
  Future<void> _partagerCampagneUneFois() async {
    if (await _repo.lireReglageSynchro(_cleCampagnePartagee) != null) return;
    if (_tournee.changementCampagne case final c?) await _mettreEnAttente([c]);
    await _repo.ecrireReglageSynchro(_cleCampagnePartagee, {'fait': true});
  }

  /// Vérifie l'adresse et le code, puis active la synchronisation. Au premier
  /// branchement, toute la tournée de ce téléphone est proposée au serveur
  /// (qui garde, maison par maison, la version la plus récente).
  /// Lève [ErreurSynchro] si le serveur refuse.
  Future<void> configurer({required String adresse, required String cle}) async {
    final config = ConfigSynchro(
      adresse: ServeurPocketBase.normaliserAdresse(adresse),
      cle: cle.trim(),
      appareil: _config?.appareil ?? _nouvelIdAppareil(),
    );
    final serveur = _fabriqueServeur(config);
    await serveur.verifierAcces();
    await _brancher(config, serveur: serveur);
    notifyListeners();
    await synchroniser();
  }

  /// Enregistre la configuration, repart de zéro (attente, versions,
  /// curseurs) et met toute la tournée du téléphone en attente d'envoi.
  Future<void> _brancher(ConfigSynchro config, {ServeurSynchro? serveur}) async {
    await _arreter();
    await _repo.effacerSynchro();
    _attente.clear();
    _versions.clear();
    _dernierSucces = null;
    await _repo.ecrireReglageSynchro(_cleConfig, config.versJson());
    // La campagne part avec le reste (toutPourSynchro) : pas besoin d'y revenir.
    await _repo.ecrireReglageSynchro(_cleCampagnePartagee, {'fait': true});
    _config = config;
    _serveur = serveur ?? _fabriqueServeur(config);
    await _mettreEnAttente(_tournee.toutPourSynchro());
    _demarrer(passageImmediat: false);
  }

  /// Arrête la synchronisation et oublie l'adresse et le code. Les données
  /// du téléphone ne changent pas.
  Future<void> desactiver() async {
    await _arreter();
    await _repo.effacerSynchro();
    _config = null;
    _serveur = null;
    _attente.clear();
    _versions.clear();
    _dernierSucces = null;
    _message = null;
    _etat = EtatSynchro.desactivee;
    notifyListeners();
  }

  void _demarrer({bool passageImmediat = true}) {
    _serveur ??= _fabriqueServeur(_config!);
    _minuterie?.cancel();
    _minuterie = Timer.periodic(intervalle, (_) => synchroniser());
    // Premier passage tout de suite (sans attendre la minuterie).
    if (passageImmediat) scheduleMicrotask(synchroniser);
  }

  Future<void> _arreter() async {
    _minuterie?.cancel();
    _envoiProche?.cancel();
    _minuterie = null;
    _envoiProche = null;
    await _enCours;
  }

  void _surChangementsLocaux(List<Changement> changements) {
    if (!active) return;
    _mettreEnAttente(changements).then((_) {
      notifyListeners();
      _envoiProche?.cancel();
      _envoiProche = Timer(attenteApresModif, synchroniser);
    }, onError: (Object e, StackTrace pile) => Journal.instance.ajouter('Synchro (mise en attente) : $e', pile));
  }

  Future<void> _mettreEnAttente(List<Changement> changements) async {
    final versions = <String, int>{};
    for (final c in changements) {
      final deja = _attente[c.cle];
      if (deja != null && deja.t >= c.t) continue;
      _attente[c.cle] = c;
      await _repo.mettreEnAttente(c.cle, c.versJson());
      if ((_versions[c.cle] ?? 0) < c.t) versions[c.cle] = c.t;
    }
    _versions.addAll(versions);
    await _repo.ecrireVersions(versions);
  }

  /// Envoie ce qui est en attente puis récupère les changements des autres.
  /// Un seul passage à la fois ; un appel pendant un passage en relance un
  /// (le futur renvoyé se termine après ce nouveau passage).
  Future<void> synchroniser() {
    if (!active) return Future.value();
    if (_enCours != null) {
      _relancer = true;
      return _enCours!;
    }
    return _enCours = _boucle();
  }

  Future<void> _boucle() async {
    try {
      do {
        _relancer = false;
        await _passage();
      } while (_relancer && active);
    } finally {
      _enCours = null;
    }
  }

  Future<void> _passage() async {
    final serveur = _serveur;
    if (serveur == null || _tournee.campagne == null) return;
    _etat = EtatSynchro.enCours;
    notifyListeners();
    try {
      await serveur.verifierAcces();

      // 1. Mémos et campagne en cours : si un autre téléphone a commencé une
      //    nouvelle campagne (ou est revenu à la précédente), celui-ci le suit.
      await _recevoir(serveur, TypeChangement.memos, 'curseur-memos');
      // Toujours une campagne créée d'office : le serveur n'en a aucune.
      if (await _tournee.annoncerCampagneCreeeDOffice() case final c?) await _mettreEnAttente([c]);

      // 2. Envoi, du plus ancien au plus récent. Les statuts d'une campagne
      //    plus récente que celle suivie maintenant (créée d'office, ou
      //    abandonnée par un autre téléphone) ne partent pas.
      final campagne = _tournee.campagne!.numero;
      for (final c in _attente.values.where((c) => (c.campagne ?? 0) > campagne).toList()) {
        await _repo.retirerAttente(c.cle, c.t);
        _attente.remove(c.cle);
      }
      final aEnvoyer = _attente.values.toList()..sort((a, b) => a.t.compareTo(b.t));
      for (final c in aEnvoyer) {
        try {
          await serveur.envoyer(c);
        } on ErreurSynchro catch (e) {
          if (!e.refuse) rethrow;
          // Refusé (trop long, invalide…) : on l'écarte, pour ne pas bloquer
          // tout le reste de la file d'attente.
          Journal.instance.ajouter('Synchro : changement refusé par le serveur, écarté ($c) : ${e.message}');
        }
        await _repo.retirerAttente(c.cle, c.t);
        if (identical(_attente[c.cle], c)) _attente.remove(c.cle);
        notifyListeners();
      }

      // 3. Statuts cochés par les autres téléphones pendant cette campagne.
      await _recevoir(serveur, TypeChangement.statut, 'curseur-statuts-$campagne', campagne: campagne);

      _dernierSucces = _horloge().toUtc();
      await _repo.ecrireReglageSynchro(_cleDernierSucces, {'t': _dernierSucces!.millisecondsSinceEpoch});
      _etat = EtatSynchro.aJour;
      _message = null;
    } on ErreurSynchro catch (e) {
      _etat = e.horsLigne ? EtatSynchro.horsLigne : EtatSynchro.erreur;
      _message = e.message;
      if (!e.horsLigne) Journal.instance.ajouter('Synchro : ${e.message}');
    } catch (e, pile) {
      _etat = EtatSynchro.erreur;
      _message = 'Erreur inattendue (voir Diagnostic).';
      Journal.instance.ajouter('Synchro : $e', pile);
    }
    notifyListeners();
  }

  /// Récupère les changements des autres téléphones depuis le curseur [cle],
  /// et applique ceux qui sont plus récents que ce que connaît ce téléphone.
  Future<void> _recevoir(ServeurSynchro serveur, TypeChangement type, String cle, {int? campagne}) async {
    final depuis = (await _repo.lireReglageSynchro(cle))?['u'] as String?;
    final recu = await serveur.recevoir(type, campagne: campagne, depuis: depuis);
    final nouveaux = <Changement>[];
    final versions = <String, int>{};
    for (final c in recu.changements) {
      final connu = max(_versions[c.cle] ?? 0, _tournee.dateLocale(c) ?? 0);
      // Une modification locale encore en attente plus récente l'emporte.
      final enAttente = _attente[c.cle]?.t ?? 0;
      if (c.t > connu && c.t > enAttente) {
        nouveaux.add(c);
        versions[c.cle] = c.t;
      }
    }
    if (nouveaux.isNotEmpty) {
      await _tournee.appliquerDistants(nouveaux);
      _versions.addAll(versions);
      await _repo.ecrireVersions(versions);
    }
    if (recu.curseur != null) await _repo.ecrireReglageSynchro(cle, {'u': recu.curseur});
  }

  static String _nouvelIdAppareil() {
    const lettres = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return List.generate(8, (_) => lettres[r.nextInt(lettres.length)]).join();
  }

  @override
  void dispose() {
    _minuterie?.cancel();
    _envoiProche?.cancel();
    super.dispose();
  }
}
