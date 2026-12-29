import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/updates/app_update_service.dart';

/// Displays a clean update prompt with version details, size, changelog,
/// live download progress, SHA-256 verification, and Android user-consent install.
Future<void> showUpdateDialog(
  BuildContext context, {
  required UpdateCheckResult update,
  AppUpdateService? service,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => UpdateAvailableDialog(
      update: update,
      service: service ?? AppUpdateService(),
    ),
  );
}

class UpdateAvailableDialog extends StatefulWidget {
  final UpdateCheckResult update;
  final AppUpdateService service;

  const UpdateAvailableDialog({
    super.key,
    required this.update,
    required this.service,
  });

  @override
  State<UpdateAvailableDialog> createState() => _UpdateAvailableDialogState();
}

enum _UpdatePhase { idle, downloading, verifying, ready, checkingPermission, needsPermission, installing, error }

class _UpdateAvailableDialogState extends State<UpdateAvailableDialog> {
  _UpdatePhase _phase = _UpdatePhase.idle;
  double _progress = 0.0;
  int _received = 0;
  int _total = 0;
  String? _downloadedPath;
  String? _error;

  Future<void> _openReleasePage() async {
    try {
      await widget.service.openReleasePage();
      if (!mounted) return;
      AppUpdateService.dismissForSession(widget.update.latest.tag);
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _error = 'Could not open the official GitHub release page.';
      });
    }
  }

  bool get _canInstallHere => mounted &&
      ModalRoute.of(context)?.isCurrent != false &&
      AppUpdateService.canLaunchInstaller;

  void _deferInstallation() {
    if (!mounted) return;
    setState(() => _phase = _UpdatePhase.ready);
  }

  Future<void> _startUpdate() async {
    if (!widget.update.recommendedAsset.hasVerifiedChecksum || !_canInstallHere) return;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _progress = 0.0;
      _received = 0;
      _total = widget.update.recommendedAsset.sizeBytes;
      _error = null;
    });
    try {
      final file = await widget.service.downloadAndVerifyApk(
        installed: widget.update.installed,
        asset: widget.update.recommendedAsset,
        onProgress: (p, rec, tot) {
          if (!mounted) return;
          setState(() {
            _progress = p;
            _received = rec;
            _total = tot;
            if (p >= 1.0) _phase = _UpdatePhase.verifying;
          });
        },
      );
      if (!mounted) return;
      _downloadedPath = file.path;

      // Verification does not imply consent to interrupt another route/game.
      // Keep the verified APK and require an explicit Install tap.
      _deferInstallation();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _error = e.toString();
      });
    }
  }

  Future<void> _proceedAfterPermission() async {
    final path = _downloadedPath;
    if (path == null || !_canInstallHere) return;
    final alreadyRequested = _phase == _UpdatePhase.needsPermission;
    setState(() => _phase = _UpdatePhase.checkingPermission);
    try {
      final ok = await widget.service.canRequestPackageInstalls();
      if (!mounted) return;
      if (!_canInstallHere) {
        _deferInstallation();
        return;
      }
      if (!ok) {
        setState(() => _phase = _UpdatePhase.needsPermission);
        if (alreadyRequested && _canInstallHere) {
          await widget.service.openInstallPermissionSettings();
        }
        return;
      }
      // No asynchronous gap between the final guard and native invocation.
      setState(() => _phase = _UpdatePhase.installing);
      await widget.service.installApk(path);
    } catch (e) {
      if (!mounted) return;
      if (!_canInstallHere) {
        _deferInstallation();
        return;
      }
      setState(() {
        _phase = _UpdatePhase.error;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final installed = widget.update.installed;
    final latest = widget.update.latest;
    final asset = widget.update.recommendedAsset;
    final isBusy = _phase == _UpdatePhase.downloading ||
        _phase == _UpdatePhase.verifying ||
        _phase == _UpdatePhase.checkingPermission;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.system_update_rounded, color: AscendraColors.mint),
          const SizedBox(width: 8),
          const Expanded(child: Text('Update Available')),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Current version: v${installed.versionName} (${installed.versionCode})',
                  style: const TextStyle(fontSize: 13)),
              Text('Latest version: v${latest.versionName} (${asset.filename})',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AscendraColors.mint)),
              Text('Download size: ${AppUpdateService.formatBytes(asset.sizeBytes)}',
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400)),
              const SizedBox(height: 12),
              const Text('Changelog', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
              const SizedBox(height: 6),
              if (latest.changelog.isEmpty)
                const Text('• Latest stability improvements and bug fixes.', style: TextStyle(fontSize: 12.5))
              else
                ...latest.changelog.map(
                  (line) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('• $line', style: const TextStyle(fontSize: 12.5, height: 1.35)),
                  ),
                ),
              const SizedBox(height: 10),
              Text(
                'Your account, ratings, game history, unlocked kingdoms, and settings are preserved.',
                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400),
              ),
              if (!asset.hasVerifiedChecksum) ...[
                const SizedBox(height: 10),
                const Text(
                  'No verified checksum is available for this APK. In-app download and install are disabled. Open the official release page to check the release details.',
                  style: TextStyle(fontSize: 12, color: AscendraColors.gold),
                ),
              ],
              if (_phase == _UpdatePhase.downloading || _phase == _UpdatePhase.verifying) ...[
                const SizedBox(height: 14),
                LinearProgressIndicator(
                  value: _phase == _UpdatePhase.verifying ? null : (_progress > 0 ? _progress : null),
                  color: AscendraColors.mint,
                ),
                const SizedBox(height: 6),
                Text(
                  _phase == _UpdatePhase.verifying
                      ? 'Verifying SHA-256 checksum...'
                      : 'Downloading: ${(_progress * 100).round()}% (${AppUpdateService.formatBytes(_received)} / ${AppUpdateService.formatBytes(_total)})',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ],
              if (_phase == _UpdatePhase.ready ||
                  _phase == _UpdatePhase.checkingPermission) ...[
                const SizedBox(height: 12),
                const Text(
                  'Verified APK is ready. Finish any match before tapping Install APK.',
                  style: TextStyle(fontSize: 12, color: AscendraColors.mint),
                ),
              ],
              if (_phase == _UpdatePhase.needsPermission) ...[
                const SizedBox(height: 12),
                const Text(
                  'Allow "Install unknown apps" for Chess Ascendra in Android Settings, then tap Install APK.',
                  style: TextStyle(fontSize: 12, color: AscendraColors.gold, fontWeight: FontWeight.w600),
                ),
              ],
              if (_phase == _UpdatePhase.installing) ...[
                const SizedBox(height: 12),
                const Text(
                  'Opening Android installer — approve the prompt to complete update.',
                  style: TextStyle(fontSize: 12, color: AscendraColors.mint, fontWeight: FontWeight.w600),
                ),
              ],
              if (_phase == _UpdatePhase.error && _error != null) ...[
                const SizedBox(height: 12),
                Text(
                  'Update failed: $_error',
                  style: const TextStyle(fontSize: 12, color: AscendraColors.danger),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (!isBusy)
          TextButton(
            onPressed: () {
              AppUpdateService.dismissForSession(latest.tag);
              Navigator.of(context).pop();
            },
            child: const Text('Later'),
          ),
        if (!asset.hasVerifiedChecksum)
          ElevatedButton(
            onPressed: _openReleasePage,
            child: const Text('Open Release Page'),
          )
        else if (_phase == _UpdatePhase.ready ||
            _phase == _UpdatePhase.checkingPermission ||
            (_phase == _UpdatePhase.error && _downloadedPath != null))
          ElevatedButton(
            onPressed: isBusy ? null : _proceedAfterPermission,
            child: const Text('Install APK'),
          )
        else if (_phase == _UpdatePhase.needsPermission)
          ElevatedButton(
            onPressed: _proceedAfterPermission,
            child: const Text('Allow & Install'),
          )
        else if (_phase == _UpdatePhase.installing)
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          )
        else
          ElevatedButton(
            onPressed: isBusy ? null : _startUpdate,
            child: Text(_phase == _UpdatePhase.error ? 'Retry' : 'Update Now'),
          ),
      ],
    );
  }
}
