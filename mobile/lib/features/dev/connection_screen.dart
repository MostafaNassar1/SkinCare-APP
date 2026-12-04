import 'package:flutter/material.dart';

import '../../core/config/app_config.dart';
import '../../core/network/backend_status.dart';
import '../../core/theme/app_colors.dart';

/// Debug builds only: does the phone reach the backend? (GET /health, Step 1.)
class ConnectionScreen extends StatefulWidget {
  const ConnectionScreen({super.key, this.checker, this.baseUrl});

  /// Tests give their own checker; the app talks to AppConfig.apiBaseUrl.
  final BackendStatusChecker? checker;
  final String? baseUrl;

  @override
  State<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends State<ConnectionScreen> {
  late final BackendStatusChecker _checker =
      widget.checker ?? BackendStatusChecker(backendDio(AppConfig.apiBaseUrl));
  late Future<BackendStatus> _status = _checker.check();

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
      appBar: AppBar(title: const Text('Connection check')),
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
                    Icon(
                      ok
                          ? Icons.check_circle_rounded
                          : Icons.error_outline_rounded,
                      size: 56,
                      color: ok ? AppColors.success : AppColors.alert,
                    ),
                    const SizedBox(height: 12),
                    Text(_messages[status]!, textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    Text(
                      widget.baseUrl ?? AppConfig.apiBaseUrl,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 24),
                    OutlinedButton(
                      onPressed: () => setState(() {
                        _status = _checker.check();
                      }),
                      child: const Text('Try again'),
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
