import 'package:flutter/material.dart';
import 'screens/login_screen.dart';
import 'screens/tournee_screen.dart';
import 'services/api_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final token = await ApiService.getToken();
  runApp(MjiSafiChauffeurApp(isLoggedIn: token != null));
}

class MjiSafiChauffeurApp extends StatelessWidget {
  final bool isLoggedIn;
  const MjiSafiChauffeurApp({super.key, required this.isLoggedIn});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mji Safi Connect - Chauffeur',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2B8A3E),
          primary: const Color(0xFF2B8A3E),
        ),
        useMaterial3: true,
        fontFamily: 'Roboto',
      ),
      home: isLoggedIn ? const TourneeScreen() : const LoginScreen(),
    );
  }
}
