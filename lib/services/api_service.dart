import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';

class ApiService {
  // Détection dynamique de l'environnement : localhost:8000 sur Web, IP LAN Wi-Fi par défaut sur Android physique
  static String get defaultBaseUrl {
    if (kIsWeb) {
      return 'http://localhost:8000';
    }
    return 'http://192.168.1.78:8000';
  }

  static String baseUrl = defaultBaseUrl;

  static Future<void> setBaseUrl(String url) async {
    final normalized = url.trim().replaceAll(RegExp(r'/+$'), '');
    baseUrl = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('api_base_url', normalized);
  }

  /// Teste si une URL backend répond avec un statut HTTP 200 sur `/`
  static Future<bool> _probeUrl(String url) async {
    try {
      final res = await http
          .get(Uri.parse('$url/'))
          .timeout(const Duration(seconds: 2));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Détecte automatiquement la première URL backend joignable (Wi-Fi LAN, ADB reverse, Émulateur)
  static Future<String?> autoDetectBackendUrl({String? preferredUrl}) async {
    final candidates = <String>[
      if (preferredUrl != null && preferredUrl.trim().isNotEmpty)
        preferredUrl.trim().replaceAll(RegExp(r'/+$'), ''),
      'http://192.168.1.78:8000',
      'http://127.0.0.1:8000',
      'http://10.0.2.2:8000',
    ];
    final unique = candidates.toSet().toList();
    for (final candidate in unique) {
      if (await _probeUrl(candidate)) {
        await setBaseUrl(candidate);
        debugPrint('Backend auto-détecté sur : $candidate');
        return candidate;
      }
    }
    return null;
  }

  static Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('jwt_token');
  }

  static Future<void> saveToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('jwt_token', token);
  }

  static Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('jwt_token');
  }

  /// Connexion Chauffeur détaillée (distingue erreur d'identifiants vs serveur injoignable + auto-repli)
  static Future<Map<String, dynamic>> loginDetails(
    String identifiant,
    String password,
  ) async {
    Future<http.Response> sendLogin(String targetUrl) {
      return http
          .post(
            Uri.parse('$targetUrl/auth/login'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': identifiant.trim(),
              'mot_de_passe': password,
            }),
          )
          .timeout(const Duration(seconds: 6));
    }

    http.Response? response;
    try {
      response = await sendLogin(baseUrl);
    } catch (e) {
      debugPrint('Exception réseau login sur $baseUrl: $e');
      // Tentative d'auto-détection d'une URL backend joignable (ex: passage émulateur -> Pixel 8 Wi-Fi)
      final detected = await autoDetectBackendUrl(preferredUrl: baseUrl);
      if (detected != null) {
        try {
          response = await sendLogin(detected);
        } catch (e2) {
          debugPrint('Échec après auto-détection sur $detected: $e2');
        }
      }
    }

    if (response == null) {
      return {
        'succes': false,
        'type': 'network',
        'message':
            'Serveur backend injoignable ($baseUrl). Vérifiez que le backend tourne et que votre téléphone est sur le même Wi-Fi, ou ajustez l\'IP dans Paramètres Réseau Backend.',
      };
    }

    if (response.statusCode == 200) {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final token = data['access_token'];
      if (token != null) {
        await saveToken(token);
        return {'succes': true, 'url': baseUrl};
      }
    }

    String detail =
        'Identifiants incorrects ou compte inactif. Vérifiez vos accès auprès de l\'administrateur.';
    try {
      final errBody = jsonDecode(utf8.decode(response.bodyBytes));
      if (errBody is Map && errBody['detail'] is String) {
        detail = errBody['detail'] as String;
      }
    } catch (_) {}

    debugPrint('Erreur login HTTP ${response.statusCode}: ${response.body}');
    return {
      'succes': false,
      'type': 'auth',
      'message': detail,
    };
  }

  /// Connexion Chauffeur (Support Téléphone ou Email + Mot de passe)
  static Future<bool> login(String identifiant, String password) async {
    final res = await loginDetails(identifiant, password);
    return res['succes'] == true;
  }

  /// Récupérer le profil connecté (Chauffeur / Admin)
  static Future<Map<String, dynamic>?> getProfil() async {
    final token = await getToken();
    if (token == null) return null;
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/auth/moi'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );
      if (response.statusCode == 200) {
        return jsonDecode(utf8.decode(response.bodyBytes));
      }
    } catch (e) {
      debugPrint('Erreur getProfil: $e');
    }
    return null;
  }

  /// Modifier le mot de passe du compte connecté
  static Future<Map<String, dynamic>> changerMotDePasse({
    required String ancienMotDePasse,
    required String nouveauMotDePasse,
  }) async {
    final token = await getToken();
    if (token == null) {
      return {'succes': false, 'message': 'Session expirée. Veuillez vous reconnecter.'};
    }
    try {
      final response = await http.put(
        Uri.parse('$baseUrl/auth/changer-mot-de-passe'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'ancien_mot_de_passe': ancienMotDePasse,
          'nouveau_mot_de_passe': nouveauMotDePasse,
        }),
      );
      if (response.statusCode == 200) {
        return {'succes': true, 'message': 'Mot de passe modifié avec succès !'};
      } else {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        return {
          'succes': false,
          'message': data['detail'] ?? 'Erreur lors de la modification du mot de passe.'
        };
      }
    } catch (e) {
      return {'succes': false, 'message': 'Erreur de connexion : $e'};
    }
  }

  /// Obtenir la position GPS courante haute précision du smartphone
  static Future<Position?> getPositionGPS() async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return null;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        return null;
      }
    }

    if (permission == LocationPermission.deniedForever) {
      return null;
    }

    return await Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
      timeLimit: const Duration(seconds: 8),
    );
  }

  /// Récupérer les tournées affectées au chauffeur
  static Future<List<TourneeChauffeur>> getTournees() async {
    final token = await getToken();
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/tournees'),
        headers: {
          'Content-Type': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode == 200) {
        final List<dynamic> list = jsonDecode(response.body);
        return list.map((item) => TourneeChauffeur.fromJson(item)).toList();
      }
      return [];
    } catch (e) {
      debugPrint('Erreur getTournees: $e');
      return [];
    }
  }

  /// Démarre la tournée (enregistre l'heure de début et statut en_cours)
  static Future<TourneeChauffeur?> demarrerTournee(String tourneeId) async {
    final token = await getToken();
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/tournees/$tourneeId/demarrer'),
        headers: {
          'Content-Type': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        return TourneeChauffeur.fromJson(data);
      }
      return null;
    } catch (e) {
      debugPrint('Erreur demarrerTournee: $e');
      return null;
    }
  }

  /// Clôture la tournée avec rapport d'incidents et statistiques de collecte
  static Future<TourneeChauffeur?> terminerTournee(
    String tourneeId, {
    String? incidents,
    int? bacsCollectes,
  }) async {
    final token = await getToken();
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/tournees/$tourneeId/terminer'),
        headers: {
          'Content-Type': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          if (incidents != null) 'incidents': incidents,
          if (bacsCollectes != null) 'bacs_collectes': bacsCollectes,
        }),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        return TourneeChauffeur.fromJson(data);
      }
      return null;
    } catch (e) {
      debugPrint('Erreur terminerTournee: $e');
      return null;
    }
  }

  /// Récupère le tracé sub-atomique haute précision suivant le réseau des rues de Goma
  /// Démarre exactement de la position GPS réelle du camion si spécifiée
  static Future<Map<String, dynamic>?> getGeometrieRoutiere(
    String tourneeId, {
    double? latDepart,
    double? lonDepart,
  }) async {
    final token = await getToken();
    try {
      String url = '$baseUrl/tournees/$tourneeId/geometrie-routiere';
      if (latDepart != null && lonDepart != null) {
        url += '?lat_depart=$latDepart&lon_depart=$lonDepart';
      }

      final response = await http.get(
        Uri.parse(url),
        headers: {
          'Content-Type': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
      );
      if (response.statusCode == 200) {
        return jsonDecode(utf8.decode(response.bodyBytes));
      }
      return null;
    } catch (e) {
      debugPrint('Erreur getGeometrieRoutiere: $e');
      return null;
    }
  }

  /// Confirme manuellement ou après scan la collecte d'un point
  static Future<bool> confirmerCollectePoint({
    required String pointId,
    required bool collecteEffectuee,
  }) async {
    final token = await getToken();
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/points/$pointId/confirmer'),
        headers: {
          'Content-Type': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'collecte_effectuee': collecteEffectuee}),
      );
      return response.statusCode == 201 || response.statusCode == 200;
    } catch (e) {
      debugPrint('Erreur confirmerCollectePoint: $e');
      return false;
    }
  }

  /// Envoi du Scan de Restitution physique avec coordonnées GPS
  /// Appel de l'algorithme 3-Zones de Mji Safi Connect
  static Future<RestitutionResponse> scanRestitution({
    required String codePlaque,
    required double latitude,
    required double longitude,
    String? tourneeId,
  }) async {
    final token = await getToken();
    final bodyData = {
      'code_ou_id': codePlaque,
      'latitude': latitude,
      'longitude': longitude,
    };

    try {
      final response = await http.post(
        Uri.parse('$baseUrl/securite/scan-restitution'),
        headers: {
          'Content-Type': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
        body: jsonEncode(bodyData),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        return RestitutionResponse.fromJson(data);
      } else {
        final errorData = jsonDecode(utf8.decode(response.bodyBytes));
        return RestitutionResponse(
          succes: false,
          decision: 'ERREUR_HTTP',
          distanceMetres: 0.0,
          message: errorData['detail'] ?? 'Erreur lors du scan',
          alerteDeclenchee: false,
        );
      }
    } catch (e) {
      return RestitutionResponse(
        succes: false,
        decision: 'EXCEPTION_RESEAU',
        distanceMetres: 0.0,
        message: 'Erreur réseau de communication: $e',
        alerteDeclenchee: false,
      );
    }
  }
}
