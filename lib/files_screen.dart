import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';

const audioTypes = {'mp3', 'm4a', 'wav', 'aac', 'ogg', 'opus', 'flac', 'amr'};
const documentTypes = {
  'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'csv', 'odt', 'rtf', 'epub'
};

typedef FoundFile = ({String path, int size, DateTime modified});

List<FoundFile> _findFiles(Set<String> types) {
  const root = '/storage/emulated/0';
  final found = <FoundFile>[];
  final folders = [Directory(root)];
  while (folders.isNotEmpty) {
    try {
      for (final item in folders.removeLast().listSync(followLinks: false)) {
        final name = item.path.split('/').last;
        if (name.startsWith('.')) continue;
        if (item is Directory) {
          if (item.path != '$root/Android') folders.add(item);
        } else if (types.contains(name.split('.').last.toLowerCase())) {
          final info = item.statSync();
          found.add((path: item.path, size: info.size, modified: info.modified));
        }
      }
    } on FileSystemException {
      // Skip folders Android does not let us read.
    }
  }
  found.sort((a, b) => b.modified.compareTo(a.modified));
  return found;
}

Future<List<FoundFile>> _findInBackground(Set<String> types) =>
    Isolate.run(() => _findFiles(types));

class FilesScreen extends StatefulWidget {
  final Set<String> types;
  final IconData icon;
  const FilesScreen({super.key, required this.types, required this.icon});

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> with WidgetsBindingObserver {
  static const channel = MethodChannel('jarvis/storage');

  List<FoundFile> files = [];
  String query = '';
  bool loading = true;
  bool allowed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Reload after the user returns from the permission page.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !allowed) load();
  }

  Future<void> load() async {
    final ok = await channel.invokeMethod<bool>('hasFileAccess') ?? false;
    final result = ok ? await _findInBackground(widget.types) : <FoundFile>[];
    if (!mounted) return;
    setState(() {
      allowed = ok;
      files = result;
      loading = false;
    });
  }

  String size(int bytes) => bytes < 1000000
      ? '${(bytes / 1000).toStringAsFixed(0)} KB'
      : '${(bytes / 1000000).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (!allowed) {
      return Center(
        child: FilledButton(
          onPressed: () => channel.invokeMethod('requestFileAccess'),
          child: const Text('Allow file access'),
        ),
      );
    }

    final shown = files
        .where((f) => f.path.split('/').last.toLowerCase().contains(query))
        .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: const InputDecoration(
                hintText: 'Search files', prefixIcon: Icon(Icons.search)),
            onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
          ),
        ),
        Text('${shown.length} files'),
        Expanded(
          child: RefreshIndicator(
            onRefresh: load,
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final file = shown[i];
                final date = file.modified.toString().split(' ').first;
                return ListTile(
                  leading: Icon(widget.icon),
                  title: Text(file.path.split('/').last,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${size(file.size)} · $date'),
                  onTap: () async {
                    final result = await OpenFilex.open(file.path);
                    if (result.type != ResultType.done && context.mounted) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text(result.message)));
                    }
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
