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

const double matchThreshold = 0.65;

img.Image? _decode(Uint8List bytes) {
  final image = img.decodeImage(bytes);
  return image == null ? null : img.bakeOrientation(image);
}

Future<img.Image?> _decodeInBackground(Uint8List bytes) =>
    Isolate.run(() => _decode(bytes));

double _dot(List<double> a, List<double> b) {
  if (a.length != b.length) return 0;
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

class _PersonProfile {
  final String id;
  final List<AssetEntity> photos;
  final AssetEntity cover;
  final int faceCount;

  const _PersonProfile({
    required this.id,
    required this.photos,
    required this.cover,
    required this.faceCount,
  });
}

class FaceScreen extends StatefulWidget {
  final List<AssetEntity> photos;

  const FaceScreen({super.key, required this.photos});

  @override
  State<FaceScreen> createState() => _FaceScreenState();
}

class _FaceScreenState extends State<FaceScreen> {
  final Set<String> scanned = {};
  final List<Map<String, dynamic>> faces = [];
  final Map<String, String> names = {};

  String query = '';
  String status = '';
  bool groupOnly = false;
  bool busy = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<File> get store async {
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/faces.json');
  }

  Future<void> load() async {
    try {
      final file = await store;
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) {
          final savedScanned = decoded['scanned'];
          final savedNames = decoded['names'];
          final savedFaces = decoded['faces'];

          if (savedScanned is List) {
            scanned.addAll(savedScanned.whereType<String>());
          }
          if (savedNames is Map) {
            for (final entry in savedNames.entries) {
              if (entry.key is String && entry.value is String) {
                names[entry.key as String] = entry.value as String;
              }
            }
          }
          if (savedFaces is List) {
            for (final item in savedFaces) {
              if (item is! Map) continue;
              final asset = item['asset'];
              final person = item['person'];
              final vector = item['vec'];
              if (asset is! String ||
                  person is! String ||
                  vector is! List ||
                  vector.isEmpty) {
                continue;
              }
              faces.add({
                'asset': asset,
                'person': person,
                'vec': [
                  for (final value in vector)
                    if (value is num) value.toDouble(),
                ],
                'faceArea': (item['faceArea'] as num?)?.toDouble() ?? 0.0,
              });
            }
          }
        }
      }
    } catch (error) {
      status = 'Could not load saved face data: $error';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> save() async {
    final file = await store;
    await file.writeAsString(
      jsonEncode({
        'scanned': scanned.toList(),
        'names': names,
        'faces': faces,
      }),
      flush: true,
    );
  }

  String match(List<double> vector) {
    final sums = <String, List<double>>{};
    for (final face in faces) {
      final existing = face['vec'] as List<double>;
      final sum = sums.putIfAbsent(
        face['person'] as String,
        () => List<double>.filled(existing.length, 0),
      );
      if (sum.length != existing.length) continue;
      for (var i = 0; i < existing.length; i++) {
        sum[i] += existing[i];
      }
    }

    var bestScore = matchThreshold;
    String? bestPerson;
    sums.forEach((id, sum) {
      final score = _dot(vector, _unit(sum));
      if (score > bestScore) {
        bestScore = score;
        bestPerson = id;
      }
    });

    return bestPerson ??
        DateTime.now().microsecondsSinceEpoch.toString();
  }

  img.Image? _safeFaceCrop(img.Image image, Rect box) {
    final smallestSide = math.min(image.width, image.height);
    if (smallestSide < 2) return null;

    final requestedSide = math.max(box.width, box.height) * 1.2;
    final side = math.max(
      2,
      math.min(requestedSide.round(), smallestSide),
    ).toInt();

    var left = (box.center.dx - side / 2).round();
    var top = (box.center.dy - side / 2).round();

    left = left.clamp(0, image.width - side).toInt();
    top = top.clamp(0, image.height - side).toInt();

    return img.copyCrop(
      image,
      x: left,
      y: top,
      width: side,
      height: side,
    );
  }

  Future<void> scan() async {
    if (busy) return;

    setState(() {
      busy = true;
      status = 'Preparing face recognition...';
    });

    final detector = FaceDetector(
      options: FaceDetectorOptions(
        performanceMode: FaceDetectorMode.accurate,
      ),
    );

    Interpreter? model;
    var failed = 0;
    var scannedCount = 0;

    try {
      model = await Interpreter.fromAsset('assets/mobilefacenet.tflite');
      final outputSize = model.getOutputTensor(0).shape.last;
      final temporaryDirectory = await getTemporaryDirectory();
      final tempImage = File('${temporaryDirectory.path}/jarvis_face_scan.jpg');

      final todo = widget.photos
          .where((photo) => !scanned.contains(photo.id))
          .toList();

      if (todo.isEmpty) {
        status = 'All available photos have already been scanned.';
      }

      for (var index = 0; index < todo.length && mounted; index++) {
        final asset = todo[index];

        if (mounted) {
          setState(() {
            status = 'Scanning ${index + 1} of ${todo.length} photos...';
          });
        }

        try {
          final bytes = await asset.thumbnailDataWithSize(
            const ThumbnailSize(1280, 1280),
            quality: 95,
          );

          final image = bytes == null
              ? null
              : await _decodeInBackground(bytes);

          if (image == null) {
            failed++;
            continue;
          }

          await tempImage.writeAsBytes(
            img.encodeJpg(image, quality: 95),
            flush: true,
          );

          final detectedFaces = await detector.processImage(
            InputImage.fromFilePath(tempImage.path),
          );

          final newResults = <Map<String, dynamic>>[];

          for (final detectedFace in detectedFaces) {
            final box = detectedFace.boundingBox;
            if (box.width < 60 || box.height < 60) continue;

            final croppedFace = _safeFaceCrop(image, box);
            if (croppedFace == null) continue;

            final resized = img.copyResize(
              croppedFace,
              width: 112,
              height: 112,
            );

            final input = [
              List.generate(
                112,
                (y) => List.generate(112, (x) {
                  final pixel = resized.getPixel(x, y);
                  return [
                    (pixel.r - 127.5) / 128,
                    (pixel.g - 127.5) / 128,
                    (pixel.b - 127.5) / 128,
                  ];
                }),
              ),
            ];

            final output = [List<double>.filled(outputSize, 0)];
            model.run(input, output);

            final embedding = _unit(output[0]);
            final personId = match(embedding);

            newResults.add({
              'asset': asset.id,
              'person': personId,
              'vec': embedding,
              'faceArea': box.width * box.height,
            });
          }

          faces.addAll(newResults);
          scanned.add(asset.id);
          scannedCount++;

          if (scannedCount % 10 == 0) {
            await save();
          }
        } catch (error) {
          failed++;
          debugPrint('JARVIS face scan failed for ${asset.id}: $error');
        }
      }

      await save();

      if (todo.isNotEmpty) {
        status = failed == 0
            ? 'Scan complete. Checked $scannedCount photos.'
            : 'Scan finished. $scannedCount photos checked; $failed failed.';
      }
    } catch (error) {
      status = 'Face scan failed: $error';
    } finally {
      model?.close();
      await detector.close();
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> renamePerson(String personId) async {
    var enteredName = names[personId] ?? '';

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Rename person'),
        content: TextField(
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          controller: TextEditingController(text: enteredName),
          onChanged: (value) => enteredName = value,
          decoration: const InputDecoration(
            hintText: 'Enter a name',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) =>
              Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, enteredName.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (result == null || result.trim().isEmpty || !mounted) return;

    final normalized = result.trim();
    setState(() {
      final duplicateIds = names.entries
          .where(
            (entry) =>
                entry.key != personId &&
                entry.value.trim().toLowerCase() ==
                    normalized.toLowerCase(),
          )
          .map((entry) => entry.key)
          .toList();

      names[personId] = normalized;

      // If an existing profile is given the same name, merge it into this one.
      for (final duplicateId in duplicateIds) {
        for (final face in faces) {
          if (face['person'] == duplicateId) {
            face['person'] = personId;
          }
        }
        names.remove(duplicateId);
      }
    });

    await save();
  }

  Future<void> clearData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete face data?'),
        content: const Text(
          'This removes saved face groups and names from JARVIS. '
          'Your original photos will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete data'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final file = await store;
    if (await file.exists()) await file.delete();

    if (!mounted) return;
    setState(() {
      scanned.clear();
      faces.clear();
      names.clear();
      status = 'Saved face data deleted. Scan again to rebuild profiles.';
    });
  }

  List<_PersonProfile> buildProfiles() {
    final currentAssets = {
      for (final photo in widget.photos) photo.id: photo,
    };

    final grouped = <String, Set<String>>{};
    final faceCounts = <String, int>{};
    final coverAssetIds = <String, String>{};
    final coverAreas = <String, double>{};

    for (final face in faces) {
      final assetId = face['asset'] as String;
      final personId = face['person'] as String;

      if (!currentAssets.containsKey(assetId)) continue;

      grouped.putIfAbsent(personId, () => <String>{}).add(assetId);
      faceCounts.update(personId, (count) => count + 1, ifAbsent: () => 1);

      final area = (face['faceArea'] as num?)?.toDouble() ?? 0;
      if (area > (coverAreas[personId] ?? -1)) {
        coverAreas[personId] = area;
        coverAssetIds[personId] = assetId;
      }
    }

    final profiles = <_PersonProfile>[];
    for (final entry in grouped.entries) {
      final assets = entry.value
          .map((id) => currentAssets[id])
          .whereType<AssetEntity>()
          .toList();

      if (assets.isEmpty) continue;

      final coverId = coverAssetIds[entry.key];
      final cover = coverId == null
          ? assets.first
          : currentAssets[coverId] ?? assets.first;

      profiles.add(
        _PersonProfile(
          id: entry.key,
          photos: assets,
          cover: cover,
          faceCount: faceCounts[entry.key] ?? assets.length,
        ),
      );
    }

    profiles.sort((a, b) => b.photos.length.compareTo(a.photos.length));
    return profiles;
  }

  void openPerson(_PersonProfile profile) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => _PersonPhotosPage(
          personId: profile.id,
          name: names[profile.id] ?? 'Unnamed person',
          photos: profile.photos,
          onRename: () => renamePerson(profile.id),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profiles = buildProfiles();
    final filteredProfiles = profiles.where((profile) {
      final name = (names[profile.id] ?? 'Unnamed person').toLowerCase();
      return name.contains(query.toLowerCase());
    }).toList();

    final currentAssets = {for (final photo in widget.photos) photo.id: photo};
    final peopleByPhoto = <String, Set<String>>{};

    for (final face in faces) {
      final assetId = face['asset'] as String;
      if (!currentAssets.containsKey(assetId)) continue;
      peopleByPhoto.putIfAbsent(assetId, () => <String>{})
          .add(face['person'] as String);
    }

    final visiblePhotos = widget.photos.where((photo) {
      final people = peopleByPhoto[photo.id] ?? <String>{};
      if (people.isEmpty) return false;
      if (groupOnly && people.length < 2) return false;
      if (query.isEmpty) return true;
      return people.any((id) =>
          (names[id] ?? 'Unnamed person').toLowerCase().contains(
                query.toLowerCase(),
              ));
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: TextField(
            onChanged: (value) => setState(() => query = value.trim()),
            decoration: InputDecoration(
              hintText: 'Search people',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () => setState(() => query = ''),
                      icon: const Icon(Icons.close),
                    ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: busy ? null : scan,
                  icon: const Icon(Icons.face_retouching_natural),
                  label: Text(busy ? 'Scanning...' : 'Scan faces'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Delete saved face data',
                onPressed: busy ? null : clearData,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ),
        if (status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                status,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        if (busy) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'People',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              Text('${filteredProfiles.length} profiles'),
            ],
          ),
        ),
        if (profiles.isEmpty && !busy)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Icon(Icons.face, size: 54),
                const SizedBox(height: 8),
                const Text('No people found yet'),
                const SizedBox(height: 4),
                const Text(
                  'Tap Scan faces to create people profiles from your photos.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          )
        else
          SizedBox(
            height: 174,
            child: filteredProfiles.isEmpty
                ? const Center(child: Text('No matching profiles'))
                : ListView.builder(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    itemCount: filteredProfiles.length,
                    itemBuilder: (context, index) {
                      final profile = filteredProfiles[index];
                      final displayName =
                          names[profile.id] ?? 'Unnamed person';

                      return SizedBox(
                        width: 116,
                        child: GestureDetector(
                          onTap: () => openPerson(profile),
                          onLongPress: busy
                              ? null
                              : () => renamePerson(profile.id),
                          child: Card(
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: [
                                Expanded(
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      AssetEntityImage(
                                        profile.cover,
                                        isOriginal: false,
                                        fit: BoxFit.cover,
                                      ),
                                      Positioned(
                                        right: 5,
                                        top: 5,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: Colors.black54,
                                            borderRadius:
                                                BorderRadius.circular(20),
                                          ),
                                          child: Padding(
                                            padding:
                                                const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 3,
                                            ),
                                            child: Text(
                                              '${profile.photos.length}',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 11,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    5,
                                    6,
                                    5,
                                    2,
                                  ),
                                  child: Text(
                                    displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        Theme.of(context).textTheme.labelLarge,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 5),
                                  child: Text(
                                    '${profile.photos.length} photos',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Photos with people',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              FilterChip(
                label: const Text('Group photos'),
                selected: groupOnly,
                onSelected: (value) =>
                    setState(() => groupOnly = value),
              ),
            ],
          ),
        ),
        Expanded(
          child: visiblePhotos.isEmpty
              ? const Center(
                  child: Text('No matching photos. Scan your gallery first.'),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 6,
                    mainAxisSpacing: 6,
                  ),
                  itemCount: visiblePhotos.length,
                  itemBuilder: (context, index) {
                    final photo = visiblePhotos[index];
                    return GestureDetector(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => Scaffold(
                            appBar: AppBar(),
                            body: PhotoView(
                              imageProvider:
                                  AssetEntityImageProvider(photo),
                            ),
                          ),
                        ),
                      ),
                      child: AssetEntityImage(
                        photo,
                        isOriginal: false,
                        fit: BoxFit.cover,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _PersonPhotosPage extends StatelessWidget {
  final String personId;
  final String name;
  final List<AssetEntity> photos;
  final Future<void> Function() onRename;

  const _PersonPhotosPage({
    required this.personId,
    required this.name,
    required this.photos,
    required this.onRename,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
          IconButton(
            tooltip: 'Rename person',
            onPressed: onRename,
            icon: const Icon(Icons.edit_outlined),
          ),
        ],
      ),
      body: photos.isEmpty
          ? const Center(child: Text('No photos in this profile'))
          : GridView.builder(
              padding: const EdgeInsets.all(8),
              gridDelegate:
                  const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 6,
                mainAxisSpacing: 6,
              ),
              itemCount: photos.length,
              itemBuilder: (context, index) {
                final photo = photos[index];
                return GestureDetector(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(),
                        body: PhotoView(
                          imageProvider: AssetEntityImageProvider(photo),
                        ),
                      ),
                    ),
                  ),
                  child: AssetEntityImage(
                    photo,
                    isOriginal: false,
                    fit: BoxFit.cover,
                  ),
                );
              },
            ),
    );
  }
}
