
import 'package:photo_manager/photo_manager.dart';

class GalleryService {
  /// Request gallery permission.
  static Future<bool> requestPermission() async {
    final PermissionState permission =
        await PhotoManager.requestPermissionExtend();

    return permission.isAuth || permission.hasAccess;
  }

  /// Fetch photos and videos from the device.
  static Future<List<AssetEntity>> fetchMedia({
    int page = 0,
    int pageSize = 100,
  }) async {
    final PermissionState permission =
        await PhotoManager.requestPermissionExtend();

    if (!permission.isAuth && !permission.hasAccess) {
      return [];
    }

    final List<AssetPathEntity> albums =
        await PhotoManager.getAssetPathList(
      type: RequestType.common,
      onlyAll: true,
    );

    if (albums.isEmpty) return [];

    final AssetPathEntity recentAlbum = albums.first;

    return await recentAlbum.getAssetListPaged(
      page: page,
      size: pageSize,
    );
  }
}
