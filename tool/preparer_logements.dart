// Prépare assets/data/logements.json : le nombre de logements des parcelles
// qui en ont au moins 2 (immeubles, maisons partagées), d'après la BD TOPO de
// l'IGN (couche des bâtiments, champ « nombre_de_logements », Licence Ouverte).
//
//   dart run tool/preparer_logements.dart
//
// À lancer après tool/preparer_donnees.dart (il lit assets/data/parcelles.json).
// Chaque bâtiment de la BD TOPO est rattaché à la parcelle qui contient son
// centre ; les logements des bâtiments d'une même parcelle sont additionnés.
// Ce n'est qu'une valeur de départ : les pompiers la corrigent dans l'app.
//
// N'utilise que la bibliothèque standard de Dart.
// Script en ligne de commande : print est la sortie normale.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

const _entree = 'assets/data/parcelles.json';
const _sortie = 'assets/data/logements.json';
const _wfs = 'https://data.geopf.fr/wfs/ows';
const _parPage = 2000;

/// Taille des cases de l'index des parcelles, en degrés (~200 m).
const _case = 0.002;

Future<void> main() async {
  final jeu = jsonDecode(File(_entree).readAsStringSync()) as Map<String, dynamic>;

  // Parcelles et index par cases, pour trouver vite celle qui contient un point.
  final parcelles = <({String id, List<List<(double, double)>> contours})>[];
  final index = <(int, int), List<int>>{};
  for (final p in (jeu['parcelles'] as List).cast<Map<String, dynamic>>()) {
    final contours = [
      for (final c in p['p'] as List) [for (final pt in c as List) ((pt[0] as num).toDouble(), (pt[1] as num).toDouble())],
    ];
    final i = parcelles.length;
    parcelles.add((id: p['id'] as String, contours: contours));
    final lats = [for (final c in contours) for (final pt in c) pt.$1];
    final lons = [for (final c in contours) for (final pt in c) pt.$2];
    for (var x = _cle(_min(lats)); x <= _cle(_max(lats)); x++) {
      for (var y = _cle(_min(lons)); y <= _cle(_max(lons)); y++) {
        index.putIfAbsent((x, y), () => []).add(i);
      }
    }
  }

  final client = HttpClient()..userAgent = 'tournee-calendriers (preparation des donnees)';
  final vus = <String>{};
  final logements = <String, int>{};
  var batiments = 0, sansParcelle = 0;
  for (final commune in (jeu['communes'] as List).cast<Map<String, dynamic>>()) {
    final bbox = commune['bbox'] as List;
    final (sud, ouest) = ((bbox[0][0] as num).toDouble(), (bbox[0][1] as num).toDouble());
    final (nord, est) = ((bbox[1][0] as num).toDouble(), (bbox[1][1] as num).toDouble());
    var n = 0;
    for (var debut = 0; ; debut += _parPage) {
      final uri = Uri.parse(_wfs).replace(queryParameters: {
        'SERVICE': 'WFS',
        'VERSION': '2.0.0',
        'REQUEST': 'GetFeature',
        'TYPENAMES': 'BDTOPO_V3:batiment',
        'PROPERTYNAME': 'cleabs,nombre_de_logements,geometrie',
        'SRSNAME': 'EPSG:4326',
        'BBOX': '$ouest,$sud,$est,$nord,urn:ogc:def:crs:OGC:1.3:CRS84',
        'SORTBY': 'cleabs',
        'COUNT': '$_parPage',
        'STARTINDEX': '$debut',
        'OUTPUTFORMAT': 'application/json',
      });
      final elements = await _lireJson(client, uri);
      final features = (elements['features'] as List).cast<Map<String, dynamic>>();
      for (final f in features) {
        final prop = f['properties'] as Map<String, dynamic>;
        final cle = prop['cleabs'] as String? ?? '';
        final nb = (prop['nombre_de_logements'] as num?)?.toInt() ?? 0;
        if (nb <= 0 || !vus.add(cle)) continue;
        final centre = _centre(f['geometry'] as Map<String, dynamic>?);
        if (centre == null) continue;
        batiments++;
        n++;
        final id = _parcelleContenant(centre, parcelles, index);
        if (id == null) {
          sansParcelle++;
          continue;
        }
        logements[id] = (logements[id] ?? 0) + nb;
      }
      if (features.length < _parPage) break;
    }
    print('${commune['nom']} : $n bâtiments avec des logements');
  }
  client.close();

  final immeubles = Map.fromEntries(
    (logements.entries.where((e) => e.value >= 2).toList()..sort((a, b) => a.key.compareTo(b.key))),
  );
  File(_sortie).writeAsStringSync(
    '${jsonEncode({
      'format': 1,
      'version': jeu['version'],
      'source': 'IGN – BD TOPO (nombre de logements des bâtiments), Licence Ouverte',
      'logements': immeubles,
    })}\n',
  );
  final repartition = <String, int>{};
  for (final n in immeubles.values) {
    final tranche = n <= 3 ? '$n' : n <= 9 ? '4 à 9' : '10 et plus';
    repartition[tranche] = (repartition[tranche] ?? 0) + 1;
  }
  print('$batiments bâtiments lus ($sansParcelle hors des parcelles de l\'app).');
  print('$_sortie : ${immeubles.length} parcelles à 2 logements ou plus $repartition.');
}

Future<Map<String, dynamic>> _lireJson(HttpClient client, Uri uri) async {
  for (var essai = 1; ; essai++) {
    try {
      final requete = await client.getUrl(uri);
      final reponse = await requete.close();
      final texte = await reponse.transform(utf8.decoder).join();
      if (reponse.statusCode != 200) throw HttpException('HTTP ${reponse.statusCode} : $texte');
      return jsonDecode(texte) as Map<String, dynamic>;
    } on Exception catch (e) {
      if (essai >= 3) rethrow;
      print('Nouvel essai après une erreur : $e');
      await Future<void>.delayed(Duration(seconds: 5 * essai));
    }
  }
}

int _cle(double v) => (v / _case).floor();
double _min(List<double> l) => l.reduce((a, b) => a < b ? a : b);
double _max(List<double> l) => l.reduce((a, b) => a > b ? a : b);

/// Centre (latitude, longitude) du premier contour du bâtiment (GeoJSON : lon, lat).
(double, double)? _centre(Map<String, dynamic>? geometrie) {
  if (geometrie == null) return null;
  Object? anneau = geometrie['coordinates'];
  // MultiPolygon → Polygon → anneau extérieur.
  while (anneau is List && anneau.isNotEmpty && anneau.first is List && (anneau.first as List).first is List) {
    anneau = anneau.first;
  }
  if (anneau is! List || anneau.isEmpty) return null;
  var lat = 0.0, lon = 0.0;
  for (final pt in anneau.cast<List>()) {
    lon += (pt[0] as num).toDouble();
    lat += (pt[1] as num).toDouble();
  }
  return (lat / anneau.length, lon / anneau.length);
}

String? _parcelleContenant(
  (double, double) point,
  List<({String id, List<List<(double, double)>> contours})> parcelles,
  Map<(int, int), List<int>> index,
) {
  for (final i in index[(_cle(point.$1), _cle(point.$2))] ?? const <int>[]) {
    // Pair-impair sur tous les contours (gère les trous).
    var dedans = false;
    for (final c in parcelles[i].contours) {
      if (_dansContour(point, c)) dedans = !dedans;
    }
    if (dedans) return parcelles[i].id;
  }
  return null;
}

bool _dansContour((double, double) p, List<(double, double)> c) {
  var dedans = false;
  for (var i = 0, j = c.length - 1; i < c.length; j = i++) {
    final (yi, xi) = c[i];
    final (yj, xj) = c[j];
    if ((yi > p.$1) != (yj > p.$1) && p.$2 < (xj - xi) * (p.$1 - yi) / (yj - yi) + xi) dedans = !dedans;
  }
  return dedans;
}
