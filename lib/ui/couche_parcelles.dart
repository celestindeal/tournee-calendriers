import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import '../models/parcelle.dart';
import '../models/statut.dart';
import '../state/tournee_controller.dart';
import 'calque_contours.dart';

/// Les parcelles colorées selon leur statut (F1, F3) : le terrain en
/// dessous, les bâtiments au-dessus. On touche un bâtiment pour ouvrir le
/// panneau de sa parcelle (F2).
///
/// Performances (6 communes, ~5 800 parcelles et ~7 700 bâtiments) : sous
/// [zoomDetail], seules les parcelles déjà colorées sont dessinées.
class CoucheParcelles extends StatefulWidget {
  const CoucheParcelles({super.key, required this.controller});

  final TourneeController controller;

  /// Zoom à partir duquel tous les bâtiments et terrains sont dessinés (et touchables).
  static const zoomDetail = 13.5;

  @override
  State<CoucheParcelles> createState() => _CoucheParcellesState();
}

/// Contours déjà construits pour une parcelle, avec le statut qu'ils affichent.
typedef _Dessin = ({Statut statut, bool estompe, bool enCours, List<Forme> terrain, List<Forme> batiments});

/// Couleur du contour de « ma tournée ».
const couleurTournee = Color(0xFF6A1B9A);

/// Couleurs des tournées quand on les affiche toutes (distinctes des couleurs
/// de statut : vert, orange, rouge, bleu, gris).
const _couleursSecteurs = [
  Color(0xFF00838F), // bleu canard
  Color(0xFF8E24AA), // violet
  Color(0xFF6D4C41), // brun
  Color(0xFFD81B60), // rose
  Color(0xFF3949AB), // indigo
  Color(0xFF827717), // olive
  Color(0xFF00897B), // sarcelle
  Color(0xFFAD1457), // framboise
  Color(0xFF5E35B1), // pourpre
  Color(0xFF455A64), // ardoise
  Color(0xFF9E9D24), // kaki
];

Color _couleurSecteur(int i) => _couleursSecteurs[i % _couleursSecteurs.length];

class _CoucheParcellesState extends State<CoucheParcelles> {
  /// Seules les parcelles dont le statut a changé sont reconstruites.
  final Map<String, _Dessin> _cache = {};

  /// Terrains et bâtiments, regroupés par style (voir [Contours]) :
  /// reconstruits seulement quand un dessin change ou quand on franchit
  /// [CoucheParcelles.zoomDetail], pas à chaque déplacement de la carte.
  Contours _terrains = Contours(const []);
  Contours _batiments = Contours(const []);
  List<_Dessin> _dessinsTerrains = const [];
  List<_Dessin> _dessinsBatiments = const [];
  int _generation = 0;
  int _generationListes = -1;
  bool? _detailListes;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_surChangement);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_surChangement);
    super.dispose();
  }

  void _surChangement() => setState(() => _generation++);

  _Dessin _dessinDe(Parcelle p) {
    final statut = widget.controller.statutDe(p.id);
    // Maison hors de ma tournée : estompée (toujours touchable).
    final estompe = !widget.controller.estDansMaTournee(p.id);
    // Immeuble commencé mais pas fini : contour vert (« en cours »).
    final enCours = widget.controller.estEnCours(p.id);
    final enCache = _cache[p.id];
    if (enCache != null && enCache.statut == statut && enCache.estompe == estompe && enCache.enCours == enCours) {
      return enCache;
    }
    final nonVisite = statut == Statut.nonVisite;
    final contourEnCours = Statut.achete.couleur.withValues(alpha: estompe ? 0.35 : 1);
    final dessin = (
      statut: statut,
      estompe: estompe,
      enCours: enCours,
      // Terrain : simple contour gris fin tant que rien n'est fait (carte lisible),
      // rempli de la couleur du statut ensuite.
      terrain: [
        for (final contour in p.contours)
          (
            points: contour,
            id: null,
            style: StyleContour(
              remplissage: nonVisite ? null : statut.couleur.withValues(alpha: estompe ? 0.12 : 0.35),
              bordure: enCours
                  ? contourEnCours
                  : nonVisite
                  ? Color(estompe ? 0x40757575 : 0x99757575)
                  : statut.couleur.withValues(alpha: estompe ? 0.35 : 1),
              epaisseur: (nonVisite && !enCours) || estompe ? 1 : 2,
            ),
          ),
      ],
      // Bâtiments : ce qu'on touche. « Non visité » : contour foncé pour
      // ressortir sur les bâtiments gris du fond OpenStreetMap.
      batiments: [
        for (final contour in p.batiments)
          (
            points: contour,
            id: p.id,
            style: StyleContour(
              remplissage: statut.couleur.withValues(
                alpha: estompe ? (nonVisite ? 0.2 : 0.35) : (nonVisite ? 0.55 : 0.9),
              ),
              bordure: enCours
                  ? contourEnCours
                  : estompe
                  ? const Color(0x55757575)
                  : nonVisite
                  ? const Color(0xFF424242)
                  : statut.couleur,
              epaisseur: enCours && !estompe ? 3 : (estompe ? 1 : 1.5),
            ),
          ),
      ],
    );
    _cache[p.id] = dessin;
    return dessin;
  }

  void _mettreAJourListes(bool detail) {
    if (_generationListes == _generation && _detailListes == detail) return;
    // Seules les parcelles gardées par le filtre d'affichage (F9) sont dessinées.
    final dessins = [
      for (final p in widget.controller.jeu.parcelles)
        if (widget.controller.estVisible(p.id)) _dessinDe(p),
    ];
    // Vue d'ensemble : les maisons de ma tournée restent dessinées et touchables.
    final avecTournee = widget.controller.maTournee != null;
    final terrains = [
      for (final d in dessins)
        if (detail || d.statut != Statut.nonVisite || (avecTournee && !d.estompe)) d,
    ];
    final batiments = [
      for (final d in dessins)
        if (detail || (avecTournee && !d.estompe)) d,
    ];
    // Reconstruits seulement si un dessin a changé (choisir une maison, par
    // exemple, ne change aucun dessin), et seulement là où il a changé.
    _terrains = _mettreAJour(_terrains, _dessinsTerrains, terrains, (d) => d.terrain);
    _batiments = _mettreAJour(_batiments, _dessinsBatiments, batiments, (d) => d.batiments);
    _dessinsTerrains = terrains;
    _dessinsBatiments = batiments;
    _generationListes = _generation;
    _detailListes = detail;
  }

  /// Contours de [nouveaux], repris de [contours] (ceux de [anciens]) :
  /// mêmes maisons dans le même ordre (cas d'un statut qui change), seuls
  /// les carreaux des maisons modifiées sont reconstruits ; sinon, tout.
  static Contours _mettreAJour(
    Contours contours,
    List<_Dessin> anciens,
    List<_Dessin> nouveaux,
    List<Forme> Function(_Dessin) formes,
  ) {
    if (anciens.length != nouveaux.length) return Contours([for (final d in nouveaux) ...formes(d)]);
    final retirees = <Forme>[], ajoutees = <Forme>[];
    for (var i = 0; i < nouveaux.length; i++) {
      final (avant, apres) = (anciens[i], nouveaux[i]);
      if (avant == apres) continue;
      // Une autre maison à cette place : la liste a changé (filtre…).
      if (!identical(formes(avant).firstOrNull?.points, formes(apres).firstOrNull?.points)) {
        return Contours([for (final d in nouveaux) ...formes(d)]);
      }
      retirees.addAll(formes(avant));
      ajoutees.addAll(formes(apres));
    }
    if (retirees.isEmpty && ajoutees.isEmpty) return contours;
    return Contours.modifie(contours, retirees: retirees, ajoutees: ajoutees);
  }

  /// Calques déjà construits, rendus tels quels tant que rien n'a changé.
  ///
  /// Performances : ce widget est reconstruit à chaque image quand on fait
  /// glisser la carte. S'il créait de nouveaux PolygonLayer à chaque fois,
  /// flutter_map jetterait son cache et recalculerait la position des ~13 500
  /// contours à chaque image (7 images/s mesurées sur ordinateur, décembre
  /// 2026). Rendre le même objet évite tout ce travail : seuls les calques se
  /// redessinent, avec leurs positions déjà calculées.
  Widget? _calques;
  int _generationCalques = -1;
  bool? _detailCalques;

  @override
  Widget build(BuildContext context) {
    final detail = MapCamera.of(context).zoom >= CoucheParcelles.zoomDetail;
    if (_calques == null || _generationCalques != _generation || _detailCalques != detail) {
      _mettreAJourListes(detail);
      _calques = _construireCalques(detail);
      _generationCalques = _generation;
      _detailCalques = detail;
    }
    return _calques!;
  }

  Widget _construireCalques(bool detail) {
    final controller = widget.controller;
    final selection = controller.selection;
    final maTournee = controller.maTournee;
    return Stack(
      children: [
        // Toutes les tournées : contour coloré et numéro au milieu (ne capte pas le toucher).
        if (controller.toutesLesTournees && controller.secteurs.isNotEmpty)
          IgnorePointer(
            child: PolygonLayer(
              simplificationTolerance: 0,
              polygonLabels: true,
              polygons: [
                for (final (i, s) in controller.secteurs.indexed)
                  for (final contour in s.contours)
                    Polygon(
                      points: contour,
                      color: _couleurSecteur(i).withValues(alpha: 0.06),
                      borderColor: _couleurSecteur(i),
                      borderStrokeWidth: 2,
                      label: '${s.numero}',
                      labelPlacementCalculator: const PolygonLabelPlacementCalculator.polylabel(),
                      labelStyle: TextStyle(
                        fontFamily: 'Roboto', // embarquée : rien à télécharger, même hors-ligne
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: _couleurSecteur(i),
                        shadows: const [Shadow(color: Colors.white, blurRadius: 4)],
                      ),
                    ),
              ],
            ),
          ),
        // Contour de ma tournée (ne capte pas le toucher).
        if (maTournee != null)
          IgnorePointer(
            child: PolygonLayer(
              simplificationTolerance: 0,
              polygonLabels: false,
              polygons: [
                for (final contour in maTournee.contours)
                  Polygon(
                    points: contour,
                    color: couleurTournee.withValues(alpha: 0.04),
                    borderColor: couleurTournee,
                    borderStrokeWidth: 3,
                  ),
              ],
            ),
          ),
        // Les terrains ne captent pas le toucher (consigne : on touche la maison).
        CalqueContours(contours: _terrains),
        if (!_batiments.estVide) CalqueContours(contours: _batiments, onToucher: controller.toucher),
        if (!detail && controller.maTournee == null)
          const Align(
            alignment: Alignment(0, 0.75),
            child: IgnorePointer(child: _ConseilZoom()),
          ),
        if (selection != null)
          // Contour épais autour de la parcelle sélectionnée (ne capte pas le toucher).
          IgnorePointer(
            child: PolygonLayer(
              simplificationTolerance: 0,
              polygonLabels: false,
              polygons: [
                for (final p in [
                  selection,
                  for (final id in controller.rattacheesA(selection.id)) ?controller.parcelle(id),
                ])
                  for (final contour in p.contours)
                    Polygon(points: contour, borderColor: Colors.black, borderStrokeWidth: 4),
              ],
            ),
          ),
      ],
    );
  }
}

class _ConseilZoom extends StatelessWidget {
  const _ConseilZoom();

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.zoom_in, size: 20),
            const SizedBox(width: 8),
            Text('Zoomez pour voir et toucher les maisons', style: Theme.of(context).textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}
