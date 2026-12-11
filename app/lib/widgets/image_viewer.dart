/// 全屏看图（2026-10-29；2026-12-10 扩展多图画廊浏览）——
/// 已发送的图片、输入框待发送附件、工作区输出的 2×2 宫格图片，
/// 点开都是全屏黑底、双指缩放/拖动、多图左右滑动切换。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/cupertino_kit.dart';

/// 画廊单张图片描述符（支持本地文件 / 网络 URL / 内存字节）。
class ImageGalleryItem {
  const ImageGalleryItem({
    required this.src,
    this.name,
    this.bytes,
  });

  final String src;
  final String? name;
  final Uint8List? bytes;
}

/// 打开单张全屏看图（向后兼容旧调用）。
void showImageViewer(BuildContext context, String path, {String? name}) {
  showImageGalleryViewer(
    context,
    <ImageGalleryItem>[ImageGalleryItem(src: path, name: name)],
  );
}

/// 打开多图全屏画廊（支持左右滑动切换与双指缩放）。
void showImageGalleryViewer(
  BuildContext context,
  List<ImageGalleryItem> items, {
  int initialIndex = 0,
}) {
  if (items.isEmpty) return;
  final safeIndex = initialIndex.clamp(0, items.length - 1);
  Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: true,
      barrierColor: Colors.black,
      pageBuilder: (_, _, _) => _ImageGalleryPage(
        items: items,
        initialIndex: safeIndex,
      ),
      transitionsBuilder: (_, anim, _, child) =>
          FadeTransition(opacity: anim, child: child),
    ),
  );
}

class _ImageGalleryPage extends StatefulWidget {
  const _ImageGalleryPage({
    required this.items,
    required this.initialIndex,
  });

  final List<ImageGalleryItem> items;
  final int initialIndex;

  /// 创建图片画廊页面的状态对象。
  @override
  State<_ImageGalleryPage> createState() => _ImageGalleryPageState();
}

class _ImageGalleryPageState extends State<_ImageGalleryPage> {
  late final PageController _pageCtrl;
  late int _current;

  /// 初始化当前索引与分页控制器。
  @override
  void initState() {
    super.initState();
    _current = widget.initialIndex;
    _pageCtrl = PageController(initialPage: widget.initialIndex);
  }

  /// 释放分页控制器资源。
  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  /// 按内存字节、网络 URL 或本地文件顺序构建单张图片视图。
  Widget _buildImage(BuildContext context, ImageGalleryItem item, double width) {
    final src = item.src.trim();
    if (item.bytes != null && item.bytes!.isNotEmpty) {
      return Image.memory(
        item.bytes!,
        width: width,
        fit: BoxFit.fitWidth,
        errorBuilder: (_, _, _) => _missing(context, item.name),
      );
    }
    if (src.startsWith('http://') || src.startsWith('https://')) {
      return Image.network(
        src,
        width: width,
        fit: BoxFit.fitWidth,
        errorBuilder: (_, _, _) => _missing(context, item.name),
      );
    }
    final file = File(src);
    if (!file.existsSync()) {
      return _missing(context, item.name);
    }
    return Image.file(
      file,
      width: width,
      fit: BoxFit.fitWidth,
      errorBuilder: (_, _, _) => _missing(context, item.name),
    );
  }

  /// 构建全屏画廊界面，包含可缩放分页视图、页码角标与关闭按钮。
  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final topPad = mq.padding.top + 10;
    final screenW = mq.size.width;
    final screenH = mq.size.height;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: PageView.builder(
              controller: _pageCtrl,
              itemCount: widget.items.length,
              onPageChanged: (i) => setState(() => _current = i),
              itemBuilder: (context, index) {
                final item = widget.items[index];
                return GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: InteractiveViewer(
                    minScale: 1,
                    maxScale: 4,
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: screenW,
                          minHeight: screenH,
                        ),
                        child: Center(
                          child: _buildImage(context, item, screenW),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (widget.items.length > 1)
            Positioned(
              top: topPad,
              left: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(HRadius.pill),
                ),
                child: Text(
                  '${_current + 1} / ${widget.items.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: kBodySize,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          Positioned(
            top: topPad,
            right: 14,
            child: GestureDetector(
              onTap: () => Navigator.of(context).pop(),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                ),
                child: Icon(AppIcons.close, size: 16, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 构建图片缺失或加载失败时的占位提示视图。
  Widget _missing(BuildContext context, String? name) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.image, size: 44, color: Colors.white54),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: Text(
              name == null || name.isEmpty
                  ? '图片文件已不存在'
                  : '图片文件已不存在\n$name',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: kBodySize),
            ),
          ),
        ],
      ),
    );
  }
}
