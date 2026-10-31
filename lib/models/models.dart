// Modèles de données pour l'application Chauffeur Mji Safi Connect

class RestitutionResponse {
  final bool succes;
  final String decision;
  final double distanceMetres;
  final String message;
  final bool alerteDeclenchee;
  final PoubelleChauffeur? poubelle;

  RestitutionResponse({
    required this.succes,
    required this.decision,
    required this.distanceMetres,
    required this.message,
    required this.alerteDeclenchee,
    this.poubelle,
  });

  factory RestitutionResponse.fromJson(Map<String, dynamic> json) {
    return RestitutionResponse(
      succes: json['succes'] ?? false,
      decision: json['decision'] ?? '',
      distanceMetres: (json['distance_metres'] as num?)?.toDouble() ?? 0.0,
      message: json['message'] ?? '',
      alerteDeclenchee: json['alerte_declenchee'] ?? false,
      poubelle: json['poubelle'] != null
          ? PoubelleChauffeur.fromJson(json['poubelle'])
          : null,
    );
  }
}

class PoubelleChauffeur {
  final String id;
  final String binId;
  final String codePlaque;
  final String localisation;
  final double latitude;
  final double longitude;
  final double niveauRemplissage;
  final String statutSecurite;
  final double? batteriePct;

  PoubelleChauffeur({
    required this.id,
    required this.binId,
    required this.codePlaque,
    required this.localisation,
    required this.latitude,
    required this.longitude,
    required this.niveauRemplissage,
    required this.statutSecurite,
    this.batteriePct,
  });

  factory PoubelleChauffeur.fromJson(Map<String, dynamic> json) {
    return PoubelleChauffeur(
      id: json['id'] ?? '',
      binId: json['bin_id'] ?? '',
      codePlaque: json['code_plaque'] ?? json['bin_id'] ?? '',
      localisation: json['localisation'] ?? 'Goma',
      latitude: (json['latitude'] as num?)?.toDouble() ?? -1.67,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 29.23,
      niveauRemplissage:
          (json['niveau_remplissage'] as num?)?.toDouble() ?? 0.0,
      statutSecurite: json['statut_securite'] ?? 'SECURISE',
      batteriePct: (json['batterie_pct'] as num?)?.toDouble(),
    );
  }
}

class PointEtape {
  final String id;
  final int ordre;
  final double? distanceDepuisPrecedent;
  final String statut; // en_attente, visite, non_collecte
  final PoubelleChauffeur poubelle;

  PointEtape({
    required this.id,
    required this.ordre,
    this.distanceDepuisPrecedent,
    required this.statut,
    required this.poubelle,
  });

  factory PointEtape.fromJson(Map<String, dynamic> json) {
    return PointEtape(
      id: json['id'] ?? '',
      ordre: json['ordre'] ?? 0,
      distanceDepuisPrecedent: (json['distance_depuis_precedent'] as num?)?.toDouble(),
      statut: json['statut'] ?? 'en_attente',
      poubelle: PoubelleChauffeur.fromJson(json['poubelle'] ?? {}),
    );
  }
}

class TourneeChauffeur {
  final String id;
  final String date;
  final double distanceTotale;
  final int dureeEstimee;
  final String modeCalcul;
  final String statut;
  final String? heureDebut;
  final String? heureFin;
  final String? incidents;
  final int bacsCollectes;
  final List<PointEtape> points;

  TourneeChauffeur({
    required this.id,
    required this.date,
    required this.distanceTotale,
    required this.dureeEstimee,
    required this.modeCalcul,
    required this.statut,
    this.heureDebut,
    this.heureFin,
    this.incidents,
    this.bacsCollectes = 0,
    required this.points,
  });

  factory TourneeChauffeur.fromJson(Map<String, dynamic> json) {
    final rawPoints = json['points'] as List<dynamic>? ?? [];
    return TourneeChauffeur(
      id: json['id'] ?? '',
      date: json['date'] ?? '',
      distanceTotale:
          (json['distance_totale'] as num?)?.toDouble() ?? 0.0,
      dureeEstimee: json['duree_estimee'] ?? 0,
      modeCalcul: json['mode_calcul'] ?? 'routier_mapbox',
      statut: json['statut'] ?? 'planifiee',
      heureDebut: json['heure_debut'],
      heureFin: json['heure_fin'],
      incidents: json['incidents'],
      bacsCollectes: json['bacs_collectes'] ?? 0,
      points: rawPoints.map((p) => PointEtape.fromJson(p)).toList(),
    );
  }
}
