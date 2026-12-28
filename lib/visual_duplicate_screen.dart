
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:photo_manager_image_provider/photo_manager_image_provider.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';

// ============================================================
// ADVANCED VISUAL DUPLICATE SCREEN
// ============================================================

class AdvancedVisualDuplicateScreen extends StatefulWidget {
  final List<AssetEntity> photos;
  final ValueChanged<List<AssetEntity>> onMediaChanged;
  final Future<List<AssetEntity>> Function() onRefresh;

  const AdvancedVisualDuplicateScreen({
    super.key,
    required this.photos,
    required this.onMediaChanged,
    required this.onRefresh,
  });

  @override
  State<AdvancedVisualDuplicateScreen> createState() =>
      _AdvancedVisualDuplicateScreenState();
}

class _AdvancedVisualDuplicateScreenState
    extends State<AdvancedVisualDuplicateScreen> {
  bool _scanning = false;
  bool _deleting = false;

  String _status = 'Ready to scan';
  double _progress = 0;

  int _processedPhotos = 0;
  int _candidateCount = 0;

  String? _errorMessage;
  String? _warningMessage;

  final List<_VisualDuplicateGroup> _groups = [];
  final Set<String> _selectedIds = {};
  final Map<String, double> _qualityScores = {};

  static const int _maxCandidatePairs = 25000;
  static const int _burstWindowSeconds = 120;

  static const double _embeddingThreshold = 0.82;
  static const int _phashStrongMatchDistance = 5;
  static const int _phashCandidateDistance = 14;

  // ==========================================================
  // START SCAN
  // ==========================================================

  Future<void> _startScan() async {
    if (_scanning || _deleting) return;

    setState(() {
      _scanning = true;
      _progress = 0;
      _processedPhotos = 0;
      _candidateCount = 0;
      _status = 'Preparing image scanner...';
      _errorMessage = null;
      _warningMessage = null;
      _groups.clear();
      _selectedIds.clear();
      _qualityScores.clear();
    });

    ImageEmbedder? embedder;

    try {
      final photos = widget.photos;

      if (photos.length < 2) {
        throw Exception('At least two photos are required.');
      }

      // ------------------------------------------------------
      // INITIALIZE MEDIAPIPE
      // ------------------------------------------------------

      try {
        embedder = await ImageEmbedder.create(
          ImageEmbedderOptions(
            model: VisionModels.imageEmbedder,
            l2Normalize: true,
          ),
        );
      } catch (_) {
        _warningMessage =
            'AI image matching is unavailable. pHash matching will still run.';
      }

      // ------------------------------------------------------
      // STEP 1: GENERATE HASHES AND QUALITY SCORES
      // ------------------------------------------------------

      final List<_PhotoHash> photoHashes = [];

      for (int i = 0; i < photos.length; i++) {
        if (!mounted) return;

        final photo = photos[i];

        setState(() {
          _status = 'Analyzing image ${i + 1} of ${photos.length}';
          _progress = ((i + 1) / photos.length) * 0.35;
        });

        try {
          final thumbnail = await photo.thumbnailDataWithSize(
            const ThumbnailSize(256, 256),
            quality: 85,
            format: ThumbnailFormat.jpeg,
          );

          if (thumbnail != null) {
            final hash = _calculatePerceptualHash(thumbnail);

            if (hash != null) {
              photoHashes.add(
                _PhotoHash(
                  originalIndex: i,
                  hash: hash,
                  date: photo.createDateTime,
                ),
              );

              // Calculate image quality independently
              // from the similarity score.
              _qualityScores[photo.id] =
                  _calculateQualityScore(thumbnail, photo);
            }
          }
        } catch (_) {
          // Skip unreadable images.
        }

        _processedPhotos = i + 1;

        if (i % 10 == 0 && mounted) {
          setState(() {});
          await Future.delayed(Duration.zero);
        }
      }

      if (photoHashes.length < 2) {
        throw Exception('Not enough readable photos to compare.');
      }

      // ------------------------------------------------------
      // STEP 2: GENERATE CANDIDATE PAIRS
      // ------------------------------------------------------

      if (!mounted) return;

      setState(() {
        _status = 'Finding possible visual matches...';
        _progress = 0.40;
      });

      final candidates = _generateCandidates(photoHashes);

      _candidateCount = candidates.length;

      // ------------------------------------------------------
      // STEP 3: COMPARE CANDIDATES
      // ------------------------------------------------------

      final parent = List<int>.generate(photos.length, (i) => i);

      final pairScores = <String, int>{};
      final embeddingCache = <int, Embedding>{};

      int findRoot(int value) {
        if (parent[value] != value) {
          parent[value] = findRoot(parent[value]);
        }

        return parent[value];
      }

      void union(int first, int second) {
        final rootA = findRoot(first);
        final rootB = findRoot(second);

        if (rootA != rootB) {
          parent[rootB] = rootA;
        }
      }

      Future<Embedding?> getEmbedding(int index) async {
        if (embeddingCache.containsKey(index)) {
          return embeddingCache[index];
        }

        if (embedder == null) return null;

        try {
          final file = await photos[index].file;

          if (file == null || !await file.exists()) {
            return null;
          }

          final result = await embedder!.embed(
            VisionImage.fromFile(file.path),
          );

          if (result.embeddings.isEmpty) {
            return null;
          }

          final embedding = result.embeddings.first;
          embeddingCache[index] = embedding;

          return embedding;
        } catch (_) {
          return null;
        }
      }

      for (int i = 0; i < candidates.length; i++) {
        if (!mounted) return;

        final candidate = candidates[i];

        final first = candidate.first;
        final second = candidate.second;
        final distance = candidate.distance;

        bool matched = false;
        int similarityPercent = 0;

        // ----------------------------------------------------
        // STRONG PERCEPTUAL HASH MATCH
        // ----------------------------------------------------

        if (distance <= _phashStrongMatchDistance) {
          matched = true;

          similarityPercent =
              ((64 - distance) / 64 * 100)
                  .round()
                  .clamp(0, 100);
        }

        // ----------------------------------------------------
        // MEDIAPIPE EMBEDDING MATCH
        // ----------------------------------------------------

        else if (embedder != null) {
          final firstEmbedding = await getEmbedding(first);
          final secondEmbedding = await getEmbedding(second);

          if (firstEmbedding != null && secondEmbedding != null) {
            try {
              final similarity = ImageEmbedder.cosineSimilarity(
                firstEmbedding,
                secondEmbedding,
              );

              if (similarity >= _embeddingThreshold) {
                matched = true;

                similarityPercent =
                    (similarity * 100).round().clamp(0, 100);
              }
            } catch (_) {
              // Ignore embedding comparison failures.
            }
          }
        }

        if (matched) {
          union(first, second);

          final key = '$first-$second';

          pairScores[key] = similarityPercent;
        }

        if (i % 10 == 0 || i == candidates.length - 1) {
          setState(() {
            _status =
                'Comparing images ${i + 1} of ${candidates.length}';

            _progress = candidates.isEmpty
                ? 0.95
                : 0.45 + ((i + 1) / candidates.length) * 0.50;
          });

          await Future.delayed(Duration.zero);
        }
      }

      // ------------------------------------------------------
      // STEP 4: BUILD MATCH GROUPS
      // ------------------------------------------------------

      final Map<int, List<int>> groupedIndices = {};

      for (final photoHash in photoHashes) {
        final root = findRoot(photoHash.originalIndex);

        groupedIndices.putIfAbsent(root, () => []);

        groupedIndices[root]!.add(photoHash.originalIndex);
      }

      final Map<int, int> groupScores = {};

      for (final entry in pairScores.entries) {
        final parts = entry.key.split('-');

        final first = int.parse(parts[0]);
        final root = findRoot(first);

        groupScores[root] = math.max(
          groupScores[root] ?? 0,
          entry.value,
        );
      }

      // ------------------------------------------------------
      // STEP 5: RECOMMEND BEST PHOTO IN EACH GROUP
      // ------------------------------------------------------

      final List<_VisualDuplicateGroup> foundGroups = [];

      for (final entry in groupedIndices.entries) {
        if (entry.value.length < 2) continue;

        final groupPhotos =
            entry.value.map((index) => photos[index]).toList();

        // Highest quality first.
        // If scores are equal, newest photo comes first.
        groupPhotos.sort((a, b) {
          final qualityA = _qualityScores[a.id] ?? 0;
          final qualityB = _qualityScores[b.id] ?? 0;

          final qualityComparison =
              qualityB.compareTo(qualityA);

          if (qualityComparison != 0) {
            return qualityComparison;
          }

          return b.createDateTime.compareTo(a.createDateTime);
        });

        foundGroups.add(
          _VisualDuplicateGroup(
            photos: groupPhotos,
            similarity: groupScores[entry.key] ?? 0,
            recommendedPhotoId: groupPhotos.first.id,
          ),
        );
      }

      foundGroups.sort(
        (a, b) => b.photos.length.compareTo(a.photos.length),
      );

      if (!mounted) return;

      setState(() {
        _groups
          ..clear()
          ..addAll(foundGroups);

        _status = foundGroups.isEmpty
            ? 'Scan completed. No visual matches found.'
            : 'Scan completed';

        _progress = 1;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _errorMessage = e.toString();
        _status = 'Scan failed';
      });
    } finally {
      if (embedder != null) {
        try {
          await embedder.dispose();
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          _scanning = false;
        });
      }
    }
  }

  // ==========================================================
  // IMAGE QUALITY SCORE
  // ==========================================================

  double _calculateQualityScore(
    Uint8List bytes,
    AssetEntity photo,
  ) {
    try {
      final decoded = img.decodeImage(bytes);

      if (decoded == null) return 0;

      final resized = img.copyResize(
        decoded,
        width: 64,
        height: 64,
      );

      final grayscale = img.grayscale(resized);

      double sum = 0;
      double squaredSum = 0;
      int count = 0;

      // Laplacian variance estimates image sharpness.
      for (int y = 1; y < 63; y++) {
        for (int x = 1; x < 63; x++) {
          final center =
              grayscale.getPixel(x, y).r.toDouble();

          final left =
              grayscale.getPixel(x - 1, y).r.toDouble();

          final right =
              grayscale.getPixel(x + 1, y).r.toDouble();

          final top =
              grayscale.getPixel(x, y - 1).r.toDouble();

          final bottom =
              grayscale.getPixel(x, y + 1).r.toDouble();

          final laplacian =
              left + right + top + bottom - (4 * center);

          sum += laplacian;
          squaredSum += laplacian * laplacian;
          count++;
        }
      }

      if (count == 0) return 0;

      final mean = sum / count;

      final variance =
          (squaredSum / count) - (mean * mean);

      final sharpnessScore =
          (variance / (variance + 150)) * 100;

      final megapixels =
          (photo.width * photo.height) / 1000000;

      final resolutionScore =
          (megapixels / 12).clamp(0.0, 1.0) * 100;

      // Sharpness: 55%
      // Resolution: 45%
      final quality =
          (sharpnessScore * 0.55) +
          (resolutionScore * 0.45);

      return quality.clamp(0.0, 100.0);
    } catch (_) {
      return 0;
    }
  }

  // ==========================================================
  // PERCEPTUAL HASH
  // ==========================================================

  BigInt? _calculatePerceptualHash(Uint8List bytes) {
    try {
      final decoded = img.decodeImage(bytes);

      if (decoded == null) return null;

      final resized = img.copyResize(
        decoded,
        width: 32,
        height: 32,
      );

      final grayscale = img.grayscale(resized);

      final pixels = List.generate(
        32,
        (y) => List.generate(
          32,
          (x) => grayscale.getPixel(x, y).r.toDouble(),
        ),
      );

      final coefficients = <double>[];

      for (int u = 0; u < 8; u++) {
        for (int v = 0; v < 8; v++) {
          double sum = 0;

          for (int x = 0; x < 32; x++) {
            for (int y = 0; y < 32; y++) {
              sum += pixels[x][y] *
                  math.cos(
                    ((2 * x + 1) * u * math.pi) / 64,
                  ) *
                  math.cos(
                    ((2 * y + 1) * v * math.pi) / 64,
                  );
            }
          }

          coefficients.add(sum);
        }
      }

      final acCoefficients = coefficients.sublist(1)..sort();

      final median =
          acCoefficients[acCoefficients.length ~/ 2];

      BigInt hash = BigInt.zero;

      for (int i = 0; i < coefficients.length; i++) {
        if (coefficients[i] > median) {
          hash |= BigInt.one << i;
        }
      }

      return hash;
    } catch (_) {
      return null;
    }
  }

  // ==========================================================
  // HAMMING DISTANCE
  // ==========================================================

  int _hammingDistance(BigInt first, BigInt second) {
    BigInt difference = first ^ second;

    int count = 0;

    while (difference > BigInt.zero) {
      difference &= difference - BigInt.one;
      count++;
    }

    return count;
  }

  // ==========================================================
  // CANDIDATE GENERATION
  // ==========================================================

  List<_CandidatePair> _generateCandidates(
    List<_PhotoHash> photoHashes,
  ) {
    final Map<int, List<int>> buckets = {};
    final Map<int, BigInt> hashByIndex = {};

    for (final item in photoHashes) {
      hashByIndex[item.originalIndex] = item.hash;

      for (int chunk = 0; chunk < 8; chunk++) {
        final byte =
            ((item.hash >> (chunk * 8)) & BigInt.from(255)).toInt();

        final bucketKey = (chunk << 8) | byte;

        buckets.putIfAbsent(bucketKey, () => []);

        buckets[bucketKey]!.add(item.originalIndex);
      }
    }

    final Map<String, _CandidatePair> candidates = {};

    void addPair(int first, int second) {
      if (first == second) return;

      if (candidates.length >= _maxCandidatePairs) return;

      final a = math.min(first, second);
      final b = math.max(first, second);

      final key = '$a-$b';

      if (candidates.containsKey(key)) return;

      final firstHash = hashByIndex[a];
      final secondHash = hashByIndex[b];

      if (firstHash == null || secondHash == null) return;

      final distance =
          _hammingDistance(firstHash, secondHash);

      candidates[key] = _CandidatePair(
        first: a,
        second: b,
        distance: distance,
      );
    }

    for (final bucket in buckets.values) {
      for (int i = 0; i < bucket.length; i++) {
        for (int j = i + 1; j < bucket.length; j++) {
          if (candidates.length >= _maxCandidatePairs) {
            break;
          }

          final first = bucket[i];
          final second = bucket[j];

          final distance = _hammingDistance(
            hashByIndex[first]!,
            hashByIndex[second]!,
          );

          if (distance <= _phashCandidateDistance) {
            addPair(first, second);
          }
        }

        if (candidates.length >= _maxCandidatePairs) {
          break;
        }
      }

      if (candidates.length >= _maxCandidatePairs) {
        break;
      }
    }

    // Compare photos captured close together.
    final sortedPhotos = [...photoHashes];

    sortedPhotos.sort(
      (a, b) => a.date.compareTo(b.date),
    );

    for (int i = 0; i < sortedPhotos.length; i++) {
      if (candidates.length >= _maxCandidatePairs) {
        break;
      }

      for (int j = i + 1; j < sortedPhotos.length; j++) {
        final difference = sortedPhotos[j]
            .date
            .difference(sortedPhotos[i].date)
            .inSeconds;

        if (difference > _burstWindowSeconds) {
          break;
        }

        addPair(
          sortedPhotos[i].originalIndex,
          sortedPhotos[j].originalIndex,
        );
      }
    }

    return candidates.values.toList();
  }

  // ==========================================================
  // SIMILARITY CATEGORY
  // ==========================================================

  String _similarityCategory(int similarity) {
    if (similarity >= 95) {
      return 'Almost Identical';
    }

    if (similarity >= 85) {
      return 'Very Similar';
    }

    if (similarity >= 70) {
      return 'Possibly Similar';
    }

    return 'Related Images';
  }

  Color _similarityColor(int similarity) {
    if (similarity >= 95) {
      return Colors.greenAccent;
    }

    if (similarity >= 85) {
      return Colors.cyanAccent;
    }

    if (similarity >= 70) {
      return Colors.orangeAccent;
    }

    return Colors.white54;
  }

  // ==========================================================
  // SELECT EXTRAS
  // ==========================================================

  void _selectExtras() {
    if (_scanning || _deleting) return;

    setState(() {
      _selectedIds.clear();

      for (final group in _groups) {
        for (final photo in group.photos) {
          if (photo.id != group.recommendedPhotoId) {
            _selectedIds.add(photo.id);
          }
        }
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${_selectedIds.length} extra photo(s) selected. '
          'Recommended photos are protected.',
        ),
      ),
    );
  }

  // ==========================================================
  // SELECTION
  // ==========================================================

  void _toggleSelection(AssetEntity photo) {
    if (_scanning || _deleting) return;

    final isRecommended = _groups.any(
      (group) => group.recommendedPhotoId == photo.id,
    );

    if (isRecommended) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This is the recommended KEEP photo. '
            'It is protected from selection.',
          ),
        ),
      );

      return;
    }

    setState(() {
      if (_selectedIds.contains(photo.id)) {
        _selectedIds.remove(photo.id);
      } else {
        _selectedIds.add(photo.id);
      }
    });
  }

  // ==========================================================
  // DELETE SELECTED PHOTOS
  // ==========================================================

  Future<void> _deleteSelected() async {
    if (_selectedIds.isEmpty || _deleting || _scanning) return;

    // Defensive check: never delete recommended photos.
    final protectedIds = _groups
        .map((group) => group.recommendedPhotoId)
        .toSet();

    if (_selectedIds.any(protectedIds.contains)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'A recommended KEEP photo cannot be deleted.',
          ),
        ),
      );

      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF171923),
          title: const Text(
            'Delete selected photos?',
            style: TextStyle(color: Colors.white),
          ),
          content: Text(
            'You selected ${_selectedIds.length} extra photos.\n\n'
            'Recommended KEEP photos are protected.\n\n'
            'Review your selection before confirming deletion.',
            style: const TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text(
                'Delete',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _deleting = true;
      _status = 'Deleting selected photos...';
    });

    try {
      final ids = _selectedIds.toList();

      final deletedIds =
          await PhotoManager.editor.deleteWithIds(ids);

      final refreshedPhotos = await widget.onRefresh();

      widget.onMediaChanged(refreshedPhotos);

      if (!mounted) return;

      setState(() {
        _selectedIds.clear();
        _groups.clear();
        _qualityScores.clear();
        _progress = 0;
        _status = 'Deletion completed. Scan again to refresh matches.';
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${deletedIds.length} photo(s) deleted.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Deletion failed: $e'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _deleting = false;
        });
      }
    }
  }

  // ==========================================================
  // PHOTO VIEWER
  // ==========================================================

  void _openPhotoViewer(
    List<AssetEntity> photos,
    int initialIndex,
  ) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _VisualPhotoViewer(
          photos: photos,
          initialIndex: initialIndex,
        ),
      ),
    );
  }

  // ==========================================================
  // MAIN UI
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1018),
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            _buildScannerStatus(),
            _buildActionButtons(),
            if (_warningMessage != null)
              _buildMessage(_warningMessage!, Colors.orange),
            if (_errorMessage != null)
              _buildMessage(_errorMessage!, Colors.red),
            Expanded(
              child: _groups.isEmpty
                  ? _buildEmptyState()
                  : _buildDuplicateGroups(),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================================
  // HEADER
  // ==========================================================

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          const Icon(
            Icons.auto_awesome,
            color: Colors.cyanAccent,
            size: 27,
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Visual Matches',
              style: TextStyle(
                color: Colors.white,
                fontSize: 21,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          if (_selectedIds.isNotEmpty)
            Text(
              '${_selectedIds.length} selected',
              style: const TextStyle(
                color: Colors.cyanAccent,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }

  // ==========================================================
  // SCANNER STATUS
  // ==========================================================

  Widget _buildScannerStatus() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF171D2B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.cyanAccent.withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _scanning ? Icons.sync : Icons.image_search,
                color: Colors.cyanAccent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _status,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '${(_progress * 100).round()}%',
                style: const TextStyle(
                  color: Colors.cyanAccent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: _progress,
            backgroundColor: Colors.white12,
            color: Colors.cyanAccent,
            minHeight: 5,
            borderRadius: BorderRadius.circular(10),
          ),
          const SizedBox(height: 10),
          Text(
            'Photos analyzed: $_processedPhotos'
            '    Candidates: $_candidateCount'
            '    Groups: ${_groups.length}',
            style: const TextStyle(
              color: Colors.white60,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // ACTION BUTTONS
  // ==========================================================

  Widget _buildActionButtons() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          ElevatedButton.icon(
            onPressed: _scanning || _deleting ? null : _startScan,
            icon: const Icon(Icons.search),
            label: const Text('Scan Visual Matches'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.cyanAccent,
              foregroundColor: Colors.black,
            ),
          ),
          OutlinedButton.icon(
            onPressed: _scanning || _deleting || _groups.isEmpty
                ? null
                : _selectExtras,
            icon: const Icon(Icons.checklist),
            label: const Text('Select Extras'),
          ),
          OutlinedButton.icon(
            onPressed: _selectedIds.isEmpty ||
                    _scanning ||
                    _deleting
                ? null
                : _deleteSelected,
            icon: const Icon(Icons.delete_outline),
            label: const Text('Delete Selected'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.redAccent,
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // MESSAGE
  // ==========================================================

  Widget _buildMessage(String message, Color color) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        message,
        style: TextStyle(
          color: color,
          fontSize: 12,
        ),
      ),
    );
  }

  // ==========================================================
  // EMPTY STATE
  // ==========================================================

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              _scanning
                  ? Icons.hourglass_top
                  : Icons.photo_library_outlined,
              color: Colors.white38,
              size: 65,
            ),
            const SizedBox(height: 18),
            Text(
              _scanning
                  ? 'Analyzing your gallery...'
                  : 'No visual matches found yet',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Scan your photos to find similar images, '
              'edited copies and visually related pictures.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white54,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================================
  // DUPLICATE GROUPS
  // ==========================================================

  Widget _buildDuplicateGroups() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
      itemCount: _groups.length,
      itemBuilder: (context, index) {
        final group = _groups[index];

        return _buildGroupCard(group, index);
      },
    );
  }

  Widget _buildGroupCard(
    _VisualDuplicateGroup group,
    int groupIndex,
  ) {
    final similarityColor =
        _similarityColor(group.similarity);

    final category =
        _similarityCategory(group.similarity);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF171D2B),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: Colors.white12,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'MATCH GROUP ${groupIndex + 1}',
                  style: const TextStyle(
                    color: Colors.cyanAccent,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1,
                  ),
                ),
              ),
              Text(
                '${group.photos.length} photos',
                style: const TextStyle(
                  color: Colors.white70,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Similarity score and category.
          Row(
            children: [
              Text(
                '${group.similarity}% match',
                style: TextStyle(
                  color: similarityColor,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: similarityColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  category,
                  style: TextStyle(
                    color: similarityColor,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          SizedBox(
            height: 160,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: group.photos.length,
              separatorBuilder: (_, _) =>
                  const SizedBox(width: 9),
              itemBuilder: (context, index) {
                final photo = group.photos[index];

                final selected =
                    _selectedIds.contains(photo.id);

                final recommended =
                    photo.id == group.recommendedPhotoId;

                final quality =
                    _qualityScores[photo.id] ?? 0;

                return GestureDetector(
                  onTap: () => _openPhotoViewer(
                    group.photos,
                    index,
                  ),
                  onLongPress: () => _toggleSelection(photo),
                  child: SizedBox(
                    width: 112,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: _VisualThumbnail(asset: photo),
                          ),
                        ),

                        // KEEP / EXTRA BADGE
                        Positioned(
                          left: 5,
                          top: 5,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: recommended
                                  ? Colors.green
                                  : Colors.orange.shade800,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              recommended ? 'KEEP' : 'EXTRA',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),

                        // SELECTION ICON
                        Positioned(
                          right: 5,
                          top: 5,
                          child: Icon(
                            recommended
                                ? Icons.verified
                                : selected
                                    ? Icons.check_circle
                                    : Icons.circle_outlined,
                            color: recommended
                                ? Colors.greenAccent
                                : selected
                                    ? Colors.cyanAccent
                                    : Colors.white70,
                            size: 22,
                          ),
                        ),

                        // QUALITY SCORE
                        Positioned(
                          left: 5,
                          right: 5,
                          bottom: 26,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.7),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              'Quality ${quality.round()}/100',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                              ),
                            ),
                          ),
                        ),

                        // DATE
                        Positioned(
                          bottom: 0,
                          left: 0,
                          right: 0,
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: const BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.only(
                                bottomLeft: Radius.circular(10),
                                bottomRight: Radius.circular(10),
                              ),
                            ),
                            child: Text(
                              _formatDate(photo.createDateTime),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                              ),
                            ),
                          ),
                        ),

                        if (selected)
                          Positioned.fill(
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.cyanAccent.withValues(
                                  alpha: 0.15,
                                ),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: Colors.cyanAccent,
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          const SizedBox(height: 8),

          Text(
            'KEEP = recommended photo. EXTRA = other matches. '
            'Tap to preview; long-press to select extras.',
            style: const TextStyle(
              color: Colors.white38,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');

    return '$day/$month/${date.year}';
  }
}

// ============================================================
// PHOTO HASH MODEL
// ============================================================

class _PhotoHash {
  final int originalIndex;
  final BigInt hash;
  final DateTime date;

  const _PhotoHash({
    required this.originalIndex,
    required this.hash,
    required this.date,
  });
}

// ============================================================
// CANDIDATE PAIR MODEL
// ============================================================

class _CandidatePair {
  final int first;
  final int second;
  final int distance;

  const _CandidatePair({
    required this.first,
    required this.second,
    required this.distance,
  });
}

// ============================================================
// DUPLICATE GROUP MODEL
// ============================================================

class _VisualDuplicateGroup {
  final List<AssetEntity> photos;
  final int similarity;
  final String recommendedPhotoId;

  const _VisualDuplicateGroup({
    required this.photos,
    required this.similarity,
    required this.recommendedPhotoId,
  });
}

// ============================================================
// VISUAL THUMBNAIL
// ============================================================

class _VisualThumbnail extends StatelessWidget {
  final AssetEntity asset;

  const _VisualThumbnail({
    required this.asset,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: asset.thumbnailDataWithSize(
        const ThumbnailSize(300, 300),
        quality: 85,
      ),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Container(
            color: const Color(0xFF252B39),
            child: const Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.cyanAccent,
              ),
            ),
          );
        }

        if (!snapshot.hasData || snapshot.data == null) {
          return Container(
            color: const Color(0xFF252B39),
            child: const Icon(
              Icons.broken_image,
              color: Colors.white38,
            ),
          );
        }

        return Image.memory(
          snapshot.data!,
          fit: BoxFit.cover,
        );
      },
    );
  }
}

// ============================================================
// FULL SCREEN PHOTO VIEWER
// ============================================================

class _VisualPhotoViewer extends StatefulWidget {
  final List<AssetEntity> photos;
  final int initialIndex;

  const _VisualPhotoViewer({
    required this.photos,
    required this.initialIndex,
  });

  @override
  State<_VisualPhotoViewer> createState() =>
      _VisualPhotoViewerState();
}

class _VisualPhotoViewerState extends State<_VisualPhotoViewer> {
  late final PageController _pageController;
  late int _currentIndex;

  @override
  void initState() {
    super.initState();

    _currentIndex = widget.initialIndex;

    _pageController = PageController(
      initialPage: widget.initialIndex,
    );
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          '${_currentIndex + 1} / ${widget.photos.length}',
        ),
      ),
      body: PhotoViewGallery.builder(
        pageController: _pageController,
        itemCount: widget.photos.length,
        onPageChanged: (index) {
          setState(() {
            _currentIndex = index;
          });
        },
        builder: (context, index) {
          final photo = widget.photos[index];

          return PhotoViewGalleryPageOptions(
            imageProvider: AssetEntityImageProvider(
              photo,
              isOriginal: true,
            ),
            minScale: PhotoViewComputedScale.contained,
            maxScale: PhotoViewComputedScale.covered * 4,
          );
        },
        backgroundDecoration: const BoxDecoration(
          color: Colors.black,
        ),
      ),
    );
  }
}
