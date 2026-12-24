import 'package:flutter/material.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/screens/lock_screen.dart';
import 'package:membership_tracker/services/supabase_config.dart';
import 'package:membership_tracker/theme.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('en_AU', null);
  Intl.defaultLocale = 'en_AU';

  const supabaseConfig = SupabaseConfig();
  if (supabaseConfig.isConfigured) {
    try {
      await Supabase.initialize(
        url: supabaseConfig.url,
        publishableKey: supabaseConfig.anonKey,
        authOptions: const FlutterAuthClientOptions(
          authFlowType: AuthFlowType.pkce,
        ),
      );
    } catch (e) {
      debugPrint('Supabase init failed (continuing in offline mode): $e');
    }
  }

  final clubController = ClubController();
  await clubController.init();

  runApp(MainApp(controller: clubController));
}

class MainApp extends StatelessWidget {
  final ClubController controller;

  const MainApp({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, child) {
        return MaterialApp(
          title: 'Dojo Manager',
          theme: AppTheme.darkTheme,
          home: LockScreen(controller: controller),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            quill.FlutterQuillLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale('en', 'AU'),
            Locale('en', 'GB'),
            Locale('en', 'NZ'),
            Locale('en', 'US'),
            Locale('en', 'CA'),
            Locale('en'),
          ],
          localeResolutionCallback: (locale, supportedLocales) {
            if (locale != null) {
              for (var supportedLocale in supportedLocales) {
                if (supportedLocale.languageCode == locale.languageCode &&
                    supportedLocale.countryCode == locale.countryCode) {
                  return supportedLocale;
                }
              }
              for (var supportedLocale in supportedLocales) {
                if (supportedLocale.languageCode == locale.languageCode) {
                  return supportedLocale;
                }
              }
            }
            return const Locale('en', 'AU');
          },
        );
      },
    );
  }
}
