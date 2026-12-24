import 'package:flutter/material.dart';

import '../core/l10n/app_strings.dart';
import '../core/utils/user_friendly_error.dart';

class ErrorStateView extends StatelessWidget {
  const ErrorStateView({
    super.key,
    this.title,
    required this.message,
    this.error,
    this.onRetry,
    this.retryLabel,
    this.icon = Icons.error_outline_rounded,
    this.language = AppLanguage.en,
    this.strings,
  });

  final String? title;
  final String message;
  final Object? error;
  final VoidCallback? onRetry;
  final String? retryLabel;
  final IconData icon;
  final AppLanguage language;
  final AppStrings? strings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effectiveStrings = strings ?? AppStrings.of(language);
    final effectiveLanguage = effectiveStrings.language;
    final displayTitle = title ?? effectiveStrings.errorStateTitle;
    final displayRetryLabel = retryLabel ?? effectiveStrings.errorStateRetry;

    final displayMessage = error != null
        ? UserFriendlyError.format(
            error!,
            language: effectiveLanguage,
            fallback: effectiveStrings.errorGeneric,
          )
        : UserFriendlyError.formatMessage(
            message,
            language: effectiveLanguage,
            fallback: effectiveStrings.errorGeneric,
          );

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer.withValues(alpha: 0.5),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 44,
                color: theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              displayTitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Text(
                displayMessage,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 20),
              FilledButton.tonalIcon(
                onPressed: onRetry,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(120, kMinInteractiveDimension),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(displayRetryLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
