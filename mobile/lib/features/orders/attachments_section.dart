import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/foundation.dart';
import '../../design_system/widgets/photo_viewer.dart';

import '../../core/data/backend_provider.dart';
import '../../core/data/http_backend.dart';
import '../../core/models/models.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/status_badge.dart';

/// Секция «Фотографии» в деталях заказа.
class AttachmentsSection extends ConsumerStatefulWidget {
  const AttachmentsSection(
      {super.key,
      required this.orderId,
      required this.canEdit,
      this.reportsOnly = false});
  final int orderId;
  final bool canEdit;
  final bool reportsOnly;

  @override
  ConsumerState<AttachmentsSection> createState() => _AttachmentsSectionState();
}

class _AttachmentsSectionState extends ConsumerState<AttachmentsSection> {
  Future<List<OrderAttachment>>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final backend = ref.read(backendProvider);
    if (backend is HttpBackend) {
      _future = backend.orderAttachments(widget.orderId,
          kind: widget.reportsOnly ? 'report' : 'photo');
      setState(() {});
    }
  }

  Future<void> _upload(ImageSource src, {String kind = 'photo'}) async {
    final backend = ref.read(backendProvider);
    if (backend is! HttpBackend) return;
    final xfile = await ImagePicker()
        .pickImage(source: src, imageQuality: 85, maxWidth: 1920);
    if (xfile == null) return;
    try {
      await backend.uploadOrderAttachment(
          orderId: widget.orderId,
          filePath: xfile.path,
          bytes: kIsWeb ? await xfile.readAsBytes() : null,
          fileName: xfile.name,
          kind: kind);
      _load();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Не удалось загрузить: $e')));
    }
  }

  Future<void> _pickSource() async {
    final src = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
                leading: const Icon(Icons.photo_camera),
                title: const Text('Снять на камеру'),
                onTap: () => Navigator.pop(ctx, ImageSource.camera)),
            ListTile(
                leading: const Icon(Icons.image),
                title: const Text('Из галереи'),
                onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
          ],
        ),
      ),
    );
    if (src != null)
      _upload(src, kind: widget.reportsOnly ? 'report' : 'photo');
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<OrderAttachment>>(
      future: _future,
      builder: (_, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()));
        }
        if (snap.hasError) {
          return TextButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: const Text('Не удалось загрузить фото. Повторить'));
        }
        final list = snap.data ?? const <OrderAttachment>[];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(widget.reportsOnly ? 'Отчёт' : 'Фотографии',
                    style: Theme.of(context).textTheme.labelLarge),
                if (widget.canEdit)
                  TextButton.icon(
                    onPressed: _pickSource,
                    icon: const Icon(Icons.add_photo_alternate_outlined,
                        size: 20),
                    label: Text(
                        widget.reportsOnly ? 'Добавить фото' : 'Загрузить'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (list.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                    color: AppColors.surface2,
                    borderRadius: BorderRadius.circular(12)),
                child: Text(
                  widget.reportsOnly
                      ? 'Пока нет фото отчёта'
                      : 'Пока нет фотографий',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else
              SizedBox(
                height: 96,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final a = list[i];
                    return SizedBox(
                        width: 96,
                        height: 96,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => PhotoViewer.open(
                              context, list.map((item) => item.url).toList(),
                              initialIndex: i),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              fit: StackFit.loose,
                              children: [
                                CachedNetworkImage(
                                  imageUrl: a.thumbnailUrl ?? a.url,
                                  width: 96,
                                  height: 96,
                                  fit: BoxFit.cover,
                                  placeholder: (_, __) => Container(
                                      width: 96,
                                      height: 96,
                                      color: AppColors.surface2),
                                  errorWidget: (_, __, ___) => Container(
                                      width: 96,
                                      color: AppColors.surface2,
                                      child: const Icon(Icons.broken_image)),
                                ),
                                if (a.isReport)
                                  Positioned(
                                      top: 4,
                                      left: 4,
                                      child: StatusBadge(
                                          label: 'Отчёт',
                                          tone: BadgeTone.success,
                                          dense: true)),
                              ],
                            ),
                          ),
                        ));
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
