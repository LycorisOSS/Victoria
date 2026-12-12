//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_strings.dart';
import '../services/daemon_client.dart';

class DocumentViewerSheet extends StatefulWidget {
  final DaemonService daemonService;

  const DocumentViewerSheet({super.key, required this.daemonService});

  @override
  State<DocumentViewerSheet> createState() => _DocumentViewerSheetState();
}

class _DocumentViewerSheetState extends State<DocumentViewerSheet> {
  StreamSubscription<List<DocumentSummary>>? _docsSub;
  StreamSubscription<DocumentContent>? _contentSub;
  List<DocumentSummary> _documents = [];
  DocumentContent? _activeDoc;
  int _pageIndex = 0;
  bool _loadingContent = false;

  String _s(String key, String fallback, [Map<String, String>? args]) {
    var text = AppStrings.get(
      widget.daemonService.language,
      key,
      fallback: fallback,
    );
    if (args != null) {
      for (final entry in args.entries) {
        text = text.replaceAll('{${entry.key}}', entry.value);
      }
    }
    return text;
  }

  @override
  void initState() {
    super.initState();
    _documents = List.from(widget.daemonService.documents);
    _docsSub = widget.daemonService.documentsEvents.listen((docs) {
      if (!mounted) return;
      setState(() => _documents = docs);
    });
    _contentSub = widget.daemonService.documentContentEvents.listen((doc) {
      if (!mounted) return;
      _loadTimeout?.cancel();
      setState(() {
        _activeDoc = doc;
        _pageIndex = 0;
        _loadingContent = false;
        _loadError = null;
      });
    });
    widget.daemonService.requestDocuments();
  }

  Timer? _loadTimeout;
  String? _loadError;

  @override
  void dispose() {
    _loadTimeout?.cancel();
    _docsSub?.cancel();
    _contentSub?.cancel();
    super.dispose();
  }

  void _openDocument(DocumentSummary doc) {
    _loadTimeout?.cancel();
    setState(() {
      _loadingContent = true;
      _loadError = null;
      _activeDoc = null;
      _pageIndex = 0;
    });
    _loadTimeout = Timer(const Duration(seconds: 10), () {
      if (!mounted || !_loadingContent) return;
      setState(() {
        _loadingContent = false;
        _loadError = _s('documents_load_failed', 'Could not load document.');
      });
    });
    widget.daemonService.requestDocumentContent(doc.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (_activeDoc != null || _loadingContent || _loadError != null)
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded, size: 20),
                    color: scheme.onSurface,
                    onPressed: () {
                      _loadTimeout?.cancel();
                      setState(() {
                        _activeDoc = null;
                        _loadingContent = false;
                        _loadError = null;
                      });
                    },
                  )
                else
                  Icon(
                    Icons.description_outlined,
                    size: 20,
                    color: scheme.primary,
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _activeDoc?.title ?? _s('documents_title', 'Documents'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (_activeDoc == null)
                  TextButton.icon(
                    onPressed: widget.daemonService.importDocuments,
                    icon: const Icon(Icons.usb_rounded, size: 16),
                    label: Text(_s('import_usb', 'Import from USB')),
                  ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 20),
                  color: scheme.onSurfaceVariant,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: (MediaQuery.sizeOf(context).height * 0.6).clamp(
                  140.0,
                  300.0,
                ),
              ),
              child: _buildBody(theme, scheme),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme, ColorScheme scheme) {
    if (_loadingContent) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_loadError != null) {
      return Center(
        child: Text(
          _loadError!,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final active = _activeDoc;
    if (active != null) {
      if (active.pages.isEmpty) {
        return Center(
          child: Text(
            _s('documents_empty_content', 'No readable text in this document.'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        );
      }
      final safeIdx = _pageIndex.clamp(0, active.pages.length - 1);
      final page = active.pages[safeIdx];
      return Column(
        children: [
          Expanded(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  page.text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: Colors.white.withValues(alpha: 0.92),
                    height: 1.45,
                  ),
                ),
              ),
            ),
          ),
          if (active.pages.length > 1) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  onPressed: safeIdx > 0
                      ? () => setState(() => _pageIndex = safeIdx - 1)
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Text(
                  _s('documents_page_of', 'Page {current} of {total}', {
                    'current': '${safeIdx + 1}',
                    'total': '${active.pages.length}',
                  }),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                IconButton(
                  onPressed: safeIdx < active.pages.length - 1
                      ? () => setState(() => _pageIndex = safeIdx + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ],
        ],
      );
    }

    if (_documents.isEmpty) {
      return Center(
        child: Text(
          _s(
            'documents_none',
            'No documents imported yet. Plug in a USB drive to import PDF, DOCX, or text files.',
          ),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return ListView.separated(
      itemCount: _documents.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final doc = _documents[index];
        return Material(
          color: const Color(0xFF17181C),
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _openDocument(doc),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(Icons.article_outlined, size: 20, color: scheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          doc.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (doc.pageCount > 0)
                          Text(
                            _s('documents_pages', '{count} pages', {
                              'count': '${doc.pageCount}',
                            }),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
