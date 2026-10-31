# 🚛 Mji Safi Connect — Application Mobile Chauffeur

> **Système Intelligent d'Assainissement Urbain et de Gestion des Déchets Solides**  
> **Terminal Embarqué Chauffeur : Supervision Temps Réel, Routage 2-Opt & Restitution Géocodée 3-Zones**  
> *Développé dans le cadre du Travail de Fin de Cycle (TFC) — ULPGL Goma (République Démocratique du Congo)*

---

## 📌 Présentation du Projet

**Mji Safi Connect - Mobile** est l'application mobile Flutter embarquée destinée aux chauffeurs et aux équipes de collecte des déchets de la ville de **Goma** (Nord-Kivu, RDC). 

Connectée au backend central FastAPI et à l'infrastructure IoT des bacs intelligents, l'application transforme le smartphone du chauffeur en un véritable **cockpit intelligent** d'aide à la décision et de traçabilité opérationnelle.

---

## ✨ Fonctionnalités Principales

### 1. 🔐 Authentification & Configuration Dynamique
- **Sécurisation par Token JWT** avec persistance locale sécurisée via `shared_preferences`.
- **Authentification double modalité** : Numéro de téléphone ou email avec mot de passe.
- **Gestion dynamique de l'URL API** : Sélection et sauvegarde à chaud de l'adresse du serveur backend (compatible émulateur Android `10.0.2.2`, réseau local Wi-Fi ou serveur distant en production).
- **Gestion du profil & Sécurité** : Changement de mot de passe sécurisé et déconnexion.

### 2. 🗺️ Cockpit Cartographique & Navigation Temps Réel
- **Cartographie haute performance** basée sur `flutter_map` et `latlong2`.
- **Bascule instantanée des couches** :
  - **Vue Satellite HD** (Esri World Imagery) pour visualiser le contexte réel des parcelles et ruelles de Goma.
  - **Vue Plan Rues** (OpenStreetMap).
- **Délimitation géographique stricte (Geofencing Goma)** : Bounding box dédiée empêchant toute dérive d'affichage ou projection erronée vers le lac Kivu ou la frontière rwandaise.
- **Télémétrie & Onde Radar Chauffeur (Cockpit Style Tesla)** :
  - Suivi continu de la position GPS haute précision.
  - Calcul du cap (orientation dynamique de l'icône du camion) et vitesse en km/h.
  - Onde radar pulsée indiquant le signal de position actif.
  - **Mode Suivi Caméra Automatique** : Recentrage intelligent de la vue sur le déplacement du véhicule.
- **Mode Démo & Simulation de Course** : Déplacement simulé le long de la route pour les soutenances et démonstrations académiques sans avoir à déplacer physiquement un camion.

### 3. 🛣️ Optimisation des Tournées & Algorithme 2-Opt
- **Visualisation des étapes ordonnées** : Marqueurs numérotés des bacs à collecter selon l'ordre optimal calculé par l'algorithme d'optimisation combinatoire (2-Opt).
- **Tracé routier sub-atomique haute précision** : Intégration du réseau viaire réel de Goma via OSRM / Mapbox, calculant le tracé exact depuis la position courante du camion ou le Dépôt central ULPGL Goma.
- **Cycle de vie complet de tournée** :
  - Démarrage de la tournée (horodatage officiel).
  - Validation des étapes de collecte (en attente, collecté, anomalie).
  - Clôture de tournée avec calcul automatique du temps écoulé, saisie du rapport d'incidents et comptage des bacs vidés.

### 4. 📷 Restitution Physique Géocodée & Détection de Fraude (3-Zones)
- **Scanner QR Code industriel** : Intégration de `mobile_scanner` avec mire de ciblage calibrée pour les plaques métalliques rivetées (80x80 mm).
- **Saisie manuelle de secours** : Dialogue d'entrée du code alphanumérique gravé au laser sous le QR code en cas de salissure ou d'usure de la plaque.
- **Algorithme d'analyse spatiale 3-Zones** :
  - 🟢 **Zone 1 (< 5 m)** : *Restitution conforme* — Les écarts mineurs dus au bruit GPS sont filtrés.
  - 🔵 **Zone 2 (5 m – 30 m)** : *Recalibrage de parcelle* — Le bac a été repositionné dans la même concession ; mise à jour automatique des coordonnées géographiques.
  - 🔴 **Zone 3 (> 30 m)** : *Suspicion de vol / Anomalie critique* — Déclenchement immédiat d'une alerte de sécurité et verrouillage du bac.

---

## 🏗️ Architecture du Projet

```text
lib/
├── main.dart                  # Point d'entrée de l'application & initialisation des routes
├── models/
│   └── models.dart            # Modèles de données (Tournee, PointEtape, Poubelle, Restitution)
├── screens/
│   ├── login_screen.dart      # Authentification, configuration IP serveur, ergonomie responsive
│   ├── tournee_screen.dart    # Cockpit cartographique, suivi temps réel, gestion de tournée
│   └── scan_screen.dart       # Scanner caméra laser, géolocalisation & décision spatiale 3-zones
└── services/
    └── api_service.dart       # Client HTTP REST, gestion JWT, géolocalisation & appels backend
```

---

## 🛠️ Stack Technique & Dépendances

| Dépendance | Rôle / Utilisation |
|---|---|
| **Flutter SDK** (`>=3.0.0 <4.0.0`) | Framework UI multiplateforme avec Material Design 3 |
| **http** (`^1.2.0`) | Communication avec l'API REST FastAPI |
| **geolocator** (`^11.0.0`) | Capture haute précision du signal GPS du smartphone |
| **flutter_map** (`^6.1.0`) & **latlong2** (`^0.9.0`) | Rendu cartographique vectoriel et raster (OSM & Esri Satellite) |
| **mobile_scanner** (`^5.1.0`) | Décodage ultra-rapide des QR codes des plaques de bacs |
| **shared_preferences** (`^2.2.2`) | Stockage local persistant du token JWT et des préférences de configuration |
| **intl** (`^0.19.0`) | Formatage des dates et heures |

---

## 🚀 Installation & Lancement

### 1. Prérequis
- [Flutter SDK](https://docs.flutter.dev/get-started/install) installé et configuré (`flutter doctor`).
- Un appareil Android en mode débogage USB ou un émulateur Android (ex. Android Studio).
- Le backend **Mji Safi Connect** en cours d'exécution.

### 2. Cloner le Répertoire
```bash
git clone https://github.com/Projet-Mji-Safi-Connect/Mji_Safi_Connect-mobile.git
cd Mji_Safi_Connect-mobile
```

### 3. Installer les Dépendances
```bash
flutter pub get
```

### 4. Lancer les Tests & Analyses Statiques
```bash
flutter analyze
flutter test
```

### 5. Exécuter l'Application
```bash
# Pour un émulateur Android connecté :
flutter run

# Pour une cible spécifique :
flutter run -d <device_id>
```

---

## 📡 Configuration Réseau & Backend

Dans l'écran de connexion de l'application, déroulez le panneau **"Configuration Réseau & Serveur"** pour définir l'URL de l'API selon votre environnement :

- **Émulateur Android officiel** : `http://10.0.2.2:8000`
- **Smartphone physique (Wi-Fi local)** : `http://192.168.x.x:8000` (adresse IP de votre machine hôte)
- **Serveur de Production** : `https://api.mjisafi-connect.cd`

---

## 🎓 Contexte Académique

- **Institution** : Université Libre des Pays des Grands Lacs (**ULPGL Goma**)
- **Faculté** : Faculté des Sciences et Technologies de l'Information
- **Projet** : Travail de Fin de Cycle (TFC) — Système Numérique d'Assainissement Urbain Intelligent pour la Ville de Goma
- **Année Académique** : 2025 – 2026

---

## 📄 Licence

Ce projet est la propriété académique et technique du projet **Mji Safi Connect**. Tous droits réservés.
