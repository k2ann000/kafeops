import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/auth/auth_screens.dart';
import 'core/auth/onboarding_screens.dart';
import 'core/coffee.dart';
import 'core/config.dart';
import 'core/push.dart';
import 'core/session.dart';
import 'core/theme.dart';
import 'core/widgets.dart';
import 'home_screen.dart';
import 'modules/shortage/shortage.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  runApp(
    ProviderScope(
      retry: (_, _) => null, // Errors are shown with a retry button instead.
      overrides: [pushServiceProvider.overrideWithValue(FirebasePushService())],
      child: const App(),
    ),
  );
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: appName,
      locale: const Locale('tr'),
      supportedLocales: const [Locale('tr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(),
      // Android draws apps behind its navigation bar; end every screen above it instead.
      builder: (context, child) => AnnotatedRegion(
        value: const SystemUiOverlayStyle(
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarContrastEnforced: false,
          systemNavigationBarIconBrightness: Brightness.dark,
        ),
        child: ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: SafeArea(top: false, left: false, right: false, child: child!),
        ),
      ),
      home: const Root(),
    );
  }
}

/// Picks the first screen from the session: login, onboarding, waiting for approval or home.
class Root extends ConsumerWidget {
  const Root({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Whatever was open belongs to the previous stage, for example a product form after being removed from the branch.
    ref.listen(sessionProvider, (previous, next) {
      if (next.hasValue && _stage(previous?.value) != _stage(next.value)) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    });

    ref.listen(pushMessagesProvider, (_, message) {
      if (message.value case final text?) {
        showMessage(context, text);
        ref.invalidate(openReportsProvider);
      }
    });

    final screen = ref
        .watch(sessionProvider)
        .when(
          loading: () => const Scaffold(body: Center(child: BeanSpinner())),
          error: (error, _) => Scaffold(
            body: ErrorRetry(error: error, onRetry: () => ref.invalidate(sessionProvider)),
          ),
          data: (session) => switch (_stage(session)) {
            _Stage.loggedOut => const LoginScreen(),
            _Stage.noBranch => const OnboardingScreen(),
            _Stage.pending => PendingScreen(membership: session!.memberships.first),
            _Stage.active => HomeScreen(membership: session!.active!),
          },
        );
    // Fades from one stage to the next, for example from login to home.
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      child: KeyedSubtree(key: ValueKey(screen.runtimeType), child: screen),
    );
  }

  static _Stage _stage(Session? session) {
    if (session == null) return _Stage.loggedOut;
    if (session.active != null) return _Stage.active;
    return session.memberships.isEmpty ? _Stage.noBranch : _Stage.pending;
  }
}

enum _Stage { loggedOut, noBranch, pending, active }
