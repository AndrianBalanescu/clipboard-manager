import 'dart:io';
import '../utils/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../services/diagnostics_service.dart';
import 'package:provider/provider.dart';
import '../services/ocr_service.dart';
import '../services/pocketbase_service.dart';

/// Widget that shows OCR-extracted text from an image file.
/// Loads the image from PocketBase URL, local file, or direct URL, runs OCR,
/// and displays the result in a copyable text area.
class OcrSection extends StatefulWidget {
  final String fileUrl;
  final String itemId;

  const OcrSection({
    super.key,
    required this.fileUrl,
    required this.itemId,
  });

  @override
  State<OcrSection> createState() => _OcrSectionState();
}

class _OcrSectionState extends State<OcrSection> {
  String? _ocrText;
  bool _loading = false;
  String? _error;

  static const _imageExtensions = {
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.webp',
    '.bmp',
    '.tiff',
    '.tif',
  };

  bool get _isImage {
    final clean = widget.fileUrl.trim().toLowerCase();
    return _imageExtensions.any((ext) => clean.endsWith(ext));
  }

  @override
  void initState() {
    super.initState();
    if (OcrService.isSupported && _isImage) {
      _runOcr();
    }
  }

  @override
  void didUpdateWidget(covariant OcrSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.fileUrl != widget.fileUrl || oldWidget.itemId != widget.itemId) &&
        OcrService.isSupported &&
        _isImage) {
      _runOcr();
    }
  }

  Future<void> _runOcr() async {
    // Capture baseUrl before any async gap
    String baseUrl = 'http://127.0.0.1:8099';
    try {
      final pb = Provider.of<PocketBaseService>(context, listen: false);
      baseUrl = pb.baseUrl;
    } catch (_) {}

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final fileStr = widget.fileUrl.trim();
      if (fileStr.isEmpty) {
        if (!mounted) return;
        setState(() {
          _error = 'No file specified';
          _loading = false;
        });
        return;
      }

      Uint8List? imageBytes;

      // 1. Try reading as local file if absolute path or file URI
      if (fileStr.startsWith('/') || fileStr.startsWith('file://')) {
        try {
          final filePath = fileStr.startsWith('file://')
              ? Uri.parse(fileStr).toFilePath()
              : fileStr;
          final localFile = File(filePath);
          if (await localFile.exists()) {
            imageBytes = await localFile.readAsBytes();
          }
        } catch (_) {}
      }

      // 2. Fetch via HTTP (PocketBase or direct URL)
      if (imageBytes == null) {
        Uri targetUri;
        if (fileStr.startsWith('http://') || fileStr.startsWith('https://')) {
          targetUri = Uri.parse(fileStr);
        } else {
          // PocketBase attachment: collection/recordId/filename
          final cleanBase = baseUrl.endsWith('/')
              ? baseUrl.substring(0, baseUrl.length - 1)
              : baseUrl;
          targetUri = Uri.parse(
              '$cleanBase/api/files/clipboard/${widget.itemId}/$fileStr');
        }

        final response = await DiagnosticsService.instance.trackRequest(
          'GET',
          targetUri,
          note: 'OCR image fetch',
          send: () => http.get(targetUri),
        );
        if (response.statusCode != 200) {
          if (!mounted) return;
          setState(() {
            _error = 'Failed to load image: ${response.statusCode}';
            _loading = false;
          });
          return;
        }
        imageBytes = response.bodyBytes;
      }

      final text = await OcrService.extractText(imageBytes);
      if (!mounted) return;
      setState(() {
        _ocrText = text;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // No OCR support or not an image — don't show anything
    if (!OcrService.isSupported || !_isImage) return const SizedBox.shrink();

    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.text_snippet, size: 20, color: Colors.blue),
                const SizedBox(width: 8),
                const Text(
                  'OCR Text',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                if (_loading) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
                const Spacer(),
                if (_error != null)
                  IconButton(
                    icon: const Icon(Icons.refresh, size: 18),
                    tooltip: 'Retry OCR',
                    onPressed: _runOcr,
                  ),
              ],
            ),
            const Divider(),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(16.0),
                child: Center(child: Text('Extracting text...')),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'OCR error: $_error',
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Retry'),
                      onPressed: _runOcr,
                    ),
                  ],
                ),
              )
            else if (_ocrText == null || _ocrText!.trim().isEmpty)
              const Padding(
                padding: EdgeInsets.all(8.0),
                child: Text(
                  'No text found in image',
                  style: TextStyle(
                    color: AppTheme.textSecondary,
                  ),
                ),
              )
            else ...[
              SelectableText(
                _ocrText!,
                style: const TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copy'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _ocrText!));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('OCR text copied to clipboard'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
