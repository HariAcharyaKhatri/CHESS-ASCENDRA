import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../data/network/api_client.dart';

/// Pure-Android profile photo picker + interactive square crop/zoom modal
/// (uses `com.haryx.chessascendra/media` MethodChannel — zero extra Gradle plugins).
Future<bool?> showAvatarUploadSheet(
  BuildContext context, {
  required AscendraApiClient apiClient,
  required bool hasExistingPhoto,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _AvatarUploadSheet(
      apiClient: apiClient,
      hasExistingPhoto: hasExistingPhoto,
    ),
  );
}

class _AvatarUploadSheet extends StatefulWidget {
  final AscendraApiClient apiClient;
  final bool hasExistingPhoto;

  const _AvatarUploadSheet({
    required this.apiClient,
    required this.hasExistingPhoto,
  });

  @override
  State<_AvatarUploadSheet> createState() => _AvatarUploadSheetState();
}

class _AvatarUploadSheetState extends State<_AvatarUploadSheet> {
  static const _mediaChannel = MethodChannel('com.haryx.chessascendra/media');
  final GlobalKey _cropKey = GlobalKey();
  Uint8List? _pickedBytes;
  bool _busy = false;
  String? _status;

  Future<void> _pickImage() async {
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final bytes = await _mediaChannel.invokeMethod<Uint8List>('pickImage');
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        setState(() => _busy = false);
        return;
      }
      if (bytes.length > 5 * 1024 * 1024) {
        setState(() {
          _busy = false;
          _status = 'Image is larger than 5 MB. Please choose a smaller photo.';
        });
        return;
      }
      setState(() {
        _pickedBytes = bytes;
        _busy = false;
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = e.message ?? 'Could not open gallery picker.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = 'Photo selection failed on this device.';
      });
    }
  }

  Future<void> _uploadCropped() async {
    final boundary = _cropKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    setState(() {
      _busy = true;
      _status = 'Optimizing and uploading photo...';
    });
    try {
      final img = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      if (byteData == null) throw StateError('Could not encode cropped photo');
      final pngBytes = byteData.buffer.asUint8List();
      final revision = widget.apiClient.authRevision;
      final response = await widget.apiClient.putBytes('/profiles/me/avatar', pngBytes, contentType: 'image/png');
      if (revision != widget.apiClient.authRevision) {
        if (mounted) Navigator.pop(context, false);
        return;
      }
      final version = response['avatarVersion'];
      if (version is num) widget.apiClient.cachedAvatarVersion = version.toInt();
      if (!mounted) return;
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = 'Upload failed — check your connection and sign-in status.';
      });
    }
  }

  Future<void> _removePhoto() async {
    setState(() {
      _busy = true;
      _status = 'Removing profile photo...';
    });
    try {
      final revision = widget.apiClient.authRevision;
      await widget.apiClient.deleteJson('/profiles/me/avatar');
      if (revision != widget.apiClient.authRevision) {
        if (mounted) Navigator.pop(context, false);
        return;
      }
      widget.apiClient.cachedAvatarVersion = 0;
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = 'Could not remove photo: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _pickedBytes;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Profile Photo', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(
              'Stored securely as stripped WebP (256×256). Drag or pinch to position your crop.',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
            ),
            const SizedBox(height: 14),
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: RepaintBoundary(
                  key: _cropKey,
                  child: Container(
                    width: 220,
                    height: 220,
                    color: const Color(0xFF13171D),
                    child: bytes == null
                        ? const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.add_a_photo_outlined, size: 40, color: AscendraColors.gold),
                                SizedBox(height: 8),
                                Text('Choose a photo', style: TextStyle(fontSize: 12.5)),
                              ],
                            ),
                          )
                        : InteractiveViewer(
                            minScale: 1.0,
                            maxScale: 3.5,
                            child: Image.memory(
                              bytes,
                              width: 220,
                              height: 220,
                              fit: BoxFit.cover,
                            ),
                          ),
                  ),
                ),
              ),
            ),
            if (_status != null) ...[
              const SizedBox(height: 10),
              Text(
                _status!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: AscendraColors.gold),
              ),
            ],
            const SizedBox(height: 14),
            OutlinedButton.icon(
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(bytes == null ? 'Pick From Gallery' : 'Choose Another Photo'),
              onPressed: _busy ? null : _pickImage,
            ),
            if (bytes != null) ...[
              const SizedBox(height: 8),
              ElevatedButton.icon(
                icon: const Icon(Icons.cloud_upload_outlined),
                label: Text(_busy ? 'Uploading...' : 'Save Profile Photo'),
                onPressed: _busy ? null : _uploadCropped,
              ),
            ],
            if (widget.hasExistingPhoto) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                icon: const Icon(Icons.delete_outline, color: AscendraColors.danger),
                label: const Text('Remove Photo', style: TextStyle(color: AscendraColors.danger)),
                onPressed: _busy ? null : _removePhoto,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
