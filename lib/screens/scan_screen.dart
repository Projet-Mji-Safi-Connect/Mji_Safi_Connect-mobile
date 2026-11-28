import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../services/api_service.dart';
import '../models/models.dart';

class ScanScreen extends StatefulWidget {
  final String? tourneeId;
  const ScanScreen({super.key, this.tourneeId});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final MobileScannerController _scannerController = MobileScannerController();
  bool _isProcessing = false;
  bool _modeCalibrationTerrain = false; // false = Collecte 3-Zones, true = Calibration Parcelle Phase 2
  final _manualCodeController = TextEditingController();

  @override
  void dispose() {
    _scannerController.dispose();
    _manualCodeController.dispose();
    super.dispose();
  }

  String _extraireCodePlaque(String rawValue) {
    // Si c'est une URL du type https://mjisafi-connect.org/bac/GOM-004?id=BIN-GOM-004&sig=1234
    if (rawValue.contains('/bac/')) {
      final afterBac = rawValue.split('/bac/').last;
      return afterBac.split('?').first.trim();
    }
    return rawValue.trim();
  }

  Future<void> _traiterScan(String rawCode) async {
    if (_isProcessing) return;
    setState(() {
      _isProcessing = true;
    });

    final codePlaque = _extraireCodePlaque(rawCode);

    if (_modeCalibrationTerrain) {
      await _executerCalibrationParcelle(codePlaque, forcerConfirmation: false);
      return;
    }

    // 1. Obtenir la position GPS réelle (Collecte 3-Zones)
    final position = await ApiService.getPositionGPS();
    if (position == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Impossible d\'obtenir le signal GPS précis'),
            backgroundColor: Colors.red,
          ),
        );
      }
      setState(() {
        _isProcessing = false;
      });
      return;
    }

    // 2. Appel backend au service de recalibrage 3-zones
    final response = await ApiService.scanRestitution(
      codePlaque: codePlaque,
      latitude: position.latitude,
      longitude: position.longitude,
      tourneeId: widget.tourneeId,
    );

    setState(() {
      _isProcessing = false;
    });

    if (mounted) {
      _afficherDialogueResultat(response);
    }
  }

  Future<void> _executerCalibrationParcelle(
    String codePlaque, {
    required bool forcerConfirmation,
    Map<String, dynamic>? gpsDejaCapture,
  }) async {
    final gps = gpsDejaCapture ?? await ApiService.getPositionGPSPonderee();
    if (gps == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Signal GPS insuffisant pour la calibration géodésique.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      if (mounted) {
        setState(() => _isProcessing = false);
      }
      return;
    }

    final res = await ApiService.calibrerPoubelleTerrain(
      codePlaque: codePlaque,
      latitude: gps['latitude'] as double,
      longitude: gps['longitude'] as double,
      precisionGpsM: gps['precision_m'] as double,
      nbEchantillons: gps['nb_echantillons'] as int,
      forcerConfirmation: forcerConfirmation,
    );

    if (!mounted) return;

    if (res['besoin_confirmation'] == true) {
      final confirmer = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Écart Bureau ↔ Terrain détecté'),
          content: Text(
            '${res['message']}\n\nPrécision GPS mesurée : ±${(gps['precision_m'] as double).toStringAsFixed(1)} m (${gps['nb_echantillons']} échantillons).',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Annuler'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Confirmer cette parcelle', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );

      if (confirmer == true) {
        await _executerCalibrationParcelle(
          codePlaque,
          forcerConfirmation: true,
          gpsDejaCapture: gps,
        );
        return;
      } else {
        setState(() => _isProcessing = false);
        return;
      }
    }

    setState(() => _isProcessing = false);

    final succes = res['succes'] == true;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              succes ? Icons.verified_rounded : Icons.error_outline,
              color: succes ? const Color(0xFF0284C7) : Colors.red,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                succes ? 'Parcelle Calibrée !' : 'Échec Calibration',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          'Bac : $codePlaque\n'
          'Coordonnées : ${(gps['latitude'] as double).toStringAsFixed(6)}, ${(gps['longitude'] as double).toStringAsFixed(6)}\n'
          'Précision : ±${(gps['precision_m'] as double).toStringAsFixed(1)} m (${gps['nb_echantillons']} mesures)\n\n'
          '${res['message'] ?? ''}',
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _afficherDialogueResultat(RestitutionResponse res) {
    Color cardColor;
    IconData cardIcon;
    String titre;

    switch (res.decision) {
      case 'INCHANGE_BRUIT_GPS':
        cardColor = const Color(0xFF2B8A3E);
        cardIcon = Icons.check_circle_outline;
        titre = 'RESTITUTION CONFORME (< 5m)';
        break;
      case 'RECALIBRE_PARCELLE':
        cardColor = const Color(0xFF1971C2);
        cardIcon = Icons.edit_location_alt_outlined;
        titre = 'PARCELLE MISE À JOUR (5-30m)';
        break;
      case 'DEMENAGEMENT_EFFECTUE':
        cardColor = const Color(0xFF7048E8);
        cardIcon = Icons.local_shipping_outlined;
        titre = 'DÉMÉNAGEMENT VALIDÉ';
        break;
      case 'SUSPICION_VOL_VERROUILLE':
      default:
        cardColor = res.succes ? Colors.teal : const Color(0xFFE03131);
        cardIcon = res.succes ? Icons.check_circle : Icons.warning_amber_rounded;
        titre = res.alerteDeclenchee
            ? 'ALERTE VOL / ANOMALIE (> 30m)'
            : 'RÉSULTAT RESTITUTION';
        break;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(cardIcon, color: cardColor, size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      titre,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: cardColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cardColor.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cardColor.withValues(alpha: 0.3)),
                ),
                child: Text(
                  res.message,
                  style: const TextStyle(fontSize: 14, height: 1.4),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Écart mesuré :',
                      style: TextStyle(color: Colors.black54)),
                  Text(
                    '${res.distanceMetres.toStringAsFixed(1)} mètres',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: res.distanceMetres > 30 ? Colors.red : Colors.black87,
                    ),
                  ),
                ],
              ),
              if (res.poubelle != null) ...[
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Bac ID / Plaque :',
                        style: TextStyle(color: Colors.black54)),
                    Text(
                      '${res.poubelle!.binId} (${res.poubelle!.codePlaque})',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: cardColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text('VALIDER & CONTINUER LA TOURNÉE'),
              ),
            ],
          ),
        );
      },
    );
  }

  void _dialogueSaisieManuelle() {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Code Gravé de Secours'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Entrez le code alphanumérique gravé sous le QR code (ex: GOM-004) :',
                style: TextStyle(fontSize: 13, color: Colors.black54),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _manualCodeController,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Code Plaque',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.tag),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('ANNULER'),
            ),
            ElevatedButton(
              onPressed: () {
                final code = _manualCodeController.text.trim();
                if (code.isNotEmpty) {
                  Navigator.of(ctx).pop();
                  _traiterScan(code);
                }
              },
              child: const Text('SCANNER'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Restitution Plaque Laser'),
        backgroundColor: const Color(0xFF2B8A3E),
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.keyboard_alt_outlined),
            tooltip: 'Saisie manuelle',
            onPressed: _dialogueSaisieManuelle,
          ),
          IconButton(
            icon: const Icon(Icons.flash_on),
            tooltip: 'Flash',
            onPressed: () => _scannerController.toggleTorch(),
          ),
        ],
      ),
      body: Stack(
        children: [
          // Caméra de scan
          MobileScanner(
            controller: _scannerController,
            onDetect: (capture) {
              final barcodes = capture.barcodes;
              for (final barcode in barcodes) {
                final rawValue = barcode.rawValue;
                if (rawValue != null && rawValue.isNotEmpty) {
                  _traiterScan(rawValue);
                  break;
                }
              }
            },
          ),

          // Viseur Laser Métallique (80x80 proportionnel)
          Center(
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                border: Border.all(
                  color: const Color(0xFF2B8A3E),
                  width: 3.5,
                ),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Stack(
                children: [
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black54),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black54),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 8,
                    left: 8,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black54),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 8,
                    right: 8,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black54),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Sélecteur de Mode (Collecte 3-Zones vs Calibration Parcelle Phase 2)
          Positioned(
            top: 14,
            left: 16,
            right: 16,
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _modeCalibrationTerrain = false),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: !_modeCalibrationTerrain
                              ? const Color(0xFF2B8A3E)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          'Collecte (3-Zones)',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _modeCalibrationTerrain = true),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: _modeCalibrationTerrain
                              ? const Color(0xFF0284C7)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          'Calibrer Parcelle',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Bandeau explicatif
          Positioned(
            bottom: 30,
            left: 20,
            right: 20,
            child: Card(
              color: Colors.black87,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14.0),
                child: Row(
                  children: [
                    if (_isProcessing)
                      const SizedBox(
                        height: 24,
                        width: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    else
                      Icon(
                        _modeCalibrationTerrain
                            ? Icons.gps_fixed
                            : Icons.qr_code_scanner,
                        color: Colors.white,
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _isProcessing
                            ? (_modeCalibrationTerrain
                                ? 'Convergence GPS multi-échantillons (3.5s)...'
                                : 'Vérification spatiale 3-zones en cours...')
                            : (_modeCalibrationTerrain
                                ? 'Posez le bac devant la parcelle et scannez le QR pour verrouiller sa position (±2m)'
                                : 'Ciblez la plaque métallique 80x80mm rivetée au bac'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
