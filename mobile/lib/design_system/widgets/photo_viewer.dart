import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

class PhotoViewer extends StatefulWidget {
  const PhotoViewer({super.key, required this.urls, this.initialIndex = 0});
  final List<String> urls;
  final int initialIndex;

  static void open(BuildContext context, List<String> urls,
      {int initialIndex = 0}) {
    if (urls.isEmpty) return;
    Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => PhotoViewer(urls: urls, initialIndex: initialIndex)));
  }

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final PageController _pages;
  late int _index;
  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _pages = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text('Фото ${_index + 1} из ${widget.urls.length}')),
        body: SafeArea(
            child: PageView.builder(
          controller: _pages,
          itemCount: widget.urls.length,
          onPageChanged: (index) => setState(() => _index = index),
          itemBuilder: (_, index) => InteractiveViewer(
            minScale: 1,
            maxScale: 5,
            child: Center(
                child: CachedNetworkImage(
              imageUrl: widget.urls[index],
              fit: BoxFit.contain,
              placeholder: (_, __) =>
                  const CircularProgressIndicator(color: Colors.white),
              errorWidget: (_, __, ___) =>
                  const Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.broken_image_outlined,
                    color: Colors.white, size: 48),
                SizedBox(height: 12),
                Text('Не удалось загрузить фото',
                    style: TextStyle(color: Colors.white)),
              ]),
            )),
          ),
        )),
      );
}
