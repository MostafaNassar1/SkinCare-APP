import 'package:flutter/material.dart';

import '../network/api_exception.dart';

import 'tone.dart';

/// A list with nothing in it yet (deck screen 50): what it is for, and the next step.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return _Centered(
      children: [
        Container(
          width: 110,
          height: 110,
          decoration: BoxDecoration(
            color: Tone.teal.background,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 52, color: Tone.teal.icon),
        ),
        const SizedBox(height: 20),
        Text(title, style: text.titleLarge, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text(
          message,
          style: text.bodyMedium!.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
        if (action != null) ...[const SizedBox(height: 20), action!],
      ],
    );
  }
}

/// Something failed on the server or the network (deck screen 49): a calm message, "Try again",
/// and the request id the backend logged (X-Request-ID), so a problem can be found in the logs.
class ErrorState extends StatelessWidget {
  const ErrorState({
    super.key,
    this.title = 'Something went wrong',
    this.message = 'Please try again in a moment. If it keeps happening, tell us the code below.',
    this.requestId,
    this.icon = Icons.sentiment_dissatisfied_rounded,
    required this.onRetry,
  });

  /// The page for a failed load, the same on every screen: "No connection" / "Server offline"
  /// with the reason, or "Something went wrong" with the server's reference when it crashed (5xx).
  factory ErrorState.forFailure(
    Object error, {
    Key? key,
    required VoidCallback onRetry,
  }) {
    if (error is! ApiException) return ErrorState(key: key, onRetry: onRetry);
    final connection = error.isConnectionProblem;
    return ErrorState(
      key: key,
      title: error.problemTitle,
      message: error.message,
      requestId: !connection && (error.status ?? 0) >= 500
          ? error.requestId
          : null,
      icon: connection
          ? Icons.cloud_off_rounded
          : Icons.sentiment_dissatisfied_rounded,
      onRetry: onRetry,
    );
  }

  final String title;
  final String message;
  final String? requestId;
  final IconData icon;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return _Centered(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: Tone.grey.background,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 36, color: Tone.grey.icon),
        ),
        const SizedBox(height: 16),
        Text(title, style: text.titleLarge, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text(
          message,
          style: text.bodyMedium!.copyWith(color: muted),
          textAlign: TextAlign.center,
        ),
        if (requestId != null) ...[
          const SizedBox(height: 8),
          // the first 8 characters are enough to find the request in the server log
          SelectableText(
            'Ref. ${requestId!.length > 8 ? requestId!.substring(0, 8) : requestId}',
            style: text.labelSmall!.copyWith(color: muted),
          ),
        ],
        const SizedBox(height: 20),
        SizedBox(
          width: 200,
          child: FilledButton(
            onPressed: onRetry,
            child: const Text('Try again'),
          ),
        ),
      ],
    );
  }
}

class _Centered extends StatelessWidget {
  const _Centered({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}
