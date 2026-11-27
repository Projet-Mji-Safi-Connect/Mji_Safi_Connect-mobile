import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import '../services/api_service.dart';
import '../models/models.dart';
import 'scan_screen.dart';
import 'login_screen.dart';

class TourneeScreen extends StatefulWidget {
  const TourneeScreen({super.key});

  @override
  State<TourneeScreen> createState() => _TourneeScreenState();
}

class _TourneeScreenState extends State<TourneeScreen> with TickerProviderStateMixin {
  TourneeChauffeur? _tournee;
  bool _isLoading = true;
  int _tabIndex = 1; // 0 = Liste, 1 = Carte (par défaut sur la carte GPS)

  // Informations Chauffeur
  String _chauffeurNom = 'Chauffeur';
  String _chauffeurEmail = '';

  // Mode de rendu cartographique : Satellite HD vs Plan Rues
  bool _modeSatellite = true;

  // Délimitation stricte pour la ville de Goma (RDC)
  // Prévient toute dérive vers le Rwanda / Gisenyi
  static final LatLngBounds _limitesGoma = LatLngBounds(
    const LatLng(-1.725, 29.170), // Sud-Ouest (Lac Kivu / Kyeshero)
    const LatLng(-1.620, 29.255), // Nord-Est (Frontière Rwanda / Munigi)
  );

  // Position exacte du Dépôt central ULPGL Campus Salomon (061, Goma)
  static const LatLng _depotULPGL = LatLng(-1.65854, 29.18286);

  // Navigation GPS & Cockpit Tesla Chauffeur
  final MapController _mapController = MapController();
  LatLng? _positionChauffeur;
  StreamSubscription<Position>? _positionStreamSub;

  // Animation Onde Radar & Télémétrie en temps réel (Cockpit Tesla)
  late AnimationController _radarController;
  double _capChauffeur = 0.0; // Orientation en degrés (0 = Nord, 90 = Est...)
  double _vitesseKmh = 0.0;
  bool _suiviTeslaActif = true; // La caméra suit automatiquement le camion
  bool _simulationDemoActive = false; // Mode Démo Déplacement Tesla pour la soutenance
  bool _simulationEnPause = false; // Pause interactive de la simulation
  Timer? _demoTimer;
  int _demoIndexRoute = 0;

  // Affichage temporaire du bandeau de clôture (disparaît après 4 secondes)
  bool _afficherBandeauTermine = false;
  Timer? _timerBandeauTermine;

  // Tracé sub-atomique haute précision (rues et avenues réelles de Goma via OSRM)
  List<LatLng> _geometrieRoutiere = [];

  // Étape courante active dans la tournée
  int _indexEtapeCourante = 0;

  @override
  void initState() {
    super.initState();
    _radarController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
    _geometrieRoutiere = <LatLng>[];
    _chargerProfil();
    _chargerTournee();
    _initialiserSuiviGPS();
  }

  @override
  void dispose() {
    _positionStreamSub?.cancel();
    _radarController.dispose();
    _demoTimer?.cancel();
    _timerBandeauTermine?.cancel();
    super.dispose();
  }

  /// Chargement du profil connecté depuis le backend
  Future<void> _chargerProfil() async {
    final profil = await ApiService.getProfil();
    if (profil != null && mounted) {
      setState(() {
        _chauffeurNom = profil['nom'] ?? 'Chauffeur';
        _chauffeurEmail = profil['email'] ?? '';
      });
    }
  }

  /// Initialisation du flux GPS en temps réel
  Future<void> _initialiserSuiviGPS() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        setState(() {
          _positionChauffeur = _depotULPGL;
        });
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        setState(() {
          _positionChauffeur = _depotULPGL;
        });
        return;
      }

      // Position instantanée initiale
      final currentPos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 5),
      ).catchError((_) => Position(
            latitude: _depotULPGL.latitude,
            longitude: _depotULPGL.longitude,
            timestamp: DateTime.now(),
            accuracy: 10,
            altitude: 1500,
            altitudeAccuracy: 10,
            heading: 0,
            headingAccuracy: 0,
            speed: 0,
            speedAccuracy: 0,
          ));

      if (mounted) {
        setState(() {
          _positionChauffeur = LatLng(currentPos.latitude, currentPos.longitude);
        });
      }

      // Flux de déplacement en temps réel (Cockpit Tesla)
      _positionStreamSub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 3,
        ),
      ).listen((pos) {
        if (!mounted) return;

        double newHeading = pos.heading;
        if (newHeading == 0 && _positionChauffeur != null) {
          final dLat = pos.latitude - _positionChauffeur!.latitude;
          final dLon = pos.longitude - _positionChauffeur!.longitude;
          if (dLat != 0 || dLon != 0) {
            newHeading = (math.atan2(dLon, dLat) * 180 / math.pi + 360) % 360;
          }
        }

        final newPos = LatLng(pos.latitude, pos.longitude);
        setState(() {
          _positionChauffeur = newPos;
          if (newHeading > 0) _capChauffeur = newHeading;
          _vitesseKmh = pos.speed > 0 ? (pos.speed * 3.6) : 0.0;
        });

        if (_suiviTeslaActif) {
          _mapController.move(newPos, _mapController.camera.zoom);
        }
      });
    } catch (e) {
      debugPrint('Erreur initialisation GPS: $e');
      if (mounted) {
        setState(() {
          _positionChauffeur ??= _depotULPGL;
        });
      }
    }
  }

  /// Charge la tournée du chauffeur et télécharge son tracé sub-atomique
  Future<void> _chargerTournee() async {
    setState(() {
      _isLoading = true;
    });

    final tournees = await ApiService.getTournees();
    TourneeChauffeur? active;

    if (tournees.isNotEmpty) {
      // Priorité 1 : Tournée en cours
      active = tournees.firstWhere(
        (t) => t.statut == 'en_cours',
        orElse: () => tournees.firstWhere(
          (t) => t.statut == 'planifiee',
          orElse: () => tournees.first,
        ),
      );
    }

    if (mounted) {
      setState(() {
        _tournee = active;
        _isLoading = false;
        if (active != null) {
          _mettreAJourEtapeCourante(active);
        }
      });

      if (active != null) {
        _chargerGeometrieRoutiere(active.id);
      }
    }
  }

  /// Détermine la prochaine étape non encore collectée
  void _mettreAJourEtapeCourante(TourneeChauffeur tournee) {
    int premierNonVisite = tournee.points.indexWhere((p) => p.statut != 'visite');
    setState(() {
      _indexEtapeCourante = premierNonVisite >= 0 ? premierNonVisite : (tournee.points.length - 1);
    });
  }

  /// Téléchargement du tracé haute précision suivant le réseau routier de Goma
  /// Démarre directement de la position GPS réelle actuelle du camion
  Future<void> _chargerGeometrieRoutiere(String tourneeId) async {
    final data = await ApiService.getGeometrieRoutiere(
      tourneeId,
      latDepart: _positionChauffeur?.latitude,
      lonDepart: _positionChauffeur?.longitude,
    );
    if (data != null && data['coordinates'] is List && mounted) {
      final List raw = data['coordinates'];
      final List<LatLng> coords = [];
      for (var item in raw) {
        if (item is List && item.length >= 2) {
          coords.add(LatLng((item[0] as num).toDouble(), (item[1] as num).toDouble()));
        }
      }
      setState(() {
        _geometrieRoutiere = coords;
      });
    }
  }

  /// Calcul et mise à jour de la position et de l'orientation du camion le long du réseau viaire
  void _mettreAJourPositionSimulation() {
    if (_geometrieRoutiere.isEmpty) return;
    if (_demoIndexRoute < 0) _demoIndexRoute = 0;
    if (_demoIndexRoute >= _geometrieRoutiere.length) {
      _demoIndexRoute = _geometrieRoutiere.length - 1;
    }

    final ptActuel = _geometrieRoutiere[_demoIndexRoute];
    final ptSuivant = _demoIndexRoute < _geometrieRoutiere.length - 1
        ? _geometrieRoutiere[_demoIndexRoute + 1]
        : ptActuel;

    // Calcul dynamique du cap d'orientation
    final dLat = ptSuivant.latitude - ptActuel.latitude;
    final dLon = ptSuivant.longitude - ptActuel.longitude;
    double cap = _capChauffeur;
    if (dLat != 0 || dLon != 0) {
      cap = (math.atan2(dLon, dLat) * 180 / math.pi + 360) % 360;
    }

    // Vitesse urbaine simulée dynamique entre 28 et 42 km/h (0 si en pause)
    final vitesse = _simulationEnPause ? 0.0 : (30.0 + math.sin(_demoIndexRoute * 0.25) * 8.0);

    setState(() {
      _positionChauffeur = ptActuel;
      _capChauffeur = cap;
      _vitesseKmh = vitesse;
    });

    if (_suiviTeslaActif) {
      _mapController.move(ptActuel, _mapController.camera.zoom);
    }
  }

  /// Démarre la boucle temporelle du déplacement
  void _demarrerTimerSimulation() {
    _demoTimer?.cancel();
    _demoTimer = Timer.periodic(const Duration(milliseconds: 650), (timer) {
      if (!mounted || !_simulationDemoActive) {
        timer.cancel();
        return;
      }
      if (_simulationEnPause) {
        return; // Fige la position le temps de la pause
      }

      if (_demoIndexRoute >= _geometrieRoutiere.length - 1) {
        _demoIndexRoute = 0; // Boucle le circuit de la tournée
      } else {
        _demoIndexRoute++;
      }

      _mettreAJourPositionSimulation();
    });
  }

  /// Active / Désactive la simulation de conduite en temps réel le long de la route (Mode Démo Jury)
  void _basculerSimulationTesla() {
    if (_simulationDemoActive) {
      _demoTimer?.cancel();
      setState(() {
        _simulationDemoActive = false;
        _simulationEnPause = false;
        _vitesseKmh = 0.0;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Simulation Démo arrêtée.'),
          duration: Duration(seconds: 2),
        ),
      );
    } else {
      if (_geometrieRoutiere.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tracé routier en cours de chargement...')),
        );
        return;
      }
      setState(() {
        _simulationDemoActive = true;
        _simulationEnPause = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('⚡ Cockpit Tesla Activé : Déplacement fluide en temps réel le long des rues de Goma.'),
          backgroundColor: Color(0xFF0F172A),
          duration: Duration(seconds: 3),
        ),
      );

      _mettreAJourPositionSimulation();
      _demarrerTimerSimulation();
    }
  }

  /// Bascule l'état Pause / Reprendre
  void _togglePauseSimulationTesla() {
    if (!_simulationDemoActive) return;
    setState(() {
      _simulationEnPause = !_simulationEnPause;
      _vitesseKmh = _simulationEnPause ? 0.0 : 30.0;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_simulationEnPause ? '⏸️ Simulation en Pause' : '▶️ Simulation Reprise'),
        duration: const Duration(seconds: 1),
        backgroundColor: const Color(0xFF0F172A),
      ),
    );
  }

  /// Recommence la simulation depuis le point initial (Dépôt v0)
  void _recommencerSimulationTesla() {
    if (_geometrieRoutiere.isEmpty) return;
    setState(() {
      _demoIndexRoute = 0;
      _simulationDemoActive = true;
      _simulationEnPause = false;
    });
    _mettreAJourPositionSimulation();
    _demarrerTimerSimulation();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('🔄 Simulation redémarrée depuis le Dépôt v0 / Point initial'),
        duration: Duration(seconds: 2),
        backgroundColor: Color(0xFF1864AB),
      ),
    );
  }

  /// Recule le camion de plusieurs étapes sur le réseau routier
  void _reculerSimulationTesla([int pas = 12]) {
    if (_geometrieRoutiere.isEmpty) return;
    setState(() {
      _demoIndexRoute = math.max(0, _demoIndexRoute - pas);
    });
    _mettreAJourPositionSimulation();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('⏪ Retour arrière : Étape #$_demoIndexRoute / ${_geometrieRoutiere.length}'),
        duration: const Duration(milliseconds: 900),
        backgroundColor: const Color(0xFF0F172A),
      ),
    );
  }

  /// Avance le camion de plusieurs étapes sur le réseau routier
  void _avancerSimulationTesla([int pas = 12]) {
    if (_geometrieRoutiere.isEmpty) return;
    setState(() {
      _demoIndexRoute = math.min(_geometrieRoutiere.length - 1, _demoIndexRoute + pas);
    });
    _mettreAJourPositionSimulation();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('⏩ Avance rapide : Étape #$_demoIndexRoute / ${_geometrieRoutiere.length}'),
        duration: const Duration(milliseconds: 900),
        backgroundColor: const Color(0xFF0F172A),
      ),
    );
  }

  /// Action : DÉMARRER LA TOURNÉE
  Future<void> _actionDemarrerTournee() async {
    if (_tournee == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.play_circle_fill, color: Color(0xFF2B8A3E), size: 28),
            SizedBox(width: 8),
            Text('Démarrer la collecte', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Vous êtes sur le point de démarrer la tournée #${_tournee!.id.substring(0, 8)}.',
              style: const TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.green.shade200),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline, color: Color(0xFF2B8A3E), size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'L\'heure de départ sera enregistrée et le guidage GPS depuis la position actuelle du camion vers le 1er bac sera activé.',
                      style: TextStyle(fontSize: 12, color: Colors.green.shade900),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.navigation, size: 18),
            label: const Text('Démarrer maintenant'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2B8A3E),
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isLoading = true);
    final maj = await ApiService.demarrerTournee(_tournee!.id);
    if (maj != null && mounted) {
      setState(() {
        _tournee = maj;
        _isLoading = false;
        _mettreAJourEtapeCourante(maj);
      });
      // Zoom ultra-précis au niveau de la rue et de l'habitation cible (19.5 — overzoom satellite)
      _centrerSurEtapeCourante(zoomNiveau: 19.5);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('🚀 Tournée démarrée ! Guidage haute précision activé vers la première habitation.'),
          backgroundColor: Color(0xFF2B8A3E),
          duration: Duration(seconds: 3),
        ),
      );
    } else {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Action : TERMINER LA TOURNÉE avec rapport d'incidents
  Future<void> _actionTerminerTournee() async {
    if (_tournee == null) return;

    final incidentsController = TextEditingController();
    final List<String> tagsIncidents = [];
    final tagsDisponibles = [
      '🚨 Vol suspect / Bac disparu',
      '🚧 Bac inaccessible (Portail fermé)',
      '⚡ Panne capteur IoT / Vandalisme',
      '🛑 Route impraticable / Ravin / Boue',
      '📦 Débordement critique hors bac',
      'Trafic dense / Ralentissement',
      'Pluie torrentielle',
      'Panne mécanique du camion',
    ];

    final int total = _tournee!.points.length;
    final int bacsCollectes = _tournee!.points.where((p) => p.statut == 'visite').length;
    final int restants = total - bacsCollectes;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.task_alt, color: Color(0xFF1971C2), size: 26),
              SizedBox(width: 8),
              Text('Clôturer la tournée', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Bilan de collecte
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.blue.shade200),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.delete_sweep, color: Color(0xFF1971C2), size: 28),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$bacsCollectes sur $total bacs collectés',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                          Text(
                            '${_tournee!.distanceTotale.toStringAsFixed(1)} km parcourus',
                            style: const TextStyle(fontSize: 12, color: Colors.black54),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (restants > 0) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.amber.shade400),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '⚠️ Tournée incomplète ($restants bacs restants). Vous devez obligatoirement sélectionner un motif d\'incident pour justifier cette clôture anticipée.',
                            style: const TextStyle(fontSize: 11, color: Colors.brown, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                const Text(
                  'Avez-vous rencontré des incidents ou difficultés ?',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: tagsDisponibles.map((tag) {
                    final sel = tagsIncidents.contains(tag);
                    return FilterChip(
                      label: Text(tag, style: TextStyle(fontSize: 11, color: sel ? Colors.white : Colors.black87)),
                      selected: sel,
                      selectedColor: const Color(0xFFE03131),
                      checkmarkColor: Colors.white,
                      onSelected: (val) {
                        setDlgState(() {
                          if (val) {
                            tagsIncidents.add(tag);
                          } else {
                            tagsIncidents.remove(tag);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: incidentsController,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: 'Observations complémentaires (optionnel)',
                    hintText: 'Ex: Avenue fermée pour travaux, bac GOM-002 déplacé...',
                    hintStyle: const TextStyle(fontSize: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    contentPadding: const EdgeInsets.all(10),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler'),
            ),
            ElevatedButton.icon(
              onPressed: () {
                if (restants > 0 && tagsIncidents.isEmpty && incidentsController.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('⚠️ Clôture bloquée : il reste $restants bacs. Vous devez obligatoirement sélectionner un motif d\'incident justifiant l\'interruption.'),
                      backgroundColor: const Color(0xFFE03131),
                      duration: const Duration(seconds: 4),
                    ),
                  );
                  return;
                }
                Navigator.pop(ctx, true);
              },
              icon: const Icon(Icons.check, size: 18),
              label: Text(restants > 0 ? 'Justifier et interrompre' : 'Enregistrer et clôturer'),
              style: ElevatedButton.styleFrom(
                backgroundColor: restants > 0 ? const Color(0xFFE03131) : const Color(0xFF1971C2),
                foregroundColor: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );

    if (confirm != true) return;

    // Concaténation des tags et du texte
    final List<String> morceaux = [];
    if (tagsIncidents.isNotEmpty) {
      morceaux.add('Tags: ${tagsIncidents.join(', ')}');
    }
    if (incidentsController.text.trim().isNotEmpty) {
      morceaux.add(incidentsController.text.trim());
    }
    final String texteIncident = morceaux.join(' — ');

    setState(() => _isLoading = true);
    final maj = await ApiService.terminerTournee(
      _tournee!.id,
      incidents: texteIncident.isNotEmpty ? texteIncident : 'Aucun incident signalé',
      bacsCollectes: bacsCollectes,
    );

    if (maj != null && mounted) {
      setState(() {
        _tournee = maj;
        _isLoading = false;
        _afficherBandeauTermine = true;
      });
      // Le bandeau bleu s'affiche 4 secondes puis disparaît automatiquement
      _timerBandeauTermine?.cancel();
      _timerBandeauTermine = Timer(const Duration(seconds: 4), () {
        if (mounted) {
          setState(() => _afficherBandeauTermine = false);
        }
      });
      // Message de succès qui s'affiche pendant 3 secondes puis disparaît automatiquement
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('🏆 Tournée clôturée avec succès ! Les données et incidents sont archivés.'),
          backgroundColor: Color(0xFF1971C2),
          duration: Duration(seconds: 3),
        ),
      );
    } else {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Validation manuelle ou scan d'une étape
  Future<void> _validerCollecteEtape(PointEtape etape) async {
    final succes = await ApiService.confirmerCollectePoint(
      pointId: etape.id,
      collecteEffectuee: true,
    );

    if (succes && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Bac ${etape.poubelle.binId} validé avec succès !'),
          backgroundColor: const Color(0xFF2B8A3E),
          duration: const Duration(seconds: 2),
        ),
      );
      await _chargerTournee();
      _avancerVersEtapeSuivante();
    }
  }

  /// Avancer la caméra vers l'étape suivante
  void _avancerVersEtapeSuivante() {
    if (_tournee == null) return;
    int next = _tournee!.points.indexWhere((p) => p.statut != 'visite');
    if (next >= 0 && mounted) {
      setState(() {
        _indexEtapeCourante = next;
      });
      _centrerSurEtapeCourante();
    }
  }

  /// Recentrage animé de la caméra sur l'étape courante (zoom niveau rue / habitation)
  void _centrerSurEtapeCourante({double zoomNiveau = 18.0}) {
    if (_tournee == null || _tournee!.points.isEmpty) return;
    if (_indexEtapeCourante < _tournee!.points.length) {
      final target = _tournee!.points[_indexEtapeCourante].poubelle;
      _mapController.move(LatLng(target.latitude, target.longitude), zoomNiveau);
    }
  }

  /// Recentrage sur la position du camion Chauffeur
  void _centrerSurChauffeur() {
    if (_positionChauffeur != null) {
      _mapController.move(_positionChauffeur!, 16.0);
    }
  }

  /// Vue d'ensemble de la boucle dans Goma
  void _centrerVueGlobale() {
    _mapController.move(const LatLng(-1.675, 29.230), 13.5);
  }

  /// Calcul dynamique de la distance entre le chauffeur et la prochaine poubelle
  double _calculerDistanceVersProchainArret(PointEtape etape) {
    if (_positionChauffeur == null) return 0.0;
    return Geolocator.distanceBetween(
      _positionChauffeur!.latitude,
      _positionChauffeur!.longitude,
      etape.poubelle.latitude,
      etape.poubelle.longitude,
    );
  }

  /// Calcul dynamique de l'ETA en minutes (à 25 km/h en ville à Goma)
  int _calculerETAMinutes(double distanceMetres) {
    const double vitesseMetresParMinute = (25.0 * 1000.0) / 60.0; // ~416 m/min
    final int eta = (distanceMetres / vitesseMetresParMinute).ceil();
    return eta < 1 ? 1 : eta;
  }

  void _deconnexion() async {
    await ApiService.logout();
    if (mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
      );
    }
  }

  /// Dialogue sécurisé pour la modification du mot de passe
  void _ouvrirDialogueChangerMotDePasse() {
    final ancienController = TextEditingController();
    final nouveauController = TextEditingController();
    final confirmerController = TextEditingController();
    bool chargement = false;
    String? messageErreur;

    final messenger = ScaffoldMessenger.of(context);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (_, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.lock_reset, color: Color(0xFF2B8A3E)),
              SizedBox(width: 8),
              Text('Modifier mon mot de passe', style: TextStyle(fontSize: 17)),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Définissez votre propre mot de passe pour sécuriser l\'accès à vos tournées.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 14),
                if (messageErreur != null)
                  Container(
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.red.shade200),
                    ),
                    child: Text(
                      messageErreur!,
                      style: TextStyle(color: Colors.red.shade800, fontSize: 12),
                    ),
                  ),
                TextField(
                  controller: ancienController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Mot de passe actuel',
                    prefixIcon: Icon(Icons.key, size: 20),
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nouveauController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Nouveau mot de passe',
                    helperText: 'Au moins 8 caractères',
                    prefixIcon: Icon(Icons.lock_outline, size: 20),
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmerController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Confirmer le nouveau mot de passe',
                    prefixIcon: Icon(Icons.check_circle_outline, size: 20),
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: chargement ? null : () => Navigator.pop(ctx),
              child: const Text('Annuler'),
            ),
            ElevatedButton(
              onPressed: chargement
                  ? null
                  : () async {
                      final ancien = ancienController.text.trim();
                      final nouveau = nouveauController.text.trim();
                      final confirmation = confirmerController.text.trim();

                      if (ancien.isEmpty || nouveau.isEmpty) {
                        setDialogState(() {
                          messageErreur = 'Veuillez remplir tous les champs.';
                        });
                        return;
                      }

                      if (nouveau.length < 8) {
                        setDialogState(() {
                          messageErreur = 'Le mot de passe doit faire au moins 8 caractères.';
                        });
                        return;
                      }

                      if (nouveau != confirmation) {
                        setDialogState(() {
                          messageErreur = 'Les mots de passe ne correspondent pas.';
                        });
                        return;
                      }

                      setDialogState(() {
                        chargement = true;
                        messageErreur = null;
                      });

                      final res = await ApiService.changerMotDePasse(
                        ancienMotDePasse: ancien,
                        nouveauMotDePasse: nouveau,
                      );

                      if (res['succes'] == true) {
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                        }
                        if (mounted) {
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('Mot de passe mis à jour avec succès !'),
                              backgroundColor: Color(0xFF2B8A3E),
                            ),
                          );
                        }
                      } else {
                        setDialogState(() {
                          chargement = false;
                          messageErreur = res['message'];
                        });
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2B8A3E),
                foregroundColor: Colors.white,
              ),
              child: chargement
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if ((_geometrieRoutiere as dynamic) == null) {
      _geometrieRoutiere = <LatLng>[];
    }
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Mji Safi Connect',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _chauffeurNom,
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (_tournee != null)
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _tournee!.statut == 'en_cours'
                          ? Colors.amberAccent
                          : (_tournee!.statut == 'terminee' ? Colors.lightGreenAccent : Colors.white70),
                    ),
                  ),
                  Text(
                    _tournee!.statut == 'en_cours'
                        ? 'Collecte en cours • ${_tournee!.points.length} bacs'
                        : (_tournee!.statut == 'terminee'
                            ? 'Tournée terminée'
                            : 'Prête au départ • ${_tournee!.distanceTotale.toStringAsFixed(1)} km'),
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ],
              ),
          ],
        ),
        backgroundColor: const Color(0xFF1B4332), // Vert industriel profond
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualiser la tournée',
            onPressed: _chargerTournee,
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (valeur) {
              if (valeur == 'mot_de_passe') {
                _ouvrirDialogueChangerMotDePasse();
              } else if (valeur == 'deconnexion') {
                _deconnexion();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                enabled: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_chauffeurNom, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    if (_chauffeurEmail.isNotEmpty)
                      Text(_chauffeurEmail, style: const TextStyle(fontSize: 11, color: Colors.black54)),
                    const Divider(),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'mot_de_passe',
                child: Row(
                  children: [
                    Icon(Icons.key, size: 18, color: Colors.black87),
                    SizedBox(width: 10),
                    Text('Changer mot de passe'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'deconnexion',
                child: Row(
                  children: [
                    Icon(Icons.logout, size: 18, color: Colors.red),
                    SizedBox(width: 10),
                    Text('Déconnexion', style: TextStyle(color: Colors.red)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final bool estGrandEcran = constraints.maxWidth >= 850;

          if (_isLoading) {
            return const Center(child: CircularProgressIndicator(color: Color(0xFF2B8A3E)));
          }

          if (_tournee == null) {
            return _buildAucuneTournee();
          }

          // Mode Grand Écran (Tablette Android & Web) : Cockpit côte à côte
          if (estGrandEcran) {
            return Row(
              children: [
                SizedBox(
                  width: 440,
                  child: Scaffold(
                    backgroundColor: Colors.white,
                    body: _buildVueListe(),
                  ),
                ),
                const VerticalDivider(width: 1, thickness: 1, color: Color(0xFFE2E8F0)),
                Expanded(
                  child: _buildVueCarte(),
                ),
              ],
            );
          }

          // Mode Smartphone Android : Navigation onglets classique
          return IndexedStack(
            index: _tabIndex,
            children: [
              _buildVueListe(),
              _buildVueCarte(),
            ],
          );
        },
      ),
      bottomNavigationBar: MediaQuery.of(context).size.width >= 850
          ? null
          : BottomNavigationBar(
              currentIndex: _tabIndex,
              selectedItemColor: const Color(0xFF2B8A3E),
              unselectedItemColor: Colors.black54,
              onTap: (index) {
                setState(() {
                  _tabIndex = index;
                });
              },
              items: const [
                BottomNavigationBarItem(
                  icon: Icon(Icons.format_list_bulleted),
                  label: 'Feuille de route',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.satellite_alt),
                  label: 'Navigation Satellite GPS',
                ),
              ],
            ),
    );
  }

  Widget _buildAucuneTournee() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.route_outlined, size: 64, color: Colors.grey),
            const SizedBox(height: 16),
            Text(
              'Bienvenue $_chauffeurNom',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Aucune tournée n\'est encore planifiée ou assignée à votre compte pour aujourd\'hui.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: Colors.black54),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: _chargerTournee,
              icon: const Icon(Icons.refresh),
              label: const Text('Actualiser'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2B8A3E),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 1. Vue Liste : Feuille de route ordonnée 2-Opt
  // -------------------------------------------------------------------------
  Widget _buildVueListe() {
    final points = _tournee!.points;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: points.length,
      itemBuilder: (context, index) {
        final pt = points[index];
        final p = pt.poubelle;
        final bool estCritique = p.niveauRemplissage >= 80;
        final bool estVisite = pt.statut == 'visite';
        final bool estCourant = index == _indexEtapeCourante && _tournee!.statut == 'en_cours';

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          elevation: estCourant ? 4 : (estVisite ? 1 : 2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: estCourant
                  ? const Color(0xFF00E5FF)
                  : (estVisite
                      ? Colors.teal.shade200
                      : (estCritique ? Colors.red.shade400 : Colors.grey.shade300)),
              width: estCourant ? 2.5 : 1,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14.0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: estVisite
                      ? Colors.teal
                      : (estCritique ? Colors.red.shade700 : const Color(0xFF2B8A3E)),
                  child: estVisite
                      ? const Icon(Icons.check, color: Colors.white, size: 20)
                      : Text(
                          '${pt.ordre}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            p.binId,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              decoration: estVisite ? TextDecoration.lineThrough : null,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: estVisite
                                  ? Colors.teal.shade50
                                  : (estCritique ? Colors.red.shade100 : Colors.blue.shade50),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              estVisite ? 'Collecté' : '${p.niveauRemplissage.toStringAsFixed(0)}%',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: estVisite
                                    ? Colors.teal.shade900
                                    : (estCritique ? Colors.red.shade900 : Colors.blue.shade900),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        p.localisation,
                        style: const TextStyle(fontSize: 13, color: Colors.black54),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.grey.shade200,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              p.codePlaque,
                              style: const TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          if (p.batteriePct != null)
                            Text(
                              '🔋 ${p.batteriePct!.toStringAsFixed(0)}%',
                              style: TextStyle(
                                fontSize: 11,
                                color: p.batteriePct! < 20 ? Colors.red : Colors.black54,
                              ),
                            ),
                          const Spacer(),
                          if (pt.distanceDepuisPrecedent != null)
                            Text(
                              '+${pt.distanceDepuisPrecedent!.toStringAsFixed(2)} km',
                              style: const TextStyle(fontSize: 11, color: Colors.black45),
                            ),
                        ],
                      ),
                      if (!estVisite && _tournee!.statut == 'en_cours') ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => _validerCollecteEtape(pt),
                              icon: const Icon(Icons.check, size: 16),
                              label: const Text('Valider collecte', style: TextStyle(fontSize: 12)),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF2B8A3E),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: () async {
                                await Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => ScanScreen(tourneeId: _tournee?.id),
                                  ),
                                );
                                _chargerTournee();
                              },
                              icon: const Icon(Icons.qr_code_scanner, size: 16),
                              label: const Text('Scanner', style: TextStyle(fontSize: 12)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF2B8A3E),
                                foregroundColor: Colors.white,
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // -------------------------------------------------------------------------
  // 2. Vue Cartographique Haute Résolution Satellite & Guidage Routier Temps Réel
  // -------------------------------------------------------------------------
  Widget _buildVueCarte() {
    final points = _tournee!.points;

    // Tracé de repli direct si la géométrie OSRM n'est pas encore téléchargée
    final List<LatLng> parcoursFallback = [_depotULPGL];
    for (var pt in points) {
      parcoursFallback.add(LatLng(pt.poubelle.latitude, pt.poubelle.longitude));
    }
    parcoursFallback.add(_depotULPGL);

    final bool aGeometrie = (_geometrieRoutiere as dynamic) != null && _geometrieRoutiere.isNotEmpty;
    final List<LatLng> traceAffiche = aGeometrie
        ? _geometrieRoutiere
        : parcoursFallback;

    // Marqueurs sur la carte
    final List<Marker> markers = [];

    // 1. Dépôt Central ULPGL (Siège Flotte & Base Centrale)
    markers.add(
      Marker(
        point: _depotULPGL,
        width: 150,
        height: 56,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
              decoration: BoxDecoration(
                color: const Color(0xEE0B1329),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF00E5FF), width: 1.2),
                boxShadow: const [
                  BoxShadow(color: Colors.black54, blurRadius: 6, offset: Offset(0, 2)),
                ],
              ),
              child: const Text(
                '🎓 ULPGL Campus Salomon (061, Goma)',
                style: TextStyle(
                  color: Color(0xFF00E5FF),
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 1,
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: const Color(0xFF1864AB),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: const [
                  BoxShadow(color: Colors.black45, blurRadius: 4, offset: Offset(0, 2)),
                ],
              ),
              alignment: Alignment.center,
              child: const Icon(Icons.warehouse, color: Colors.white, size: 16),
            ),
          ],
        ),
      ),
    );

    // Repères Urbains Clés pour le Chauffeur
    final reperesMobile = [
      {'nom': 'Stade de l’Unité', 'pos': const LatLng(-1.6595, 29.2325), 'icon': Icons.stadium},
      {'nom': 'Hôpital Provincial', 'pos': const LatLng(-1.6635, 29.2210), 'icon': Icons.local_hospital},
      {'nom': 'Rond-Point Rutshuru', 'pos': const LatLng(-1.6780, 29.2290), 'icon': Icons.alt_route},
      {'nom': 'Marché Virunga', 'pos': const LatLng(-1.6570, 29.2310), 'icon': Icons.storefront},
    ];

    for (final r in reperesMobile) {
      markers.add(
        Marker(
          point: r['pos'] as LatLng,
          width: 124,
          height: 26,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xEE0B1329),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFFFDE047), width: 1),
              boxShadow: const [
                BoxShadow(color: Colors.black45, blurRadius: 4, offset: Offset(0, 1)),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(r['icon'] as IconData, color: const Color(0xFFFDE047), size: 12),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    r['nom'] as String,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // 2. Poubelles de la tournée
    for (int i = 0; i < points.length; i++) {
      final pt = points[i];
      final bool estVisite = pt.statut == 'visite';
      final bool estCritique = pt.poubelle.niveauRemplissage >= 80;
      final bool estCibleActive = i == _indexEtapeCourante && _tournee!.statut == 'en_cours';

      markers.add(
        Marker(
          point: LatLng(pt.poubelle.latitude, pt.poubelle.longitude),
          width: estCibleActive ? 52 : 38,
          height: estCibleActive ? 52 : 38,
          child: GestureDetector(
            onTap: () {
              setState(() {
                _indexEtapeCourante = i;
              });
              _centrerSurEtapeCourante();
            },
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (estCibleActive)
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xFF00E5FF), width: 3),
                      color: const Color(0x3300E5FF),
                    ),
                  ),
                Container(
                  width: estCibleActive ? 36 : 30,
                  height: estCibleActive ? 36 : 30,
                  decoration: BoxDecoration(
                    color: estVisite
                        ? Colors.teal
                        : (estCibleActive
                            ? const Color(0xFF00E5FF)
                            : (estCritique ? Colors.red.shade700 : const Color(0xFF1971C2))),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2.2),
                    boxShadow: const [
                      BoxShadow(color: Colors.black38, blurRadius: 5, offset: Offset(0, 2)),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: estVisite
                      ? const Icon(Icons.check, color: Colors.white, size: 16)
                      : Text(
                          '${pt.ordre}',
                          style: TextStyle(
                            color: estCibleActive ? Colors.black : Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: estCibleActive ? 14 : 12,
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // 3. Camion Chauffeur en temps réel — Cockpit Tesla avec rotation & onde radar
    if (_positionChauffeur != null) {
      final double capRad = (_capChauffeur * math.pi) / 180.0;
      markers.add(
        Marker(
          point: _positionChauffeur!,
          width: 72,
          height: 72,
          child: AnimatedBuilder(
            animation: _radarController,
            builder: (context, child) {
              final pulse = _radarController.value;
              return Stack(
                alignment: Alignment.center,
                children: [
                  // 1. Onde radar Tesla pulsante
                  Container(
                    width: 38 + (pulse * 30),
                    height: 38 + (pulse * 30),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF10B981).withValues(alpha: (1.0 - pulse) * 0.4),
                      border: Border.all(
                        color: const Color(0xFF00E5FF).withValues(alpha: (1.0 - pulse) * 0.8),
                        width: 1.5,
                      ),
                    ),
                  ),

                  // 2. Halo directionnel & Phares
                  Transform.rotate(
                    angle: capRad,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // Faisceau de phares avant vers la direction du cap
                        Positioned(
                          top: 0,
                          child: Container(
                            width: 16,
                            height: 14,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter,
                                colors: [
                                  Colors.amberAccent.withValues(alpha: 0.8),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),

                        // Corps du véhicule Tesla / Camion cybernétique
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _simulationDemoActive
                                  ? const Color(0xFF00E5FF)
                                  : const Color(0xFF10B981),
                              width: 2.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: _simulationDemoActive
                                    ? const Color(0x6600E5FF)
                                    : const Color(0x6610B981),
                                blurRadius: 10,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.navigation,
                            color: _simulationDemoActive
                                ? const Color(0xFF00E5FF)
                                : const Color(0xFF10B981),
                            size: 22,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    }

    final int bacsVisites = points.where((p) => p.statut == 'visite').length;
    final PointEtape? etapeActive = (_indexEtapeCourante >= 0 && _indexEtapeCourante < points.length)
        ? points[_indexEtapeCourante]
        : null;

    return Stack(
      children: [
        // -------------------------------------------------------------------
        // Moteur Cartographique FlutterMap avec Délimitation Stricte Goma
        // -------------------------------------------------------------------
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: _positionChauffeur ?? _depotULPGL,
            initialZoom: 15.5,
            minZoom: 12.0,
            maxZoom: 22.0,
            // Verrouille l'exploration à l'intérieur de la frontière de Goma
            cameraConstraint: CameraConstraint.contain(bounds: _limitesGoma),
          ),
          children: [
            // Couche de Tuiles : Satellite Ultra-HD Hybride (Maxar + Rues/Avenues/Quartiers HD) ou Plan Rues OSM
            if (_modeSatellite) ...[
              // 1. Orthomosaïque Satellite Maxar / Esri (Base pure sans coupure, native jusqu'à zoom 18, sur-échantillonnée jusqu'à 22)
              TileLayer(
                urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
                maxZoom: 22,
                maxNativeZoom: 18,
                userAgentPackageName: 'cd.mjisafi.mobile',
              ),
              // 2. Couche Transparente Hybride HD : Noms de Quartiers, Avenues, Rues, Ruelles et Repères
              TileLayer(
                urlTemplate: 'https://mt{s}.google.com/vt/lyrs=h&x={x}&y={y}&z={z}&scale=2&hl=fr',
                subdomains: const ['0', '1', '2', '3'],
                maxZoom: 22,
                maxNativeZoom: 22,
                retinaMode: true,
                userAgentPackageName: 'cd.mjisafi.mobile',
              ),
            ] else ...[
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'cd.mjisafi.mobile',
              ),
            ],

            // Tracé Polyline Routier Sub-atomique (Réseau viaire de Goma)
            PolylineLayer(
              polylines: [
                // Halo néon cyan extérieur pour lisibilité satellite
                Polyline(
                  points: traceAffiche,
                  color: const Color(0x5500E5FF),
                  strokeWidth: 8.0,
                ),
                // Ligne vectorielle de circulation centrale
                Polyline(
                  points: traceAffiche,
                  color: const Color(0xFF00E5FF),
                  strokeWidth: 3.5,
                ),
              ],
            ),

            MarkerLayer(markers: markers),
          ],
        ),

        // -------------------------------------------------------------------
        // HUD Haut : Navigation dynamique étape par étape
        // -------------------------------------------------------------------
        if (_tournee!.statut == 'en_cours' && etapeActive != null)
          _buildBandeauGuidageTempsReel(etapeActive, bacsVisites, points.length)
        else if (_afficherBandeauTermine)
          _buildBandeauTourneeTerminee(bacsVisites, points.length),

        // -------------------------------------------------------------------
        // HUD Simulation Démo : Recommencer, Reculer, Pause/Play, Avancer, Stop
        // -------------------------------------------------------------------
        if (_simulationDemoActive)
          Positioned(
            left: 14,
            right: 14,
            bottom: 125,
            child: _buildBarreControleSimulation(),
          ),

        // -------------------------------------------------------------------
        // HUD Bas : Contrôle du cycle de mission (Démarrer / Clôturer)
        // -------------------------------------------------------------------
        Positioned(
          left: 14,
          right: 14,
          bottom: 14,
          child: _buildPanneauActionMission(bacsVisites, points.length),
        ),

        // -------------------------------------------------------------------
        // Commandes Flottantes Latérales : Vue Satellite, Recentrage
        // -------------------------------------------------------------------
        Positioned(
          top: 80,
          right: 14,
          child: Column(
            children: [
              // Bouton Bascule Suivi Caméra Tesla Autopilot
              FloatingActionButton.small(
                heroTag: 'toggle_tesla_follow',
                backgroundColor: _suiviTeslaActif ? const Color(0xFF00E5FF) : Colors.white,
                foregroundColor: _suiviTeslaActif ? Colors.black : Colors.black87,
                tooltip: _suiviTeslaActif ? 'Désactiver suivi Tesla' : 'Activer suivi caméra Tesla',
                onPressed: () {
                  setState(() {
                    _suiviTeslaActif = !_suiviTeslaActif;
                  });
                  if (_suiviTeslaActif && _positionChauffeur != null) {
                    _mapController.move(_positionChauffeur!, 17.5);
                  }
                },
                child: const Icon(Icons.videocam),
              ),
              const SizedBox(height: 8),

              // Bouton Simulation Démo Tesla (Mode Cockpit Autonome pour Soutenance)
              FloatingActionButton.small(
                heroTag: 'toggle_simulation_tesla',
                backgroundColor: _simulationDemoActive
                    ? (_simulationEnPause ? const Color(0xFFFF922B) : const Color(0xFF10B981))
                    : Colors.white,
                foregroundColor: _simulationDemoActive ? Colors.white : const Color(0xFFFF922B),
                tooltip: _simulationDemoActive
                    ? (_simulationEnPause ? 'Reprendre la simulation démo' : 'Mettre en pause la simulation')
                    : 'Démarrer simulation Tesla démo',
                onPressed: _simulationDemoActive ? _togglePauseSimulationTesla : _basculerSimulationTesla,
                child: Icon(_simulationDemoActive
                    ? (_simulationEnPause ? Icons.play_arrow : Icons.pause)
                    : Icons.play_arrow),
              ),
              const SizedBox(height: 8),

              // Bouton Bascule Satellite HD / Plan Rues
              FloatingActionButton.small(
                heroTag: 'toggle_satellite',
                backgroundColor: Colors.white,
                foregroundColor: Colors.black87,
                tooltip: _modeSatellite ? 'Passer en plan Rues' : 'Passer en Satellite HD',
                onPressed: () {
                  setState(() {
                    _modeSatellite = !_modeSatellite;
                  });
                },
                child: Icon(_modeSatellite ? Icons.map : Icons.satellite_alt),
              ),
              const SizedBox(height: 8),

              // Recentrage Camion Chauffeur
              FloatingActionButton.small(
                heroTag: 'recenter_truck',
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF10B981),
                tooltip: 'Recentrer sur le camion',
                onPressed: _centrerSurChauffeur,
                child: const Icon(Icons.my_location),
              ),
              const SizedBox(height: 8),

              // Recentrage Arrêt Courant
              FloatingActionButton.small(
                heroTag: 'recenter_target',
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF00E5FF),
                tooltip: 'Centrer sur la poubelle cible',
                onPressed: _centrerSurEtapeCourante,
                child: const Icon(Icons.pin_drop),
              ),
              const SizedBox(height: 8),

              // Vue globale Goma
              FloatingActionButton.small(
                heroTag: 'overview_goma',
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF1864AB),
                tooltip: 'Vue globale de Goma',
                onPressed: _centrerVueGlobale,
                child: const Icon(Icons.zoom_out_map),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // 3. HUD Supérieur : Guidage cinématographique temps réel
  // -------------------------------------------------------------------------
  Widget _buildBandeauGuidageTempsReel(PointEtape etape, int visites, int total) {
    final double distMetres = _calculerDistanceVersProchainArret(etape);
    final int etaMin = _calculerETAMinutes(distMetres);
    final String distTexte = distMetres > 1000
        ? '${(distMetres / 1000).toStringAsFixed(1)} km'
        : '${distMetres.toStringAsFixed(0)} m';

    return Positioned(
      top: 12,
      left: 12,
      right: 12,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xEE0B1329), // Dark Tesla cockpit semi-transparent
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: _simulationDemoActive ? const Color(0xFFFF922B) : const Color(0xFF00E5FF),
            width: 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: _simulationDemoActive
                  ? const Color(0x55FF922B)
                  : const Color(0x5500E5FF),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00E5FF),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'ARRÊT #${etape.ordre}',
                    style: const TextStyle(
                      color: Colors.black,
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    etape.poubelle.binId,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                // HUD Tesla Télémétrie : Vitesse
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.5)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.speed, size: 12, color: Color(0xFF00E5FF)),
                      const SizedBox(width: 3),
                      Text(
                        '${_vitesseKmh.toStringAsFixed(0)} km/h',
                        style: const TextStyle(
                          color: Color(0xFF00E5FF),
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.red.shade900.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.red.shade400, width: 1),
                  ),
                  child: Text(
                    '${etape.poubelle.niveauRemplissage.toStringAsFixed(0)}% PLEIN',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              etape.poubelle.localisation,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Row(
                  children: [
                    const Icon(Icons.near_me, color: Color(0xFF00E5FF), size: 16),
                    const SizedBox(width: 4),
                    Text(
                      distTexte,
                      style: const TextStyle(
                        color: Color(0xFF00E5FF),
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                Row(
                  children: [
                    const Icon(Icons.timer_outlined, color: Colors.amberAccent, size: 16),
                    const SizedBox(width: 4),
                    Text(
                      '~ $etaMin min (25 km/h)',
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                Row(
                  children: [
                    const Icon(Icons.explore_outlined, color: Colors.tealAccent, size: 14),
                    const SizedBox(width: 3),
                    Text(
                      'CAP ${_capChauffeur.toStringAsFixed(0)}°',
                      style: const TextStyle(
                        color: Colors.tealAccent,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Text(
                  '$visites / $total faits',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ScanScreen(tourneeId: _tournee?.id),
                        ),
                      );
                      _chargerTournee();
                    },
                    icon: const Icon(Icons.qr_code_scanner, size: 16),
                    label: const Text('Scanner QR'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _validerCollecteEtape(etape),
                    icon: const Icon(Icons.check, size: 16),
                    label: const Text('Valider collecte'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBandeauTourneeTerminee(int visites, int total) {
    return Positioned(
      top: 12,
      left: 12,
      right: 12,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xEE1E3A8A),
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [
            BoxShadow(color: Colors.black45, blurRadius: 8, offset: Offset(0, 3)),
          ],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            const Icon(Icons.emoji_events, color: Colors.amberAccent, size: 30),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Tournée achevée avec succès !',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  Text(
                    'Total collecté : $visites sur $total bacs • Archivé en base de données',
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 4. Panneau Inférieur de Contrôle du Cycle de la Mission
  // -------------------------------------------------------------------------
  Widget _buildPanneauActionMission(int visites, int total) {
    final statut = _tournee!.statut;
    final double progression = total > 0 ? (visites / total) : 0.0;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xF2111827),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white12),
        boxShadow: const [
          BoxShadow(color: Colors.black54, blurRadius: 10, offset: Offset(0, 4)),
        ],
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Progression : $visites / $total bacs (${(progression * 100).toStringAsFixed(0)}%)',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12),
              ),
              Text(
                '${_tournee!.distanceTotale.toStringAsFixed(1)} km',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progression,
              minHeight: 6,
              backgroundColor: Colors.white12,
              valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF10B981)),
            ),
          ),
          const SizedBox(height: 12),

          // Bouton selon le statut opérationnel
          if (statut == 'planifiee')
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                onPressed: _actionDemarrerTournee,
                icon: const Icon(Icons.rocket_launch, size: 20),
                label: const Text(
                  'DÉMARRER LA COLLECTE',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, letterSpacing: 0.6),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF10B981),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            )
          else if (statut == 'en_cours')
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ScanScreen(tourneeId: _tournee?.id),
                        ),
                      );
                      _chargerTournee();
                    },
                    icon: const Icon(Icons.qr_code_scanner, size: 18),
                    label: const Text('SCANNER BAC', style: TextStyle(fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _actionTerminerTournee,
                    icon: Icon(visites >= total ? Icons.flag : Icons.flag_outlined, size: 18),
                    label: Text(
                      visites >= total ? 'CLÔTURER MISSION' : 'TERMINER ($visites/$total)',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFE03131),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ],
            )
          else
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _chargerTournee,
                icon: const Icon(Icons.replay, size: 18),
                label: const Text('Actualiser les tournées'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white38),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 5. HUD Démo Simulation Tesla : Barre de Contrôle Interactive
  // -------------------------------------------------------------------------
  Widget _buildBarreControleSimulation() {
    final int totalPoints = _geometrieRoutiere.length;
    final double progressionRoute = totalPoints > 0 ? (_demoIndexRoute / totalPoints).clamp(0.0, 1.0) : 0.0;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xF50F172A), // Dark slate Tesla
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _simulationEnPause ? const Color(0xFFFF922B) : const Color(0xFF00E5FF),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: _simulationEnPause
                ? const Color(0x44FF922B)
                : const Color(0x4400E5FF),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Ligne supérieure : En-tête télémétrique & badge état
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: _simulationEnPause ? const Color(0xFFFF922B) : const Color(0xFF00E5FF),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  _simulationEnPause ? Icons.pause : Icons.navigation,
                  size: 12,
                  color: Colors.black,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'SIMULATION DÉMO GPS',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 11,
                  letterSpacing: 0.5,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: _simulationEnPause
                      ? const Color(0xFFD97706).withValues(alpha: 0.3)
                      : const Color(0xFF0284C7).withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _simulationEnPause ? const Color(0xFFF59E0B) : const Color(0xFF38BDF8),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  _simulationEnPause ? 'EN PAUSE' : 'EN ROUTE',
                  style: TextStyle(
                    color: _simulationEnPause ? const Color(0xFFFBBF24) : const Color(0xFF38BDF8),
                    fontWeight: FontWeight.bold,
                    fontSize: 10,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Pt $_demoIndexRoute / $totalPoints',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),

          const SizedBox(height: 6),
          // Barre de progression sur le trajet routier
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: progressionRoute,
              minHeight: 4,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation<Color>(
                _simulationEnPause ? const Color(0xFFFF922B) : const Color(0xFF00E5FF),
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Ligne des boutons d'actions tactiles
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              // 1. Bouton Recommencer (Reset)
              IconButton(
                icon: const Icon(Icons.restart_alt, color: Color(0xFF38BDF8)),
                tooltip: 'Recommencer depuis le début (Dépôt)',
                onPressed: _recommencerSimulationTesla,
                iconSize: 22,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              ),

              // 2. Bouton Reculer (Retour arrière)
              IconButton(
                icon: const Icon(Icons.replay_10, color: Colors.white),
                tooltip: 'Reculer de 10 points',
                onPressed: () => _reculerSimulationTesla(10),
                iconSize: 22,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              ),

              // 3. Bouton Central : Pause / Reprendre
              ElevatedButton.icon(
                onPressed: _togglePauseSimulationTesla,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _simulationEnPause ? const Color(0xFF10B981) : const Color(0xFFFF922B),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  elevation: 4,
                ),
                icon: Icon(_simulationEnPause ? Icons.play_arrow : Icons.pause, size: 18),
                label: Text(
                  _simulationEnPause ? 'Reprendre' : 'Pause',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ),

              // 4. Bouton Avancer (Avance rapide)
              IconButton(
                icon: const Icon(Icons.forward_10, color: Colors.white),
                tooltip: 'Avancer de 10 points',
                onPressed: () => _avancerSimulationTesla(10),
                iconSize: 22,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              ),

              // 5. Bouton Arrêter / Fermer simulation
              IconButton(
                icon: const Icon(Icons.close, color: Colors.redAccent),
                tooltip: 'Arrêter la simulation',
                onPressed: _basculerSimulationTesla,
                iconSize: 22,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
