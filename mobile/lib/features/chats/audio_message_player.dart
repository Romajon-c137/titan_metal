import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

class AudioMessagePlayer extends StatefulWidget {
  const AudioMessagePlayer(
      {super.key,
      required this.url,
      required this.color,
      this.durationMs,
      this.isCallRecording = false,
      this.player});
  final String url;
  final Color color;
  final int? durationMs;
  final bool isCallRecording;
  final AudioPlayer? player;
  @override
  State<AudioMessagePlayer> createState() => _AudioMessagePlayerState();
}

class _AudioMessagePlayerState extends State<AudioMessagePlayer>
    with WidgetsBindingObserver {
  static _AudioMessagePlayerState? _active;
  late final AudioPlayer _player;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Duration _position = Duration.zero, _duration = Duration.zero;
  double? _scrubPosition;
  bool _playing = false, _busy = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player = widget.player ?? AudioPlayer();
    _duration = Duration(milliseconds: widget.durationMs ?? 0);
    _player.positionUpdater = TimerPositionUpdater(
        interval: const Duration(milliseconds: 200),
        getPosition: _player.getCurrentPosition);
    _subscriptions.add(_player.onPositionChanged.listen((value) {
      if (mounted) setState(() => _position = value);
    }));
    _subscriptions.add(_player.onDurationChanged.listen((value) {
      if (mounted) setState(() => _duration = value);
    }));
    _subscriptions.add(_player.onPlayerStateChanged.listen((value) {
      if (mounted) setState(() => _playing = value == PlayerState.playing);
    }));
    _subscriptions.add(_player.onPlayerComplete.listen((_) {
      if (_active == this) _active = null;
      if (mounted)
        setState(() {
          _playing = false;
          _position = _duration;
        });
    }));
  }

  Future<void> _stop() async {
    if (mounted)
      setState(() {
        _playing = false;
        _position = Duration.zero;
      });
    await _player.stop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_stop());
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (_playing) {
        await _player.pause();
        if (mounted) setState(() => _playing = false);
      } else {
        final previous = _active;
        _active = this;
        if (previous != null && previous != this) await previous._stop();
        await _player.setReleaseMode(ReleaseMode.stop);
        if (_player.state == PlayerState.paused) {
          await _player.resume();
        } else {
          if (mounted) setState(() => _position = Duration.zero);
          await _player.play(UrlSource(widget.url));
        }
        final duration = await _player.getDuration();
        if (mounted)
          setState(() {
            _playing = _player.state == PlayerState.playing;
            if (duration != null) _duration = duration;
          });
      }
    } catch (_) {
      if (_active == this) _active = null;
      if (mounted) {
        setState(() => _playing = false);
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось воспроизвести аудио')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_active == this) _active = null;
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
      width: widget.isCallRecording
          ? double.infinity
          : MediaQuery.sizeOf(context).width >= 850
              ? 340
              : 220,
      height: widget.isCallRecording ? 54 : null,
      child: Row(children: [
        IconButton(
            tooltip: _busy && !_playing
                ? 'Загрузка аудио'
                : _playing
                    ? 'Пауза'
                    : widget.isCallRecording
                        ? 'Воспроизвести запись'
                        : 'Слушать голосовое',
            color: widget.color,
            iconSize: widget.isCallRecording ? 28 : 24,
            icon: _busy && !_playing
                ? SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(
                      color: widget.color,
                      strokeWidth: 2.5,
                    ),
                  )
                : Icon(_playing ? Icons.pause : Icons.play_arrow),
            onPressed: _busy ? null : _toggle),
        Expanded(
            child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: const Color(0xff1d75dd),
                  inactiveTrackColor: const Color(0xffc9def7),
                  thumbColor: const Color(0xff1d75dd),
                  trackHeight: widget.isCallRecording ? 4 : 2,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 6),
                ),
                child: Slider(
                  value: (_scrubPosition ?? _position.inMilliseconds.toDouble())
                      .clamp(0, _duration.inMilliseconds.toDouble()),
                  max: _duration.inMilliseconds > 0
                      ? _duration.inMilliseconds.toDouble()
                      : 1,
                  onChanged: _duration == Duration.zero || _busy
                      ? null
                      : (value) => setState(() => _scrubPosition = value),
                  onChangeEnd: (value) async {
                    try {
                      await _player.seek(Duration(milliseconds: value.round()));
                    } finally {
                      if (mounted) setState(() => _scrubPosition = null);
                    }
                  },
                ))),
        Text(
            '${(_playing ? _position : _duration).inMinutes.toString().padLeft(2, '0')}:${((_playing ? _position : _duration).inSeconds % 60).toString().padLeft(2, '0')}',
            style: TextStyle(
              color: widget.color,
              fontSize: widget.isCallRecording ? 13 : 11,
            )),
      ]));
}
