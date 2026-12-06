import 'package:flutter/material.dart';

import '../models/logements.dart';
import '../models/parcelle.dart';
import '../models/statut.dart';
import '../state/tournee_controller.dart';
import 'itineraire.dart';
import 'fusion.dart';
import 'memos.dart';
import 'panneau_statut.dart';

/// Panneau du bas pour un immeuble : une case par logement, et les gros
/// boutons de statut pour le logement choisi. Le panneau reste ouvert et passe
/// tout seul au logement suivant pas encore visité.
class PanneauImmeuble extends StatefulWidget {
  const PanneauImmeuble({super.key, required this.controller, required this.parcelle});

  final TourneeController controller;
  final Parcelle parcelle;

  @override
  State<PanneauImmeuble> createState() => _PanneauImmeubleState();
}

class _PanneauImmeubleState extends State<PanneauImmeuble> {
  TourneeController get _c => widget.controller;
  String get _id => widget.parcelle.id;

  /// Logement choisi (à partir de 1) : au départ, le premier pas encore visité.
  late int _numero = _suivantAFaire(0) ?? 1;

  /// Premier logement pas encore visité après [numero] (en recommençant au
  /// début), ou `null` s'il n'y en a plus.
  int? _suivantAFaire(int numero) {
    final nb = _c.nbLogements(_id);
    for (var i = 1; i <= nb; i++) {
      final n = (numero + i - 1) % nb + 1;
      if (_c.statutLogement(_id, n) == Statut.nonVisite) return n;
    }
    return null;
  }

  Future<void> _choisir(Statut statut) async {
    final numero = _numero;
    await _c.changerStatutLogement(_id, numero, statut);
    if (!mounted) return;
    // On enchaîne sur le logement suivant à faire (sauf « remettre en non visité »).
    if (statut != Statut.nonVisite) setState(() => _numero = _suivantAFaire(numero) ?? numero);
  }

  Future<void> _changerNombre(int nombre) async {
    await _c.changerNbLogements(_id, nombre);
    if (!mounted) return;
    setState(() => _numero = _numero.clamp(1, _c.nbLogements(_id)));
  }

  void _ecrireMessage(int numero) =>
      ouvrirFeuilleMemos(context, _c, Logements.id(_id, numero), titre: 'logement n°$numero', etiquettes: false);

  Future<void> _toutLImmeuble(Statut statut) async {
    final nb = _c.nbLogements(_id);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Tout l\'immeuble'),
        content: Text('Mettre les $nb logements en « ${statut.libelle} » ?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(
            key: const Key('confirmer-tout-immeuble'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Oui'),
          ),
        ],
      ),
    );
    if (ok == true) await _c.changerStatutImmeuble(_id, statut);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final discret = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final parcelle = widget.parcelle;
    final nb = _c.nbLogements(_id);
    final numero = _numero.clamp(1, nb);
    final actuel = _c.statutLogement(_id, numero);
    final resume = _c.resumeImmeuble(_id);
    final memos = _c.memosDe(_id);
    final message = _c.texteDe(_id);
    final idLogement = Logements.id(_id, numero);
    final messageLogement = _c.texteDe(idLogement);
    final precedent = _c.statutPrecedentLogement(_id, numero);

    return Material(
      elevation: 12,
      color: theme.colorScheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.apartment, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      parcelle.adresse ?? 'Adresse inconnue',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  BoutonItineraire(destination: parcelle.centre, titre: parcelle.adresse),
                  MenuParcelle(controller: _c, parcelleId: _id),
                  IconButton(tooltip: 'Fermer', icon: const Icon(Icons.close), onPressed: () => _c.selectionner(null)),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text(
                  [
                    ?_c.jeu.nomCommune(parcelle.codeInsee),
                    if (resume.texte.isNotEmpty) resume.texte,
                    ?texteFusion(_c, _id),
                  ].join(' · '),
                  key: const Key('resume-immeuble'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: discret,
                ),
              ),
              if (!_c.estDansMaTournee(_id))
                Padding(
                  padding: const EdgeInsets.only(top: 2, right: 12),
                  child: Text(
                    switch (_c.tourneeDe(_id)) {
                      final n? => 'Hors de ta tournée (tournée n°$n)',
                      null => 'Hors de ta tournée',
                    },
                    key: const Key('hors-tournee'),
                    style: discret?.copyWith(color: const Color(0xFF6A1B9A), fontWeight: FontWeight.w600),
                  ),
                ),
              // Nombre de logements (corrigeable) et mémos de l'immeuble.
              Row(
                children: [
                  Text('Logements', style: theme.textTheme.bodyMedium),
                  IconButton(
                    key: const Key('logements-moins'),
                    tooltip: 'Un logement de moins',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.remove_circle_outline),
                    onPressed: () => _changerNombre(nb - 1),
                  ),
                  Text(
                    '$nb',
                    key: const Key('nb-logements'),
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  IconButton(
                    key: const Key('logements-plus'),
                    tooltip: 'Un logement de plus',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add_circle_outline),
                    onPressed: nb >= Logements.maximum ? null : () => _changerNombre(nb + 1),
                  ),
                  const Spacer(),
                  if (memos.isNotEmpty) Flexible(child: PucesMemos(memos: memos)),
                  TextButton.icon(
                    key: const Key('bouton-memos'),
                    icon: const Icon(Icons.edit_note),
                    label: const Text('Mémos'),
                    onPressed: () => ouvrirFeuilleMemos(context, _c, _id, titre: parcelle.adresse),
                  ),
                ],
              ),
              if (message.isNotEmpty)
                LigneMessage(
                  texte: message,
                  onTap: () => ouvrirFeuilleMemos(context, _c, _id, titre: parcelle.adresse),
                ),
              // Une case par logement, de la couleur de son statut.
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 104),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(right: 12, bottom: 2),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (var n = 1; n <= nb; n++)
                        _CaseLogement(
                          numero: n,
                          statut: _c.statutLogement(_id, n),
                          choisi: n == numero,
                          message: _c.texteDe(Logements.id(_id, n)).isNotEmpty,
                          onTap: () => setState(() => _numero = n),
                        ),
                    ],
                  ),
                ),
              ),
              // Logement choisi : statut, et son message écrit.
              Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: 'Logement n°$numero',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          TextSpan(text: ' : ${actuel.libelle}'),
                          if (precedent != null)
                            TextSpan(text: ' · en ${_c.archives.first.annee} : ${precedent.libelle}', style: discret),
                        ],
                      ),
                      key: const Key('logement-choisi'),
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('bouton-message-logement'),
                    icon: const Icon(Icons.chat_bubble_outline, size: 18),
                    label: const Text('Message'),
                    onPressed: () => _ecrireMessage(numero),
                  ),
                ],
              ),
              if (messageLogement.isNotEmpty) LigneMessage(texte: messageLogement, onTap: () => _ecrireMessage(numero)),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Row(
                  children: [
                    for (final (i, s) in PanneauStatut.statutsPrincipaux.indexed) ...[
                      if (i > 0) const SizedBox(width: 6),
                      Expanded(
                        child: BoutonStatut(statut: s, actif: s == actuel, onPressed: () => _choisir(s)),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12, top: 2),
                child: Row(
                  children: [
                    // Le bouton prend toute la place restante (texte coupé si l'écran est étroit).
                    Expanded(
                      child: actuel == Statut.nonVisite
                          ? const SizedBox.shrink()
                          : Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                key: const Key('bouton-nonVisite'),
                                icon: const Icon(Icons.undo, size: 18),
                                onPressed: () => _choisir(Statut.nonVisite),
                                label: const Text('Non visité', overflow: TextOverflow.ellipsis),
                              ),
                            ),
                    ),
                    PopupMenuButton<Statut>(
                      key: const Key('tout-immeuble'),
                      tooltip: 'Même statut pour tous les logements',
                      onSelected: _toutLImmeuble,
                      itemBuilder: (context) => [
                        for (final s in [...PanneauStatut.statutsPrincipaux, Statut.nonVisite])
                          PopupMenuItem(
                            value: s,
                            child: Row(
                              children: [
                                Icon(Icons.square_rounded, color: s.couleur),
                                const SizedBox(width: 8),
                                Text(s.libelle),
                              ],
                            ),
                          ),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Tout l\'immeuble',
                              style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary),
                            ),
                            Icon(Icons.arrow_drop_down, color: theme.colorScheme.primary),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Case d'un logement : son numéro, sur la couleur de son statut.
class _CaseLogement extends StatelessWidget {
  const _CaseLogement({
    required this.numero,
    required this.statut,
    required this.choisi,
    required this.message,
    required this.onTap,
  });

  final int numero;
  final Statut statut;
  final bool choisi;

  /// Le logement a un message écrit (petit point en haut à droite).
  final bool message;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final nonVisite = statut == Statut.nonVisite;
    return Semantics(
      button: true,
      selected: choisi,
      label: 'Logement $numero : ${statut.libelle}${message ? ', avec un message' : ''}',
      child: InkWell(
        key: Key('logement-$numero'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 42,
          height: 42,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: nonVisite ? Colors.white : statut.couleur,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: choisi ? Colors.black : (nonVisite ? const Color(0xFF9E9E9E) : statut.couleur),
              width: choisi ? 3 : 1.5,
            ),
          ),
          child: Stack(
            children: [
              Center(
                child: Text(
                  '$numero',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: nonVisite ? const Color(0xFF424242) : Colors.white,
                  ),
                ),
              ),
              // Dans le coin de la case (une case du haut ne doit pas être coupée).
              if (message)
                Positioned(
                  top: 2,
                  right: 2,
                  child: Container(
                    key: Key('point-message-$numero'),
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1565C0),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
