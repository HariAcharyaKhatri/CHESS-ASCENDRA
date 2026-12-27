import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import '../../shared/widgets/form_field_caption.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_state.dart';

class LegalDocumentItem {
  final String id;
  final String docType;
  final String version;
  final String title;
  final String publicationStatus;
  final String? effectiveDate;
  final String summary;
  final String contentMarkdown;

  const LegalDocumentItem({
    required this.id,
    required this.docType,
    required this.version,
    required this.title,
    required this.publicationStatus,
    this.effectiveDate,
    required this.summary,
    required this.contentMarkdown,
  });

  factory LegalDocumentItem.fromJson(Map<String, dynamic> j) => LegalDocumentItem(
        id: j['id']?.toString() ?? '',
        docType: j['docType']?.toString() ?? '',
        version: j['version']?.toString() ?? '1.0',
        title: j['title']?.toString() ?? 'Policy Document',
        publicationStatus: j['publicationStatus']?.toString() ?? 'draft',
        effectiveDate: j['effectiveDate']?.toString(),
        summary: j['summary']?.toString() ?? '',
        contentMarkdown: j['contentMarkdown']?.toString() ?? '',
      );
}

class LegalDocumentsScreen extends ConsumerStatefulWidget {
  final String? initialDocType;
  const LegalDocumentsScreen({super.key, this.initialDocType});

  @override
  ConsumerState<LegalDocumentsScreen> createState() => _LegalDocumentsScreenState();
}

class _LegalDocumentsScreenState extends ConsumerState<LegalDocumentsScreen> {
  List<LegalDocumentItem> _docs = const [];
  List<String> _pendingFields = const [];
  String? _selectedType;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _selectedType = widget.initialDocType;
    _load();
  }

  Future<void> _load() async {
    try {
      // Load shared local copy first so Legal & Privacy always opens offline immediately.
      final raw = await rootBundle.loadString('assets/config/legal_documents.v1.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final items = ((decoded['documents'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(LegalDocumentItem.fromJson)
          .toList();
      final pending = ((decoded['pendingOwnerConfirmations'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList();
      if (!mounted) return;
      setState(() {
        _docs = items;
        _pendingFields = pending;
        _selectedType ??= items.isNotEmpty ? items.first.docType : null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }

    // Best-effort refresh from backend for latest approved versions.
    try {
      final base = ref.read(bootstrapProvider).backendUrl.replaceAll(RegExp(r'/+$'), '');
      final res = await http.get(Uri.parse('$base/api/v1/legal/documents')).timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final items = ((decoded['documents'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(LegalDocumentItem.fromJson)
            .toList();
        if (mounted && items.isNotEmpty) {
          setState(() {
            _docs = items;
            _selectedType ??= items.first.docType;
          });
        }
      }
    } catch (_) {
      // Offline copy remains authoritative fallback.
    }
  }

  Future<void> _showDeleteAccountDialog(BuildContext context) async {
    final app = ref.read(appStateProvider);
    if (app.isGuest || !app.sessionActive) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to an online account to delete server data.')),
      );
      return;
    }
    final pwCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? errMsg;
    bool busy = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Delete Account'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'This permanently erases your email, password hash, country, social links, and personal identifiers. Completed PGNs remain anonymized. Type DELETE to confirm.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 10),
              FormFieldCaption(label: 'Current Password', child: TextField(controller: pwCtrl, obscureText: true, decoration: const InputDecoration())),
              const SizedBox(height: 8),
              FormFieldCaption(label: 'Type DELETE to confirm', child: TextField(controller: confirmCtrl, decoration: const InputDecoration())),
              if (errMsg != null) ...[
                const SizedBox(height: 8),
                Text(errMsg!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12)),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: busy ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AscendraColors.danger),
              onPressed: busy
                  ? null
                  : () async {
                      if (confirmCtrl.text.trim() != 'DELETE') {
                        setDlg(() => errMsg = 'Please type DELETE exactly.');
                        return;
                      }
                      setDlg(() {
                        busy = true;
                        errMsg = null;
                      });
                      try {
                        final err = await ref.read(appStateProvider.notifier).deleteAccount(
                              password: pwCtrl.text,
                              confirmText: 'DELETE',
                            );
                        if (err == null) {
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Account deleted and personal data anonymized.')),
                            );
                          }
                        } else {
                          setDlg(() {
                            busy = false;
                            errMsg = err;
                          });
                        }
                      } catch (e) {
                        setDlg(() {
                          busy = false;
                          errMsg = 'Network error: $e';
                        });
                      }
                    },
              child: Text(busy ? 'Deleting…' : 'Delete Forever'),
            ),
          ],
        ),
      ),
    );
    pwCtrl.dispose();
    confirmCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = _docs.isEmpty
        ? null
        : _docs.firstWhere((d) => d.docType == _selectedType, orElse: () => _docs.first);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Legal & Privacy'),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.delete_outline, size: 18, color: AscendraColors.danger),
            label: const Text('Delete', style: TextStyle(color: AscendraColors.danger)),
            onPressed: () => _showDeleteAccountDialog(context),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_docs.isNotEmpty)
                  SizedBox(
                    height: 46,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      itemCount: _docs.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, i) {
                        final d = _docs[i];
                        return ChoiceChip(
                          label: Text(
                            d.title
                                .replaceAll(' & User Agreement', '')
                                .replaceAll(' (Verified Data Flows)', ''),
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected: active?.docType == d.docType,
                          onSelected: (_) => setState(() => _selectedType = d.docType),
                        );
                      },
                    ),
                  ),
                Expanded(
                  child: active == null
                      ? const Center(child: Text('No legal documents available.'))
                      : ListView(
                          padding: const EdgeInsets.all(14),
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                Chip(label: Text('v${active.version}')),
                                Chip(
                                  backgroundColor: active.publicationStatus == 'draft'
                                      ? AscendraColors.warning.withValues(alpha: 0.2)
                                      : AscendraColors.sage.withValues(alpha: 0.2),
                                  label: Text(active.publicationStatus.toUpperCase()),
                                ),
                                if (active.effectiveDate != null) Chip(label: Text('Effective ${active.effectiveDate}')),
                              ],
                            ),
                            if (active.publicationStatus == 'draft') ...[
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AscendraColors.warning.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: AscendraColors.warning.withValues(alpha: 0.4)),
                                ),
                                child: Text(
                                  'DRAFT — Pending owner confirmation: ${_pendingFields.join(", ")}. Existing accounts are never blocked.',
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            SelectableText(
                              active.contentMarkdown
                                  .replaceAll('# ', '')
                                  .replaceAll('## ', '')
                                  .replaceAll('### ', '')
                                  .replaceAll('**', ''),
                              style: const TextStyle(fontSize: 13.5, height: 1.5),
                            ),
                          ],
                        ),
                ),
              ],
            ),
    );
  }
}
