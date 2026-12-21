import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';
import 'google_drive_service.dart' show CloudFile;

/// OpenDrive cloud storage service using REST API.
class OpenDriveService {
  static final OpenDriveService _instance = OpenDriveService._internal();
  factory OpenDriveService() => _instance;
  OpenDriveService._internal();

  static const _kAccessTokenKey = 'opendrive_access_token';
  static const _kRefreshTokenKey = 'opendrive_refresh_token';
  static const _kApiKeyKey = 'opendrive_api_key';
  static const _kExpiryKey = 'opendrive_token_expiry';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();

  String? _apiKey;
  String? _accessToken;
  String? _refreshToken;
  DateTime? _tokenExpiry;
  bool _isConnected = false;

  bool get isConnected => _isConnected;
  String? get savedApiKey => _apiKey;

  /// Load saved config.
  Future<void> loadConfig() async {
    _apiKey = await _secureStorage.read(key: _kApiKeyKey);
    _accessToken = await _secureStorage.read(key: _kAccessTokenKey);
    _refreshToken = await _secureStorage.read(key: _kRefreshTokenKey);
    final expiryMs = await _secureStorage.read(key: _kExpiryKey);
    if (expiryMs != null) {
      _tokenExpiry = DateTime.fromMillisecondsSinceEpoch(int.parse(expiryMs));
    }

    if (_accessToken != null && _tokenExpiry != null) {
      if (DateTime.now().isBefore(_tokenExpiry!)) {
        _isConnected = true;
      } else if (_refreshToken != null) {
        await _refreshAccessToken();
      }
    }
  }

  /// Save API key.
  Future<void> saveApiKey(String apiKey) async {
    _apiKey = apiKey;
    await _secureStorage.write(key: _kApiKeyKey, value: apiKey);
  }

  /// Connect using OAuth2 with API key (localhost loopback).
  Future<bool> connect({String? apiKey}) async {
    final key = apiKey ?? _apiKey;
    if (key == null || key.isEmpty) return false;

    // ── Step 1: bind a free local port ──────────────────────────────
    HttpServer? server;
    int port;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      port = server.port;
    } catch (e) {
      debugPrint('OpenDrive: failed to bind loopback server — $e');
      return false;
    }

    final redirectUri = 'http://localhost:$port';

    // ── Step 2: open browser ─────────────────────────────────────────
    final authUrl = Uri.parse(
      'https://dev.opendrive.com/oauth2/authorize'
      '?client_id=$key'
      '&response_type=code'
      '&redirect_uri=${Uri.encodeComponent(redirectUri)}',
    );

    try {
      if (!await launchUrl(authUrl, mode: LaunchMode.externalApplication)) {
        await server.close(force: true);
        return false;
      }
    } catch (e) {
      debugPrint('OpenDrive: could not launch browser — $e');
      await server.close(force: true);
      return false;
    }

    // ── Step 3: wait for the loopback callback ───────────────────────
    String? code;
    try {
      final request = await server.first.timeout(const Duration(minutes: 5));
      final params = request.uri.queryParameters;
      code = params['code'];
      final error = params['error'];

      final body = error != null
          ? '<html><body style="font-family:sans-serif;text-align:center;margin-top:60px">'
              '<h2>❌ OpenDrive Authorization Failed</h2>'
              '<p>$error — ${params['error_description'] ?? ''}</p>'
              '<p>You may close this tab and return to SwordForge.</p>'
              '</body></html>'
          : '<html><body style="font-family:sans-serif;text-align:center;margin-top:60px">'
              '<h2>✅ Connected to OpenDrive</h2>'
              '<p>You may close this tab and return to SwordForge.</p>'
              '</body></html>';
              
      request.response
        ..statusCode = 200
        ..headers.contentType = ContentType.html
        ..write(body);
      await request.response.close();

      if (error != null || code == null) {
        debugPrint('OpenDrive OAuth callback error: error=$error');
        return false;
      }
    } on TimeoutException {
      debugPrint('OpenDrive: loopback server timed out');
      return false;
    } catch (e) {
      debugPrint('OpenDrive: loopback server error — $e');
      return false;
    } finally {
      await server.close(force: true);
    }

    // ── Step 4: exchange code for tokens ────────────────────────────
    return exchangeCode(code, redirectUri: redirectUri);
  }

  /// Exchange auth code for tokens.
  Future<bool> exchangeCode(String authCode, {String redirectUri = 'storagesfm://opendrive-callback'}) async {
    if (_apiKey == null) return false;

    try {
      final response = await http.post(
        Uri.parse('https://dev.opendrive.com/oauth2/token'),
        body: {
          'code': authCode,
          'grant_type': 'authorization_code',
          'client_id': _apiKey!,
          'redirect_uri': redirectUri,
        },
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final data = json.decode(response.body) as Map<String, dynamic>;
        _accessToken = data['access_token'] as String?;
        _refreshToken = data['refresh_token'] as String?;
        final expiresIn = data['expires_in'] as int? ?? 3600;
        _tokenExpiry = DateTime.now().add(Duration(seconds: expiresIn));
        _isConnected = true;

        await _secureStorage.write(key: _kAccessTokenKey, value: _accessToken!);
        if (_refreshToken != null) {
          await _secureStorage.write(
            key: _kRefreshTokenKey,
            value: _refreshToken!,
          );
        }
        await _secureStorage.write(
          key: _kExpiryKey,
          value: _tokenExpiry!.millisecondsSinceEpoch.toString(),
        );
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('OpenDrive exchangeCode error: $e');
      return false;
    }
  }

  /// Refresh access token.
  Future<bool> _refreshAccessToken() async {
    if (_refreshToken == null || _apiKey == null) return false;

    try {
      final response = await http.post(
        Uri.parse('https://dev.opendrive.com/oauth2/token'),
        body: {
          'grant_type': 'refresh_token',
          'refresh_token': _refreshToken!,
          'client_id': _apiKey!,
        },
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final data = json.decode(response.body) as Map<String, dynamic>;
        _accessToken = data['access_token'] as String?;
        final expiresIn = data['expires_in'] as int? ?? 3600;
        _tokenExpiry = DateTime.now().add(Duration(seconds: expiresIn));

        await _secureStorage.write(key: _kAccessTokenKey, value: _accessToken!);
        await _secureStorage.write(
          key: _kExpiryKey,
          value: _tokenExpiry!.millisecondsSinceEpoch.toString(),
        );
        _isConnected = true;
        return true;
      }
      _isConnected = false;
      return false;
    } catch (e) {
      _isConnected = false;
      return false;
    }
  }

  /// Ensure valid token.
  Future<bool> _ensureToken() async {
    if (_accessToken == null) return false;
    if (_tokenExpiry != null && DateTime.now().isAfter(_tokenExpiry!)) {
      return await _refreshAccessToken();
    }
    return true;
  }

  /// List files in a folder.
  Future<List<CloudFile>> listFolder({String? folderId}) async {
    if (!await _ensureToken()) return [];

    try {
      final uri = folderId != null
          ? Uri.parse(
              'https://dev.opendrive.com/api/2/files?folder_id=$folderId',
            )
          : Uri.parse('https://dev.opendrive.com/api/2/files');

      final response = await http.get(
        uri,
        headers: {'Authorization': 'Bearer $_accessToken'},
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final data = json.decode(response.body) as Map<String, dynamic>;
        final files = data['files'] as List? ?? [];
        return files
            .map(
              (f) => CloudFile(
                id: (f['id'] ?? '').toString(),
                name: (f['name'] ?? 'Unknown').toString(),
                isDirectory: f['is_folder'] == true,
                size: f['size'] as int? ?? 0,
                modifiedTime: f['modified_at'] != null
                    ? DateTime.tryParse(f['modified_at'].toString())
                    : null,
                mimeType: (f['content_type'] ?? 'application/octet-stream').toString(),
              ),
            )
            .toList();
      }
      return [];
    } catch (e) {
      debugPrint('OpenDrive listFolder error: $e');
      return [];
    }
  }

  /// Create a folder.
  Future<String?> createFolder(String name, {String? parentFolderId}) async {
    if (!await _ensureToken()) return null;

    try {
      final response = await http.post(
        Uri.parse('https://dev.opendrive.com/api/2/files/folder'),
        headers: {
          'Authorization': 'Bearer $_accessToken',
          'Content-Type': 'application/json',
        },
        body: json.encode({
          'name': name,
          'parent_id': ?parentFolderId,
        }),
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = json.decode(response.body) as Map<String, dynamic>;
        return data['id']?.toString();
      }
      return null;
    } catch (e) {
      debugPrint('OpenDrive createFolder error: $e');
      return null;
    }
  }

  /// Delete a file/folder.
  Future<bool> delete(String fileId) async {
    if (!await _ensureToken()) return false;

    try {
      final response = await http.delete(
        Uri.parse('https://dev.opendrive.com/api/2/files/$fileId'),
        headers: {'Authorization': 'Bearer $_accessToken'},
      ).timeout(const Duration(seconds: 30));
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (e) {
      debugPrint('OpenDrive delete error: $e');
      return false;
    }
  }

  /// Rename a file.
  Future<bool> rename(String fileId, String newName) async {
    if (!await _ensureToken()) return false;

    try {
      final response = await http.put(
        Uri.parse('https://dev.opendrive.com/api/2/files/$fileId'),
        headers: {
          'Authorization': 'Bearer $_accessToken',
          'Content-Type': 'application/json',
        },
        body: json.encode({'name': newName}),
      ).timeout(const Duration(seconds: 30));
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('OpenDrive rename error: $e');
      return false;
    }
  }

  /// Get download URL.
  Future<String?> getDownloadUrl(String fileId) async {
    if (!await _ensureToken()) return null;

    try {
      final response = await http.get(
        Uri.parse('https://dev.opendrive.com/api/2/files/$fileId/download'),
        headers: {'Authorization': 'Bearer $_accessToken'},
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final data = json.decode(response.body) as Map<String, dynamic>;
        return data['url'] as String?;
      }
      return null;
    } catch (e) {
      debugPrint('OpenDrive getDownloadUrl error: $e');
      return null;
    }
  }

  /// Upload a local file to OpenDrive.
  Future<CloudFile?> uploadFile(String localPath, String remoteName) async {
    if (!await _ensureToken()) return null;

    try {
      final file = File(localPath);
      final bytes = await file.readAsBytes();
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('https://dev.opendrive.com/api/2/files/upload'),
      );
      request.headers['Authorization'] = 'Bearer $_accessToken';
      request.files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: remoteName),
      );

      final response = await request.send().timeout(const Duration(seconds: 120));
      if (response.statusCode == 200 || response.statusCode == 201) {
        final body = await response.stream.bytesToString();
        final data = json.decode(body) as Map<String, dynamic>;
        return CloudFile(
          id: (data['id'] ?? '').toString(),
          name: (data['name'] ?? remoteName).toString(),
          isDirectory: false,
          size: data['size'] as int? ?? bytes.length,
        );
      }
      return null;
    } catch (e) {
      debugPrint('OpenDrive uploadFile error: $e');
      return null;
    }
  }

  /// Disconnect.
  Future<void> disconnect() async {
    _accessToken = null;
    _refreshToken = null;
    _tokenExpiry = null;
    _isConnected = false;
    await _secureStorage.delete(key: _kAccessTokenKey);
    await _secureStorage.delete(key: _kRefreshTokenKey);
    await _secureStorage.delete(key: _kExpiryKey);
  }
}
