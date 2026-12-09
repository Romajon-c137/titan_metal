import 'package:flutter/material.dart';

const chatInk = Color(0xff203831);
const chatMuted = Color(0xff60746c);
const chatAccent = Color(0xff176957);
const chatLine = Color(0xffdce6df);
const chatChrome = Color(0xfff4f8f5);
const chatSelection = Color(0xffe4f2eb);
const chatOutgoing = Color(0xffdcefe4);
const chatWallpaper = Color(0xffedf2ea);

class ChatWallpaper extends StatelessWidget {
  const ChatWallpaper({
    super.key,
    required this.child,
    this.background = chatWallpaper,
    this.pattern = const Color(0xffdce6d9),
  });

  final Widget child;
  final Color background;
  final Color pattern;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: background,
        child: CustomPaint(
          painter: _WallpaperPattern(pattern),
          child: child,
        ),
      );
}

class _WallpaperPattern extends CustomPainter {
  const _WallpaperPattern(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    const spacing = 42.0;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final dot = Paint()..color = color;
    for (var row = 0; row * spacing < size.height + spacing; row++) {
      final y = row * spacing + 13;
      for (var x = row.isEven ? 18.0 : 39.0; x < size.width; x += spacing) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(x, y), width: 10, height: 10),
            const Radius.circular(3),
          ),
          stroke,
        );
        canvas.drawCircle(Offset(x + 12, y + 12), 1.1, dot);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WallpaperPattern oldDelegate) =>
      oldDelegate.color != color;
}
