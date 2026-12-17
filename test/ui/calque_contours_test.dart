import 'dart:ui' show PictureRecorder;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:tournee_calendriers/ui/calque_contours.dart';

/// Carré d'environ 20 m de côté autour de [centre].
List<LatLng> carre(LatLng centre) => [
  LatLng(centre.latitude - 0.0001, centre.longitude - 0.00015),
  LatLng(centre.latitude - 0.0001, centre.longitude + 0.00015),
  LatLng(centre.latitude + 0.0001, centre.longitude + 0.00015),
  LatLng(centre.latitude + 0.0001, centre.longitude - 0.00015),
];

void main() {
  const gris = StyleContour(remplissage: Color(0x8C9E9E9E), bordure: Color(0xFF424242), epaisseur: 1.5);
  const vert = StyleContour(remplissage: Color(0xE52E7D32), bordure: Color(0xFF2E7D32), epaisseur: 1.5);
  const a = LatLng(45.5300, 4.3700);
  const b = LatLng(45.5310, 4.3720);
  // Assez loin pour tomber dans un autre carreau.
  const loin = LatLng(45.5600, 4.4200);
  final camera = MapCamera(
    crs: const Epsg3857(),
    center: a,
    zoom: 18,
    rotation: 0,
    nonRotatedSize: const Size(400, 800),
  );
  Offset ecran(LatLng p) => camera.projectAtZoom(p) - camera.pixelOrigin;

  final formeA = (points: carre(a), style: gris, id: 'a');
  final formeB = (points: carre(b), style: gris, id: 'b');
  final terrain = (points: carre(loin), style: gris, id: null);

  test('toucher un bâtiment renvoie sa parcelle ; à côté, rien', () {
    final contours = Contours([formeA, formeB, terrain]);
    expect(contours.estVide, isFalse);
    expect(contours.idAuPoint(ecran(a), camera), 'a');
    expect(contours.idAuPoint(ecran(b), camera), 'b');
    expect(contours.idAuPoint(ecran(a) + const Offset(60, 0), camera), isNull);
    // Un terrain (sans identifiant) ne se touche pas.
    final vu = MapCamera(
      crs: const Epsg3857(),
      center: loin,
      zoom: 18,
      rotation: 0,
      nonRotatedSize: const Size(400, 800),
    );
    expect(contours.idAuPoint(vu.projectAtZoom(loin) - vu.pixelOrigin, vu), isNull);
  });

  test('changer une maison ne touche qu\'à elle', () {
    final avant = Contours([formeA, formeB]);
    final achetee = (points: formeA.points, style: vert, id: 'a');
    final apres = Contours.modifie(avant, retirees: [formeA], ajoutees: [achetee]);
    expect(apres.idAuPoint(ecran(a), camera), 'a');
    expect(apres.idAuPoint(ecran(b), camera), 'b');
    // L'ancienne version n'a pas bougé.
    expect(avant.idAuPoint(ecran(a), camera), 'a');

    final sansB = Contours.modifie(apres, retirees: [formeB], ajoutees: const []);
    expect(sansB.idAuPoint(ecran(b), camera), isNull);
    expect(Contours.modifie(sansB, retirees: [achetee], ajoutees: const []).estVide, isTrue);
  });

  test('dessiner : un tracé par style, sans erreur', () {
    final enregistreur = PictureRecorder();
    Contours([formeA, formeB, terrain]).dessiner(Canvas(enregistreur), camera);
    expect(enregistreur.endRecording(), isNotNull);
  });
}
