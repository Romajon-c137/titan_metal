import 'package:flutter/material.dart';
import '../../core/models/models.dart';

class OrderStatusAvatar extends StatelessWidget {
  const OrderStatusAvatar(
      {super.key,
      required this.status,
      required this.radius,
      required this.backgroundColor,
      required this.child});
  final OrderStatus? status;
  final double radius;
  final Color backgroundColor;
  final Widget child;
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
        child: Container(
            width: radius * 2,
            height: radius * 2,
            padding: EdgeInsets.all(color == null ? 0 : 5),
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                border:
                    color == null ? null : Border.all(color: color, width: 3)),
            child: CircleAvatar(
                radius: color == null ? radius : radius - 5,
                backgroundColor: backgroundColor,
                child: child)));
  }
}
