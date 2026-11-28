import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../tokens.dart';

class StaffAvatar extends StatelessWidget {
  const StaffAvatar({
    super.key,
    required this.name,
    this.photo = '',
    this.radius = 20,
    this.backgroundColor,
  });

  final String name;
  final String photo;
  final double radius;
  final Color? backgroundColor;

  Uint8List? _bytes() {
    if (!photo.startsWith('data:image/') || !photo.contains(',')) return null;
    try {
      return base64Decode(photo.substring(photo.indexOf(',') + 1));
    } on FormatException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes();
    final fallback = CircleAvatar(
      radius: radius,
      backgroundColor: backgroundColor ?? AppColors.primarySoft,
      child: Text(
        _initials(name),
        style: TextStyle(
          color: AppColors.primary,
          fontSize: radius * .72,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
    if (bytes == null) return fallback;
    return CircleAvatar(
      radius: radius,
      backgroundColor: backgroundColor ?? AppColors.primarySoft,
      child: ClipOval(
        child: Image.memory(
          bytes,
          width: radius * 2,
          height: radius * 2,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => fallback,
        ),
      ),
    );
  }

  static String _initials(String value) {
    final words =
        value.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    return words.take(2).map((e) => e.characters.first.toUpperCase()).join();
  }
}
