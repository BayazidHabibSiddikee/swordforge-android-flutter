import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:google_sign_in/google_sign_in.dart';
import '../utils/auth_constants.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';

/// Shared cloud file metadata used by Google Drive, Dropbox, and OpenDrive.
class CloudFile {
  final String id;
  final String name;
  final bool isDirectory;
  final int size;
  final DateTime? modifiedTime;
  final String mimeType;
  final String? parentPath;

  const CloudFile({
    required this.id,
    required this.name,
    required this.isDirectory,
    this.size = 0,
    this.modifiedTime,
    this.mimeType = 'application/octet-stream',
    this.parentPath,
  });

  String get path => parentPath != null ? '$parentPath/$name' : '/$name';

  String get extension => p.extension(name).toLowerCase();

  IconData get icon {
    if (isDirectory) return Icons.folder;
    final ext = extension;
    if (const ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.svg'].contains(ext)) {
      return Icons.image;
    }
    if (const ['.mp4', '.mkv', '.mov', '.avi', '.webm'].contains(ext)) {
      return Icons.movie;
    }
    if (const ['.mp3', '.flac', '.wav', '.ogg', '.m4a', '.opus'].contains(ext)) {
      return Icons.music_note;
    }
    if (ext == '.pdf') return Icons.picture_as_pdf;
    if (const ['.zip', '.tar', '.gz', '.xz', '.7z', '.rar'].contains(ext)) {
      return Icons.archive;
    }
    if (const ['.docx', '.doc', '.odt', '.rtf'].contains(ext)) {
      return Icons.article;
    }
    if (const ['.xlsx', '.xls', '.csv'].contains(ext)) {
      return Icons.table_chart;
    }
    if (const ['.pptx', '.ppt', '.key'].contains(ext)) {
      return Icons.slideshow;
    }
    if (const ['.txt', '.md', '.json', '.yaml', '.xml', '.html', '.js', '.dart', '.py'].contains(ext)) {
      return Icons.description;
    }
    if (ext == '.apk') return Icons.android;
    return Icons.insert_drive_file;
  }

  Color get iconColor {
    if (isDirectory) return const Color(0xFF61AFEF); // Cyan
    final ext = extension;
    if (const ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.svg'].contains(ext)) {
      return const Color(0xFFE5C07B); // Amber
    }
    if (const ['.mp4', '.mkv', '.mov', '.avi', '.webm'].contains(ext)) {
      return const Color(0xFFC678DD); // Purple
    }
    if (const ['.mp3', '.flac', '.wav', '.ogg', '.m4a', '.opus'].contains(ext)) {
      return const Color(0xFFC678DD); // Purple
    }
    if (ext == '.pdf') return const Color(0xFFE06C75); // Red
    if (const ['.zip', '.tar', '.gz', '.xz', '.7z', '.rar'].contains(ext)) {
      return const Color(0xFF98C379); // Green
    }
    if (const ['.docx', '.doc', '.odt', '.rtf'].contains(ext)) {
      return const Color(0xFF61AFEF); // Blue
    }
    if (const ['.xlsx', '.xls', '.csv'].contains(ext)) {
      return const Color(0xFF98C379); // Green
    }
    if (const ['.pptx', '.ppt', '.key'].contains(ext)) {
      return const Color(0xFFD19A66); // Orange
    }
    if (const ['.txt', '.md', '.json', '.yaml', '.xml', '.html', '.js', '.dart', '.py'].contains(ext)) {
      return const Color(0xFF98C379); // Green
    }
    return const Color(0xFFABB2BF); // Dim FG
  }
}

/// Google Drive service using [GoogleSignIn] + [drive.DriveApi].
class GoogleDriveService {
  static final GoogleDriveService _instance = GoogleDriveService._internal();
  factory GoogleDriveService() => _instance;
  GoogleDriveService._internal();

  static const _kClientIdKey = 'swordfm_gdrive_client_id';
  static const _kScopeKey = 'swordfm_gdrive_scope';
  static const _kConnectedKey = 'swordfm_gdrive_connected';
  static const _kUserEmailKey = 'swordfm_gdrive_user_email';
  static const _kUserNameKey = 'swordfm_gdrive_user_name';

  GoogleSignIn? _googleSignIn;
  drive.DriveApi? _driveApi;
  String? _clientId;
  String? _scope;
  String? _userEmail;
  String? _userName;
  String? _lastError;
  bool _isConnected = false;

  bool get isConnected => _isConnected;
  String? get savedClientId => _clientId;
  String? get savedScope => _scope;
  String? get userEmail => _userEmail;
  String? get userName => _userName;
  String? get lastError => _lastError;

  Future<void> loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    _clientId = prefs.getString(_kClientIdKey);
    _scope = prefs.getString(_kScopeKey);
    final wasConnected = prefs.getBool(_kConnectedKey) ?? false;
    _userEmail = prefs.getString(_kUserEmailKey);
    _userName = prefs.getString(_kUserNameKey);

    if (wasConnected) {
      await connectSilently();
    }
  }

  Future<void> saveConfig(String clientId, String scope) async {
    _clientId = clientId;
    _scope = scope;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kClientIdKey, clientId);
    await prefs.setString(_kScopeKey, scope);
  }

  Future<bool> connectSilently() async {
    final activeScope = _scope ?? drive.DriveApi.driveReadonlyScope;
    try {
      _googleSignIn ??= GoogleSignIn(
        clientId: _clientId,
        serverClientId: AuthConstants.serverClientId,
        scopes: [activeScope],
      );

      final account = await _googleSignIn!.signInSilently(suppressErrors: true);
      if (account == null) {
        _isConnected = false;
        return false;
      }

      final client = await _googleSignIn!.authenticatedClient();
      if (client == null) {
        _isConnected = false;
        return false;
      }

      _driveApi = drive.DriveApi(client);
      _isConnected = true;
      _userEmail = account.email;
      _userName = account.displayName;

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kConnectedKey, true);
      await prefs.setString(_kUserEmailKey, account.email);
      if (account.displayName != null) {
        await prefs.setString(_kUserNameKey, account.displayName!);
      }
      return true;
    } catch (e) {
      debugPrint('Google Drive silent connect error: $e');
      return false;
    }
  }

  Future<bool> connect({String? clientId, String? scope}) async {
    if (clientId != null && clientId.isNotEmpty) _clientId = clientId;
    if (scope != null && scope.isNotEmpty) _scope = scope;

    final activeScope = _scope ?? drive.DriveApi.driveReadonlyScope;

    _lastError = null;
    try {
      _googleSignIn = GoogleSignIn(
        clientId: _clientId,
        serverClientId: AuthConstants.serverClientId,
        scopes: [activeScope],
      );

      GoogleSignInAccount? account;
      try {
        account = await _googleSignIn!.signInSilently(suppressErrors: true);
      } catch (_) {}
      try {
        account ??= await _googleSignIn!.signIn();
      } catch (e) {
        debugPrint('Google Drive signIn dialog error: $e');
        final str = e.toString();
        if (str.contains('7') || str.toLowerCase().contains('network')) {
          _lastError = 'Network error -- check your internet connection';
        } else if (str.contains('10') || str.contains('DEVELOPER_ERROR')) {
          _lastError = 'OAuth config error (SHA-1 / client ID mismatch in Google Console)';
        } else if (str.contains('12500')) {
          _lastError = 'Sign-in failed -- please check Google Play Services';
        } else {
          _lastError = 'Sign-in error: $e';
        }
        _isConnected = false;
        return false;
      }

      if (account == null) {
        _lastError = 'Sign-in cancelled or no Google account selected on device';
        return false;
      }

      final client = await _googleSignIn!.authenticatedClient();
      if (client == null) {
        _lastError = 'Failed to obtain authenticated Google client';
        return false;
      }

      _driveApi = drive.DriveApi(client);
      _isConnected = true;
      _userEmail = account.email;
      _userName = account.displayName;

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kConnectedKey, true);
      await prefs.setString(_kUserEmailKey, account.email);
      if (account.displayName != null) {
        await prefs.setString(_kUserNameKey, account.displayName!);
      }
      return true;
    } catch (e) {
      debugPrint('Google Drive connect error: $e');
      _lastError = e.toString();
      _isConnected = false;
      return false;
    }
  }

  Future<void> disconnect() async {
    try {
      await _googleSignIn?.signOut();
    } catch (_) {}
    _driveApi = null;
    _isConnected = false;
    _userEmail = null;
    _userName = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kConnectedKey, false);
    await prefs.remove(_kUserEmailKey);
    await prefs.remove(_kUserNameKey);
  }

  Future<drive.DriveApi?> _ensureApi() async {
    if (_driveApi != null && _isConnected) return _driveApi;
    final ok = await connectSilently();
    if (ok) return _driveApi;
    return null;
  }

  Future<List<CloudFile>> listFolder({String? folderId}) async {
    var api = await _ensureApi();
    if (api == null) return [];
    try {
      final q = folderId == null || folderId.isEmpty
          ? "'root' in parents and trashed = false"
          : "'$folderId' in parents and trashed = false";

      final result = await api.files.list(
        q: q,
        $fields: 'files(id,name,mimeType,size,modifiedTime,parents)',
        orderBy: 'folder,name',
        pageSize: 200,
      );

      return (result.files ?? []).map((f) {
        final isDir = f.mimeType == 'application/vnd.google-apps.folder';
        return CloudFile(
          id: f.id ?? '',
          name: f.name ?? 'Unknown',
          isDirectory: isDir,
          size: int.tryParse(f.size ?? '0') ?? 0,
          modifiedTime: f.modifiedTime,
          mimeType: f.mimeType ?? 'application/octet-stream',
        );
      }).toList();
    } catch (e) {
      debugPrint('GDrive listFolder error: $e');
      if (e.toString().contains('401') || e.toString().contains('auth') || e.toString().contains('token')) {
        final reconnected = await connectSilently();
        if (reconnected && _driveApi != null) {
          try {
            final q = folderId == null || folderId.isEmpty
                ? "'root' in parents and trashed = false"
                : "'$folderId' in parents and trashed = false";
            final retry = await _driveApi!.files.list(
              q: q,
              $fields: 'files(id,name,mimeType,size,modifiedTime,parents)',
              orderBy: 'folder,name',
              pageSize: 200,
            );
            return (retry.files ?? []).map((f) {
              final isDir = f.mimeType == 'application/vnd.google-apps.folder';
              return CloudFile(
                id: f.id ?? '',
                name: f.name ?? 'Unknown',
                isDirectory: isDir,
                size: int.tryParse(f.size ?? '0') ?? 0,
                modifiedTime: f.modifiedTime,
                mimeType: f.mimeType ?? 'application/octet-stream',
              );
            }).toList();
          } catch (_) {}
        }
      }
      return [];
    }
  }

  Future<String?> getFolderIdFromPath(String path) async {
    final api = await _ensureApi();
    if (api == null) return null;
    if (path == '/' || path.isEmpty) return 'root';

    final parts = path.split('/').where((p) => p.isNotEmpty).toList();
    String currentId = 'root';

    for (final part in parts) {
      final children = await listFolder(folderId: currentId);
      final match = children
          .where((f) => f.isDirectory && f.name == part)
          .toList();
      if (match.isEmpty) return null;
      currentId = match.first.id;
    }
    return currentId;
  }

  Future<String?> createFolder(String name, {String? parentFolderId}) async {
    final api = await _ensureApi();
    if (api == null) return null;
    try {
      final folder = drive.File()
        ..name = name
        ..mimeType = 'application/vnd.google-apps.folder'
        ..parents = [parentFolderId ?? 'root'];
      final created = await api.files.create(folder);
      return created.id;
    } catch (e) {
      debugPrint('GDrive createFolder error: $e');
      return null;
    }
  }

  Future<bool> delete(String fileId) async {
    final api = await _ensureApi();
    if (api == null) return false;
    try {
      await api.files.delete(fileId);
      return true;
    } catch (e) {
      debugPrint('GDrive delete error: $e');
      return false;
    }
  }

  Future<bool> rename(String fileId, String newName) async {
    final api = await _ensureApi();
    if (api == null) return false;
    try {
      final update = drive.File()..name = newName;
      await api.files.update(update, fileId);
      return true;
    } catch (e) {
      debugPrint('GDrive rename error: $e');
      return false;
    }
  }

  Future<String?> getDownloadUrl(String fileId) async {
    final api = await _ensureApi();
    if (api == null) return null;
    try {
      final file = await api.files.get(fileId) as drive.File;
      return file.webViewLink ?? file.webContentLink;
    } catch (e) {
      debugPrint('GDrive getDownloadUrl error: $e');
      return null;
    }
  }

  /// Downloads the file from Google Drive to the given local absolute [savePath].
  Future<bool> downloadFile(String fileId, String savePath, {String? mimeType}) async {
    final api = await _ensureApi();
    if (api == null) return false;
    try {
      drive.Media media;
      if (mimeType != null && mimeType.startsWith('application/vnd.google-apps.')) {
        // Map common Google Workspace types to export formats
        String exportMime = 'application/pdf';
        if (mimeType.contains('document')) exportMime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
        if (mimeType.contains('spreadsheet')) exportMime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
        if (mimeType.contains('presentation')) exportMime = 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
        
        media = await api.files.export(
          fileId,
          exportMime,
          downloadOptions: drive.DownloadOptions.fullMedia,
        ) as drive.Media;
      } else {
        media = await api.files.get(
          fileId,
          downloadOptions: drive.DownloadOptions.fullMedia,
        ) as drive.Media;
      }

      final file = File(savePath);
      final sink = file.openWrite();
      await media.stream.pipe(sink);
      await sink.close();
      return true;
    } catch (e) {
      debugPrint('GDrive downloadFile error: $e');
      if (e.toString().contains('401') || e.toString().contains('auth')) {
        final reconnected = await connectSilently();
        if (reconnected && _driveApi != null) {
          try {
            drive.Media media;
            if (mimeType != null && mimeType.startsWith('application/vnd.google-apps.')) {
              String exportMime = 'application/pdf';
              if (mimeType.contains('document')) exportMime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
              if (mimeType.contains('spreadsheet')) exportMime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
              if (mimeType.contains('presentation')) exportMime = 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
              media = await _driveApi!.files.export(
                fileId,
                exportMime,
                downloadOptions: drive.DownloadOptions.fullMedia,
              ) as drive.Media;
            } else {
              media = await _driveApi!.files.get(
                fileId,
                downloadOptions: drive.DownloadOptions.fullMedia,
              ) as drive.Media;
            }
            final file = File(savePath);
            final sink = file.openWrite();
            await media.stream.pipe(sink);
            await sink.close();
            return true;
          } catch (_) {}
        }
      }
      return false;
    }
  }

  Future<CloudFile?> uploadBytes(
    Uint8List data,
    String remoteName, {
    String? parentFolderId,
  }) async {
    final api = await _ensureApi();
    if (api == null) return null;
    try {
      final file = drive.File()
        ..name = remoteName
        ..parents = [parentFolderId ?? 'root'];

      final media = drive.Media(
        Stream.fromIterable([data]),
        data.length,
        contentType: 'application/octet-stream',
      );
      final created = await api.files.create(file, uploadMedia: media);
      return CloudFile(
        id: created.id ?? '',
        name: created.name ?? remoteName,
        isDirectory: false,
        size: int.tryParse(created.size ?? '0') ?? 0,
      );
    } catch (e) {
      debugPrint('GDrive uploadBytes error: $e');
      return null;
    }
  }

  Future<Map<String, int>> getStorageQuota() async {
    final api = await _ensureApi();
    if (api == null) return {};
    try {
      final about = await api.about.get($fields: 'user,storageQuota');
      final quota = about.storageQuota;
      return {
        'limit': int.tryParse(quota?.limit ?? '0') ?? 0,
        'usage': int.tryParse(quota?.usage ?? '0') ?? 0,
        'usageInDrive': int.tryParse(quota?.usageInDrive ?? '0') ?? 0,
      };
    } catch (e) {
      debugPrint('GDrive storageQuota error: $e');
      return {};
    }
  }
}
