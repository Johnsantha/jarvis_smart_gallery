import 'dart:io';
import 'dart:typed_data';

import 'face_screen.dart';
import 'files_screen.dart';
import 'visual_duplicate_screen.dart';
import 'smart_cleanup_screen.dart';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:photo_manager_image_provider/photo_manager_image_provider.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';

const Color jarvisBackground = Color(0xFF050B18);
const Color jarvisSidebar = Color(0xFF08122A);
const Color jarvisSurface = Color(0xFF0B1730);
const Color jarvisBlue = Color(0xFF0891B2);
const Color jarvisBrightBlue = Color(0xFF22D3EE);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const JarvisGalleryApp());
}

// ======================================================
// JARVIS APP
// ======================================================

class JarvisGalleryApp extends StatelessWidget {
  const JarvisGalleryApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'JARVIS Smart Gallery',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: jarvisBackground,
        colorScheme: ColorScheme.fromSeed(
          seedColor: jarvisBlue,
          brightness: Brightness.dark,
          surface: jarvisSurface,
        ),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: jarvisBackground,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          color: jarvisSurface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFF1E4976)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: jarvisSurface,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: const BorderSide(color: Colors.white10),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: const BorderSide(color: jarvisBlue, width: 1.5),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: jarvisBlue,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 14,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: jarvisBlue,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        tabBarTheme: const TabBarThemeData(
          indicatorColor: jarvisBlue,
          labelColor: jarvisBrightBlue,
          unselectedLabelColor: Colors.white54,
        ),
        checkboxTheme: CheckboxThemeData(
          fillColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return jarvisBlue;
            }
            return Colors.transparent;
          }),
        ),
      ),
      home: const GalleryDashboard(),
    );
  }
}

// ======================================================
// DASHBOARD
// ======================================================

class GalleryDashboard extends StatefulWidget {
  const GalleryDashboard({super.key});

  @override
  State<GalleryDashboard> createState() => _GalleryDashboardState();
}

class _GalleryDashboardState extends State<GalleryDashboard> {
  int selectedIndex = 0;
  bool isLoading = false;
  bool hasScanned = false;
  String scanStatus = 'Ready to scan';

  List<AssetEntity> allMedia = [];

  @override
  void initState() {
    super.initState();
    // Load the gallery as soon as the app opens.
    WidgetsBinding.instance.addPostFrameCallback((_) => scanGallery());
  }

  final List<(IconData, String)> menuItems = const [
    (Icons.dashboard_rounded, 'Dashboard'),
    (Icons.photo_library_rounded, 'Photos'),
    (Icons.video_library_rounded, 'Videos'),
    (Icons.description_rounded, 'Documents'),
    (Icons.audiotrack_rounded, 'Audio'),
    (Icons.people_alt_rounded, 'People'),
    (Icons.copy_all_rounded, 'Duplicates'),
    (Icons.folder_rounded, 'All Files'),
    (Icons.storage_rounded, 'Storage'),
    (Icons.settings_rounded, 'Settings'),
  ];

  int get photoCount =>
      allMedia.where((a) => a.type == AssetType.image).length;

  int get videoCount =>
      allMedia.where((a) => a.type == AssetType.video).length;

  Future<List<AssetEntity>> scanGallery() async {
    if (isLoading) return allMedia;

    setState(() {
      isLoading = true;
      scanStatus = 'Checking permissions...';
    });

    try {
      final permission = await PhotoManager.requestPermissionExtend();

      if (!permission.isAuth) {
        setState(() {
          scanStatus = 'Gallery permission denied';
        });
        PhotoManager.openSetting();
        return allMedia;
      }

      setState(() {
        scanStatus = 'Scanning device media...';
      });

      final paths = await PhotoManager.getAssetPathList(
        type: RequestType.common,
        onlyAll: true,
      );

      final List<AssetEntity> scannedMedia = [];

      for (final path in paths) {
        int page = 0;
        const int pageSize = 200;

        while (true) {
          final assets = await path.getAssetListPaged(
            page: page,
            size: pageSize,
          );

          if (assets.isEmpty) break;

          scannedMedia.addAll(assets);

          if (assets.length < pageSize) break;
          page++;
        }
      }

      if (!mounted) return scannedMedia;

      setState(() {
        allMedia = scannedMedia;
        hasScanned = true;
        scanStatus = 'Scan completed successfully';
      });

      return scannedMedia;
    } catch (e) {
      if (mounted) {
        setState(() {
          scanStatus = 'Scan failed: $e';
        });
      }
      return allMedia;
    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  void updateMedia(AssetType type, List<AssetEntity> updatedMedia) {
    setState(() {
      allMedia.removeWhere((asset) => asset.type == type);
      allMedia.addAll(updatedMedia);
    });
  }

  Widget getSelectedPage() {
    switch (selectedIndex) {
      case 0:
        return DashboardContent(
          photoCount: photoCount,
          videoCount: videoCount,
          isLoading: isLoading,
          hasScanned: hasScanned,
          scanStatus: scanStatus,
          onScan: scanGallery,
          onPhotoManager: () => setState(() => selectedIndex = 1),
          onVideoManager: () => setState(() => selectedIndex = 2),
          onDocumentManager: () => setState(() => selectedIndex = 3),
          onAudioManager: () => setState(() => selectedIndex = 4),
          onStorageManager: () => setState(() => selectedIndex = 8),
          onSmartCleanup: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SmartCleanupScreen(
                  onOpenDuplicates: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => DuplicateGalleryScreen(
                          photos: allMedia
                              .where((asset) => asset.type == AssetType.image)
                              .toList(),
                          onMediaChanged: (updated) {
                            updateMedia(AssetType.image, updated);
                          },
                          onRefresh: scanGallery,
                        ),
                      ),
                    );
                  },
                ),
              ),
            );
          },
        );

      case 1:
      case 2:
        final type =
            selectedIndex == 1 ? AssetType.image : AssetType.video;

        final media =
            allMedia.where((asset) => asset.type == type).toList();

        return MediaGalleryScreen(
          key: ValueKey(selectedIndex),
          title: selectedIndex == 1 ? 'Photos' : 'Videos',
          mediaType: type,
          media: media,
          onMediaChanged: (updated) => updateMedia(type, updated),
          onRefresh: scanGallery,
        );

      case 3:
        return const FilesScreen(
          key: ValueKey('documents'),
          types: documentTypes,
          icon: Icons.description_rounded,
        );

      case 4:
        return const FilesScreen(
          key: ValueKey('audio'),
          types: audioTypes,
          icon: Icons.audiotrack_rounded,
        );

      case 5:
        return FaceScreen(
          photos: allMedia
              .where((asset) => asset.type == AssetType.image)
              .toList(),
        );

      case 6:
        return DuplicateGalleryScreen(
          key: const ValueKey('duplicates'),
          photos: allMedia
              .where((asset) => asset.type == AssetType.image)
              .toList(),
          onMediaChanged: (updated) {
            updateMedia(AssetType.image, updated);
          },
          onRefresh: scanGallery,
        );

      case 8:
        return StorageAnalyzerScreen(
          key: const ValueKey('storage'),
          media: allMedia,
          onMediaChanged: (updated) {
            setState(() {
              allMedia = updated;
            });
          },
          onRefresh: scanGallery,
        );

      default:
        return FeaturePlaceholder(
          title: menuItems[selectedIndex].$2,
        );
    }
  }

  // Bottom bar slots: menuItems indexes for Home, Photos, Videos, Storage.
  static const List<int> barPages = [0, 1, 2, 8];

  void openMenu() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: jarvisSidebar,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            // Photo, Video, Audio, and Document managers remain available
            // from Dashboard Quick Access (and Photos/Videos bottom tabs).
            // Keep only the other destinations in the More menu.
            for (final i in const [0, 5, 6, 7, 8, 9])
              ListTile(
                leading: Icon(menuItems[i].$1, color: jarvisBrightBlue),
                title: Text(menuItems[i].$2),
                selected: i == selectedIndex,
                selectedColor: jarvisBrightBlue,
                selectedTileColor: jarvisBlue.withOpacity(0.18),
                onTap: () {
                  Navigator.pop(sheetContext);
                  setState(() => selectedIndex = i);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget buildBottomBar() {
    final slot = barPages.indexOf(selectedIndex);

    return Container(
      decoration: BoxDecoration(
        border: const Border(top: BorderSide(color: Color(0xFF1E4976))),
        boxShadow: [
          BoxShadow(color: jarvisBlue.withOpacity(0.35), blurRadius: 18),
        ],
      ),
      child: NavigationBar(
        backgroundColor: jarvisSidebar,
        indicatorColor: jarvisBlue.withOpacity(0.35),
        selectedIndex: slot < 0 ? barPages.length : slot,
        onDestinationSelected: (i) {
          if (i == barPages.length) {
            openMenu();
          } else {
            setState(() => selectedIndex = barPages[i]);
          }
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_rounded), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.photo_library_rounded), label: 'Photos'),
          NavigationDestination(icon: Icon(Icons.video_library_rounded), label: 'Videos'),
          NavigationDestination(icon: Icon(Icons.storage_rounded), label: 'Storage'),
          NavigationDestination(icon: Icon(Icons.apps_rounded), label: 'More'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          selectedIndex == 0
              ? 'JARVIS'
              : menuItems[selectedIndex].$2.toUpperCase(),
          style: const TextStyle(
            color: jarvisBrightBlue,
            fontWeight: FontWeight.bold,
            letterSpacing: 2,
            shadows: [Shadow(color: jarvisBlue, blurRadius: 12)],
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh gallery',
            onPressed: isLoading ? null : scanGallery,
            icon: isLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, color: jarvisBrightBlue),
          ),
        ],
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: KeyedSubtree(
          key: ValueKey(selectedIndex),
          child: getSelectedPage(),
        ),
      ),
      bottomNavigationBar: buildBottomBar(),
    );
  }
}

// ======================================================
// DASHBOARD CONTENT
// ======================================================

class DashboardContent extends StatelessWidget {
  final int photoCount;
  final int videoCount;
  final bool isLoading;
  final bool hasScanned;
  final String scanStatus;
  final Future<List<AssetEntity>> Function() onScan;
  final VoidCallback onPhotoManager;
  final VoidCallback onVideoManager;
  final VoidCallback onDocumentManager;
  final VoidCallback onAudioManager;
  final VoidCallback onStorageManager;
  final VoidCallback onSmartCleanup;

  const DashboardContent({
    super.key,
    required this.photoCount,
    required this.videoCount,
    required this.isLoading,
    required this.hasScanned,
    required this.scanStatus,
    required this.onScan,
    required this.onPhotoManager,
    required this.onVideoManager,
    required this.onDocumentManager,
    required this.onAudioManager,
    required this.onStorageManager,
    required this.onSmartCleanup,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'JARVIS SMART GALLERY',
              style: TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5,
                color: jarvisBrightBlue,
              ),
            ),
            const SizedBox(height: 7),
            const Text(
              'Your intelligent local media manager',
              style: TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 25),
            Row(
              children: [
                Expanded(
                  child: StatCard(
                    title: 'Photos',
                    count: photoCount,
                    icon: Icons.photo_library_rounded,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: StatCard(
                    title: 'Videos',
                    count: videoCount,
                    icon: Icons.video_library_rounded,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            const SizedBox(width: double.infinity, child: StorageStatusCard()),
            const SizedBox(height: 25),
            const Text(
              'Quick Access',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                QuickCard(
                  title: 'Photo Manager',
                  icon: Icons.photo_library_rounded,
                  onTap: onPhotoManager,
                ),
                QuickCard(
                  title: 'Video Manager',
                  icon: Icons.video_library_rounded,
                  onTap: onVideoManager,
                ),
                QuickCard(
                  title: 'Audio Manager',
                  icon: Icons.audiotrack_rounded,
                  onTap: onAudioManager,
                ),
                QuickCard(
                  title: 'Document Manager',
                  icon: Icons.description_rounded,
                  onTap: onDocumentManager,
                ),
                QuickCard(
                  title: 'Smart Cleanup',
                  icon: Icons.cleaning_services_rounded,
                  onTap: onSmartCleanup,
                ),
                QuickCard(
                  title: 'Storage Manager',
                  icon: Icons.storage_rounded,
                  onTap: onStorageManager,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class StatCard extends StatelessWidget {
  final String title;
  final int count;
  final IconData icon;

  const StatCard({
    super.key,
    required this.title,
    required this.count,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: jarvisSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: jarvisBrightBlue, size: 27),
          const SizedBox(height: 13),
          Text(
            count.toString(),
            style: const TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.bold,
            ),
          ),
          Text(
            title,
            style: const TextStyle(color: Colors.white54),
          ),
        ],
      ),
    );
  }
}

class QuickCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final VoidCallback? onTap;

  const QuickCard({
    super.key,
    required this.title,
    required this.icon,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 145,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: jarvisSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white10),
          ),
          child: Column(
            children: [
              Icon(icon, color: jarvisBrightBlue, size: 28),
              const SizedBox(height: 10),
              Text(title, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}

// ======================================================
// NORMAL MEDIA GALLERY
// ======================================================

class MediaGalleryScreen extends StatefulWidget {
  final String title;
  final AssetType mediaType;
  final List<AssetEntity> media;
  final ValueChanged<List<AssetEntity>> onMediaChanged;
  final Future<List<AssetEntity>> Function() onRefresh;

  const MediaGalleryScreen({
    super.key,
    required this.title,
    required this.mediaType,
    required this.media,
    required this.onMediaChanged,
    required this.onRefresh,
  });

  @override
  State<MediaGalleryScreen> createState() =>
      _MediaGalleryScreenState();
}

class _MediaGalleryScreenState extends State<MediaGalleryScreen> {
  late List<AssetEntity> media;
  final Set<String> selectedIds = {};
  final TextEditingController searchController =
      TextEditingController();

  bool selectionMode = false;
  bool isRefreshing = false;
  bool isDeleting = false;

  String sortMode = 'Newest';
  String filterMode = 'All';

  @override
  void initState() {
    super.initState();
    media = List.from(widget.media);
  }

  @override
  void didUpdateWidget(covariant MediaGalleryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.media != widget.media) {
      media = List.from(widget.media);
    }
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  List<AssetEntity> get visibleMedia {
    List<AssetEntity> result = List.from(media);
    final search = searchController.text.toLowerCase().trim();

    if (search.isNotEmpty) {
      result = result.where((asset) {
        final name = (asset.title ?? '').toLowerCase();
        final path = (asset.relativePath ?? '').toLowerCase();
        return name.contains(search) || path.contains(search);
      }).toList();
    }

    if (filterMode == 'Screenshots') {
      result = result.where((asset) {
        return (asset.relativePath ?? '')
            .toLowerCase()
            .contains('screenshots');
      }).toList();
    }

    if (filterMode == 'Camera') {
      result = result.where((asset) {
        final path = (asset.relativePath ?? '').toLowerCase();
        return path.contains('dcim') || path.contains('camera');
      }).toList();
    }

    if (sortMode == 'Newest') {
      result.sort(
        (a, b) => b.createDateTime.compareTo(a.createDateTime),
      );
    } else if (sortMode == 'Oldest') {
      result.sort(
        (a, b) => a.createDateTime.compareTo(b.createDateTime),
      );
    } else if (sortMode == 'Name A-Z') {
      result.sort(
        (a, b) => (a.title ?? '')
            .toLowerCase()
            .compareTo((b.title ?? '').toLowerCase()),
      );
    }

    return result;
  }

  void toggleSelection(AssetEntity asset) {
    setState(() {
      if (selectedIds.contains(asset.id)) {
        selectedIds.remove(asset.id);
      } else {
        selectedIds.add(asset.id);
      }
      selectionMode = selectedIds.isNotEmpty;
    });
  }

  void clearSelection() {
    setState(() {
      selectedIds.clear();
      selectionMode = false;
    });
  }

  void selectAll() {
    setState(() {
      if (selectedIds.length == visibleMedia.length) {
        selectedIds.clear();
        selectionMode = false;
      } else {
        selectedIds
          ..clear()
          ..addAll(visibleMedia.map((asset) => asset.id));
        selectionMode = selectedIds.isNotEmpty;
      }
    });
  }

  void openPhoto(AssetEntity asset) {
    final photos = visibleMedia
        .where((item) => item.type == AssetType.image)
        .toList();

    final index = photos.indexWhere((item) => item.id == asset.id);
    if (index == -1) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FullScreenPhotoViewer(
          photos: photos,
          initialIndex: index,
        ),
      ),
    );
  }

  Future<void> deleteSelected() async {
    if (selectedIds.isEmpty || isDeleting) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete selected media?'),
        content: Text(
          'Are you sure you want to delete '
          '${selectedIds.length} selected item(s)?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => isDeleting = true);

    try {
      final idsToDelete = selectedIds.toList();
      final deletedIds =
          await PhotoManager.editor.deleteWithIds(idsToDelete);

      if (!mounted) return;

      setState(() {
        media.removeWhere((asset) => deletedIds.contains(asset.id));
        selectedIds.clear();
        selectionMode = false;
      });

      widget.onMediaChanged(List<AssetEntity>.from(media));

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${deletedIds.length} item(s) deleted')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Delete failed: $e')),
      );
    } finally {
      if (mounted) setState(() => isDeleting = false);
    }
  }

  Future<void> refreshGallery() async {
    if (isRefreshing) return;

    setState(() => isRefreshing = true);

    try {
      final refreshedMedia = await widget.onRefresh();
      final matchingMedia = refreshedMedia
          .where((asset) => asset.type == widget.mediaType)
          .toList();

      if (!mounted) return;

      setState(() {
        media = matchingMedia;
        selectedIds.clear();
        selectionMode = false;
      });

      widget.onMediaChanged(List<AssetEntity>.from(media));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Refresh failed: $e')),
      );
    } finally {
      if (mounted) setState(() => isRefreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayedMedia = visibleMedia;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  selectionMode
                      ? '${selectedIds.length} selected'
                      : widget.title,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (selectionMode) ...[
                IconButton(
                  tooltip: 'Select all',
                  onPressed: selectAll,
                  icon: const Icon(Icons.select_all),
                ),
                IconButton(
                  tooltip: 'Cancel selection',
                  onPressed: clearSelection,
                  icon: const Icon(Icons.close),
                ),
              ],
              IconButton(
                tooltip: 'Refresh',
                onPressed: isRefreshing ? null : refreshGallery,
                icon: isRefreshing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
              if (selectionMode)
                IconButton(
                  tooltip: 'Delete selected',
                  onPressed: isDeleting ? null : deleteSelected,
                  icon: isDeleting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(
                          Icons.delete_outline,
                          color: Colors.redAccent,
                        ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: searchController,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search media...',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                onPressed: () {
                  searchController.clear();
                  setState(() {});
                },
                icon: const Icon(Icons.close),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: filterMode,
                  decoration: const InputDecoration(
                    labelText: 'Filter',
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(value: 'All', child: Text('All')),
                    DropdownMenuItem(
                      value: 'Screenshots',
                      child: Text('Screenshots'),
                    ),
                    DropdownMenuItem(
                      value: 'Camera',
                      child: Text('Camera'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => filterMode = value);
                    }
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: sortMode,
                  decoration: const InputDecoration(
                    labelText: 'Sort',
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'Newest',
                      child: Text('Newest'),
                    ),
                    DropdownMenuItem(
                      value: 'Oldest',
                      child: Text('Oldest'),
                    ),
                    DropdownMenuItem(
                      value: 'Name A-Z',
                      child: Text('Name A-Z'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => sortMode = value);
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${displayedMedia.length} items',
              style: const TextStyle(color: Colors.white54),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: displayedMedia.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.photo_library_outlined,
                        size: 55,
                        color: Colors.white38,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'No media found',
                        style: TextStyle(color: Colors.white54),
                      ),
                      TextButton.icon(
                        onPressed: refreshGallery,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Refresh'),
                      ),
                    ],
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(10),
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 7,
                    mainAxisSpacing: 7,
                  ),
                  itemCount: displayedMedia.length,
                  itemBuilder: (context, index) {
                    final asset = displayedMedia[index];
                    final isSelected = selectedIds.contains(asset.id);

                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onLongPress: () => toggleSelection(asset),
                      onTap: () {
                        if (selectionMode) {
                          toggleSelection(asset);
                        } else if (asset.type == AssetType.image) {
                          openPhoto(asset);
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Video viewer will be added later.',
                              ),
                            ),
                          );
                        }
                      },
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          MediaThumbnail(asset: asset),
                          if (asset.type == AssetType.video)
                            const Positioned(
                              right: 7,
                              bottom: 7,
                              child: Icon(
                                Icons.play_circle_fill,
                                color: Colors.white,
                                size: 25,
                              ),
                            ),
                          if (isSelected)
                            Container(
                              decoration: BoxDecoration(
                                color: jarvisBlue.withOpacity(0.35),
                                border: Border.all(
                                  color: jarvisBrightBlue,
                                  width: 3,
                                ),
                              ),
                              child: const Align(
                                alignment: Alignment.topRight,
                                child: Padding(
                                  padding: EdgeInsets.all(5),
                                  child: Icon(
                                    Icons.check_circle,
                                    color: Colors.white,
                                    size: 24,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// ======================================================
// DUPLICATE MANAGER - EXACT + VISUAL MATCHES
// ======================================================

class DuplicateGalleryScreen extends StatelessWidget {
  final List<AssetEntity> photos;
  final ValueChanged<List<AssetEntity>> onMediaChanged;
  final Future<List<AssetEntity>> Function() onRefresh;

  const DuplicateGalleryScreen({
    super.key,
    required this.photos,
    required this.onMediaChanged,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          Container(
            color: jarvisSidebar,
            child: const TabBar(
              tabs: [
                Tab(
                  icon: Icon(Icons.fingerprint),
                  text: 'Exact Matches',
                ),
                Tab(
                  icon: Icon(Icons.auto_awesome),
                  text: 'Visual Matches',
                ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                ExactDuplicateGalleryScreen(
                  photos: photos,
                  onMediaChanged: onMediaChanged,
                  onRefresh: onRefresh,
                ),
                AdvancedVisualDuplicateScreen(
                  photos: photos,
                  onMediaChanged: onMediaChanged,
                  onRefresh: onRefresh,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ======================================================
// EXACT DUPLICATE PHOTO DETECTOR - SHA-256
// ======================================================

class ExactDuplicateGalleryScreen extends StatefulWidget {
  final List<AssetEntity> photos;
  final ValueChanged<List<AssetEntity>> onMediaChanged;
  final Future<List<AssetEntity>> Function() onRefresh;

  const ExactDuplicateGalleryScreen({
    super.key,
    required this.photos,
    required this.onMediaChanged,
    required this.onRefresh,
  });

  @override
  State<ExactDuplicateGalleryScreen> createState() =>
      _ExactDuplicateGalleryScreenState();
}

class _ExactDuplicateGalleryScreenState
    extends State<ExactDuplicateGalleryScreen> {
  late List<AssetEntity> photos;
  Map<String, List<AssetEntity>> duplicateGroups = {};
  final Set<String> selectedIds = {};

  bool isScanning = false;
  bool isDeleting = false;

  int scannedCount = 0;
  int totalCount = 0;
  int skippedCount = 0;

  String scanStatus = 'Ready to find duplicate photos';

  @override
  void initState() {
    super.initState();
    photos = List.from(widget.photos);
  }

  @override
  void didUpdateWidget(
    covariant ExactDuplicateGalleryScreen oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photos != widget.photos) {
      photos = List.from(widget.photos);
    }
  }

  int get duplicateGroupCount => duplicateGroups.length;

  int get extraCopyCount => duplicateGroups.values.fold(
        0,
        (total, group) => total + group.length - 1,
      );

  Future<String?> calculateFileHash(AssetEntity asset) async {
    try {
      final File? file = await asset.file;
      if (file == null || !await file.exists()) return null;

      final digest = await sha256.bind(file.openRead()).first;
      return digest.toString();
    } catch (_) {
      return null;
    }
  }

  Future<void> scanDuplicates() async {
    if (isScanning || photos.isEmpty) return;

    setState(() {
      isScanning = true;
      scannedCount = 0;
      skippedCount = 0;
      totalCount = photos.length;
      duplicateGroups.clear();
      selectedIds.clear();
      scanStatus = 'Preparing duplicate scan...';
    });

    try {
      final Map<String, List<AssetEntity>> hashGroups = {};

      for (final asset in photos) {
        if (!mounted) return;

        final hash = await calculateFileHash(asset);

        if (hash == null) {
          skippedCount++;
        } else {
          hashGroups.putIfAbsent(hash, () => []).add(asset);
        }

        scannedCount++;

        if (scannedCount % 5 == 0 || scannedCount == totalCount) {
          if (mounted) {
            setState(() {
              scanStatus =
                  'Checking $scannedCount of $totalCount photos...';
            });
          }
        }
      }

      final Map<String, List<AssetEntity>> found = {};

      for (final entry in hashGroups.entries) {
        if (entry.value.length > 1) {
          entry.value.sort(
            (a, b) => b.createDateTime.compareTo(a.createDateTime),
          );
          found[entry.key] = entry.value;
        }
      }

      if (!mounted) return;

      setState(() {
        duplicateGroups = found;
        scanStatus = found.isEmpty
            ? 'No exact duplicate photos found'
            : 'Duplicate scan completed';
      });
    } catch (e) {
      if (mounted) {
        setState(() => scanStatus = 'Scan failed: $e');
      }
    } finally {
      if (mounted) setState(() => isScanning = false);
    }
  }

  void toggleDuplicate(AssetEntity asset) {
    setState(() {
      if (selectedIds.contains(asset.id)) {
        selectedIds.remove(asset.id);
      } else {
        selectedIds.add(asset.id);
      }
    });
  }

  void selectRecommendedExtras() {
    setState(() {
      selectedIds.clear();
      for (final group in duplicateGroups.values) {
        for (final asset in group.skip(1)) {
          selectedIds.add(asset.id);
        }
      }
    });
  }

  void clearSelection() {
    setState(() => selectedIds.clear());
  }

  Future<void> deleteSelectedDuplicates() async {
    if (selectedIds.isEmpty || isDeleting) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete selected duplicates?'),
        content: Text(
          'You selected ${selectedIds.length} photo(s).\n\n'
          'This action will request permission to delete them '
          'from your device gallery.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => isDeleting = true);

    try {
      final ids = selectedIds.toList();
      final deletedIds =
          await PhotoManager.editor.deleteWithIds(ids);

      if (!mounted) return;

      setState(() {
        photos.removeWhere((asset) => deletedIds.contains(asset.id));
        selectedIds.clear();

        final updatedGroups = <String, List<AssetEntity>>{};

        for (final entry in duplicateGroups.entries) {
          final remaining = entry.value
              .where((asset) => !deletedIds.contains(asset.id))
              .toList();

          if (remaining.length > 1) {
            updatedGroups[entry.key] = remaining;
          }
        }

        duplicateGroups = updatedGroups;
        scanStatus = '${deletedIds.length} photo(s) deleted';
      });

      widget.onMediaChanged(List<AssetEntity>.from(photos));

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${deletedIds.length} photo(s) deleted'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Delete failed: $e')),
      );
    } finally {
      if (mounted) setState(() => isDeleting = false);
    }
  }

  Future<void> refreshPhotos() async {
    if (isScanning) return;

    try {
      final refreshed = await widget.onRefresh();
      final refreshedPhotos = refreshed
          .where((asset) => asset.type == AssetType.image)
          .toList();

      if (!mounted) return;

      setState(() {
        photos = refreshedPhotos;
        duplicateGroups.clear();
        selectedIds.clear();
        scannedCount = 0;
        scanStatus = 'Gallery refreshed. Scan again to find duplicates.';
      });

      widget.onMediaChanged(List<AssetEntity>.from(photos));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Refresh failed: $e')),
      );
    }
  }

  Widget buildDuplicateGroup(
    String hash,
    List<AssetEntity> group,
    int groupNumber,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: jarvisSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Duplicate Group $groupNumber',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
              Text(
                '${group.length} copies',
                style: const TextStyle(color: jarvisBrightBlue),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 150,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: group.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final asset = group[index];
                final selected = selectedIds.contains(asset.id);
                final isRecommended = index == 0;

                return GestureDetector(
                  onTap: () => toggleDuplicate(asset),
                  child: SizedBox(
                    width: 115,
                    child: Column(
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: MediaThumbnail(asset: asset),
                              ),
                              if (selected)
                                Container(
                                  decoration: BoxDecoration(
                                    color: jarvisBlue.withOpacity(0.35),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: jarvisBrightBlue,
                                      width: 3,
                                    ),
                                  ),
                                  child: const Align(
                                    alignment: Alignment.topRight,
                                    child: Padding(
                                      padding: EdgeInsets.all(5),
                                      child: Icon(
                                        Icons.check_circle,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          isRecommended ? 'KEEP COPY' : 'DUPLICATE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: isRecommended
                                ? Colors.greenAccent
                                : Colors.orangeAccent,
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
            'SHA-256: ${hash.substring(0, 16)}...',
            style: const TextStyle(
              fontSize: 10,
              color: Colors.white38,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 10),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Exact Duplicate Detector',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Refresh photos',
                onPressed: isScanning ? null : refreshPhotos,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: StatCard(
                  title: 'Groups',
                  count: duplicateGroupCount,
                  icon: Icons.copy_all,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: StatCard(
                  title: 'Extra Copies',
                  count: extraCopyCount,
                  icon: Icons.photo_library,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: jarvisSurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Exact Duplicate Scan',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Compares photo file contents using SHA-256. '
                  'Only identical files are grouped.',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 12),
                if (isScanning) ...[
                  LinearProgressIndicator(
                    value: totalCount == 0
                        ? null
                        : scannedCount / totalCount,
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  scanStatus,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                  ),
                ),
                if (skippedCount > 0) ...[
                  const SizedBox(height: 6),
                  Text(
                    '$skippedCount file(s) could not be checked',
                    style: const TextStyle(
                      color: Colors.orangeAccent,
                      fontSize: 12,
                    ),
                  ),
                ],
                if (!isScanning) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: photos.isEmpty ? null : scanDuplicates,
                      icon: const Icon(Icons.fingerprint),
                      label: const Text('Find Duplicate Photos'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (duplicateGroups.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${selectedIds.length} selected',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
                TextButton(
                  onPressed: selectRecommendedExtras,
                  child: const Text('Select extras'),
                ),
                TextButton(
                  onPressed: clearSelection,
                  child: const Text('Clear'),
                ),
              ],
            ),
          ),
        Expanded(
          child: duplicateGroups.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isScanning
                              ? Icons.fingerprint
                              : Icons.find_in_page_outlined,
                          size: 55,
                          color: jarvisBrightBlue,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          isScanning
                              ? 'Scanning photos...'
                              : 'No duplicate results yet',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${photos.length} photos available for scanning',
                          style: const TextStyle(
                            color: Colors.white38,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                  children: [
                    for (int i = 0; i < duplicateGroups.length; i++)
                      buildDuplicateGroup(
                        duplicateGroups.keys.elementAt(i),
                        duplicateGroups.values.elementAt(i),
                        i + 1,
                      ),
                  ],
                ),
        ),
        if (selectedIds.isNotEmpty)
          SafeArea(
            top: false,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                color: jarvisSurface,
                border: Border(
                  top: BorderSide(color: Colors.white12),
                ),
              ),
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.all(14),
                ),
                onPressed:
                    isDeleting ? null : deleteSelectedDuplicates,
                icon: isDeleting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(Icons.delete_outline),
                label: Text(
                  isDeleting
                      ? 'Deleting...'
                      : 'Delete ${selectedIds.length} selected',
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ======================================================
// SMART STORAGE ANALYZER
// ======================================================

class StorageAnalyzerScreen extends StatefulWidget {
  final List<AssetEntity> media;
  final ValueChanged<List<AssetEntity>> onMediaChanged;
  final Future<List<AssetEntity>> Function() onRefresh;

  const StorageAnalyzerScreen({
    super.key,
    required this.media,
    required this.onMediaChanged,
    required this.onRefresh,
  });

  @override
  State<StorageAnalyzerScreen> createState() =>
      _StorageAnalyzerScreenState();
}

class _StorageAnalyzerScreenState extends State<StorageAnalyzerScreen> {
  late List<AssetEntity> media;

  final Map<String, int> fileSizes = {};
  final Set<String> selectedIds = {};

  bool isScanning = false;
  bool isDeleting = false;
  bool hasScannedSizes = false;

  int scannedCount = 0;
  int totalCount = 0;
  int skippedCount = 0;

  static const int largeFileLimit = 50 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    media = List.from(widget.media);
  }

  @override
  void didUpdateWidget(covariant StorageAnalyzerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.media != widget.media) {
      media = List.from(widget.media);
      final validIds = media.map((asset) => asset.id).toSet();
      selectedIds.removeWhere((id) => !validIds.contains(id));
    }
  }

  int get photoCount =>
      media.where((asset) => asset.type == AssetType.image).length;

  int get videoCount =>
      media.where((asset) => asset.type == AssetType.video).length;

  int get totalSize =>
      fileSizes.values.fold(0, (total, size) => total + size);

  int get largeFileCount =>
      fileSizes.values.where((size) => size >= largeFileLimit).length;

  int get oldMediaCount {
    final cutoff = DateTime.now().subtract(
      const Duration(days: 365),
    );
    return media
        .where((asset) => asset.createDateTime.isBefore(cutoff))
        .length;
  }

  String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  Future<void> scanStorage() async {
    if (isScanning || media.isEmpty) return;

    setState(() {
      isScanning = true;
      scannedCount = 0;
      totalCount = media.length;
      skippedCount = 0;
      fileSizes.clear();
      selectedIds.clear();
      hasScannedSizes = false;
    });

    try {
      for (final asset in media) {
        if (!mounted) return;

        try {
          final file = await asset.file;
          if (file != null && await file.exists()) {
            final size = await file.length();
            if (mounted) fileSizes[asset.id] = size;
          } else {
            skippedCount++;
          }
        } catch (_) {
          skippedCount++;
        }

        scannedCount++;
        if (mounted) setState(() {});
      }

      if (!mounted) return;

      setState(() => hasScannedSizes = true);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Storage scan completed. ${fileSizes.length} files checked.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Storage scan failed: $e')),
      );
    } finally {
      if (mounted) setState(() => isScanning = false);
    }
  }

  Future<void> refreshStorage() async {
    if (isScanning || isDeleting) return;

    try {
      final refreshed = await widget.onRefresh();
      if (!mounted) return;

      setState(() {
        media = List.from(refreshed);
        fileSizes.clear();
        selectedIds.clear();
        hasScannedSizes = false;
        scannedCount = 0;
        skippedCount = 0;
      });

      widget.onMediaChanged(List<AssetEntity>.from(media));

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Gallery refreshed. Scan storage again.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Refresh failed: $e')),
      );
    }
  }

  List<AssetEntity> getMediaForTab(int tabIndex) {
    final result = List<AssetEntity>.from(media);

    if (tabIndex == 1) {
      result.removeWhere((asset) {
        final size = fileSizes[asset.id];
        return size == null || size < largeFileLimit;
      });
      result.sort(
        (a, b) => (fileSizes[b.id] ?? 0).compareTo(
          fileSizes[a.id] ?? 0,
        ),
      );
    } else if (tabIndex == 2) {
      final cutoff = DateTime.now().subtract(
        const Duration(days: 365),
      );
      result.removeWhere(
        (asset) => !asset.createDateTime.isBefore(cutoff),
      );
      result.sort(
        (a, b) => a.createDateTime.compareTo(b.createDateTime),
      );
    } else {
      result.sort(
        (a, b) => (fileSizes[b.id] ?? 0).compareTo(
          fileSizes[a.id] ?? 0,
        ),
      );
    }

    return result;
  }

  void toggleSelection(AssetEntity asset) {
    setState(() {
      if (selectedIds.contains(asset.id)) {
        selectedIds.remove(asset.id);
      } else {
        selectedIds.add(asset.id);
      }
    });
  }

  void selectVisible(List<AssetEntity> visible) {
    setState(() {
      final allSelected = visible.isNotEmpty &&
          visible.every((asset) => selectedIds.contains(asset.id));

      if (allSelected) {
        for (final asset in visible) {
          selectedIds.remove(asset.id);
        }
      } else {
        selectedIds.addAll(visible.map((asset) => asset.id));
      }
    });
  }

  Future<void> deleteSelected() async {
    if (selectedIds.isEmpty || isDeleting) return;

    final selectedCount = selectedIds.length;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete selected media?'),
        content: Text(
          'You selected $selectedCount file(s).\n\n'
          'They will be removed from your device gallery '
          'after Android permission is granted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => isDeleting = true);

    try {
      final ids = selectedIds.toList();
      final deletedIds =
          await PhotoManager.editor.deleteWithIds(ids);

      if (!mounted) return;

      setState(() {
        media.removeWhere((asset) => deletedIds.contains(asset.id));
        for (final id in deletedIds) {
          fileSizes.remove(id);
        }
        selectedIds.clear();
      });

      widget.onMediaChanged(List<AssetEntity>.from(media));

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${deletedIds.length} file(s) deleted'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Delete failed: $e')),
      );
    } finally {
      if (mounted) setState(() => isDeleting = false);
    }
  }

  Widget buildSummaryCard({
    required String title,
    required String value,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: jarvisSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: jarvisBrightBlue, size: 24),
          const SizedBox(height: 10),
          Text(
            value,
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            title,
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  Widget buildMediaList(List<AssetEntity> visible) {
    if (!hasScannedSizes && !isScanning) {
      return const Center(
        child: Text(
          'Scan storage to calculate file sizes.',
          style: TextStyle(color: Colors.white54),
        ),
      );
    }

    if (visible.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.search_off,
              size: 48,
              color: Colors.white38,
            ),
            const SizedBox(height: 10),
            Text(
              isScanning
                  ? 'Scanning media...'
                  : 'No matching media found',
              style: const TextStyle(color: Colors.white54),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
      itemCount: visible.length,
      itemBuilder: (context, index) {
        final asset = visible[index];
        final size = fileSizes[asset.id];
        final selected = selectedIds.contains(asset.id);

        return Container(
          margin: const EdgeInsets.only(bottom: 9),
          decoration: BoxDecoration(
            color: jarvisSurface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? jarvisBlue : Colors.white10,
            ),
          ),
          child: ListTile(
            onTap: () => toggleSelection(asset),
            leading: SizedBox(
              width: 55,
              height: 55,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MediaThumbnail(asset: asset),
                  if (asset.type == AssetType.video)
                    const Align(
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.play_circle_fill,
                        color: Colors.white,
                      ),
                    ),
                ],
              ),
            ),
            title: Text(
              asset.title ?? 'Unknown file',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${asset.type == AssetType.video ? 'Video' : 'Photo'}'
              ' • ${asset.createDateTime.toString().split('.').first}'
              '\n${size == null ? 'Size unavailable' : formatBytes(size)}',
              style: const TextStyle(
                color: Colors.white54,
                fontSize: 11,
              ),
            ),
            isThreeLine: true,
            trailing: Checkbox(
              value: selected,
              activeColor: jarvisBlue,
              onChanged: (_) => toggleSelection(asset),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Builder(
        builder: (context) {
          final tabController = DefaultTabController.of(context);

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 12, 10),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Smart Storage Analyzer',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh gallery',
                      onPressed: isScanning || isDeleting
                          ? null
                          : refreshStorage,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: buildSummaryCard(
                        title: 'Photos',
                        value: photoCount.toString(),
                        icon: Icons.photo_library,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: buildSummaryCard(
                        title: 'Videos',
                        value: videoCount.toString(),
                        icon: Icons.video_library,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: buildSummaryCard(
                        title: 'Media Size',
                        value: hasScannedSizes
                            ? formatBytes(totalSize)
                            : '--',
                        icon: Icons.storage,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(13),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: jarvisSurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Storage Analysis',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        isScanning
                            ? 'Checking $scannedCount of $totalCount files...'
                            : hasScannedSizes
                                ? 'Scan completed. '
                                    '${fileSizes.length} files measured.'
                                : 'Analyze your gallery to find large '
                                    'files and older media.',
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                        ),
                      ),
                      if (isScanning) ...[
                        const SizedBox(height: 12),
                        LinearProgressIndicator(
                          value: totalCount == 0
                              ? null
                              : scannedCount / totalCount,
                        ),
                      ],
                      if (skippedCount > 0 && !isScanning) ...[
                        const SizedBox(height: 6),
                        Text(
                          '$skippedCount file(s) could not be measured.',
                          style: const TextStyle(
                            color: Colors.orangeAccent,
                            fontSize: 11,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: isScanning || media.isEmpty
                              ? null
                              : scanStorage,
                          icon: isScanning
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.analytics_outlined),
                          label: Text(
                            isScanning
                                ? 'Analyzing...'
                                : hasScannedSizes
                                    ? 'Scan Again'
                                    : 'Analyze Storage',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (hasScannedSizes) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Large files: $largeFileCount',
                          style: const TextStyle(
                            color: Colors.orangeAccent,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      Text(
                        'Older than 1 year: $oldMediaCount',
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
              const TabBar(
                tabs: [
                  Tab(text: 'All Media'),
                  Tab(text: 'Large Files'),
                  Tab(text: 'Old Media'),
                ],
              ),
              if (selectedIds.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 5,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${selectedIds.length} selected',
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() => selectedIds.clear());
                        },
                        child: const Text('Clear'),
                      ),
                      TextButton(
                        onPressed: () => selectVisible(
                          getMediaForTab(tabController.index),
                        ),
                        child: const Text('Select visible'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: TabBarView(
                  children: [
                    buildMediaList(getMediaForTab(0)),
                    buildMediaList(getMediaForTab(1)),
                    buildMediaList(getMediaForTab(2)),
                  ],
                ),
              ),
              if (selectedIds.isNotEmpty)
                SafeArea(
                  top: false,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(13),
                    decoration: const BoxDecoration(
                      color: jarvisSurface,
                      border: Border(
                        top: BorderSide(color: Colors.white12),
                      ),
                    ),
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.all(14),
                      ),
                      onPressed: isDeleting ? null : deleteSelected,
                      icon: isDeleting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                              ),
                            )
                          : const Icon(Icons.delete_outline),
                      label: Text(
                        isDeleting
                            ? 'Deleting...'
                            : 'Delete ${selectedIds.length} selected',
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

// ======================================================
// MEDIA THUMBNAIL
// ======================================================

class MediaThumbnail extends StatefulWidget {
  final AssetEntity asset;

  const MediaThumbnail({
    super.key,
    required this.asset,
  });

  @override
  State<MediaThumbnail> createState() => _MediaThumbnailState();
}

class _MediaThumbnailState extends State<MediaThumbnail> {
  late Future<Uint8List?> thumbnailFuture;

  @override
  void initState() {
    super.initState();
    loadThumbnail();
  }

  void loadThumbnail() {
    thumbnailFuture = widget.asset.thumbnailDataWithSize(
      const ThumbnailSize(400, 400),
      quality: 85,
      format: ThumbnailFormat.jpeg,
    );
  }

  @override
  void didUpdateWidget(covariant MediaThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset.id != widget.asset.id) {
      loadThumbnail();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: FutureBuilder<Uint8List?>(
        future: thumbnailFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return Container(
              color: const Color(0xFF172438),
              child: const Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            );
          }

          if (snapshot.hasError ||
              snapshot.data == null ||
              snapshot.data!.isEmpty) {
            return Container(
              color: const Color(0xFF172438),
              child: const Center(
                child: Icon(
                  Icons.broken_image_outlined,
                  color: Colors.white38,
                  size: 35,
                ),
              ),
            );
          }

          return Image.memory(
            snapshot.data!,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) {
              return const Center(child: Icon(Icons.broken_image));
            },
          );
        },
      ),
    );
  }
}

// ======================================================
// FULL SCREEN PHOTO VIEWER
// ======================================================

class FullScreenPhotoViewer extends StatefulWidget {
  final List<AssetEntity> photos;
  final int initialIndex;

  const FullScreenPhotoViewer({
    super.key,
    required this.photos,
    required this.initialIndex,
  });

  @override
  State<FullScreenPhotoViewer> createState() =>
      _FullScreenPhotoViewerState();
}

class _FullScreenPhotoViewerState
    extends State<FullScreenPhotoViewer> {
  late PageController pageController;
  late int currentIndex;

  @override
  void initState() {
    super.initState();
    currentIndex = widget.initialIndex;
    pageController = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          PhotoViewGallery.builder(
            pageController: pageController,
            itemCount: widget.photos.length,
            onPageChanged: (index) {
              setState(() => currentIndex = index);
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
                initialScale: PhotoViewComputedScale.contained,
                heroAttributes: PhotoViewHeroAttributes(
                  tag: photo.id,
                ),
              );
            },
            loadingBuilder: (context, event) {
              return const Center(
                child: CircularProgressIndicator(),
              );
            },
            backgroundDecoration: const BoxDecoration(
              color: Colors.black,
            ),
          ),
          Positioned(
            top: 40,
            left: 15,
            child: SafeArea(
              child: IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(
                  Icons.close,
                  color: Colors.white,
                  size: 30,
                ),
              ),
            ),
          ),
          Positioned(
            top: 55,
            right: 20,
            child: Text(
              '${currentIndex + 1} / ${widget.photos.length}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ======================================================
// FEATURE PLACEHOLDER
// ======================================================

class FeaturePlaceholder extends StatelessWidget {
  final String title;

  const FeaturePlaceholder({
    super.key,
    required this.title,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.construction,
            size: 60,
            color: jarvisBrightBlue,
          ),
          const SizedBox(height: 15),
          Text(
            title,
            style: const TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'This module is under development.',
            style: TextStyle(color: Colors.white54),
          ),
        ],
      ),
    );
  }
}

// ======================================================
// STORAGE STATUS
// ======================================================

class StorageStatusCard extends StatefulWidget {
  const StorageStatusCard({super.key});

  @override
  State<StorageStatusCard> createState() => _StorageStatusCardState();
}

class _StorageStatusCardState extends State<StorageStatusCard> {
  static const channel = MethodChannel('jarvis/storage');

  late final Future<Map<String, int>?> storage =
      channel.invokeMapMethod<String, int>('getStorage');

  String gb(int bytes) => '${(bytes / 1000000000).toStringAsFixed(1)} GB';

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: FutureBuilder<Map<String, int>?>(
          future: storage,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Text('Could not read storage: ${snapshot.error}');
            }
            final data = snapshot.data;
            if (data == null) {
              return const Center(child: CircularProgressIndicator());
            }

            final total = data['total']!;
            final free = data['free']!;
            final used = total - free;
            final usedPercent = (used * 100 / total).round();

            return Column(
              children: [
                const Text(
                  'Storage Status',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 18),
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: used / total),
                  duration: const Duration(seconds: 1),
                  builder: (context, value, _) => SizedBox(
                    width: 170,
                    height: 170,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CircularProgressIndicator(
                          value: value,
                          strokeWidth: 14,
                          color: jarvisBrightBlue,
                          backgroundColor: const Color(0xFF16294A),
                        ),
                        Center(
                          child: Text(
                            '$usedPercent%\nUsed',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Used: ${gb(used)} ($usedPercent%)',
                  style: const TextStyle(color: jarvisBrightBlue),
                ),
                const SizedBox(height: 6),
                Text('Free: ${gb(free)} (${100 - usedPercent}%)'),
                const SizedBox(height: 6),
                Text('Total: ${gb(total)}',
                    style: const TextStyle(color: Colors.white54)),
              ],
            );
          },
        ),
      ),
    );
  }
}