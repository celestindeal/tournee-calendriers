import 'package:flutter/material.dart';

import '../state/tournee_controller.dart';

/// Bandeau du bas pendant une fusion : on attend qu'on touche la parcelle
/// voisine à rattacher à la parcelle principale.
class BandeauFusion extends StatelessWidget {
  const BandeauFusion({super.key, required this.controller, required this.principale});

  final TourneeController controller;
  final String principale;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final adresse = controller.parcelle(principale)?.adresse ?? 'cette maison';
    return Material(
      elevation: 12,
      color: theme.colorScheme.secondaryContainer,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
          child: Row(
            children: [
              Icon(Icons.call_merge, color: theme.colorScheme.onSecondaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Touchez la maison à fusionner avec « $adresse »',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 2),
                    Text('Le cadastre n\'est pas modifié : on pourra défusionner.', style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              TextButton(
                key: const Key('annuler-fusion'),
                onPressed: controller.annulerFusion,
                child: const Text('Annuler'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// « Fusionnée avec 2 parcelles », ou `null` si la parcelle n'est pas fusionnée.
String? texteFusion(TourneeController controller, String parcelleId) {
  final n = controller.rattacheesA(parcelleId).length;
  if (n == 0) return null;
  return 'fusionnée avec $n parcelle${n > 1 ? 's' : ''}';
}

/// Menu « ⋮ » de la fiche d'une parcelle : fusionner avec une voisine, défusionner.
class MenuParcelle extends StatelessWidget {
  const MenuParcelle({super.key, required this.controller, required this.parcelleId});

  final TourneeController controller;
  final String parcelleId;

  Future<void> _defusionner(BuildContext context) async {
    final n = controller.rattacheesA(parcelleId).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Défusionner'),
        content: Text('Les ${n + 1} parcelles redeviennent des maisons à part, chacune avec son propre statut.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(
            key: const Key('confirmer-defusion'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Défusionner'),
          ),
        ],
      ),
    );
    if (ok == true) await controller.defusionner(parcelleId);
  }

  @override
  Widget build(BuildContext context) {
    final fusionnee = controller.rattacheesA(parcelleId).isNotEmpty;
    return PopupMenuButton<String>(
      key: const Key('menu-parcelle'),
      tooltip: 'Fusionner avec une parcelle voisine…',
      icon: const Icon(Icons.more_vert),
      onSelected: (choix) => switch (choix) {
        'fusionner' => controller.commencerFusion(parcelleId),
        _ => _defusionner(context),
      },
      itemBuilder: (context) => [
        const PopupMenuItem(
          key: Key('fusionner'),
          value: 'fusionner',
          child: ListTile(
            leading: Icon(Icons.call_merge),
            title: Text('Fusionner avec une parcelle voisine'),
            subtitle: Text('Ex. deux maisons réunies en une seule'),
          ),
        ),
        if (fusionnee)
          const PopupMenuItem(
            key: Key('defusionner'),
            value: 'defusionner',
            child: ListTile(leading: Icon(Icons.call_split), title: Text('Défusionner')),
          ),
      ],
    );
  }
}
