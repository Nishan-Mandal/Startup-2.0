import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CachedVisitSession {
  final String viewId;
  final int expiresAtMs;
  final bool wasAuthenticated;
  final String ownerKey;
  final int authEpoch;

  const _CachedVisitSession({
    required this.viewId,
    required this.expiresAtMs,
    required this.wasAuthenticated,
    required this.ownerKey,
    this.authEpoch = 0,
  });

  bool isActiveAt(int nowMs) => nowMs < expiresAtMs;

  Map<String, dynamic> toJson() => {
    'viewId': viewId,
    'expiresAt': expiresAtMs,
    'wasAuthenticated': wasAuthenticated,
    'ownerKey': ownerKey,
    'authEpoch': authEpoch,
  };

  factory _CachedVisitSession.fromJson(Map<String, dynamic> json) {
    return _CachedVisitSession(
      viewId: json['viewId']?.toString() ?? '',
      expiresAtMs: (json['expiresAt'] as num?)?.toInt() ?? 0,
      wasAuthenticated: json['wasAuthenticated'] == true,
      ownerKey: json['ownerKey']?.toString() ?? '',
      authEpoch: (json['authEpoch'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Encapsulates Firestore `analytics` visit & action tracking with a
/// 30-minute per-listing inactivity deduplication window.
class VisitTrackingService {
  static FirebaseFirestore get _db => FirebaseFirestore.instance;
  static const String _collectionName = 'analytics';
  static const String _sessionKeyPrefix = 'nm_analytics_visit_';
  static const String _authEpochKey = 'nm_visit_auth_epoch';
  static const Duration _sessionWindow = Duration(minutes: 30);

  static final Map<String, _CachedVisitSession> _memorySessions = {};
  static final Map<String, Future<String?>> _inFlightVisitWrites = {};
  static int? _cachedAuthEpoch;

  /// Normalizes app action names to the shared Web/Firestore `actions` tags.
  static String normalizeActionTag(String actionType) {
    switch (actionType.trim().toLowerCase()) {
      case 'call':
      case 'calls':
      case 'phone':
        return 'phone';
      case 'share':
      case 'shares':
        return 'share';
      case 'whatsapp':
        return 'whatsapp';
      case 'directions':
      case 'direction':
        return 'directions';
      case 'website':
      case 'web':
        return 'website';
      case 'support':
      case 'need_help':
      case 'need help':
      case 'help':
        return 'support';
      default:
        return actionType.trim().toLowerCase();
    }
  }

  /// Records a listing view in `analytics`, deduplicated over a 30-minute
  /// inactivity window per listing and per user/guest identity.
  static Future<String?> recordListingVisit({
    required String listingId,
    required String listingName,
    required String visitorId,
    String? userId,
    String? userName,
    String? userPhone,
    required bool isAuthenticated,
  }) async {
    if (listingId.isEmpty || listingId == 'preview-listing') {
      return null;
    }

    final ownerKey = _resolveOwnerKey(
      userId: userId,
      isAuthenticated: isAuthenticated,
    );
    final scopeKey = _sessionScopeKey(listingId, ownerKey);

    final existingWrite = _inFlightVisitWrites[scopeKey];
    if (existingWrite != null) {
      return existingWrite;
    }

    final writeFuture = _performRecordVisit(
      listingId: listingId,
      listingName: listingName,
      visitorId: visitorId,
      userId: userId,
      userName: userName,
      userPhone: userPhone,
      isAuthenticated: isAuthenticated,
      initialActions: const ['view'],
    );
    _inFlightVisitWrites[scopeKey] = writeFuture;

    try {
      return await writeFuture;
    } finally {
      _inFlightVisitWrites.remove(scopeKey);
    }
  }

  static String _resolveOwnerKey({
    String? userId,
    required bool isAuthenticated,
  }) {
    final cleanUid = userId?.trim() ?? '';
    if (isAuthenticated && cleanUid.isNotEmpty) {
      return 'user:$cleanUid';
    }
    return 'guest';
  }

  static String _sessionScopeKey(String listingId, String ownerKey) =>
      '${listingId}_$ownerKey';

  static String _prefKey(String scopeKey) => '$_sessionKeyPrefix$scopeKey';

  static Future<int> _getAuthEpoch() async {
    if (_cachedAuthEpoch != null) return _cachedAuthEpoch!;
    try {
      final prefs = await SharedPreferences.getInstance();
      final val = prefs.getInt(_authEpochKey) ?? 0;
      _cachedAuthEpoch = val;
      return val;
    } catch (_) {
      return 0;
    }
  }

  /// Marks an auth boundary (sign-out) so a subsequent login within 30 minutes
  /// reuses the same `analytics` document while incrementing `sessionCount`.
  static Future<void> markAuthLogout() async {
    final nextEpoch = (await _getAuthEpoch()) + 1;
    _cachedAuthEpoch = nextEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_authEpochKey, nextEpoch);
    } catch (e) {
      debugPrint('VisitTrackingService.markAuthLogout error: $e');
    }
  }

  /// Clears all locally cached visit sessions (e.g. on sign-out / account switch).
  static Future<void> clearAllSessions() async {
    _memorySessions.clear();
    _inFlightVisitWrites.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys =
          prefs
              .getKeys()
              .where((k) => k.startsWith(_sessionKeyPrefix))
              .toList();
      for (final key in keys) {
        await prefs.remove(key);
      }
    } catch (e) {
      debugPrint('VisitTrackingService.clearAllSessions error: $e');
    }
  }

  /// Appends an outbound CTA action tag (`phone`, `whatsapp`, `directions`,
  /// `website`, `share`, `support`) to the active visit session, or starts a new
  /// session if none is active.
  static Future<void> recordListingAction({
    required String listingId,
    required String listingName,
    required String visitorId,
    required String actionType,
    String? userId,
    String? userName,
    String? userPhone,
    required bool isAuthenticated,
  }) async {
    if (listingId.isEmpty || listingId == 'preview-listing') {
      return;
    }

    final tag = normalizeActionTag(actionType);
    if (tag.isEmpty) return;

    final ownerKey = _resolveOwnerKey(
      userId: userId,
      isAuthenticated: isAuthenticated,
    );
    final scopeKey = _sessionScopeKey(listingId, ownerKey);

    // Wait for any in-flight initial visit creation so we attach to the same viewId.
    final pendingVisit = _inFlightVisitWrites[scopeKey];
    if (pendingVisit != null) {
      await pendingVisit;
    }

    final authEpoch = await _getAuthEpoch();

    try {
      final session = await _getActiveSession(scopeKey, ownerKey: ownerKey);
      if (session != null) {
        final isNewLoginCycle = session.authEpoch != authEpoch;
        final updateData = <String, dynamic>{
          'actions': FieldValue.arrayUnion([tag]),
          'lastActiveAt': FieldValue.serverTimestamp(),
        };
        if (isNewLoginCycle) {
          updateData['sessionCount'] = FieldValue.increment(1);
        }

        try {
          await _db
              .collection(_collectionName)
              .doc(session.viewId)
              .update(updateData);
          await _saveSession(
            scopeKey,
            session.viewId,
            wasAuthenticated: isAuthenticated,
            ownerKey: ownerKey,
            authEpoch: authEpoch,
          );
          if (kDebugMode) {
            debugPrint(
              '[VisitTracking] Updated action "$tag" on ${session.viewId} ($ownerKey)',
            );
          }
          return;
        } on FirebaseException catch (e) {
          // Deleted docs fail Firestore `resource.data` update rules with permission-denied.
          if (e.code != 'not-found' && e.code != 'permission-denied') rethrow;
          await _clearSession(scopeKey);
        }
      }

      // No active session for this user (or expired/deleted): create a fresh doc.
      await _performRecordVisit(
        listingId: listingId,
        listingName: listingName,
        visitorId: visitorId,
        userId: userId,
        userName: userName,
        userPhone: userPhone,
        isAuthenticated: isAuthenticated,
        initialActions: tag == 'view' ? const ['view'] : ['view', tag],
      );
    } catch (e) {
      debugPrint('VisitTrackingService.recordListingAction error: $e');
    }
  }

  static Future<String?> _performRecordVisit({
    required String listingId,
    required String listingName,
    required String visitorId,
    String? userId,
    String? userName,
    String? userPhone,
    required bool isAuthenticated,
    required List<String> initialActions,
  }) async {
    final ownerKey = _resolveOwnerKey(
      userId: userId,
      isAuthenticated: isAuthenticated,
    );
    final scopeKey = _sessionScopeKey(listingId, ownerKey);

    final authEpoch = await _getAuthEpoch();

    try {
      final session = await _getActiveSession(scopeKey, ownerKey: ownerKey);
      if (session != null) {
        final isNewLoginCycle = session.authEpoch != authEpoch;
        final updateData = <String, dynamic>{
          'lastActiveAt': FieldValue.serverTimestamp(),
        };
        if (initialActions.length > 1) {
          updateData['actions'] = FieldValue.arrayUnion(initialActions);
        }
        if (isNewLoginCycle) {
          updateData['sessionCount'] = FieldValue.increment(1);
        }

        try {
          await _db
              .collection(_collectionName)
              .doc(session.viewId)
              .update(updateData);
          await _saveSession(
            scopeKey,
            session.viewId,
            wasAuthenticated: isAuthenticated,
            ownerKey: ownerKey,
            authEpoch: authEpoch,
          );
          if (kDebugMode) {
            debugPrint(
              '[VisitTracking] Refreshed active session ${session.viewId} ($ownerKey, newLogin=$isNewLoginCycle)',
            );
          }
          return session.viewId;
        } on FirebaseException catch (e) {
          // Deleted docs fail Firestore `resource.data` update rules with permission-denied.
          if (e.code != 'not-found' && e.code != 'permission-denied') rethrow;
          await _clearSession(scopeKey);
        }
      }

      final payload = <String, dynamic>{
        'listingId': listingId,
        'listingName': listingName,
        'visitorId': visitorId.isNotEmpty ? visitorId : 'anonymous_app_client',
        'visitedAt': FieldValue.serverTimestamp(),
        'lastActiveAt': FieldValue.serverTimestamp(),
        'actions': initialActions,
        'sessionCount': 1,
      };
      _attachUserIdentity(
        payload,
        userId: userId,
        userName: userName,
        userPhone: userPhone,
        isAuthenticated: isAuthenticated,
      );

      final docRef = await _db.collection(_collectionName).add(payload);
      await _saveSession(
        scopeKey,
        docRef.id,
        wasAuthenticated: isAuthenticated,
        ownerKey: ownerKey,
        authEpoch: authEpoch,
      );
      if (kDebugMode) {
        debugPrint(
          '[VisitTracking] Created doc ${docRef.id} for $listingId ($ownerKey)',
        );
      }
      return docRef.id;
    } catch (e) {
      debugPrint('VisitTrackingService.recordListingVisit error: $e');
      return null;
    }
  }

  static void _attachUserIdentity(
    Map<String, dynamic> target, {
    String? userId,
    String? userName,
    String? userPhone,
    required bool isAuthenticated,
  }) {
    final cleanUserId = userId?.trim();
    final cleanName = userName?.trim();
    final cleanPhone = userPhone?.trim();
    final authValid =
        isAuthenticated && cleanUserId != null && cleanUserId.isNotEmpty;

    target['userId'] = authValid ? cleanUserId : null;
    target['userName'] =
        (authValid && cleanName != null && cleanName.isNotEmpty)
            ? cleanName
            : 'Guest';
    target['userPhone'] =
        (authValid && cleanPhone != null && cleanPhone.isNotEmpty)
            ? cleanPhone
            : null;
    target['isAuthenticated'] = authValid;
  }

  static Future<_CachedVisitSession?> _getActiveSession(
    String scopeKey, {
    required String ownerKey,
  }) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final memSession = _memorySessions[scopeKey];
    if (memSession != null) {
      if (memSession.viewId.isNotEmpty &&
          memSession.isActiveAt(nowMs) &&
          memSession.ownerKey == ownerKey) {
        return memSession;
      }
      _memorySessions.remove(scopeKey);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey(scopeKey));
      if (raw == null || raw.isEmpty) return null;

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        await prefs.remove(_prefKey(scopeKey));
        return null;
      }

      final session = _CachedVisitSession.fromJson(decoded);
      if (session.viewId.isNotEmpty &&
          session.isActiveAt(nowMs) &&
          session.ownerKey == ownerKey) {
        _memorySessions[scopeKey] = session;
        return session;
      }

      await prefs.remove(_prefKey(scopeKey));
      return null;
    } catch (e) {
      debugPrint('VisitTrackingService._getActiveSession error: $e');
      return null;
    }
  }

  static Future<void> _saveSession(
    String scopeKey,
    String viewId, {
    required bool wasAuthenticated,
    required String ownerKey,
    required int authEpoch,
  }) async {
    final expiresAtMs =
        DateTime.now().add(_sessionWindow).millisecondsSinceEpoch;
    final session = _CachedVisitSession(
      viewId: viewId,
      expiresAtMs: expiresAtMs,
      wasAuthenticated: wasAuthenticated,
      ownerKey: ownerKey,
      authEpoch: authEpoch,
    );
    _memorySessions[scopeKey] = session;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefKey(scopeKey),
        jsonEncode(session.toJson()),
      );
    } catch (e) {
      debugPrint('VisitTrackingService._saveSession error: $e');
    }
  }

  static Future<void> _clearSession(String scopeKey) async {
    _memorySessions.remove(scopeKey);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefKey(scopeKey));
    } catch (_) {}
  }
}

