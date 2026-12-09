import 'package:flutter/material.dart';

import '../chats/audio_message_player.dart';

class CallRecordingPlayer extends StatelessWidget {
  const CallRecordingPlayer({super.key, required this.url, this.durationMs});

  final String? url;
  final int? durationMs;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 66),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: url == null
          ? Row(
              children: [
                const SizedBox(width: 12),
                SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(
                    color: colors.primary,
                    strokeWidth: 2.5,
                    semanticsLabel: 'Загружается запись звонка',
                  ),
                ),
                const SizedBox(width: 16),
                Flexible(
                  child: Text(
                    'Загрузка записи…',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            )
          : AudioMessagePlayer(
              key: ValueKey(url),
              url: url!,
              color: colors.primary,
              durationMs: durationMs,
              isCallRecording: true,
            ),
    );
  }
}
