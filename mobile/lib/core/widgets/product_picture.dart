import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_images.dart';

/// A product picture on a soft leaf-shadow tile (deck v2, screen 20). Our own copy of the brand's
/// picture; a missing or failing picture shows the leaves only (never a broken image).
class ProductPicture extends StatelessWidget {
  const ProductPicture({super.key, required this.imageUrl, this.size = 96});

  final String? imageUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    final url = imageUrl;
    Widget leaves() => Center(
      child: Icon(Icons.spa_outlined, color: AppColors.teal, size: size * 0.32),
    );
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.18),
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const Image(
                image: AssetImage(AppImages.leafShadowBeige),
                fit: BoxFit.cover,
              ),
              // lightened, so the packshot stands out
              Container(color: Colors.white.withValues(alpha: 0.45)),
              if (url == null)
                leaves()
              else
                Padding(
                  padding: EdgeInsets.all(size * 0.1),
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => leaves(),
                    loadingBuilder: (_, child, progress) =>
                        progress == null ? child : leaves(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
