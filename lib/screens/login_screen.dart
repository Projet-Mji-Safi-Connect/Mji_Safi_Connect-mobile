import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/api_service.dart';
import 'tournee_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _identifiantController = TextEditingController();
  final _passwordController = TextEditingController();
  final _serverController = TextEditingController(text: ApiService.baseUrl);

  bool _isLoading = false;
  bool _obscurePassword = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _initialiserUrlServeur();
  }

  @override
  void dispose() {
    _identifiantController.dispose();
    _passwordController.dispose();
    _serverController.dispose();
    super.dispose();
  }

  void _initialiserUrlServeur() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('api_base_url');

    // Sur Flutter Web, utiliser localhost:8000 par défaut
    if (kIsWeb) {
      if (saved == null || saved.contains('10.0.2.2')) {
        await ApiService.setBaseUrl('http://localhost:8000');
        if (mounted) {
          setState(() {
            _serverController.text = 'http://localhost:8000';
          });
        }
        return;
      }
    }

    if (saved != null && !saved.contains('10.0.2.2')) {
      ApiService.baseUrl = saved;
      if (mounted) {
        setState(() {
          _serverController.text = saved;
        });
      }
      return;
    }

    // Sur mobile physique (ex: Pixel 8), migrer automatiquement depuis 10.0.2.2 vers l'IP joignable
    final detected = await ApiService.autoDetectBackendUrl();
    final effectiveUrl = detected ?? ApiService.defaultBaseUrl;
    await ApiService.setBaseUrl(effectiveUrl);
    if (mounted) {
      setState(() {
        _serverController.text = effectiveUrl;
      });
    }
  }

  Future<void> _handleLogin() async {
    final identifiant = _identifiantController.text.trim();
    final motDePasse = _passwordController.text;

    if (identifiant.isEmpty || motDePasse.isEmpty) {
      setState(() {
        _errorMessage = 'Veuillez saisir votre numéro de téléphone (ou email) et votre mot de passe.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final targetUrl = _serverController.text.trim();
    if (targetUrl.isNotEmpty) {
      await ApiService.setBaseUrl(targetUrl);
    }

    final result = await ApiService.loginDetails(identifiant, motDePasse);

    if (!mounted) return;

    setState(() {
      _isLoading = false;
      _serverController.text = ApiService.baseUrl;
    });

    if (result['succes'] == true) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const TourneeScreen()),
      );
    } else {
      setState(() {
        _errorMessage = (result['message'] as String?) ??
            'Identifiants incorrects ou compte inactif. Vérifiez vos accès auprès de l\'administrateur.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9), // Fond slate/gris industriel
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 20.0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // 1. Logo Industriel Mji Safi Connect
                  Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF2B8A3E), Color(0xFF1E6B2E)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x332B8A3E),
                          blurRadius: 16,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.local_shipping_rounded,
                      size: 42,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 18),

                  // 2. Titre & Sous-titre
                  const Text(
                    'MJI SAFI CONNECT',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.2,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE2E8F0),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'TERMINAL EMBARQUÉ DU CHAUFFEUR',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: Color(0xFF334155),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Supervision, Routage 2-Opt & Restitution Géocodée — Ville de Goma',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 28),

                  // 3. Carte de Connexion
                  Card(
                    elevation: 3,
                    shadowColor: Colors.black12,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: const BorderSide(color: Color(0xFFE2E8F0), width: 1),
                    ),
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Connexion au Service',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Saisissez les identifiants remis par l\'administrateur.',
                            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                          ),
                          const SizedBox(height: 18),

                          // Message d'erreur
                          if (_errorMessage != null) ...[
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF2F2),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFFECACA)),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.error_outline, color: Color(0xFFDC2626), size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _errorMessage!,
                                      style: const TextStyle(color: Color(0xFF991B1B), fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                          ],

                          // Champ Téléphone / Email
                          TextField(
                            controller: _identifiantController,
                            keyboardType: TextInputType.text,
                            decoration: InputDecoration(
                              labelText: 'Numéro de Téléphone ou Email',
                              hintText: '+243997123456 ou email',
                              prefixIcon: const Icon(Icons.phone_android_rounded, size: 20, color: Color(0xFF2B8A3E)),
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFF2B8A3E), width: 1.8),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),

                          // Champ Mot de passe
                          TextField(
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            decoration: InputDecoration(
                              labelText: 'Mot de passe',
                              hintText: '••••••••',
                              prefixIcon: const Icon(Icons.lock_outline_rounded, size: 20, color: Color(0xFF2B8A3E)),
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _obscurePassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                                  size: 20,
                                  color: Colors.grey,
                                ),
                                onPressed: () {
                                  setState(() {
                                    _obscurePassword = !_obscurePassword;
                                  });
                                },
                              ),
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: Color(0xFF2B8A3E), width: 1.8),
                              ),
                            ),
                            onSubmitted: (_) => _handleLogin(),
                          ),
                          const SizedBox(height: 20),

                          // Bouton Connexion
                          ElevatedButton(
                            onPressed: _isLoading ? null : _handleLogin,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF2B8A3E),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              elevation: 2,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: _isLoading
                                ? const SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.login_rounded, size: 20),
                                      SizedBox(width: 8),
                                      Text(
                                        'DÉMARRER LA TOURNÉE',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 14,
                                          letterSpacing: 0.8,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),

                          const SizedBox(height: 12),

                          // Configuration serveur (dépliable)
                          Theme(
                            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: const Text(
                                'Paramètres Réseau Backend',
                                style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                              ),
                              children: [
                                TextField(
                                  controller: _serverController,
                                  style: const TextStyle(fontSize: 12),
                                  decoration: InputDecoration(
                                    labelText: 'URL de l\'API REST',
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 24),

                  // 4. Footer institutionnel
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified_user_outlined, size: 14, color: Color(0xFF64748B)),
                      SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Système Municipal d\'Assainissement Urbain • ULPGL Goma',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
