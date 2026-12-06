import 'package:flutter/material.dart';

import '../models/memo.dart';
import '../state/tournee_controller.dart';
import '../synchro/changement.dart';

/// Icône d'un mémo (icônes Material, embarquées : pas d'emoji, qui
/// déclencherait un téléchargement de police et casserait le hors-ligne).
/// Les jours de la semaine n'ont pas d'icône (libellé court).
IconData? iconeMemo(Memo memo) => switch (memo) {
  Memo.chien => Icons.pets,
  Memo.pasDeDemarchage => Icons.block,
  Memo.motLaisse => Icons.mail_outline,
  Memo.matin => Icons.wb_sunny_outlined,
  Memo.midi => Icons.lunch_dining_outlined,
  Memo.soir => Icons.nights_stay_outlined,
  Memo.weekend => Icons.weekend_outlined,
  _ => null,
};

/// Les mémos d'une maison, en petites puces (lecture seule).
class PucesMemos extends StatelessWidget {
  const PucesMemos({super.key, required this.memos});

  final Set<Memo> memos;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final attention = theme.colorScheme.errorContainer;
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final m in Memo.values)
          if (memos.contains(m))
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: m.groupe == GroupeMemo.attention ? attention : theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (iconeMemo(m) != null) ...[Icon(iconeMemo(m), size: 14), const SizedBox(width: 4)],
                  Text(m.etiquette, style: theme.textTheme.labelMedium),
                ],
              ),
            ),
      ],
    );
  }
}

/// Message écrit d'une maison ou d'un logement, sur deux lignes au plus.
/// Le toucher ouvre la feuille pour le modifier.
class LigneMessage extends StatelessWidget {
  const LigneMessage({super.key, required this.texte, required this.onTap});

  final String texte;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 2, right: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.chat_bubble_outline, size: 16, color: theme.colorScheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                texte,
                key: const Key('message'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(fontStyle: FontStyle.italic),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Feuille des mémos d'une parcelle (ou d'un logement : [etiquettes] à
/// `false`, message écrit seulement). Chaque étiquette touchée est enregistrée
/// tout de suite ; le message, à la fermeture de la feuille.
Future<void> ouvrirFeuilleMemos(
  BuildContext context,
  TourneeController controller,
  String id, {
  String? titre,
  bool etiquettes = true,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => _FeuilleMemos(controller: controller, id: id, titre: titre, etiquettes: etiquettes),
  );
}

class _FeuilleMemos extends StatefulWidget {
  const _FeuilleMemos({required this.controller, required this.id, required this.titre, required this.etiquettes});

  final TourneeController controller;
  final String id;
  final String? titre;
  final bool etiquettes;

  @override
  State<_FeuilleMemos> createState() => _FeuilleMemosState();
}

class _FeuilleMemosState extends State<_FeuilleMemos> {
  late final _message = TextEditingController(text: widget.controller.texteDe(widget.id));

  @override
  void dispose() {
    // Feuille fermée (Terminé, glissée vers le bas ou toucher à côté) : on enregistre.
    // Juste après : on ne modifie pas l'état pendant que l'arbre se démonte.
    final (controller, id, texte) = (widget.controller, widget.id, _message.text);
    Future.microtask(() => controller.changerTexte(id, texte));
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = widget.controller;
    final titre = widget.titre;
    final nom = widget.etiquettes ? 'Mémos' : 'Message';
    return Padding(
      // Laisse la place au clavier.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final actuels = controller.memosDe(widget.id);
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(titre == null ? nom : '$nom – $titre', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('champ-message'),
                    controller: _message,
                    autofocus: !widget.etiquettes,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: Changement.texteMax,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: 'Message',
                      hintText: 'Ex. code du portail, sonner fort…',
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.chat_bubble_outline),
                      suffixIcon: IconButton(
                        key: const Key('effacer-message'),
                        tooltip: 'Effacer le message',
                        icon: const Icon(Icons.clear),
                        onPressed: _message.clear,
                      ),
                    ),
                  ),
                  if (widget.etiquettes)
                    for (final groupe in GroupeMemo.values) ...[
                      const SizedBox(height: 8),
                      Text(groupe.titre, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final m in Memo.values.where((m) => m.groupe == groupe))
                            FilterChip(
                              key: Key('memo-${m.name}'),
                              avatar: iconeMemo(m) == null ? null : Icon(iconeMemo(m), size: 18),
                              label: Text(m.libelle),
                              selected: actuels.contains(m),
                              onSelected: (_) => controller.basculerMemo(widget.id, m),
                            ),
                        ],
                      ),
                    ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const Key('memos-termine'),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Terminé'),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
