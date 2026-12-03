import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/config/app_config.dart';
import 'core/network/backend_status.dart';
import 'core/theme/app_theme.dart';
import 'features/dev/design_gallery_screen.dart';

/// The root widget. For now a connection check with the app's theme; the router and the login
/// state come in Step 3.
class SkinCareApp extends StatelessWidget {
  const SkinCareApp({super.key, this.checker});

  /// Tests give their own checker; the app talks to AppConfig.apiBaseUrl.
  final BackendStatusChecker? checker;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SkinCare',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: ConnectionScreen(
        checker:
            checker ?? BackendStatusChecker(backendDio(AppConfig.apiBaseUrl)),
        baseUrl: AppConfig.apiBaseUrl,
      ),
    );
  }
}

class ConnectionScreen extends StatefulWidget {
  const ConnectionScreen({
    super.key,
    required this.checker,
    required this.baseUrl,
  });

  final BackendStatusChecker checker;
  final String baseUrl;

  @override
  State<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends State<ConnectionScreen> {
  late Future<BackendStatus> _status = widget.checker.check();

  static const _messages = {
    BackendStatus.connected: 'Connected to the backend',
    BackendStatus.databaseDown:
        'The backend is running, but its database is not reachable',
    BackendStatus.unreachable: 'Cannot reach the backend. Is uvicorn running, and was `adb reverse tcp:8000 tcp:8000` done?',
    BackendStatus.unexpected: 'The backend gave an unexpected answer',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: FutureBuilder<BackendStatus>(
              future: _status,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const CircularProgressIndicator();
                }
                final status = snapshot.data ?? BackendStatus.unexpected;
                final ok = status == BackendStatus.connected;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'SkinCare',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 24),
                    Icon(
                      ok ? Icons.check_circle : Icons.error_outline,
                      size: 56,
                      color: ok ? Colors.green.shade700 : Colors.red.shade700,
                    ),
                    const SizedBox(height: 12),
                    Text(_messages[status]!, textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    Text(
                      widget.baseUrl,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 24),
                    OutlinedButton(
                      onPressed: () => setState(() {
                        _status = widget.checker.check();
                      }),
                      child: const Text('Try again'),
                    ),
                    // debug builds only: the design's building blocks on one screen
                    if (kDebugMode)
                      TextButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const DesignGalleryScreen(),
                          ),
                        ),
                        child: const Text('Design gallery'),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
