import 'package:flutter/material.dart';
import '../utils/theme.dart';

// PocketBase file URL builder
const String _pocketBaseUrl = 'http://127.0.0.1:8099';
const String _clipboardCollectionId = 'clipboard';

class FileAttachmentSection extends StatelessWidget {
  final String? file;
  final String? itemId; // Record ID for building the URL

  const FileAttachmentSection({
    super.key,
    required this.file,
    this.itemId,
  });

  /// Check if the file is an image
  bool get isImage {
    if (file == null) return false;
    final lower = file!.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp');
  }

  /// Build the PocketBase file URL
  String? get imageUrl {
    if (file == null || itemId == null) return null;
    return '$_pocketBaseUrl/api/files/$_clipboardCollectionId/$itemId/$file';
  }

  @override
  Widget build(BuildContext context) {
    if (file == null || file!.isEmpty) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Card(
      elevation: 0,
      color:
          isDark ? Colors.blue.shade900.withValues(alpha: 0.3) : Colors.blue.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Icon(
                  isImage ? Icons.image : Icons.attach_file,
                  size: 20,
                  color: isDark ? Colors.blue.shade300 : Colors.blue.shade700,
                ),
                const SizedBox(width: 8),
                Text(
                  isImage ? 'Screenshot' : 'File Attachment',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.blue.shade200 : Colors.blue.shade900,
                  ),
                ),
                const Spacer(),
                // Filename
                Text(
                  file!,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),

            // Image preview
            if (isImage && imageUrl != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxHeight: 400,
                  ),
                  child: Image.network(
                    imageUrl!,
                    fit: BoxFit.contain,
                    width: double.infinity,
                    loadingBuilder: (context, child, loadingProgress) {
                      if (loadingProgress == null) return child;
                      return Container(
                        height: 200,
                        color: isDark ? AppTheme.surfaceElevatedDark : AppTheme.borderLight,
                        child: Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              CircularProgressIndicator(
                                strokeWidth: 2,
                                value: loadingProgress.expectedTotalBytes !=
                                        null
                                    ? loadingProgress.cumulativeBytesLoaded /
                                        loadingProgress.expectedTotalBytes!
                                    : null,
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Loading image...',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                    errorBuilder: (context, error, stackTrace) {
                      return Container(
                        height: 120,
                        color: isDark ? AppTheme.surfaceElevatedDark : AppTheme.borderLight,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.broken_image_outlined,
                              size: 32,
                              color: AppTheme.iconMutedDark,
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Failed to load image',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.textFaint,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              imageUrl ?? '',
                              style: const TextStyle(
                                fontSize: 10,
                                color: AppTheme.textSecondary,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ] else if (!isImage) ...[
              // Non-image file
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? AppTheme.surfaceElevatedDark : AppTheme.surfaceLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.insert_drive_file,
                      size: 32,
                      color: AppTheme.textSecondary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        file!,
                        style: const TextStyle(
                          fontSize: 14,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
