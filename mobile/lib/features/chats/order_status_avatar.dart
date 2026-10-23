import 'package:flutter/material.dart';
import '../../core/models/models.dart';

class OrderStatusAvatar extends StatelessWidget {
  const OrderStatusAvatar(
      {super.key,
      required this.status,
      required this.radius,
      required this.backgroundColor,
      required this.child,
      this.backgroundImage});
  final OrderStatus? status;
  final double radius;
  final Color backgroundColor;
  final Widget child;
  final ImageProvider? backgroundImage;
  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      OrderStatus.newOrder => const Color(0xFF2196F3),
      OrderStatus.inProgress => const Color(0xFFFF9800),
      OrderStatus.completed => const Color(0xFF4CAF50),
      OrderStatus.review => const Color(0xFF00BFA5),
      _ => null,
    };
    return Semantics(
        label: color == null ? null : 'Последний заказ: ${status!.label}',
        child: SizedBox(
            width: radius * 2,
            height: radius * 2,
            child: Stack(fit: StackFit.expand, children: [
              CircleAvatar(
                  radius: radius,
                  backgroundColor: backgroundColor,
                  backgroundImage: backgroundImage,
                  child: backgroundImage == null ? child : null),
              if (color != null)
                IgnorePointer(
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: color, width: 1.5)))),
            ])));
  }
}
