import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;

/// Couleurs et épaisseur d'un contour (remplissage facultatif).
@immutable
class StyleContour {
  const StyleContour({this.remplissage, required this.bordure, required this.epaisseur});

  final Color? remplissage;
  final Color bordure;

  /// Épaisseur du trait, en pixels à l'écran (quel que soit le zoom).
  final double epaisseur;

  @override
  bool operator ==(Object other) =>
      other is StyleContour &&
      other.remplissage == remplissage &&
      other.bordure == bordure &&
      other.epaisseur == epaisseur;

  @override
  int get hashCode => Object.hash(remplissage, bordure, epaisseur);
}

/// Un contour à dessiner : ses points, son style et, s'il se touche,
/// l'identifiant renvoyé quand on le touche.
typedef Forme = ({List<LatLng> points, StyleContour style, String? id});

/// Des milliers de contours, regroupés par style en quelques tracés.
///
/// Performances (décembre 2026) : flutter_map 8 dessine chaque polygone à
/// part (remplissage puis bordure), soit des milliers d'ordres de dessin par
/// image : 7 images/s seulement en faisant glisser la carte. Ici, les tracés
/// sont construits une fois, dans les coordonnées du monde au zoom 0, autour
/// d'une origine proche (précision des nombres à virgule de la carte
/// graphique) ; à chaque image, on les décale et on les agrandit d'un bloc.
class Contours {
  /// Construit tous les carreaux (premier affichage, filtre, zoom…).
  Contours(Iterable<Forme> formes) : _carreaux = {} {
    final parCarreau = <(int, int), List<Forme>>{};
    for (final forme in formes) {
      final projete = _projeter(forme.points);
      if (projete != null) (parCarreau[_cleCarreau(projete)] ??= []).add(forme);
    }
    for (final MapEntry(:key, :value) in parCarreau.entries) {
      _carreaux[key] = _Carreau.construire(value);
    }
  }

  /// [precedent] où seules quelques formes ont changé (le statut d'une
  /// maison) : seuls leurs carreaux sont reconstruits.
  Contours.modifie(Contours precedent, {required List<Forme> retirees, required List<Forme> ajoutees})
    : _carreaux = {...precedent._carreaux} {
    final touches = <(int, int), List<Forme>>{};
    List<Forme> formesDe((int, int) cle) => touches[cle] ??= [...?_carreaux[cle]?.formes];
    for (final forme in retirees) {
      if (_projeter(forme.points) case final projete?) formesDe(_cleCarreau(projete)).remove(forme);
    }
    for (final forme in ajoutees) {
      if (_projeter(forme.points) case final projete?) formesDe(_cleCarreau(projete)).add(forme);
    }
    for (final MapEntry(:key, :value) in touches.entries) {
      if (value.isEmpty) {
        _carreaux.remove(key);
      } else {
        _carreaux[key] = _Carreau.construire(value);
      }
    }
  }

  final Map<(int, int), _Carreau> _carreaux;

  /// Point de référence (pixels du monde au zoom 0), le même pour toute
  /// l'app : les tracés sont relatifs à lui.
  static Offset? _origineCommune;
  Offset get _origine => _origineCommune ?? Offset.zero;

  /// Contours déjà projetés (une seule fois par contour pour toute l'app).
  static final _projections = Expando<_Projete>();

  static _Projete? _projeter(List<LatLng> points) {
    if (points.length < 3) return null;
    if (_projections[points] case final deja?) return deja;
    final pixels = [for (final p in points) _crs.latLngToOffset(p, 0)];
    final origine = _origineCommune ??= pixels.first;
    final locaux = [for (final p in pixels) p - origine];
    final xy = Float64List(locaux.length * 2);
    for (var i = 0; i < locaux.length; i++) {
      xy[2 * i] = locaux[i].dx;
      xy[2 * i + 1] = locaux[i].dy;
    }
    return _projections[points] = (locaux: locaux, xy: xy, cadre: _cadre(locaux));
  }

  /// Côté d'un carreau (pixels du monde au zoom 0, environ 450 m ici) : seuls
  /// les carreaux visibles à l'écran sont dessinés.
  static const _carreau = 0.004;

  static (int, int) _cleCarreau(_Projete p) => (p.cadre.left ~/ _carreau, p.cadre.top ~/ _carreau);

  static const _crs = Epsg3857();

  bool get estVide => _carreaux.isEmpty;

  /// Agrandissement entre le zoom 0 et le zoom de [camera].
  static double _echelle(MapCamera camera) => math.pow(2, camera.zoom).toDouble();

  /// Point de l'écran (coordonnées du calque) ramené dans le repère des tracés.
  Offset _versLocal(Offset ecran, MapCamera camera) {
    final k = _echelle(camera);
    return (ecran + camera.pixelOrigin) / k - _origine;
  }

  /// Identifiant du contour touché en [ecran], ou `null`.
  String? idAuPoint(Offset ecran, MapCamera camera) {
    final p = _versLocal(ecran, camera);
    for (final carreau in _carreaux.values) {
      if (!carreau.cadre.contains(p)) continue;
      for (final forme in carreau.formes.reversed) {
        final id = forme.id;
        if (id == null) continue;
        final projete = _projeter(forme.points)!;
        if (projete.cadre.contains(p) && _dansPolygone(p, projete.xy)) return id;
      }
    }
    return null;
  }

  void dessiner(Canvas canvas, MapCamera camera) {
    final k = _echelle(camera);
    final decalage = _origine * k - camera.pixelOrigin;
    canvas
      ..save()
      ..translate(decalage.dx, decalage.dy)
      ..scale(k);
    // Partie de la carte visible à l'écran, dans le repère des tracés (avec
    // une marge pour les traits épais).
    final visible = Rect.fromPoints(
      _versLocal(Offset.zero, camera),
      _versLocal(camera.size.bottomRight(Offset.zero), camera),
    ).inflate(4 / k);
    for (final carreau in _carreaux.values) {
      if (!carreau.cadre.overlaps(visible)) continue;
      for (final MapEntry(key: style, value: trace) in carreau.traces.entries) {
        if (style.remplissage case final couleur?) {
          canvas.drawPath(trace, Paint()..color = couleur);
        }
        if (style.epaisseur > 0) {
          canvas.drawPath(
            trace,
            Paint()
              ..style = PaintingStyle.stroke
              ..color = style.bordure
              // Le tracé est agrandi de k : le trait aussi, d'où la division.
              ..strokeWidth = style.epaisseur / k
              ..strokeCap = StrokeCap.butt
              ..strokeJoin = StrokeJoin.miter,
          );
        }
      }
    }
    canvas.restore();
  }

  static Rect _cadre(List<Offset> points) {
    var (minX, minY, maxX, maxY) = (double.infinity, double.infinity, -double.infinity, -double.infinity);
    for (final p in points) {
      minX = math.min(minX, p.dx);
      minY = math.min(minY, p.dy);
      maxX = math.max(maxX, p.dx);
      maxY = math.max(maxY, p.dy);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  /// Règle du nombre de croisements (le polygone est fermé implicitement).
  static bool _dansPolygone(Offset p, Float64List xy) {
    var dedans = false;
    final n = xy.length ~/ 2;
    for (var i = 0, j = n - 1; i < n; j = i++) {
      final (xi, yi, xj, yj) = (xy[2 * i], xy[2 * i + 1], xy[2 * j], xy[2 * j + 1]);
      if ((yi > p.dy) != (yj > p.dy) && p.dx < (xj - xi) * (p.dy - yi) / (yj - yi) + xi) dedans = !dedans;
    }
    return dedans;
  }
}

typedef _Projete = ({List<Offset> locaux, Float64List xy, Rect cadre});

/// Les tracés d'un carreau, un par style, et le rectangle qui les entoure.
class _Carreau {
  _Carreau(this.formes, this.traces, this.cadre);

  factory _Carreau.construire(List<Forme> formes) {
    final traces = <StyleContour, Path>{};
    Rect? cadre;
    for (final forme in formes) {
      final projete = Contours._projeter(forme.points)!;
      (traces[forme.style] ??= Path()).addPolygon(projete.locaux, true);
      cadre = cadre?.expandToInclude(projete.cadre) ?? projete.cadre;
    }
    return _Carreau(formes, traces, cadre!);
  }

  final List<Forme> formes;
  final Map<StyleContour, Path> traces;
  final Rect cadre;
}

/// Calque de la carte qui dessine des [Contours]. Avec [onToucher], toucher
/// un contour renvoie son identifiant ; ailleurs, le toucher passe à la carte.
class CalqueContours extends StatelessWidget {
  const CalqueContours({super.key, required this.contours, this.onToucher});

  final Contours contours;
  final ValueChanged<String>? onToucher;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final peinture = CustomPaint(
      painter: _Peintre(contours, camera, touchable: onToucher != null),
      size: camera.size,
    );
    return MobileLayerTransformer(
      child: onToucher == null
          ? IgnorePointer(child: peinture)
          : GestureDetector(
              onTapUp: (details) {
                final id = contours.idAuPoint(details.localPosition, camera);
                if (id != null) onToucher!(id);
              },
              child: peinture,
            ),
    );
  }
}

class _Peintre extends CustomPainter {
  _Peintre(this.contours, this.camera, {required this.touchable});

  final Contours contours;
  final MapCamera camera;
  final bool touchable;

  @override
  void paint(Canvas canvas, Size size) => contours.dessiner(canvas, camera);

  /// Le toucher n'est pris que sur un contour : sinon, la carte le reçoit
  /// (glisser, toucher à côté pour fermer le panneau).
  @override
  bool? hitTest(Offset position) => touchable && contours.idAuPoint(position, camera) != null;

  @override
  bool shouldRepaint(_Peintre old) => !identical(old.contours, contours) || old.camera != camera;
}
