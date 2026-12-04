import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/widgets/app_tab_bar.dart';
import '../../core/widgets/state_views.dart';
import '../auth/data/auth_repository.dart';

/// The five tabs. Each tab keeps its own screen stack, so switching tabs never loses your place.
class MainShell extends StatelessWidget {
  const MainShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: shell,
      bottomNavigationBar: AppTabBar(
        currentIndex: shell.currentIndex,
        // tapping the current tab again goes back to its first screen
        onTap: (index) =>
            shell.goBranch(index, initialLocation: index == shell.currentIndex),
      ),
    );
  }
}

/// A tab until its phase builds it.
class PlaceholderTab extends ConsumerWidget {
  const PlaceholderTab({
    super.key,
    required this.title,
    required this.icon,
    required this.phase,
  });

  final String title;
  final IconData icon;
  final String phase;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isProfile = title == 'Profile';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: EmptyState(
        icon: icon,
        title: title,
        message: 'Built in $phase.',
        // until Step 4 brings the real log out (server + push device)
        action: isProfile
            ? OutlinedButton(
                onPressed: () => ref.read(authRepositoryProvider).logout(),
                child: const Text('Log out'),
              )
            : null,
      ),
    );
  }
}
