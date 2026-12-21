import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:flutter/material.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import '../utils/file_utils.dart';
import '../theme/theme.dart';
import 'tls_cert_service.dart';

/// Maximum number of entries kept in the client-access log.
const int _kMaxAccessLog = 200;

/// Maximum allowed name length after sanitization.
const int _kMaxSafeNameLen = 255;

/// Auth/logout bodies are tiny; anything bigger is rejected.
const int _kMaxSmallBody = 4096;

/// How long a PIN-authenticated session stays valid.
const Duration _kSessionTtl = Duration(hours: 12);

class _Session {
  final String pin;
  final DateTime expires;
  _Session(this.pin, this.expires);
}

class _UploadTooLarge implements Exception {
  const _UploadTooLarge();
}

// ---------------------------------------------------------------------------
// mDNS / LAN discovery beacon
// ---------------------------------------------------------------------------

/// Advertises the share service on the LAN via:
///
/// 1. **mDNS** — one response packet to 224.0.0.251:5353 every 30 s with
///    PTR (`_http._tcp.local` → instance) plus SRV (host/port), TXT and A
///    (IPv4) records in the additional section, so a resolver can actually
///    reach the service (a bare PTR is not resolvable).
/// 2. **JSON UDP broadcast** on port 5350 to both 255.255.255.255 and the
///    directed /24 broadcast (limited broadcast alone is dropped on some
///    Android builds).
///
/// Socket failures are non-fatal; the other mechanism keeps working.
class _MdnsBeacon {
  static const _mdnsAddress = '224.0.0.251';
  static const _mdnsPort = 5353;
  static const _discoveryPort = 5350;
  static const _serviceName = 'SwordForge';
  static const _hostLabel = 'swordforge';
  static const _interval = Duration(seconds: 30);

  Timer? _timer;
  RawDatagramSocket? _mdnsSocket;
  RawDatagramSocket? _broadcastSocket;

  String? _serverIp;
  int _serverPort = 8080;
  String _scheme = 'http';

  Future<void> startWithInfo(
    String pin,
    String ip,
    int serverPort, {
    String scheme = 'http',
  }) async {
    _serverIp = ip;
    _serverPort = serverPort;
    _scheme = scheme;
    await start(pin);
  }

  Future<void> start(String pin) async {
    await stop();

    try {
      _mdnsSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        0,
        reuseAddress: true,
        reusePort: false,
      );
      _mdnsSocket!.multicastLoopback = false;
      _mdnsSocket!.joinMulticast(InternetAddress(_mdnsAddress));
    } catch (e) {
      debugPrint('[MdnsBeacon] mDNS socket init failed (non-fatal): $e');
      _mdnsSocket?.close();
      _mdnsSocket = null;
    }

    try {
      _broadcastSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        0,
        reuseAddress: true,
        reusePort: false,
      );
      _broadcastSocket!.broadcastEnabled = true;
    } catch (e) {
      debugPrint('[MdnsBeacon] Broadcast socket init failed (non-fatal): $e');
      _broadcastSocket?.close();
      _broadcastSocket = null;
    }

    _announce(pin);
    _timer = Timer.periodic(_interval, (_) => _announce(pin));
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    try {
      _mdnsSocket?.close();
    } catch (_) {}
    _mdnsSocket = null;
    try {
      _broadcastSocket?.close();
    } catch (_) {}
    _broadcastSocket = null;
  }

  void _announce(String pin) {
    _sendMdnsAnnouncement();
    _sendJsonBroadcast(pin);
  }

  void _sendMdnsAnnouncement() {
    if (_mdnsSocket == null) return;
    try {
      _mdnsSocket!.send(
        _buildMdnsPacket(),
        InternetAddress(_mdnsAddress),
        _mdnsPort,
      );
    } catch (e) {
      debugPrint('[MdnsBeacon] mDNS send error (non-fatal): $e');
    }
  }

  static Uint8List _encodeName(String name) {
    final out = BytesBuilder();
    for (final label in name.split('.')) {
      final bytes = utf8.encode(label);
      out.addByte(bytes.length);
      out.add(bytes);
    }
    out.addByte(0);
    return out.toBytes();
  }

  Uint8List _buildMdnsPacket() {
    final b = BytesBuilder();
    void u16(int v) {
      b.addByte((v >> 8) & 0xFF);
      b.addByte(v & 0xFF);
    }

    void u32(int v) {
      u16((v >> 16) & 0xFFFF);
      u16(v & 0xFFFF);
    }

    void record(Uint8List name, int type, int cls, Uint8List rdata) {
      b.add(name);
      u16(type);
      u16(cls);
      u32(120); // TTL
      u16(rdata.length);
      b.add(rdata);
    }

    final serviceType = _encodeName('_http._tcp.local');
    final instance = _encodeName('$_serviceName._http._tcp.local');
    final host = _encodeName('$_hostLabel.local');

    // SRV: priority, weight, port, target
    final srv = BytesBuilder()
      ..add([0, 0, 0, 0, (_serverPort >> 8) & 0xFF, _serverPort & 0xFF])
      ..add(host);

    // TXT: length-prefixed key=value strings
    final txt = BytesBuilder();
    for (final s in ['txtvers=1', 'path=/', 'scheme=$_scheme']) {
      final bytes = utf8.encode(s);
      txt.addByte(bytes.length);
      txt.add(bytes);
    }

    final ip = _serverIp == null ? null : InternetAddress.tryParse(_serverIp!);
    final hasA = ip != null && ip.rawAddress.length == 4;

    // Header: id=0, flags=0x8400 (response, authoritative)
    u16(0);
    u16(0x8400);
    u16(0); // QD
    u16(1); // AN (PTR)
    u16(0); // NS
    u16(hasA ? 3 : 2); // AR (SRV, TXT, A)

    record(serviceType, 12, 0x0001, instance); // PTR (shared)
    record(instance, 33, 0x8001, srv.toBytes()); // SRV (cache-flush)
    record(instance, 16, 0x8001, txt.toBytes()); // TXT
    if (hasA) {
      record(host, 1, 0x8001, Uint8List.fromList(ip.rawAddress)); // A
    }
    return b.toBytes();
  }

  void _sendJsonBroadcast(String pin) {
    if (_broadcastSocket == null) return;
    try {
      final data = utf8.encode(
        jsonEncode({
          'app': 'SwordForge',
          'name': _serviceName,
          'ip': _serverIp,
          'port': _serverPort,
          'scheme': _scheme,
          'pin_required': pin.isNotEmpty,
        }),
      );
      final targets = <String>['255.255.255.255'];
      final parts = (_serverIp ?? '').split('.');
      if (parts.length == 4) {
        targets.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
      }
      for (final t in targets) {
        try {
          _broadcastSocket!.send(data, InternetAddress(t), _discoveryPort);
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[MdnsBeacon] JSON broadcast send error (non-fatal): $e');
    }
  }
}

// ---------------------------------------------------------------------------

/// A pure-Dart LAN file sharing server for SwordForge Android.
///
/// Security notes:
///   • Authenticated endpoints require a session cookie issued after a correct
///     PIN POST (random 256-bit token, constant-time PIN compare, 12 h TTL,
///     per-IP lockout after 5 failures).
///   • Every filesystem path is resolved (symlinks included) and verified to
///     be inside the share root before use.
///   • Downloads stream from disk; uploads stream to disk (via a `.part`
///     file that is renamed on success) — nothing buffers a whole file.
class WebShareServer {
  final int port;
  final Future<String?> Function()? wifiIpResolver;

  /// Total bytes accepted in a single upload request (default 4 GiB).
  final int maxUploadBytes;

  WebShareServer({
    this.port = 8080,
    this.wifiIpResolver,
    this.maxUploadBytes = 4 * 1024 * 1024 * 1024,
  });

  HttpServer? _server;
  final _MdnsBeacon _beacon = _MdnsBeacon();

  String? _currentIp;
  bool _isRunning = false;
  String _pin = '';
  bool _useTls = false;

  /// Root directory being shared. Empty until [start] / [setShareRoot].
  String _shareRoot = '';

  /// Current sub-directory relative to [_shareRoot] served by the web UI.
  String currentSubDir = '';

  final Map<String, _Session> _sessions = {};
  final Map<String, int> _authFailures = {};
  final Map<String, DateTime> _authBlockedUntil = {};
  final List<Map<String, dynamic>> _accessLog = [];

  List<Map<String, dynamic>> get accessLog => List.from(_accessLog);
  String? get currentIp => _currentIp;
  bool get isRunning => _isRunning;
  String get pin => _pin;
  String get shareRoot => _shareRoot;
  String get scheme => _useTls ? 'https' : 'http';
  bool get useTls => _useTls;
  String? get shareUrl =>
      _currentIp == null ? null : '$scheme://$_currentIp:$port';

  String _generatePin() {
    final r = Random.secure();
    return (100000 + r.nextInt(900000)).toString();
  }

  /// Rotate to a fresh PIN and invalidate every existing session.
  void rotatePin() {
    _pin = _generatePin();
    _sessions.clear();
  }

  /// Point the share server at a different root directory.
  void setShareRoot(String dir) {
    _shareRoot = dir.endsWith('/') ? dir : '$dir/';
    currentSubDir = '';
  }

  Future<String?> start({
    String? shareRootOverride,
    bool useTls = false,
  }) async {
    try {
      await _closeServer(); // never leak a previous instance

      _currentIp =
          await (wifiIpResolver ??
              (() => NetworkInfo().getWifiIP()))();
      _currentIp ??= await _getLocalIp();
      if (_currentIp == null) return null;

      _shareRoot =
          shareRootOverride ??
          (_shareRoot.isNotEmpty
              ? _shareRoot
              : '${AppPaths.downloads}/SwordForge');
      try {
        await Directory(_shareRoot).create(recursive: true);
      } catch (e) {
        debugPrint('WebShareServer: cannot create share root: $e');
      }

      _pin = _generatePin();
      _sessions.clear();
      _accessLog.clear();
      _authFailures.clear();
      _authBlockedUntil.clear();
      _useTls = false;

      if (useTls) {
        try {
          final context = await TlsCertService.contextForIp(_currentIp!);
          _server = await HttpServer.bindSecure(
            InternetAddress.anyIPv4,
            port,
            context,
          );
          _useTls = true;
        } catch (e) {
          debugPrint('WebShareServer: TLS unavailable, plain HTTP: $e');
          _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
        }
      } else {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
      }
      _isRunning = true;

      final beaconIp = _currentIp;
      if (beaconIp != null) {
        unawaited(_beacon.startWithInfo(_pin, beaconIp, port, scheme: scheme).catchError((Object e) => debugPrint('Beacon error: $e')));
      }

      _server!.listen(
        _handle,
        // TLS handshake failures surface as stream errors; without a
        // handler they are reported as uncaught async errors.
        onError: (Object e) => debugPrint('WebShareServer stream error: $e'),
      );
      return _currentIp;
    } catch (e) {
      debugPrint('Error starting WebShareServer: $e');
      _isRunning = false;
      return null;
    }
  }

  Future<void> stop() async {
    await _closeServer();
  }

  Future<void> _closeServer() async {
    _isRunning = false;
    _sessions.clear();
    unawaited(_beacon.stop().catchError((Object e) => debugPrint('Stop error: $e')));
    final s = _server;
    _server = null;
    if (s != null) {
      try {
        await s.close(force: true);
      } catch (_) {}
    }
  }

  // ---- Routing --------------------------------------------------------------

  Future<void> _handle(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (path != '/favicon.ico') _logAccess(request, path);
      request.response.headers.set('X-Content-Type-Options', 'nosniff');

      if (request.method == 'GET') {
        if (path == '/' || path == '/index.html') {
          await _serveHomePage(request);
        } else if (path.startsWith('/download/')) {
          await _serveDownload(request, path.substring('/download/'.length));
        } else if (path == '/api/list') {
          await _serveApiList(request);
        } else {
          _sendResponse(request, 404, 'Not Found');
        }
      } else if (request.method == 'POST') {
        if (path == '/api/auth') {
          await _handleAuth(request);
        } else if (path == '/api/logout') {
          _handleLogout(request);
        } else if (path == '/upload' || path == '/api/upload') {
          await _handleUpload(request);
        } else {
          _sendResponse(request, 404, 'Not Found');
        }
      } else {
        _sendResponse(request, 405, 'Method Not Allowed');
      }
    } catch (e) {
      debugPrint('WebShareServer error: $e');
      _sendResponse(request, 500, 'Internal Server Error');
    }
  }

  // ---- Auth helpers ---------------------------------------------------------

  bool _hasValidSession(HttpRequest request) {
    // headers.value() throws when a request carries several Cookie headers.
    final cookies = request.headers[HttpHeaders.cookieHeader]?.join('; ') ?? '';
    final token = extractCookie(cookies, 'swordfm_session');
    if (token == null) return false;
    final session = _sessions[token];
    if (session == null) return false;
    if (DateTime.now().isAfter(session.expires)) {
      _sessions.remove(token);
      return false;
    }
    return constantTimeCompare(session.pin, _pin);
  }

  /// Issues a session cookie and returns `{session: token}` as JSON.
  void _grantSession(HttpRequest request, String pin) {
    final token = randomHex(32);
    _sessions[token] = _Session(pin, DateTime.now().add(_kSessionTtl));
    final secure = _useTls ? '; Secure' : '';
    request.response.headers.add(
      'Set-Cookie',
      'swordfm_session=$token; Path=/; HttpOnly; SameSite=Lax; '
          'Max-Age=${_kSessionTtl.inSeconds}$secure',
    );
    _sendJsonResponse(request, {'session': token});
  }

  static String randomHex(int byteCount) {
    final r = Random.secure();
    final bytes = List<int>.generate(byteCount, (_) => r.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static bool constantTimeCompare(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static String? extractCookie(String header, String name) {
    for (final part in header.split(';')) {
      final trimmed = part.trim();
      if (trimmed.startsWith('$name=')) {
        return trimmed.substring(name.length + 1);
      }
    }
    return null;
  }

  /// Sanitize a user-supplied filename:
  ///   • optionally percent-decode first ([decode]; true for URL paths, false
  ///     for names that are already decoded, e.g. multipart filenames — a
  ///     literal `100%.pdf` must not be treated as a bad escape)
  ///   • reject control characters (incl. NUL, CR, LF)
  ///   • keep only the basename, reject `.`/`..`-containing names
  ///   • cap at [_kMaxSafeNameLen], preserving a short extension
  static String sanitizeName(String input, {bool decode = true}) {
    if (input.isEmpty) return '';
    String decoded = input;
    if (decode) {
      try {
        decoded = Uri.decodeComponent(input);
      } catch (_) {
        return '';
      }
    }
    if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(decoded)) return '';
    var name = decoded.replaceAll(r'\', '/').split('/').last;
    if (name.isEmpty || name == '.' || name.contains('..')) return '';
    if (name.length > _kMaxSafeNameLen) {
      final ext = p.extension(name);
      name = ext.isNotEmpty && ext.length < 20
          ? name.substring(0, _kMaxSafeNameLen - ext.length) + ext
          : name.substring(0, _kMaxSafeNameLen);
    }
    return name;
  }

  // ---- Path safety ----------------------------------------------------------

  /// Resolves `<shareRoot>/<subDir>[/<fileName>]` and returns it only if it
  /// stays inside the (symlink-resolved) share root. Returns null otherwise.
  Future<String?> _resolveInsideRoot(
    String subDir, {
    String fileName = '',
  }) async {
    if (subDir.contains('..') || subDir.contains('\u0000')) return null;
    if (_shareRoot.isEmpty) return null;
    final String rootReal;
    try {
      rootReal = await Directory(_shareRoot).resolveSymbolicLinks();
    } catch (_) {
      return null;
    }
    final rel = subDir.replaceAll(RegExp(r'^/+'), '');
    var target = rel.isEmpty ? rootReal : p.join(rootReal, rel);
    if (fileName.isNotEmpty) target = p.join(target, fileName);
    bool inside(String path) => path == rootReal || p.isWithin(rootReal, path);
    if (!inside(target)) return null;
    // If the target exists, make sure symlinks don't lead outside the root.
    if (await FileSystemEntity.type(target) != FileSystemEntityType.notFound) {
      try {
        final real = await File(target).resolveSymbolicLinks();
        if (!inside(real)) return null;
      } catch (_) {
        return null;
      }
    }
    return target;
  }

  static String _cleanSubDir(String s) => s.replaceAll(RegExp(r'^/+'), '');

  // ---- Request handlers -----------------------------------------------------

  Future<void> _handleAuth(HttpRequest request) async {
    final ip = request.connectionInfo?.remoteAddress.address ?? 'unknown';
    final now = DateTime.now();
    final blockedUntil = _authBlockedUntil[ip];
    if (blockedUntil != null) {
      if (now.isBefore(blockedUntil)) {
        _sendJsonResponse(request, {
          'error': 'Too many attempts, try later',
        }, statusCode: 429);
        return;
      }
      _authBlockedUntil.remove(ip);
    }

    String bodyStr;
    try {
      bodyStr = await _readBody(request);
    } on FormatException {
      _sendJsonResponse(request, {'error': 'Body too large'}, statusCode: 413);
      return;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(bodyStr);
    } catch (_) {}
    final rawPin = decoded is Map ? decoded['pin'] : null;
    final submittedPin = rawPin is String ? rawPin : null;
    if (submittedPin == null || submittedPin.isEmpty) {
      _sendJsonResponse(request, {'error': 'Missing pin'}, statusCode: 400);
      return;
    }
    if (!constantTimeCompare(submittedPin, _pin)) {
      final fails = (_authFailures[ip] ?? 0) + 1;
      _authFailures[ip] = fails;
      if (fails >= 5) {
        _authBlockedUntil[ip] = now.add(const Duration(seconds: 30));
        _authFailures[ip] = 0;
      }
      _sendJsonResponse(request, {'error': 'Invalid pin'}, statusCode: 401);
      return;
    }
    _authFailures.remove(ip);
    _grantSession(request, submittedPin);
  }

  void _handleLogout(HttpRequest request) {
    final cookies = request.headers[HttpHeaders.cookieHeader]?.join('; ') ?? '';
    final token = extractCookie(cookies, 'swordfm_session');
    if (token != null) _sessions.remove(token);
    request.response.headers.add(
      'Set-Cookie',
      'swordfm_session=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0',
    );
    _sendJsonResponse(request, {'ok': true});
  }

  /// Reads a small UTF-8 body; throws [FormatException] past [maxBytes].
  Future<String> _readBody(
    HttpRequest request, {
    int maxBytes = _kMaxSmallBody,
  }) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) {
        throw const FormatException('Body too large');
      }
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }

  Future<void> _serveHomePage(HttpRequest request) async {
    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.html
      ..headers.set('Cache-Control', 'no-store')
      ..headers.set(
        'Content-Security-Policy',
        "default-src 'self'; script-src 'unsafe-inline'; "
            "style-src 'unsafe-inline'; connect-src 'self'; img-src 'self' data:",
      )
      ..write(_homeHtml)
      ..close();
  }

  Future<void> _serveApiList(HttpRequest request) async {
    if (!_hasValidSession(request)) {
      _sendJsonResponse(request, {'error': 'Unauthorized'}, statusCode: 401);
      return;
    }
    final subDir = request.uri.queryParameters['subdir'] ?? '';
    final dirPath = await _resolveInsideRoot(subDir);
    if (dirPath == null) {
      _sendJsonResponse(request, {'error': 'Invalid path'}, statusCode: 400);
      return;
    }
    final files = <Map<String, dynamic>>[];
    try {
      final dir = Directory(dirPath);
      if (await dir.exists()) {
        await for (final entity in dir.list(followLinks: false)) {
          final name = p.basename(entity.path);
          if (name.endsWith('.part')) continue; // in-flight upload
          final stat = await entity.stat();
          final isDir = stat.type == FileSystemEntityType.directory;
          files.add({
            'name': name,
            'size': isDir ? '' : _formatSize(stat.size),
            'icon': _iconForEntity(name, isDir),
            'isDir': isDir,
          });
        }
        files.sort((a, b) {
          final aDir = a['isDir'] as bool;
          final bDir = b['isDir'] as bool;
          if (aDir != bDir) return aDir ? -1 : 1;
          return (a['name'] as String).toLowerCase().compareTo(
            (b['name'] as String).toLowerCase(),
          );
        });
      }
    } catch (e) {
      debugPrint('WebShareServer list failed: $e');
    }
    _sendJsonResponse(request, {
      'files': files,
      'currentDir': _cleanSubDir(subDir),
    });
  }

  Future<void> _serveDownload(HttpRequest request, String pathFragment) async {
    if (!_hasValidSession(request)) {
      _sendJsonResponse(request, {'error': 'Unauthorized'}, statusCode: 401);
      return;
    }
    final fileName = sanitizeName(pathFragment);
    if (fileName.isEmpty) {
      _sendResponse(request, 400, 'Bad request: invalid filename');
      return;
    }
    final subDir = request.uri.queryParameters['subdir'] ?? '';
    final filePath = await _resolveInsideRoot(subDir, fileName: fileName);
    if (filePath == null) {
      _sendResponse(request, 403, 'Forbidden');
      return;
    }
    final file = File(filePath);
    if (!await file.exists()) {
      _sendResponse(request, 404, 'File not found');
      return;
    }

    final mimeType = lookupMimeType(filePath) ?? 'application/octet-stream';
    final len = await file.length();
    final res = request.response
      ..headers.contentType = ContentType.parse(mimeType)
      ..headers.set('Content-Disposition', _contentDisposition(fileName))
      ..headers.set('Accept-Ranges', 'bytes');

    var start = 0;
    var end = len - 1;
    var partial = false;

    // RFC 9110 §14: honour a single valid range; ignore anything else.
    final rangeHeader = request.headers.value('range');
    final m = rangeHeader == null
        ? null
        : RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(rangeHeader.trim());
    if (m != null && !(m[1]!.isEmpty && m[2]!.isEmpty)) {
      if (m[1]!.isEmpty) {
        // Suffix range: the last N bytes.
        final suffix = int.tryParse(m[2]!) ?? 0;
        start = suffix <= 0 ? len : max(0, len - suffix);
      } else {
        start = int.tryParse(m[1]!) ?? len;
        end = m[2]!.isEmpty ? len - 1 : (int.tryParse(m[2]!) ?? -1);
        if (end >= len) end = len - 1; // clamp, don't reject
      }
      if (len == 0 || start >= len || end < start) {
        res
          ..statusCode = HttpStatus.requestedRangeNotSatisfiable
          ..headers.set('Content-Range', 'bytes */$len');
        await res.close();
        return;
      }
      partial = true;
    }

    if (partial) {
      res
        ..statusCode = HttpStatus.partialContent
        ..headers.set('Content-Range', 'bytes $start-$end/$len');
    } else {
      res.statusCode = HttpStatus.ok;
    }
    res.contentLength = len == 0 ? 0 : end - start + 1;

    try {
      if (len == 0) {
        await res.close();
      } else {
        await file.openRead(start, end + 1).pipe(res);
      }
    } catch (e) {
      // Client disconnected mid-transfer — nothing more to send.
      debugPrint('WebShareServer download aborted: $e');
    }
  }

  /// `Content-Disposition` with an ASCII fallback plus RFC 5987 `filename*`,
  /// so names with quotes, CR/LF or non-ASCII characters can't break (or
  /// inject into) the header.
  static String _contentDisposition(String name) {
    final ascii = name.replaceAll(RegExp(r'[^\x20-\x7E]|["\\;]'), '_');
    final encoded = Uri.encodeComponent(name).replaceAll("'", '%27');
    return 'attachment; filename="$ascii"; filename*=UTF-8\'\'$encoded';
  }

  /// Extracts a filename from a Content-Disposition value.
  static String? _partFileName(String? cd) {
    if (cd == null) return null;
    final star = RegExp(
      r"filename\*\s*=\s*[\w-]+'[^']*'([^;\s]+)",
      caseSensitive: false,
    ).firstMatch(cd);
    if (star != null) {
      try {
        return Uri.decodeComponent(star.group(1) ?? '0');
      } catch (_) {}
    }
    String? raw;
    final quoted = RegExp(
      r'filename\s*=\s*"((?:[^"\\]|\\.)*)"',
      caseSensitive: false,
    ).firstMatch(cd);
    if (quoted != null) {
      raw = quoted.group(1) ?? '0'.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!);
    } else {
      raw = RegExp(
        r'filename\s*=\s*([^;\s]+)',
        caseSensitive: false,
      ).firstMatch(cd)?.group(1);
    }
    if (raw == null) return null;
    // Part headers arrive as Latin-1; browsers send UTF-8 bytes.
    try {
      return utf8.decode(latin1.encode(raw));
    } catch (_) {
      return raw;
    }
  }

  Future<File> _uniqueFile(String dir, String name) async {
    var candidate = File(p.join(dir, name));
    if (!await candidate.exists()) return candidate;
    final base = p.basenameWithoutExtension(name);
    final ext = p.extension(name);
    for (var i = 1; i < 1000; i++) {
      candidate = File(p.join(dir, '$base ($i)$ext'));
      if (!await candidate.exists()) return candidate;
    }
    return File(p.join(dir, '$base-${randomHex(4)}$ext'));
  }

  /// Streams [data] to `<name>.part`, then renames it into place.
  /// Returns the saved file and its size. [budget] caps the byte count.
  Future<({File file, int size})> _saveStream(
    String dir,
    String name,
    Stream<List<int>> data,
    int budget,
  ) async {
    final target = await _uniqueFile(dir, name);
    final tmp = File('${target.path}.part');
    final sink = tmp.openWrite();
    var written = 0;
    try {
      await for (final chunk in data) {
        written += chunk.length;
        if (written > budget) throw const _UploadTooLarge();
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      await tmp.rename(target.path);
      return (file: target, size: written);
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  /// Handles uploads. Supports:
  ///   • `multipart/form-data` (what the web UI sends; one or many files)
  ///   • a raw body with the name in `Content-Disposition` (curl-style)
  Future<void> _handleUpload(HttpRequest request) async {
    if (!_hasValidSession(request)) {
      _sendJsonResponse(request, {'error': 'Unauthorized'}, statusCode: 401);
      return;
    }
    if (request.contentLength > maxUploadBytes) {
      _sendJsonResponse(request, {'error': 'Too large'}, statusCode: 413);
      return;
    }
    final subDir = request.uri.queryParameters['subdir'] ?? '';
    final dirPath = await _resolveInsideRoot(subDir);
    if (dirPath == null) {
      _sendJsonResponse(request, {'error': 'Forbidden'}, statusCode: 403);
      return;
    }
    await Directory(dirPath).create(recursive: true);
    // Re-verify now that the directory exists (symlink check applies).
    if (await _resolveInsideRoot(subDir) == null) {
      _sendJsonResponse(request, {'error': 'Forbidden'}, statusCode: 403);
      return;
    }

    final saved = <Map<String, dynamic>>[];
    var budget = maxUploadBytes;
    try {
      final ct = request.headers.contentType;
      if (ct != null && ct.mimeType == 'multipart/form-data') {
        final boundary = ct.parameters['boundary'];
        if (boundary == null || boundary.isEmpty) {
          _sendJsonResponse(request, {
            'error': 'Missing boundary',
          }, statusCode: 400);
          return;
        }
        await for (final part in MimeMultipartTransformer(
          boundary,
        ).bind(request)) {
          final raw = _partFileName(part.headers['content-disposition']);
          if (raw == null) {
            await part.drain<void>(); // ordinary form field
            continue;
          }
          final name = sanitizeName(raw, decode: false);
          if (name.isEmpty) {
            await part.drain<void>();
            _sendJsonResponse(request, {
              'error': 'Invalid filename',
            }, statusCode: 400);
            return;
          }
          final r = await _saveStream(dirPath, name, part, budget);
          budget -= r.size;
          saved.add({'filename': p.basename(r.file.path), 'size': r.size});
        }
      } else {
        final raw = _partFileName(request.headers.value('content-disposition'));
        final name = sanitizeName(raw ?? '', decode: false);
        if (name.isEmpty) {
          _sendJsonResponse(request, {
            'error': 'Invalid filename',
          }, statusCode: 400);
          return;
        }
        final r = await _saveStream(dirPath, name, request, budget);
        saved.add({'filename': p.basename(r.file.path), 'size': r.size});
      }
    } on _UploadTooLarge {
      _sendJsonResponse(request, {'error': 'Too large'}, statusCode: 413);
      return;
    } catch (e) {
      debugPrint('WebShareServer upload failed: $e');
      _sendJsonResponse(request, {'error': 'Upload failed'}, statusCode: 500);
      return;
    }

    if (saved.isEmpty) {
      _sendJsonResponse(request, {'error': 'No file'}, statusCode: 400);
      return;
    }
    _sendJsonResponse(request, {
      'success': true,
      'filename': saved.first['filename'],
      'size': saved.fold<int>(0, (a, f) => a + (f['size'] as int)),
      'files': saved,
    });
  }

  // ---- Access logging -------------------------------------------------------

  void _logAccess(HttpRequest request, String path) {
    final ip = request.connectionInfo?.remoteAddress.address ?? 'unknown';
    // Never log the query string: it can carry paths/tokens.
    _accessLog.add({'ip': ip, 'path': path, 'query': '', 'ts': DateTime.now()});
    if (_accessLog.length > _kMaxAccessLog) {
      _accessLog.removeAt(0);
    }
  }

  // ---- UI -------------------------------------------------------------------

  static Future<String?> _getLocalIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback &&
              (addr.address.startsWith('192.168.') ||
                  addr.address.startsWith('10.') ||
                  addr.address.startsWith('172.'))) {
            return addr.address;
          }
        }
      }
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) return addr.address;
        }
      }
    } catch (_) {}
    return null;
  }

  Widget buildQrCode() {
    if (_currentIp == null) {
      return const Center(child: Text('No IP address available'));
    }
    final url = shareUrl ?? 'http://$_currentIp:$port';
    return QrImageView(
      data: url,
      version: QrVersions.auto,
      size: 200.0,
      gapless: false,
      eyeStyle: QrEyeStyle(color: OneDarkColors.cyan),
      dataModuleStyle: QrDataModuleStyle(color: OneDarkColors.cyan),
    );
  }

  // ---- Response helpers -----------------------------------------------------

  void _sendResponse(HttpRequest request, int statusCode, String body) {
    try {
      request.response
        ..statusCode = statusCode
        ..headers.contentType = ContentType.text
        ..write(body)
        ..close();
    } catch (_) {
      // Response already committed/closed (client gone) — nothing to do.
    }
  }

  void _sendJsonResponse(
    HttpRequest request,
    dynamic data, {
    int statusCode = 200,
  }) {
    try {
      request.response
        ..statusCode = statusCode
        ..headers.contentType = ContentType.json
        ..headers.set('Cache-Control', 'no-store')
        ..write(jsonEncode(data))
        ..close();
    } catch (_) {}
  }

  String _formatSize(int size) {
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    if (size < 1024 * 1024 * 1024) {
      return '${(size / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(size / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
  }

  String _iconForEntity(String name, bool isDir) {
    if (isDir) return '📁';
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'svg'].contains(ext)) {
      return '🖼️';
    }
    if (['mp4', 'mkv', 'mov', 'avi'].contains(ext)) return '🎬';
    if (['mp3', 'flac', 'wav', 'ogg'].contains(ext)) return '🎵';
    if (ext == 'pdf') return '📄';
    if (['zip', 'tar', 'gz', '7z', 'rar'].contains(ext)) return '📦';
    return '📎';
  }
}

// Raw string: no Dart interpolation, so the JS can use `$` freely.
// All dynamic content is inserted with textContent / DOM APIs (no innerHTML),
// so file and folder names cannot inject markup.
const String _homeHtml = r'''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>SwordForge Share</title>
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    body { font-family: -apple-system, sans-serif; background: #282C34; color: #ABB2BF; min-height: 100vh; }
    .header { background: #21252B; padding: 16px 20px; border-bottom: 1px solid #3E4451; display: flex; justify-content: space-between; align-items: center; }
    .header h1 { color: #61AFEF; font-size: 20px; }
    .container { max-width: 600px; margin: 0 auto; padding: 16px; }
    .upload-area { border: 2px dashed #3E4451; border-radius: 8px; padding: 32px; text-align: center; cursor: pointer; transition: all 0.2s; }
    .upload-area:hover { border-color: #61AFEF; background: #2C313C; }
    .upload-area input[type="file"] { display: none; }
    .file-list { margin-top: 20px; }
    .file-item { background: #21252B; border-radius: 6px; padding: 10px 14px; margin-bottom: 6px; display: flex; justify-content: space-between; align-items: center; gap: 12px; }
    .file-item a { color: #61AFEF; text-decoration: none; word-break: break-all; cursor: pointer; }
    .file-item a:hover { text-decoration: underline; }
    .file-size { color: #5C6370; font-size: 12px; white-space: nowrap; }
    .empty { color: #5C6370; text-align: center; padding: 24px; }
    #status { margin-top: 12px; padding: 8px 12px; border-radius: 6px; display: none; }
    #status.success { background: #98C379; color: #282C34; display: block; }
    #status.error { background: #E06C75; color: #282C34; display: block; }
    #status.info { background: #3E4451; color: #ABB2BF; display: block; }
    #pinOverlay { position: fixed; inset: 0; background: #21252B; display: flex; flex-direction: column; align-items: center; justify-content: center; z-index: 100; }
    #pinOverlay input { background: #282C34; border: 1px solid #3E4451; color: #ABB2BF; padding: 10px 16px; border-radius: 6px; font-size: 20px; letter-spacing: 6px; width: 200px; text-align: center; margin-top: 12px; }
    #pinOverlay button { margin-top: 12px; padding: 10px 24px; background: #61AFEF; color: #282C34; border: none; border-radius: 6px; font-size: 14px; font-weight: 600; cursor: pointer; }
    .hidden { display: none !important; }
    .nav-bar { background: #21252B; padding: 8px 16px; border-bottom: 1px solid #3E4451; font-size: 13px; color: #5C6370; }
    .nav-bar a { color: #61AFEF; text-decoration: none; cursor: pointer; }
    .nav-bar a:hover { text-decoration: underline; }
    .btn-sm { padding: 4px 10px; border-radius: 4px; border: 1px solid #3E4451; background: transparent; color: #ABB2BF; cursor: pointer; font-size: 12px; }
    .btn-sm:hover { border-color: #61AFEF; color: #61AFEF; }
  </style>
</head>
<body>
  <div id="pinOverlay">
    <h2 style="color:#61AFEF; margin-bottom: 8px;">SwordForge Share</h2>
    <p style="color:#5C6370; font-size:13px;">Enter the PIN shown on the device</p>
    <input id="pinInput" type="password" inputmode="numeric" maxlength="6" placeholder="••••••" autocomplete="off">
    <button id="pinBtn">Submit</button>
    <div id="pinError" style="color:#E06C75; margin-top:8px; font-size:13px; display:none;"></div>
  </div>

  <div id="app" class="hidden">
    <div class="header">
      <h1>SwordForge Share</h1>
      <button class="btn-sm" id="logoutBtn">Logout</button>
    </div>
    <div class="nav-bar" id="navBar"></div>
    <div class="container">
      <form id="uploadForm" enctype="multipart/form-data">
        <div class="upload-area" id="dropArea">
          <div style="font-size: 32px; margin-bottom: 8px;">📁</div>
          <div>Tap to select files to upload</div>
          <div id="selectedFile" style="color: #61AFEF; margin-top: 8px; font-size: 13px;"></div>
          <input type="file" id="fileInput" name="file" multiple>
        </div>
        <button type="submit" style="margin-top: 12px; width: 100%; padding: 10px; background: #61AFEF; color: #282C34; border: none; border-radius: 6px; font-size: 14px; font-weight: 600; cursor: pointer;">Upload Files</button>
      </form>
      <div id="status"></div>
      <div class="file-list">
        <h3 style="color: #61AFEF; margin-bottom: 12px;">Available Files</h3>
        <div id="fileList"></div>
      </div>
    </div>
  </div>

  <script>
    var currentDir = '';
    function $(id) { return document.getElementById(id); }

    function showApp(on) {
      $('pinOverlay').classList.toggle('hidden', on);
      $('app').classList.toggle('hidden', !on);
    }
    function setStatus(kind, text) {
      var el = $('status');
      el.className = kind;
      el.textContent = text;
    }
    function joinDir(dir, name) { return dir ? dir + '/' + name : name; }

    function submitPin() {
      var pin = $('pinInput').value.trim();
      if (!pin) return;
      fetch('/api/auth', {
        method: 'POST',
        headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({pin: pin}),
        credentials: 'same-origin'
      }).then(function(r) {
        if (r.status === 429) throw new Error('Too many attempts — wait 30 s');
        if (!r.ok) throw new Error('Incorrect PIN');
        return r.json();
      }).then(function() {
        $('pinError').style.display = 'none';
        $('pinInput').value = '';
        showApp(true);
        navigateTo('');
      }).catch(function(e) {
        var el = $('pinError');
        el.textContent = e.message;
        el.style.display = 'block';
      });
    }

    function logout() {
      fetch('/api/logout', {method: 'POST', credentials: 'same-origin'})
        .then(function() {}, function() {})
        .then(function() { showApp(false); });
    }

    function renderNav(dir) {
      var nav = $('navBar');
      nav.textContent = '';
      var root = document.createElement('a');
      root.textContent = 'Root';
      root.onclick = function() { navigateTo(''); };
      nav.appendChild(root);
      var acc = '';
      dir.split('/').filter(Boolean).forEach(function(part) {
        acc = joinDir(acc, part);
        var target = acc;
        nav.appendChild(document.createTextNode(' / '));
        var a = document.createElement('a');
        a.textContent = part;
        a.onclick = function() { navigateTo(target); };
        nav.appendChild(a);
      });
    }

    function row(link, size) {
      var div = document.createElement('div');
      div.className = 'file-item';
      div.appendChild(link);
      var s = document.createElement('span');
      s.className = 'file-size';
      s.textContent = size || '';
      div.appendChild(s);
      return div;
    }

    function navigateTo(dir) {
      fetch('/api/list?subdir=' + encodeURIComponent(dir), {credentials: 'same-origin'})
        .then(function(r) {
          if (r.status === 401) { showApp(false); return null; }
          return r.json();
        })
        .then(function(d) {
          if (!d) return;
          if (d.error) { setStatus('error', d.error); return; }
          showApp(true);
          currentDir = d.currentDir || '';
          renderNav(currentDir);
          var list = $('fileList');
          list.textContent = '';
          if (currentDir) {
            var up = document.createElement('a');
            up.textContent = '⬆️ ..';
            var parent = currentDir.split('/').slice(0, -1).join('/');
            up.onclick = function() { navigateTo(parent); };
            list.appendChild(row(up, ''));
          }
          var files = d.files || [];
          if (!files.length) {
            var e = document.createElement('div');
            e.className = 'empty';
            e.textContent = 'No files here yet';
            list.appendChild(e);
            return;
          }
          files.forEach(function(f) {
            var a = document.createElement('a');
            a.textContent = f.icon + ' ' + f.name;
            if (f.isDir) {
              var target = joinDir(currentDir, f.name);
              a.onclick = function() { navigateTo(target); };
            } else {
              a.href = '/download/' + encodeURIComponent(f.name) +
                       '?subdir=' + encodeURIComponent(currentDir);
            }
            list.appendChild(row(a, f.size));
          });
        })
        .catch(function() {
          var list = $('fileList');
          list.textContent = '';
          var e = document.createElement('div');
          e.className = 'empty';
          e.textContent = 'Failed to load files';
          list.appendChild(e);
        });
    }

    $('pinBtn').onclick = submitPin;
    $('pinInput').addEventListener('keydown', function(e) {
      if (e.key === 'Enter') submitPin();
    });
    $('logoutBtn').onclick = logout;
    $('dropArea').onclick = function() { $('fileInput').click(); };
    $('fileInput').onchange = function() {
      $('selectedFile').textContent =
        Array.from(this.files).map(function(f) { return f.name; }).join(', ');
    };

    $('uploadForm').onsubmit = function(e) {
      e.preventDefault();
      if (!$('fileInput').files.length) { setStatus('error', 'Select a file first'); return; }
      var form = new FormData(e.target);
      setStatus('info', 'Uploading...');
      fetch('/api/upload?subdir=' + encodeURIComponent(currentDir), {
        method: 'POST', body: form, credentials: 'same-origin'
      }).then(function(r) {
        if (r.status === 401) { showApp(false); throw new Error('Session expired'); }
        if (r.status === 413) throw new Error('File too large');
        if (!r.ok) throw new Error('Upload failed');
        setStatus('success', 'Upload successful!');
        $('fileInput').value = '';
        $('selectedFile').textContent = '';
        navigateTo(currentDir);
      }).catch(function(err) {
        setStatus('error', err.message || 'Network error');
      });
    };

    // Already authenticated (cookie still valid)? Skip the PIN screen.
    navigateTo('');
  </script>
</body>
</html>''';
