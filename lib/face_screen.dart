import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:photo_manager_image_provider/photo_manager_image_provider.dart';
import 'package:photo_view/photo_view.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

const double matchThreshold = 0.65; // raise if different people get merged

img.Image? _decode(Uint8List bytes) {
  final image = img.decodeImage(bytes);
  return image == null ? null : img.bakeOrientation(image);
}

Future<img.Image?> _decodeInBackground(Uint8List bytes) =>
    Isolate.run(() => _decode(bytes));

double _dot(List<double> a, List<double> b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

List<double> _unit(List<double> v) {
  final length = math.sqrt(_dot(v, v));
  return length == 0 ? v : [for (final x in v) x / length];
}

class FaceScreen extends StatefulWidget {
  final List<AssetEntity> photos;
  const FaceScreen({super.key, required this.photos});

  @override
  State<FaceScreen> createState() => _FaceScreenState();
}

class _FaceScreenState extends State<FaceScreen> {
  final Set<String> scanned = {};
  final List<Map<String, dynamic>> faces = []; // asset, person, vec
  final Map<String, String> names = {};
  final Set<String> selected = {};
  String query = '';
  String status = '';
  bool groupOnly = false;
  bool busy = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<File> get store async =>
      File('${(await getApplicationSupportDirectory()).path}/faces.json');

  Future<void> load() async {
    try {
      final file = await store;
      if (await file.exists()) {
        final data = jsonDecode(await file.readAsString());
        scanned.addAll(List<String>.from(data['scanned']));
        names.addAll(Map<String, String>.from(data['names']));
        for (final f in data['faces']) {
          faces.add({
            'asset': f['asset'],
            'person': f['person'],
            'vec': [for (final x in f['vec']) (x as num).toDouble()],
          });
        }
      }
    } catch (e) {
      status = 'Could not load face data: $e';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> save() async => (await store).writeAsString(
      jsonEncode({'scanned': scanned.toList(), 'names': names, 'faces': faces}));

  String match(List<double> vec) {
    final sums = <String, List<double>>{};
    for (final f in faces) {
      final v = f['vec'] as List<double>;
      final sum = sums.putIfAbsent(f['person'], () => List.filled(v.length, 0.0));
      for (var i = 0; i < v.length; i++) {
        sum[i] += v[i];
      }
    }
    var best = matchThreshold;
    String? person;
    sums.forEach((id, sum) {
      final score = _dot(vec, _unit(sum));
      if (score > best) {
        best = score;
        person = id;
      }
    });
    return person ?? DateTime.now().microsecondsSinceEpoch.toString();
  }

  Future<void> scan() async {
    setState(() {
      busy = true;
      status = 'Starting...';
    });
    final detector = FaceDetector(
        options: FaceDetectorOptions(performanceMode: FaceDetectorMode.accurate));
    Interpreter? model;
    var failed = 0;
    try {
      model = await Interpreter.fromAsset('assets/mobilefacenet.tflite');
      final size = model.getOutputTensor(0).shape.last;
      final temp = File('${(await getTemporaryDirectory()).path}/face.jpg');
      final todo = widget.photos.where((p) => !scanned.contains(p.id)).toList();

      for (var n = 0; n < todo.length && mounted; n++) {
        setState(() => status = 'Scanning ${n + 1} of ${todo.length}');
        try {
          final bytes = await todo[n].thumbnailDataWithSize(
              const ThumbnailSize(1280, 1280),
              quality: 95);
          final image = bytes == null ? null : await _decodeInBackground(bytes);
          if (image == null) {
            failed++;
            continue;
          }
          await temp.writeAsBytes(img.encodeJpg(image, quality: 95));
          final found = await detector.processImage(InputImage.fromFilePath(temp.path));
          final results = <Map<String, dynamic>>[];
          for (final face in found) {
            final box = face.boundingBox;
            if (box.width < 60) continue; // too small to recognise
            final side = math.max(box.width, box.height) * 1.2;
            final crop = img.copyResize(
              img.copyCrop(image,
                  x: (box.center.dx - side / 2).round(),
                  y: (box.center.dy - side / 2).round(),
                  width: side.round(),
                  height: side.round()),
              width: 112,
              height: 112,
            );
            final input = [
              List.generate(112, (y) => List.generate(112, (x) {
                    final p = crop.getPixel(x, y);
                    return [(p.r - 127.5) / 128, (p.g - 127.5) / 128, (p.b - 127.5) / 128];
                  }))
            ];
            final output = [List<double>.filled(size, 0)];
            model.run(input, output);
            final vec = _unit(output[0]);
            results.add({'asset': todo[n].id, 'person': match(vec), 'vec': vec});
          }
          faces.addAll(results);
          scanned.add(todo[n].id);
          if (n % 20 == 19) await save();
        } catch (e) {
          failed++;
          debugPrint('Face scan failed: $e');
        }
      }
      await save();
      status = failed == 0 ? 'Scan complete' : 'Done, $failed photos failed';
    } catch (e) {
      status = 'Scan failed: $e';
    } finally {
      model?.close();
      await detector.close();
      if (mounted) setState(() => busy = false);
    }
  }

  // Giving two groups the same name merges them.
  Future<void> rename(String id) async {
    var text = names[id] ?? '';
    final name = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Name this person'),
        content: TextFormField(
            initialValue: text, autofocus: true, onChanged: (v) => text = v),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, text.trim()),
              child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    setState(() {
      final same = names.keys
          .where((k) => k != id && names[k]!.toLowerCase() == name.toLowerCase())
          .toList();
      names[id] = name;
      for (final old in same) {
        for (final f in faces) {
          if (f['person'] == old) f['person'] = id;
        }
        names.remove(old);
        selected.remove(old);
      }
    });
    await save();
  }

  Future<void> clearData() async {
    final file = await store;
    if (await file.exists()) await file.delete();
    setState(() {
      scanned.clear();
      faces.clear();
      names.clear();
      selected.clear();
      status = 'Face data deleted';
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = {for (final p in widget.photos) p.id: p};
    final byPhoto = <String, List<String>>{};
    final people = <String, Set<String>>{};
    final cover = <String, String>{};
    for (final f in faces) {
      final String asset = f['asset'];
      final String person = f['person'];
      if (!current.containsKey(asset)) continue;
      byPhoto.putIfAbsent(asset, () => []).add(person);
      people.putIfAbsent(person, () => {}).add(asset);
      cover.putIfAbsent(person, () => asset);
    }
    final ids = people.keys
        .where((id) => (names[id] ?? 'Unnamed').toLowerCase().contains(query.toLowerCase()))
        .toList()
      ..sort((a, b) => people[b]!.length.compareTo(people[a]!.length));
    final shown = byPhoto.keys
        .where((a) =>
            selected.every(byPhoto[a]!.contains) &&
            (!groupOnly || byPhoto[a]!.length > 1) &&
            (query.isEmpty || byPhoto[a]!.any(ids.contains)))
        .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            decoration: const InputDecoration(
                hintText: 'Search by name', prefixIcon: Icon(Icons.search)),
            onChanged: (v) => setState(() => query = v.trim()),
          ),
        ),
        Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          FilledButton(onPressed: busy ? null : scan, child: const Text('Scan faces')),
          FilterChip(
              label: const Text('Multiple people'),
              selected: groupOnly,
              onSelected: (v) => setState(() => groupOnly = v)),
          IconButton(
              tooltip: 'Delete face data',
              onPressed: busy ? null : clearData,
              icon: const Icon(Icons.delete_outline)),
        ]),
        Text(status),
        SizedBox(
          height: 56,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final id in ids)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: GestureDetector(
                  onLongPress: busy ? null : () => rename(id),
                  child: FilterChip(
                    avatar: CircleAvatar(
                        backgroundImage: AssetEntityImageProvider(current[cover[id]]!,
                            isOriginal: false)),
                    label: Text('${names[id] ?? 'Unnamed'} (${people[id]!.length})'),
                    selected: selected.contains(id),
                    onSelected: (v) =>
                        setState(() => v ? selected.add(id) : selected.remove(id)),
                  ),
                ),
              ),
          ]),
        ),
        const Text('Tap to filter. Long-press to name.'),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(8),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3, crossAxisSpacing: 6, mainAxisSpacing: 6),
            itemCount: shown.length,
            itemBuilder: (context, i) => GestureDetector(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    appBar: AppBar(),
                    body: PhotoView(
                        imageProvider: AssetEntityImageProvider(current[shown[i]]!)),
                  ),
                ),
              ),
              child: AssetEntityImage(current[shown[i]]!,
                  isOriginal: false, fit: BoxFit.cover),
            ),
          ),
        ),
      ],
    );
  }
}
