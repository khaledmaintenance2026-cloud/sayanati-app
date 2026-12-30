import 'package:flutter/material.dart';

import '../services/arabic_format.dart';
import '../services/constants.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// صورة القطعة الصغيرة في قوائم المخزون. الضغط يفتح كل الصور مكبّرة، وبلا صور تظهر [icon].
/// [urls] مسارات السيرفر (/uploads/…) أو روابط كاملة.
class PartThumb extends StatelessWidget {
  final List<String> urls;
  final double size;
  final IconData icon;

  /// false = للعرض فقط، والضغط للصف كله (مثل صفوف الأقسام).
  final bool tappable;
  const PartThumb({super.key, required this.urls, this.size = 64, this.icon = Icons.inventory_2_outlined, this.tappable = true});

  @override
  Widget build(BuildContext context) {
    final full = [for (final u in urls) u.startsWith('http') ? u : '$kApiOrigin$u'];
    final box = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: size,
        height: size,
        color: AppColors.border,
        child: full.isEmpty
            ? Icon(icon, size: size * 0.45, color: AppColors.textMuted)
            : Image.network(
                full.first,
                width: size,
                height: size,
                cacheWidth: (size * 3).round(),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Icon(Icons.image_not_supported_outlined, color: AppColors.textMuted),
              ),
      ),
    );
    if (full.isEmpty || !tappable) return box;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(fullscreenDialog: true, builder: (_) => full.length == 1 ? FullScreenPhotoViewer(url: full.first) : PhotoGallery(urls: full)),
      ),
      child: Stack(
        children: [
          box,
          if (full.length > 1)
            PositionedDirectional(
              bottom: 3,
              end: 3,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                child: Text(ArabicFormat.number(full.length), style: const TextStyle(color: Colors.white, fontSize: 11)),
              ),
            ),
        ],
      ),
    );
  }
}

/// كل صور الصنف بالسحب يمين ويسار.
class PhotoGallery extends StatefulWidget {
  final List<String> urls;
  const PhotoGallery({required this.urls});

  @override
  State<PhotoGallery> createState() => _PhotoGalleryState();
}

class _PhotoGalleryState extends State<PhotoGallery> {
  final _pages = PageController();
  int _index = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int i) => _pages.animateToPage(i, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);

  @override
  Widget build(BuildContext context) {
    final last = widget.urls.length - 1;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text('${ArabicFormat.number(_index + 1)} من ${ArabicFormat.number(last + 1)}', style: const TextStyle(color: Colors.white, fontSize: 15)),
        actions: [
          IconButton(tooltip: 'السابقة', icon: const Icon(Icons.navigate_before), onPressed: _index == 0 ? null : () => _go(_index - 1)),
          IconButton(tooltip: 'التالية', icon: const Icon(Icons.navigate_next), onPressed: _index == last ? null : () => _go(_index + 1)),
        ],
      ),
      body: PageView.builder(
        controller: _pages,
        itemCount: widget.urls.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) => InteractiveViewer(
          maxScale: 4,
          child: Center(
            child: Image.network(widget.urls[i], fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Text('تعذّر تحميل الصورة', style: TextStyle(color: Colors.white70))),
          ),
        ),
      ),
    );
  }
}
