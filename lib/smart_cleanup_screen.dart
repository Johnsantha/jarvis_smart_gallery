import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const String _storageRoot = '/storage/emulated/0';
const int _largeFileLimit = 50 * 1024 * 1024;

enum _CleanupType { cache, temporary, junk, large }

class _CleanupCandidate {
  final String path;
  final int size;
  final DateTime modified;
  final _CleanupType type;

  const _CleanupCandidate({
    required this.path,
    required this.size,
    required this.modified,
    required this.type,
  });

  String get name => path.split('/').last;

  factory _CleanupCandidate.fromMap(Map<String, Object?> value) {
    return _CleanupCandidate(
      path: value['path']! as String,
      size: value['size']! as int,
      modified: DateTime.fromMillisecondsSinceEpoch(value['modified']! as int),
      type: _CleanupType.values.byName(value['type']! as String),
    );
  }
}

List<Map<String, Object>> _scanSharedStorage(String rootPath) {
  final root = Directory(rootPath);
  if (!root.existsSync()) return <Map<String, Object>>[];

  final found = <Map<String, Object>>[];
  final pending = <Directory>[root];

  while (pending.isNotEmpty) {
    final directory = pending.removeLast();
    try {
      for (final entity in directory.listSync(followLinks: false)) {
        final name = entity.path.split('/').last;
        if (entity is Link) continue;

        if (entity is Directory) {
          // Android's app/system data directories are not scanned or modified.
          if (name.toLowerCase() == 'android') continue;
          pending.add(entity);
          continue;
        }

        if (entity is! File) continue;

        try {
          final stat = entity.statSync();
          final lowerName = name.toLowerCase();
          final relative = entity.path
              .substring(rootPath.length)
              .toLowerCase();
          final pathParts = relative.split('/');
          final extension = lowerName.contains('.')
              ? lowerName.split('.').last
              : '';

          final isCachePath = pathParts.any(
            (part) => part == 'cache' || part == 'caches',
          );
          final isTemporary = <String>{
            'tmp', 'temp', 'part', 'bak', 'old', 'download', 'cachetmp'
          }.contains(extension) || lowerName.endsWith('~');
          final isJunk = lowerName == 'thumbs.db' ||
              lowerName == '.ds_store' ||
              relative.contains('/.thumbnails/') ||
              stat.size == 0;

          _CleanupType? type;
          if (isCachePath) {
            type = _CleanupType.cache;
          } else if (isTemporary) {
            type = _CleanupType.temporary;
          } else if (isJunk) {
            type = _CleanupType.junk;
          } else if (stat.size >= _largeFileLimit) {
            type = _CleanupType.large;
          }

          if (type != null) {
            found.add(<String, Object>{
              'path': entity.path,
              'size': stat.size,
              'modified': stat.modified.millisecondsSinceEpoch,
              'type': type.name,
            });
          }
        } on FileSystemException {
          // Ignore files that are unavailable during the scan.
        }
      }
    } on FileSystemException {
      // Some shared folders may be restricted by Android or another provider.
    }
  }

  found.sort(
    (a, b) => (b['size']! as int).compareTo(a['size']! as int),
  );
  return found;
}

class SmartCleanupScreen extends StatefulWidget {
  final VoidCallback onOpenDuplicates;

  const SmartCleanupScreen({
    super.key,
    required this.onOpenDuplicates,
  });

  @override
  State<SmartCleanupScreen> createState() => _SmartCleanupScreenState();
}

class _SmartCleanupScreenState extends State<SmartCleanupScreen> {
  static const MethodChannel _storageChannel = MethodChannel('jarvis/storage');

  List<_CleanupCandidate> _candidates = <_CleanupCandidate>[];
  final Set<String> _selectedPaths = <String>{};
  _CleanupType? _activeFilter;
  bool _loading = true;
  bool _hasAccess = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _checkPermissionAndScan();
  }

  Future<void> _checkPermissionAndScan() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final allowed =
          await _storageChannel.invokeMethod<bool>('hasFileAccess') ?? false;
      if (!mounted) return;
      setState(() => _hasAccess = allowed);
      if (allowed) {
        await _scan();
      } else {
        setState(() => _loading = false);
      }
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message ?? 'Could not check storage permission.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not check storage permission: $error';
      });
    }
  }

  Future<void> _requestAccess() async {
    try {
      await _storageChannel.invokeMethod('requestFileAccess');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await _checkPermissionAndScan();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to open file access settings: $error')),
      );
    }
  }

  Future<void> _scan() async {
    setState(() {
      _loading = true;
      _error = null;
      _selectedPaths.clear();
    });

    try {
      final results = await Isolate.run(
        () => _scanSharedStorage(_storageRoot),
      );
      if (!mounted) return;
      setState(() {
        _candidates = results.map(_CleanupCandidate.fromMap).toList();
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Storage scan failed: $error';
      });
    }
  }

  List<_CleanupCandidate> get _visibleCandidates => _activeFilter == null
      ? _candidates
      : _candidates.where((file) => file.type == _activeFilter).toList();

  List<_CleanupCandidate> get _selectedCandidates => _candidates
      .where((file) => _selectedPaths.contains(file.path))
      .toList();

  int _totalBytes(Iterable<_CleanupCandidate> files) =>
      files.fold<int>(0, (sum, file) => sum + file.size);

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String _typeLabel(_CleanupType type) {
    switch (type) {
      case _CleanupType.cache:
        return 'Cache-like files';
      case _CleanupType.temporary:
        return 'Temporary files';
      case _CleanupType.junk:
        return 'Junk candidates';
      case _CleanupType.large:
        return 'Large files';
    }
  }

  IconData _typeIcon(_CleanupType type) {
    switch (type) {
      case _CleanupType.cache:
        return Icons.cached_rounded;
      case _CleanupType.temporary:
        return Icons.hourglass_bottom_rounded;
      case _CleanupType.junk:
        return Icons.delete_sweep_rounded;
      case _CleanupType.large:
        return Icons.folder_zip_rounded;
    }
  }

  Color _typeColor(_CleanupType type) {
    switch (type) {
      case _CleanupType.cache:
        return Colors.cyanAccent;
      case _CleanupType.temporary:
        return Colors.orangeAccent;
      case _CleanupType.junk:
        return Colors.purpleAccent;
      case _CleanupType.large:
        return Colors.amberAccent;
    }
  }

  void _toggleAllVisible() {
    final visiblePaths = _visibleCandidates.map((file) => file.path).toList();
    setState(() {
      final allSelected = visiblePaths.isNotEmpty &&
          visiblePaths.every(_selectedPaths.contains);
      if (allSelected) {
        _selectedPaths.removeAll(visiblePaths);
      } else {
        _selectedPaths.addAll(visiblePaths);
      }
    });
  }

  Future<void> _deleteSelected() async {
    final selected = _selectedCandidates;
    if (selected.isEmpty) return;

    final total = _totalBytes(selected);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm file deletion'),
        content: Text(
          'Permanently delete ${selected.length} selected file(s) '
          '(${_formatBytes(total)})?\n\n'
          'This cannot be undone. Check the file names and locations before '
          'continuing.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete selected'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    var deleted = 0;
    var failed = 0;
    for (final candidate in selected) {
      try {
        final path = candidate.path;
        final normalized = File(path).absolute.path;
        if (!normalized.startsWith('$_storageRoot/') ||
            normalized.startsWith('$_storageRoot/Android/') ||
            await FileSystemEntity.type(path, followLinks: false) !=
                FileSystemEntityType.file) {
          failed++;
          continue;
        }
        await File(path).delete();
        deleted++;
      } on FileSystemException {
        failed++;
      }
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Deleted $deleted file(s).'
          '${failed > 0 ? ' $failed file(s) could not be deleted.' : ''}',
        ),
      ),
    );
    await _scan();
  }

  Widget _categoryCard(_CleanupType type) {
    final files = _candidates.where((file) => file.type == type).toList();
    final selected = _activeFilter == type;
    final color = _typeColor(type);

    return SizedBox(
      width: 158,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() {
          _activeFilter = selected ? null : type;
        }),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: const Color(0xFF0B1730),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? color : Colors.white10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_typeIcon(type), color: color, size: 23),
              const SizedBox(height: 7),
              Text(
                '${files.length}',
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                _typeLabel(type),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
              Text(
                _formatBytes(_totalBytes(files)),
                style: const TextStyle(color: Colors.white38, fontSize: 10),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _permissionView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.folder_open_rounded,
              size: 58,
              color: Color(0xFF22D3EE),
            ),
            const SizedBox(height: 18),
            const Text(
              'Storage access required',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Allow JARVIS to scan accessible shared storage for cache-like, '
              'temporary, junk and large files. You will review each file '
              'before deleting it.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _requestAccess,
              icon: const Icon(Icons.security_rounded),
              label: const Text('Grant file access'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visibleCandidates;
    final selected = _selectedCandidates;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'SMART CLEANUP',
          style: TextStyle(
            color: Color(0xFF22D3EE),
            fontWeight: FontWeight.bold,
            letterSpacing: 1.4,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Scan again',
            onPressed: _loading || !_hasAccess ? null : _scan,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline_rounded, size: 42),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _checkPermissionAndScan,
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : !_hasAccess
                  ? _permissionView()
                  : Column(
                      children: [
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                            children: [
                              const Text(
                                'Review before cleaning',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Scans accessible shared storage only. Android '
                                'app-private folders and system data are excluded.',
                                style: TextStyle(
                                  color: Colors.white54,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 9,
                                runSpacing: 9,
                                children: [
                                  _categoryCard(_CleanupType.cache),
                                  _categoryCard(_CleanupType.temporary),
                                  _categoryCard(_CleanupType.junk),
                                  _categoryCard(_CleanupType.large),
                                  SizedBox(
                                    width: 158,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(14),
                                      onTap: widget.onOpenDuplicates,
                                      child: Container(
                                        padding: const EdgeInsets.all(13),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF0B1730),
                                          borderRadius: BorderRadius.circular(14),
                                          border: Border.all(color: Colors.white10),
                                        ),
                                        child: const Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Icon(Icons.copy_all_rounded,
                                                color: Colors.lightBlueAccent,
                                                size: 23),
                                            SizedBox(height: 7),
                                            Text('Open', style: TextStyle(
                                              fontSize: 21,
                                              fontWeight: FontWeight.bold,
                                            )),
                                            Text('Duplicate photos',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: Colors.white70,
                                                  fontSize: 11,
                                                )),
                                            Text('Exact + visual scan',
                                                style: TextStyle(
                                                  color: Colors.white38,
                                                  fontSize: 10,
                                                )),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 18),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _activeFilter == null
                                          ? '${visible.length} cleanup candidates'
                                          : '${_typeLabel(_activeFilter!)} · ${visible.length}',
                                      style: const TextStyle(color: Colors.white70),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: visible.isEmpty ? null : _toggleAllVisible,
                                    child: const Text('Select all'),
                                  ),
                                  if (_activeFilter != null)
                                    IconButton(
                                      tooltip: 'Clear filter',
                                      onPressed: () => setState(() => _activeFilter = null),
                                      icon: const Icon(Icons.filter_alt_off_rounded),
                                    ),
                                ],
                              ),
                              if (visible.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.only(top: 38),
                                  child: Center(
                                    child: Text(
                                      'No cleanup candidates found.',
                                      style: TextStyle(color: Colors.white54),
                                    ),
                                  ),
                                )
                              else
                                ...visible.map((file) {
                                  final checked = _selectedPaths.contains(file.path);
                                  return CheckboxListTile(
                                    value: checked,
                                    onChanged: (value) => setState(() {
                                      if (value == true) {
                                        _selectedPaths.add(file.path);
                                      } else {
                                        _selectedPaths.remove(file.path);
                                      }
                                    }),
                                    controlAffinity: ListTileControlAffinity.leading,
                                    activeColor: const Color(0xFF0891B2),
                                    secondary: Icon(
                                      _typeIcon(file.type),
                                      color: _typeColor(file.type),
                                    ),
                                    title: Text(
                                      file.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      '${_typeLabel(file.type)} · ${_formatBytes(file.size)}\n${file.path}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white54,
                                        fontSize: 11,
                                      ),
                                    ),
                                  );
                                }),
                            ],
                          ),
                        ),
                        SafeArea(
                          top: false,
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                            decoration: const BoxDecoration(
                              color: Color(0xFF08122A),
                              border: Border(top: BorderSide(color: Colors.white12)),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${selected.length} selected · ${_formatBytes(_totalBytes(selected))}',
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                FilledButton.icon(
                                  onPressed: selected.isEmpty ? null : _deleteSelected,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.red.shade700,
                                  ),
                                  icon: const Icon(Icons.delete_outline_rounded),
                                  label: const Text('Delete selected'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
    );
  }
}
