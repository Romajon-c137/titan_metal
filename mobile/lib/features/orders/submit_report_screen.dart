import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/data/backend_provider.dart';
import '../../core/data/http_backend.dart';
import '../../core/errors/problem.dart';
import '../../core/models/models.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/loader.dart';
import '../../design_system/widgets/money_field.dart';
import '../../design_system/widgets/photo_viewer.dart';

/// Экран отправки заказа на проверку. Требует хотя бы одно фото отчёта.
class SubmitReportScreen extends ConsumerStatefulWidget {
  const SubmitReportScreen({super.key, required this.orderId});
  final int orderId;

  @override
  ConsumerState<SubmitReportScreen> createState() => _SubmitReportScreenState();
}

class _SubmitReportScreenState extends ConsumerState<SubmitReportScreen> {
  final _comment = TextEditingController();
  final _finalAmount = TextEditingController();

  @override
  void dispose() {
    _comment.dispose();
    _finalAmount.dispose();
    super.dispose();
  }

  final _picker = ImagePicker();
  final List<OrderAttachment> _uploaded = [];
  bool _busy = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadExistingReport();
  }

  Future<void> _loadExistingReport() async {
    final backend = ref.read(backendProvider);
    if (backend is! HttpBackend) {
      setState(() => _loading = false);
      return;
    }
    try {
      final results = await Future.wait<Object>([
        backend.orderAttachments(widget.orderId, kind: 'report'),
        backend.getOrder(widget.orderId),
      ]);
      if (!mounted) return;
      final order = results[1] as Order;
      setState(() {
        _uploaded.addAll(results[0] as List<OrderAttachment>);
        if (order.finalAmount != null)
          _finalAmount.text = '${order.finalAmount}';
      });
    } catch (e) {
      if (mounted)
        setState(() => _error =
            e is Problem ? e.userMessage : 'Не удалось загрузить отчёт');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String? _error;

  Future<void> _addPhoto(ImageSource src) async {
    final backend = ref.read(backendProvider);
    if (backend is! HttpBackend) return;
    final xfile =
        await _picker.pickImage(source: src, imageQuality: 85, maxWidth: 1920);
    if (xfile == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final a = await backend.uploadOrderAttachment(
          orderId: widget.orderId, filePath: xfile.path, kind: 'report');
      if (mounted) setState(() => _uploaded.add(a));
    } catch (e) {
      if (mounted)
        setState(() => _error =
            e is Problem ? e.userMessage : 'Не удалось загрузить фото');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_uploaded.isEmpty) {
      setState(() => _error = 'Прикрепите хотя бы одно фото отчёта');
      return;
    }
    final amount = parseMoney(_finalAmount.text);
    if (amount == null || amount > 2147483647) {
      setState(() => _error = 'Укажите окончательную сумму в сомах');
      return;
    }
    final backend = ref.read(backendProvider);
    if (backend is! HttpBackend) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await backend.submitWithReport(
        orderId: widget.orderId,
        finalAmount: amount,
        reportIds: _uploaded.map((a) => a.id).toList(),
        comment: _comment.text.trim(),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on Problem catch (e) {
      if (mounted) setState(() => _error = e.userMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickSource() async {
    final src = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('Снять на камеру'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera)),
          ListTile(
              leading: const Icon(Icons.image),
              title: const Text('Из галереи'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
        ]),
      ),
    );
    if (src != null) _addPhoto(src);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Отправить на проверку')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Фото-отчёт', style: text.titleMedium),
              const SizedBox(height: 4),
              Text(
                  'Для завершения работы необходимо прикрепить фото. Оно попадёт администратору.',
                  style: text.bodySmall),
              const SizedBox(height: AppSpacing.m),
              if (_loading) const AppLoader() else _PhotoGrid(items: _uploaded),
              const SizedBox(height: AppSpacing.m),
              OutlinedButton.icon(
                onPressed: _busy || _loading ? null : _pickSource,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Добавить фото'),
              ),
              const SizedBox(height: AppSpacing.l),
              MoneyField(
                  controller: _finalAmount, label: 'Окончательная сумма'),
              const SizedBox(height: AppSpacing.l),
              Text('Комментарий (не обязательно)', style: text.labelLarge),
              const SizedBox(height: 6),
              TextField(
                controller: _comment,
                maxLines: 3,
                decoration: const InputDecoration(
                    hintText: 'Что было сделано, замечания и т.п.'),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.m),
                Text(_error!, style: const TextStyle(color: AppColors.danger)),
              ],
              const SizedBox(height: AppSpacing.l),
              FilledButton.icon(
                onPressed: _busy || _loading ? null : _submit,
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check),
                label: const Text('Отправить на проверку'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoGrid extends StatelessWidget {
  const _PhotoGrid({required this.items});
  final List<OrderAttachment> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return Container(
        height: 120,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.line, style: BorderStyle.solid),
        ),
        child:
            Text('Фото пока нет', style: Theme.of(context).textTheme.bodySmall),
      );
    }
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8),
      itemCount: items.length,
      itemBuilder: (_, i) {
        final a = items[i];
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: GestureDetector(
              onTap: () => PhotoViewer.open(
                  context, items.map((item) => item.url).toList(),
                  initialIndex: i),
              child: CachedNetworkImage(
                imageUrl: a.thumbnailUrl ?? a.url,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(
                    color: AppColors.surface2,
                    child: const Center(child: AppLoader())),
                errorWidget: (_, __, ___) => Container(
                    color: AppColors.surface2,
                    child: const Icon(Icons.broken_image)),
              )),
        );
      },
    );
  }
}
