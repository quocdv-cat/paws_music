import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/audio/equalizer_service.dart';
import '../../providers/advanced_features_provider.dart';

class EqualizerScreen extends ConsumerWidget {
  const EqualizerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eqStateAsync = ref.watch(equalizerStateProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Equalizer'),
        actions: [
          IconButton(
            tooltip: 'Reset to default',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              ref.read(equalizerStateProvider.notifier).reset();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Equalizer reset to default')),
              );
            },
          ),
        ],
      ),
      body: eqStateAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (eqState) {
          return ListView(
            padding: const EdgeInsets.symmetric(vertical: 16.0),
            children: [
              // 1. Equalizer Enable Switch
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.graphic_eq_rounded,
                            color: eqState.enabled ? theme.colorScheme.primary : theme.disabledColor,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            'Equalizer Effect',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      Switch(
                        value: eqState.enabled,
                        onChanged: (_) {
                          ref.read(equalizerStateProvider.notifier).toggleEnabled();
                        },
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 2. Presets Selector
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Text(
                  'Presets',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Row(
                  children: [
                    ...EqualizerState.presets.keys.map((presetName) {
                      final isSelected = eqState.currentPreset == presetName;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8.0),
                        child: ChoiceChip(
                          label: Text(presetName),
                          selected: isSelected,
                          onSelected: eqState.enabled
                              ? (_) {
                                  ref.read(equalizerStateProvider.notifier).setPreset(presetName);
                                }
                              : null,
                        ),
                      );
                    }),
                    if (eqState.currentPreset == 'Custom')
                      const Padding(
                        padding: EdgeInsets.only(right: 8.0),
                        child: ChoiceChip(
                          label: Text('Custom'),
                          selected: true,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // 3. 5-Band Frequency Sliders
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '+10 dB',
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.disabledColor),
                          ),
                          Text(
                            '0 dB',
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.disabledColor),
                          ),
                          Text(
                            '-10 dB',
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.disabledColor),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 200,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: List.generate(5, (index) {
                            final gain = eqState.bands[index];
                            final label = EqualizerState.bandLabels[index];

                            return Column(
                              children: [
                                Text(
                                  '${gain >= 0 ? '+' : ''}${gain.toStringAsFixed(0)}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: eqState.enabled ? theme.colorScheme.primary : theme.disabledColor,
                                  ),
                                ),
                                Expanded(
                                  child: RotatedBox(
                                    quarterTurns: 3,
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                                        trackHeight: 4,
                                      ),
                                      child: Slider(
                                        min: -10.0,
                                        max: 10.0,
                                        value: gain,
                                        onChanged: eqState.enabled
                                            ? (val) {
                                                ref
                                                    .read(equalizerStateProvider.notifier)
                                                    .setBandGain(index, val);
                                              }
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                                Text(
                                  label,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            );
                          }),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // 4. Bass Boost & Virtualizer
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Text(
                  'Audio Enhancements',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      // Bass Boost
                      Row(
                        children: [
                          const Icon(Icons.speaker_rounded),
                          const SizedBox(width: 12),
                          const Expanded(child: Text('Bass Boost')),
                          Text('${(eqState.bassBoost * 100).toInt()}%'),
                        ],
                      ),
                      Slider(
                        value: eqState.bassBoost,
                        onChanged: eqState.enabled
                            ? (val) {
                                ref.read(equalizerStateProvider.notifier).setBassBoost(val);
                              }
                            : null,
                      ),
                      const Divider(),

                      // Virtualizer
                      Row(
                        children: [
                          const Icon(Icons.surround_sound_rounded),
                          const SizedBox(width: 12),
                          const Expanded(child: Text('Virtualizer / 3D Audio')),
                          Text('${(eqState.virtualizer * 100).toInt()}%'),
                        ],
                      ),
                      Slider(
                        value: eqState.virtualizer,
                        onChanged: eqState.enabled
                            ? (val) {
                                ref.read(equalizerStateProvider.notifier).setVirtualizer(val);
                              }
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
