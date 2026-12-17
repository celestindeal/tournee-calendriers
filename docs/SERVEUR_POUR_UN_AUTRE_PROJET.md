# Héberger la base de données d'un autre projet sur la même Raspberry Pi

Cette fiche explique comment le serveur de l'app de la tournée est monté, et
comment refaire la même chose pour un autre site (un autre projet).

> **Ne jamais écrire de clé secrète dans ce fichier ni dans un dépôt public.**

---

## 1. Ce qui tourne aujourd'hui sur la Raspberry Pi

| Élément | Valeur |
|---|---|
| Matériel | Raspberry Pi 5 |
| Système | Home Assistant OS (sur la **carte SD**) |
| Réseau | Wi-Fi, adresse locale `192.168.1.201` |
| Interface | Home Assistant : `http://192.168.1.201:8123` (ou `http://homeassistant.local:8123`) |
| Module (« app » Home Assistant) | **Tournée calendriers**, slug `0c963e07_tournee_calendriers`, version 1.0.4 |
| Base de données | **PocketBase 0.40.6** (une base SQLite + une API web) |
| Adresse publique | `https://serveur-pompier.tail8a91ff.ts.net` (Tailscale Funnel) |
| Réseau Tailscale | `tail8a91ff.ts.net`, compte Tailscale de Célestin |

**Où sont les données ?** Sur la **carte SD**, dans le dossier `/data` du module :
- `/data/pb_data` : la base PocketBase ;
- `/data/tailscale` : l'identité Tailscale du serveur.

La clé USB n'est **pas** utilisée. Home Assistant OS ne range pas les données
des modules sur une clé USB. On peut seulement y envoyer les **sauvegardes**
(Paramètres › Système › Stockage). Pour un deuxième projet, ce sera pareil :
ses données seront sur la carte SD, dans le `/data` de son propre module.

**Sauvegardes :** les sauvegardes de Home Assistant (Paramètres › Système ›
Sauvegardes) incluent le `/data` de chaque module. Avec `backup: cold`, le
module est arrêté pendant la sauvegarde, pour copier la base au repos.

---

## 2. Comment ça marche (le principe)

```
Site web (GitHub Pages)  ──HTTPS──▶  Tailscale Funnel  ──▶  Module Home Assistant sur la Pi
  (navigateur du téléphone)          (adresse publique)        ├─ tailscaled (relie la Pi à Internet,
                                                                │   sans ouvrir de port sur la box)
                                                                └─ PocketBase sur 127.0.0.1:8090
                                                                    (tables + règles d'accès)
```

- **Aucun port à ouvrir sur la box** : Tailscale Funnel fournit une adresse
  HTTPS publique et son certificat.
- **PocketBase** crée ses tables au démarrage, grâce à un script (`pb_hooks/*.pb.js`).
- **Accès :** les téléphones envoient l'en-tête `X-Cle-Synchro: <clé>`. Les
  tables ne sont lisibles et modifiables qu'avec cette clé. La clé est réglée
  dans l'onglet *Configuration* du module, jamais dans le code.
- **CORS :** PocketBase n'accepte que les sites autorisés par
  `--origins=https://celestindeal.github.io`. Un autre site doit être ajouté
  à cette liste.
- **Conflits :** chaque enregistrement a un champ `t`, l'heure de la
  modification en millisecondes. Une mise à jour n'est acceptée que si elle est
  plus récente (règle `@request.body.t > t`) : **la plus récente gagne**.
- **Suppression :** interdite depuis les téléphones (`deleteRule = null`).

---

## 3. Les fichiers du module (dans ce dépôt)

| Fichier | Rôle |
|---|---|
| `repository.yaml` (racine) | Déclare le dépôt GitHub comme « dépôt de modules » pour Home Assistant |
| `serveur/config.yaml` | Nom, **version**, slug, options réglables (clé, nom Tailscale) |
| `serveur/Dockerfile` | Construit l'image : Alpine + PocketBase (empreinte vérifiée) + Tailscale |
| `serveur/run.sh` | Démarrage : PocketBase, Tailscale, certificat, Funnel, surveillance |
| `serveur/pb_hooks/tournee.pb.js` | Crée les tables et les règles d'accès au démarrage |
| `serveur/DOCS.md` | Notice affichée dans Home Assistant |
| `serveur/translations/` | Libellés des options dans Home Assistant |

Home Assistant **construit l'image sur la Pi elle-même** à partir de ces fichiers.
Le module est installé depuis `https://github.com/celestindeal/tournee-calendriers#test`.
Le `#test` veut dire qu'on prend la branche `test`.

**Mettre à jour un module :**
1. Modifier les fichiers, **augmenter `version`** dans `config.yaml`, pousser sur GitHub.
2. Dans Home Assistant : Paramètres › Modules (Apps) › Boutique › menu ⋮ ›
   *Rechercher des mises à jour*.
3. Cliquer *Mettre à jour* sur le module.

---

## 4. Ajouter un deuxième projet : deux façons

### Façon A (recommandée) : un deuxième module, complètement séparé

Un module de plus sur la même Pi, avec **sa propre base**, **sa propre adresse
publique** et **sa propre clé**. Si le deuxième projet plante, la tournée des
pompiers n'est pas touchée, et inversement.

1. **Dans le dépôt du nouveau projet**, créer :
   - `repository.yaml` à la racine (`name`, `url`, `maintainer`) ;
   - un dossier, par exemple `serveur/`, copié depuis celui-ci.
2. **Adapter `config.yaml` :**
   - `name` et `description` du nouveau projet ;
   - `slug` **différent** (ex. `projet2_serveur`) : c'est ce qui sépare les données ;
   - `version: "1.0.0"` ;
   - option `nom_tailscale` par défaut **différente**, ex. `serveur-projet2`
     (l'adresse sera `https://serveur-projet2.tail8a91ff.ts.net`) ;
   - `url` vers le nouveau dépôt.
3. **Adapter `run.sh` :**
   - `--origins=` : l'adresse du nouveau site (ex. `https://celestindeal.github.io`
     si c'est aussi GitHub Pages, ou `https://mon-site.fr`). Plusieurs sites :
     les séparer par des virgules ;
   - remplacer les textes `[tournée]` par le nom du projet.
4. **Remplacer `pb_hooks/tournee.pb.js`** par les tables du nouveau projet
   (voir § 5).
5. **Sur la Pi** (Home Assistant dans le navigateur) :
   - Paramètres › Modules (Apps) › Boutique › ⋮ › **Dépôts** : ajouter
     l'adresse GitHub du nouveau dépôt (avec `#branche` si besoin) ;
   - installer le nouveau module ;
   - onglet *Configuration* : une **nouvelle clé** (12 caractères minimum,
     lettres, chiffres, tirets) ; ne pas réutiliser celle des pompiers ;
   - onglet *Info* : activer **Démarrage au boot** et **Chien de garde**, puis *Démarrer* ;
   - onglet *Journal* : la première fois, un lien `https://login.tailscale.com/…`
     s'affiche. L'ouvrir, et se connecter avec le **même compte Tailscale**,
     pour relier ce nouveau serveur ;
   - si un lien pour autoriser **Funnel** s'affiche, l'ouvrir aussi ;
   - attendre la ligne `Serveur prêt. Adresse publique : https://…`.
6. **Vérifier :** ouvrir `https://serveur-projet2.tail8a91ff.ts.net/api/health`
   dans un navigateur. On doit voir `{"message":"API is healthy."…}`.

Tailscale (offre gratuite) accepte largement plusieurs appareils. Chaque module
est un « appareil » avec son nom à lui.

### Façon B : ajouter des tables dans le serveur existant

Plus rapide, mais les deux projets partagent le même module : un redémarrage ou
un bug touche les deux.

- Dans `serveur/pb_hooks/`, ajouter un fichier `projet2.pb.js` avec les tables,
  préfixées (ex. `p2_…`), et une **variable d'environnement de clé à part**.
- Dans `run.sh`, ajouter l'origine du nouveau site à `--origins`, et passer la
  deuxième clé (nouvelle option dans `config.yaml` › `options` et `schema`).
- Augmenter `version`, pousser, mettre à jour le module.

---

## 5. Écrire les tables (`pb_hooks/xxx.pb.js`)

Modèle minimal, sur le même principe que `tournee.pb.js` :

```js
/// <reference path="../pb_data/types.d.ts" />
onBootstrap((e) => {
  e.next();
  const app = e.app;
  const cle = $os.getenv("CLE_SYNCHRO");             // donnée par run.sh
  const acces = `@request.headers.x_cle_synchro = "${cle}"`;

  const existe = (nom) => { try { app.findCollectionByNameOrId(nom); return true; } catch (_) { return false; } };

  if (!existe("elements")) {
    app.save(new Collection({
      type: "base",
      name: "elements",
      fields: [
        { name: "texte", type: "text", max: 200 },
        { name: "t", type: "number", required: true, onlyInt: true },   // heure de la modif (ms)
        { name: "created", type: "autodate", onCreate: true, onUpdate: false },
        { name: "updated", type: "autodate", onCreate: true, onUpdate: true },
      ],
    }));
  }
  const c = app.findCollectionByNameOrId("elements");
  c.listRule = acces;
  c.viewRule = acces;
  c.createRule = acces;
  c.updateRule = `${acces} && @request.body.t > t`;   // la plus récente gagne
  c.deleteRule = null;                                // jamais de suppression
  app.save(c);
});
```

Types de champs PocketBase utiles : `text`, `number`, `bool`, `date`,
`autodate`, `select`, `json`, `relation`, `file`.

---

## 6. Côté site web : parler à la base

PocketBase donne une API REST. Toujours envoyer l'en-tête de la clé :

```
X-Cle-Synchro: <la clé du projet>
Content-Type: application/json
```

| Action | Requête |
|---|---|
| Lister | `GET  /api/collections/elements/records?perPage=500&sort=updated&filter=(updated>'2026-11-20 10:00:00.000Z')` |
| Lire un | `GET  /api/collections/elements/records/<id>` |
| Créer | `POST /api/collections/elements/records` avec `{"id": "...", "texte": "...", "t": 1763634000000}` |
| Modifier | `PATCH /api/collections/elements/records/<id>` avec `{"texte": "...", "t": ...}` |
| Santé | `GET  /api/health` (sans clé) |

Les `id` PocketBase font **15 caractères** `[a-z0-9]`. L'app des pompiers les
fabrique elle-même à partir du numéro de parcelle, pour que deux téléphones
tombent sur le même enregistrement.

Ce que fait l'app de la tournée, et qu'on peut copier (`lib/synchro/`) :
- les modifications sont gardées dans une **file d'attente** sur le téléphone
  (marche sans réseau), puis envoyées ;
- toutes les **30 s**, et au retour dans l'app, envoi de la file puis
  récupération de ce qui a changé depuis le dernier passage (`filter` sur `updated`) ;
- la clé et l'adresse du serveur ne sont **pas dans le dépôt** : GitHub Actions
  les injecte à la construction (`--dart-define`), à partir du **secret**
  `SYNCHRO_CLE` et de la **variable** `SYNCHRO_ADRESSE` du dépôt
  (Settings › Secrets and variables › Actions). **Attention :** elles se
  retrouvent alors dans le site publié (fichier `main.dart.js`), que
  n'importe qui peut télécharger. La clé limite l'accès aux curieux qui ne
  la cherchent pas, mais ce n'est pas un vrai secret.

---

## 7. Administration de la base

- **Tableau de bord PocketBase :** `https://<adresse>/_/`. La première fois,
  il demande de créer un compte administrateur avec un lien à usage unique
  affiché dans le *Journal* du module. Le créer tout de suite, avec un mot de
  passe solide, car l'adresse est publique.
- **Journal :** Home Assistant › module › onglet *Journal*.
- **Redémarrer :** onglet *Info* › *Redémarrer*.
- **Changer la clé :** onglet *Configuration*, puis redémarrer. Il faut aussi
  changer le secret GitHub du site et le reconstruire.

---

## 8. Pannes déjà rencontrées (et réglées dans `run.sh`)

| Symptôme | Cause | Ce que fait `run.sh` |
|---|---|---|
| Serveur injoignable après un changement de Wi-Fi | Tailscale pas encore connecté au démarrage, certificat HTTPS pas obtenu | Attend l'état `Running`, redemande le certificat toutes les 30 s |
| Serveur injoignable après une coupure de courant | Funnel gardé d'avant, mais plus annoncé aux relais Tailscale | `tailscale serve reset` puis `funnel --bg 8090` **à chaque démarrage** |
| Adresse publique qui tombe en cours de route | Relais Tailscale | Teste `/api/health` toutes les 3 min : Funnel recréé après 2 échecs, module relancé après 4 (chien de garde) |

**Garder ces trois protections** dans tout nouveau module.
