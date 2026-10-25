import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../tokens.dart';

class ClientAvatar extends StatelessWidget {
  const ClientAvatar({
    super.key,
    required this.displayName,
    this.avatarUrl = '',
    this.radius = 20,
  });

  final String displayName;
  final String avatarUrl;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final fallback = ColoredBox(
      color: AppColors.primarySoft,
      child: Center(
        child: displayName.trim().isEmpty
            ? Icon(Icons.person_outline, size: radius, color: AppColors.primary)
            : Text(
                displayName.trim().characters.first.toUpperCase(),
                style: TextStyle(
                  color: AppColors.primary,
                  fontSize: radius * .82,
                  fontWeight: FontWeight.w800,
                ),
              ),
      ),
    );
    final url = avatarUrl.trim();
    return SizedBox.square(
      dimension: radius * 2,
      child: ClipOval(
        child: url.isEmpty
            ? fallback
            : CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                placeholder: (_, __) => fallback,
                errorWidget: (_, __, ___) => fallback,
              ),
      ),
    );
  }
}
