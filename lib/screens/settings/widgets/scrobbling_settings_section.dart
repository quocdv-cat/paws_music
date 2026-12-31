import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../providers/library_provider.dart';
import '../../../providers/settings_provider.dart';

/// Last.fm, ListenBrainz & Discord Rich Presence configuration.
/// Secrets are written exclusively via ScrobbleService / DiscordRpcService ->
/// SecureSessionStore; only non-secret flags are kept in SharedPreferences.
/// Secret fields are never pre-filled or logged.
class ScrobblingSettingsSection extends ConsumerStatefulWidget {
  const ScrobblingSettingsSection({super.key});

  @override
  ConsumerState<ScrobblingSettingsSection> createState() =>
      _ScrobblingSettingsSectionState();
}

class _ScrobblingSettingsSectionState
    extends ConsumerState<ScrobblingSettingsSection> {
  final _apiKey = TextEditingController();
  final _apiSecret = TextEditingController();
  final _sessionKey = TextEditingController();
  final _username = TextEditingController();
  final _lbToken = TextEditingController();
  final _discordToken = TextEditingController();

  bool _hasLastFm = false;
  bool _hasListenBrainz = false;
  bool _hasDiscordToken = false;
  int _pending = 0;
  bool _flushing = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _apiKey.dispose();
    _apiSecret.dispose();
    _sessionKey.dispose();
    _username.dispose();
    _lbToken.dispose();
    _discordToken.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final service = ref.read(scrobbleServiceProvider);
    final discord = ref.read(discordRpcServiceProvider);
    final creds = await service.loadCredentials();
    final pending = await service.pendingCount();
    final hasDiscord = await discord.hasToken();
    if (!mounted) return;
    setState(() {
      _hasLastFm = creds.hasLastFm;
      _hasListenBrainz = creds.hasListenBrainz;
      _hasDiscordToken = hasDiscord;
      _pending = pending;
      if (_username.text.isEmpty) _username.text = creds.username;
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _saveLastFm(AppStrings strings) async {
    final service = ref.read(scrobbleServiceProvider);
    final apiKey = _apiKey.text.trim();
    final apiSecret = _apiSecret.text.trim();
    final sessionKey = _sessionKey.text.trim();
    if (apiKey.isEmpty || apiSecret.isEmpty || sessionKey.isEmpty) {
      _toast(strings.lastFmFieldsRequired);
      return;
    }
    try {
      await service.saveLastFmCredentials(
        apiKey: apiKey,
        apiSecret: apiSecret,
        sessionKey: sessionKey,
        username: _username.text,
      );
      await ref
          .read(lastFmUsernameProvider.notifier)
          .setUsername(_username.text);
      _apiKey.clear();
      _apiSecret.clear();
      _sessionKey.clear();
      await _refresh();
      _toast(strings.lastFmSavedToast);
    } catch (_) {
      _toast(strings.lastFmSaveErrorToast);
    }
  }

  Future<void> _clearLastFm(AppStrings strings) async {
    try {
      await ref.read(scrobbleServiceProvider).clearLastFmCredentials();
      await ref.read(lastFmUsernameProvider.notifier).setUsername(null);
      await ref.read(lastFmEnabledProvider.notifier).setEnabled(false);
      _username.clear();
      await _refresh();
      _toast(strings.lastFmClearedToast);
    } catch (_) {
      _toast(strings.lastFmClearErrorToast);
    }
  }

  Future<void> _saveListenBrainz(AppStrings strings) async {
    final token = _lbToken.text.trim();
    if (token.isEmpty) {
      _toast(strings.listenBrainzTokenRequired);
      return;
    }
    try {
      await ref.read(scrobbleServiceProvider).saveListenBrainzToken(token);
      _lbToken.clear();
      await _refresh();
      _toast(strings.listenBrainzSavedToast);
    } catch (_) {
      _toast(strings.listenBrainzSaveErrorToast);
    }
  }

  Future<void> _clearListenBrainz(AppStrings strings) async {
    try {
      await ref.read(scrobbleServiceProvider).clearListenBrainzToken();
      await ref.read(listenBrainzEnabledProvider.notifier).setEnabled(false);
      await _refresh();
      _toast(strings.listenBrainzClearedToast);
    } catch (_) {
      _toast(strings.listenBrainzClearErrorToast);
    }
  }

  Future<void> _flush(AppStrings strings) async {
    if (_flushing) return;
    setState(() => _flushing = true);
    final sent = await ref.read(scrobbleServiceProvider).flushOfflineQueue();
    await _refresh();
    if (!mounted) return;
    setState(() => _flushing = false);
    final noun = strings.language == AppLanguage.vi
        ? 'scrobble'
        : (sent == 1 ? 'scrobble' : 'scrobbles');
    _toast(
      strings.submittedScrobblesTemplate
          .replaceFirst('{count}', '$sent')
          .replaceFirst('{noun}', noun),
    );
  }

  Widget _secretField(
    TextEditingController controller,
    String label,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
        controller: controller,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final lastFmEnabled = ref.watch(lastFmEnabledProvider).asData?.value ?? false;
    final lbEnabled =
        ref.watch(listenBrainzEnabledProvider).asData?.value ?? false;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Last.fm', style: theme.textTheme.titleMedium),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(strings.lastFmEnable),
          subtitle: Text(
            _hasLastFm ? strings.lastFmSavedSub : strings.lastFmEmptySub,
          ),
          value: lastFmEnabled,
          onChanged: (v) =>
              ref.read(lastFmEnabledProvider.notifier).setEnabled(v),
        ),
        _secretField(_apiKey, strings.apiKeyLabel),
        _secretField(_apiSecret, strings.apiSecretLabel),
        _secretField(_sessionKey, strings.sessionKeyLabel),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: TextField(
            controller: _username,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: strings.usernameOptionalLabel,
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, kMinInteractiveDimension),
                ),
                onPressed: () => _saveLastFm(strings),
                child: Text(strings.saveLastFm),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, kMinInteractiveDimension),
                ),
                onPressed: _hasLastFm ? () => _clearLastFm(strings) : null,
                child: Text(strings.clear),
              ),
            ),
          ],
        ),
        const Divider(height: 32),
        Text('ListenBrainz', style: theme.textTheme.titleMedium),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(strings.listenBrainzEnable),
          subtitle: Text(
            _hasListenBrainz
                ? strings.listenBrainzSavedSub
                : strings.listenBrainzEmptySub,
          ),
          value: lbEnabled,
          onChanged: (v) =>
              ref.read(listenBrainzEnabledProvider.notifier).setEnabled(v),
        ),
        _secretField(_lbToken, strings.userTokenLabel),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, kMinInteractiveDimension),
                ),
                onPressed: () => _saveListenBrainz(strings),
                child: Text(strings.saveToken),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, kMinInteractiveDimension),
                ),
                onPressed:
                    _hasListenBrainz ? () => _clearListenBrainz(strings) : null,
                child: Text(strings.clear),
              ),
            ),
          ],
        ),
        const Divider(height: 32),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.queue_music_rounded),
          title: Text(strings.pendingOfflineScrobbles),
          trailing: Text('$_pending', style: theme.textTheme.titleMedium),
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, kMinInteractiveDimension),
          ),
          onPressed: _flushing ? null : () => _flush(strings),
          icon: const Icon(Icons.sync_rounded),
          label: Text(strings.flushOfflineQueue),
        ),
        const Divider(height: 32),
        Builder(
          builder: (discordCtx) {
            final discordEnabled = ref.watch(discordRpcEnabledProvider);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Discord Rich Presence',
                  style: theme.textTheme.titleMedium,
                ),
                SwitchListTile(
                  key: const ValueKey('settings_discord_rpc_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(strings.discordEnable),
                  subtitle: Text(
                    _hasDiscordToken
                        ? strings.discordSavedSub
                        : strings.discordEmptySub,
                  ),
                  value: discordEnabled,
                  onChanged: (v) =>
                      ref.read(discordRpcEnabledProvider.notifier).setEnabled(v),
                ),
                _secretField(_discordToken, strings.discordTokenLabel),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, kMinInteractiveDimension),
                        ),
                        onPressed: () async {
                          final value = _discordToken.text.trim();
                          if (value.isEmpty) {
                            _toast(strings.discordTokenRequired);
                            return;
                          }
                          await ref
                              .read(discordRpcServiceProvider)
                              .saveToken(value);
                          _discordToken.clear();
                          await _refresh();
                          _toast(strings.discordSavedToast);
                        },
                        child: Text(strings.saveToken),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, kMinInteractiveDimension),
                        ),
                        onPressed: _hasDiscordToken
                            ? () async {
                                await ref
                                    .read(discordRpcServiceProvider)
                                    .clearToken();
                                await _refresh();
                                _toast(strings.discordClearedToast);
                              }
                            : null,
                        child: Text(strings.clear),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
