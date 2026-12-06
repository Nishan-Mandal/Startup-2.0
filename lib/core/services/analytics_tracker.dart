import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:startup_20/core/services/visit_tracking_service.dart';
import 'package:startup_20/data/models/listing_model.dart';
import 'package:startup_20/data/models/user_model.dart';
import 'package:uuid/uuid.dart';

class _ResolvedVisitorIdentity {
  final String? userId;
  final String userName;
  final String? userPhone;
  final bool isAuthenticated;

  const _ResolvedVisitorIdentity({
    required this.userId,
    required this.userName,
    required this.userPhone,
    required this.isAuthenticated,
  });
}

/// Overview GA4 telemetry response returned by `analyticsApi` (`/listing/analytics`).
class ListingOverviewAnalytics {
  final String listingId;
  final String timeRange;
  final int views;
  final int calls;
  final int whatsapp;
  final int directions;
  final int website;
  final int shares;
  final int support;
  final int totalLeads;
  final double conversionRate;
  final bool cached;

  const ListingOverviewAnalytics({
    required this.listingId,
    required this.timeRange,
    required this.views,
    required this.calls,
    required this.whatsapp,
    required this.directions,
    required this.website,
    required this.shares,
    this.support = 0,
    required this.totalLeads,
    required this.conversionRate,
    this.cached = false,
  });

  factory ListingOverviewAnalytics.fromJson(Map<String, dynamic> json) {
    final leads =
        json['leads'] is Map
            ? Map<String, dynamic>.from(json['leads'] as Map)
            : const <String, dynamic>{};

    final calls = (leads['phone'] as num?)?.toInt() ?? 0;
    final whatsapp = (leads['whatsapp'] as num?)?.toInt() ?? 0;
    final directions = (leads['directions'] as num?)?.toInt() ?? 0;
    final website = (leads['website'] as num?)?.toInt() ?? 0;
    final shares = (leads['shares'] as num?)?.toInt() ?? 0;
    final support = (leads['support'] as num?)?.toInt() ?? 0;
    final computedTotal =
        calls + whatsapp + directions + website + shares + support;
    final views = (json['views'] as num?)?.toInt() ?? 0;

    return ListingOverviewAnalytics(
      listingId: json['listingId']?.toString() ?? '',
      timeRange: json['timeRange']?.toString() ?? '30d',
      views: views,
      calls: calls,
      whatsapp: whatsapp,
      directions: directions,
      website: website,
      shares: shares,
      support: support,
      totalLeads: (json['totalLeads'] as num?)?.toInt() ?? computedTotal,
      conversionRate: (json['conversionRate'] as num?)?.toDouble() ?? 0.0,
      cached: json['cached'] == true,
    );
  }
}

class _OverviewCacheEntry {
  final ListingOverviewAnalytics data;
  final DateTime fetchedAt;

  const _OverviewCacheEntry({required this.data, required this.fetchedAt});
}

class AnalyticsTracker {
  static final FirebaseAnalytics _analytics = FirebaseAnalytics.instance;
  static final http.Client _client = http.Client();

  // In-memory cache taaki baar-baar disk read na karna pade
  static String? _cachedVisitorId;
  static final Map<String, _OverviewCacheEntry> _overviewCache = {};
  static const Duration _overviewCacheTtl = Duration(minutes: 5);

  static const String _visitorIdKey = 'nm_anon_uid';
  static const String _algoliaAppId = 'ULXMZ6K4Q1';
  static const String _algoliaApiKey = 'd109dcb0c3891df78caf00c6d01c7398';

  static String get _analyticsApiBaseUrl {
    final projectId = Firebase.app().options.projectId;
    final resolvedProject =
        projectId.isNotEmpty ? projectId : 'startup20-5eaa7';
    return 'https://us-central1-$resolvedProject.cloudfunctions.net/analyticsApi';
  }

  // =============================================================
  // SECTION A: VISITORS & LEADS TRACKING (GA4 + Algolia + Firestore `analytics`)
  // =============================================================

  // -------------------------------------------------------------
  // 1. VISITOR IDENTITY (Web ke visitorIdentity.js ke mutabiq)
  // -------------------------------------------------------------
  // Persistent anonymous UUID jo local store hoti hai bina kisi user tracking ke
  static Future<String> getVisitorId() async {
    if (_cachedVisitorId != null && _cachedVisitorId!.isNotEmpty) {
      return _cachedVisitorId!;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      String? visitorId = prefs.getString(_visitorIdKey);

      if (visitorId == null || visitorId.isEmpty) {
        visitorId = 'anon_${const Uuid().v4()}';
        await prefs.setString(_visitorIdKey, visitorId);
      }

      _cachedVisitorId = visitorId;
      return visitorId;
    } catch (e) {
      debugPrint('Visitor ID retrieve karne me error: $e');
      return 'anonymous_app_client';
    }
  }

  static Future<_ResolvedVisitorIdentity> _resolveIdentity({
    User? firebaseUser,
    AppUser? appUser,
  }) async {
    final user = FirebaseAuth.instance.currentUser ?? firebaseUser;
    if (user == null || user.isAnonymous) {
      return const _ResolvedVisitorIdentity(
        userId: null,
        userName: 'Guest',
        userPhone: null,
        isAuthenticated: false,
      );
    }

    final matchingAppUser =
        (appUser != null && appUser.userId == user.uid) ? appUser : null;
    final phoneFromAuth = user.phoneNumber?.trim() ?? '';
    final phoneFromAppUser = matchingAppUser?.phone?.trim() ?? '';
    var effectivePhone =
        phoneFromAppUser.isNotEmpty ? phoneFromAppUser : phoneFromAuth;

    var effectiveName = matchingAppUser?.name.trim() ?? '';
    if (effectiveName.isEmpty) {
      effectiveName = user.displayName?.trim() ?? '';
    }

    var hasUserDoc = matchingAppUser != null;

    // If AppUser cache wasn't ready yet right after account switch, fetch once.
    if (!hasUserDoc || effectiveName.isEmpty || effectivePhone.isEmpty) {
      try {
        final userDoc =
            await FirebaseFirestore.instance
                .collection('users')
                .doc(user.uid)
                .get();
        final data = userDoc.data();
        if (userDoc.exists && data != null) {
          hasUserDoc = true;
          final docName = data['name']?.toString().trim() ?? '';
          final docPhone = data['phone']?.toString().trim() ?? '';
          if (effectiveName.isEmpty && docName.isNotEmpty) {
            effectiveName = docName;
          }
          if (effectivePhone.isEmpty && docPhone.isNotEmpty) {
            effectivePhone = docPhone;
          }
        }
      } catch (e) {
        debugPrint('AnalyticsTracker user lookup error: $e');
      }
    }

    final isRealAuth = effectivePhone.isNotEmpty || hasUserDoc;
    if (!isRealAuth) {
      return const _ResolvedVisitorIdentity(
        userId: null,
        userName: 'Guest',
        userPhone: null,
        isAuthenticated: false,
      );
    }

    return _ResolvedVisitorIdentity(
      userId: user.uid,
      userName: effectiveName.isNotEmpty ? effectiveName : 'User',
      userPhone: effectivePhone.isNotEmpty ? effectivePhone : null,
      isAuthenticated: true,
    );
  }

  // -------------------------------------------------------------
  // 2. LISTING DETAIL VIEW (GA4 view_item + Firestore analytics)
  // -------------------------------------------------------------
  // Jab user listing detail screen kholta hai tab ye event fire hota hai
  static Future<void> trackListingView(
    Listing listing, {
    User? firebaseUser,
    AppUser? appUser,
    bool isPreview = false,
  }) async {
    // Agar listing preview mode me hai toh fake view record nahi hona chahiye
    if (isPreview || listing.listingId == 'preview-listing') {
      return;
    }

    try {
      await _analytics.logEvent(
        name: 'view_item',
        parameters: {
          'item_id': listing.listingId,
          'item_name': listing.name,
          'item_category': listing.category,
          'content_type': 'listing',
          'listing_id': listing.listingId,
          'listing_name': listing.name,
          'listing_category': listing.category,
        },
      );
      if (kDebugMode) {
        debugPrint('[Analytics Event: view_item] Listing: ${listing.name}');
      }
    } catch (e) {
      debugPrint('trackListingView error: $e');
    }

    final visitorId = await getVisitorId();
    final identity = await _resolveIdentity(
      firebaseUser: firebaseUser,
      appUser: appUser,
    );

    await VisitTrackingService.recordListingVisit(
      listingId: listing.listingId,
      listingName: listing.name,
      visitorId: visitorId,
      userId: identity.userId,
      userName: identity.userName,
      userPhone: identity.userPhone,
      isAuthenticated: identity.isAuthenticated,
    );
  }

  // -------------------------------------------------------------
  // 3. OUTBOUND LEADS TRACKING (GA4 + Firestore analytics.actions)
  // -------------------------------------------------------------
  // Call, WhatsApp, Maps, Website, Share par click hone par ye call hoga
  static Future<void> trackOutboundAction({
    required Listing listing,
    required String actionType, // 'phone', 'whatsapp', 'directions', 'website', 'share', 'support'
    String? targetValue,
    User? firebaseUser,
    AppUser? appUser,
    bool isPreview = false,
  }) async {
    if (isPreview || listing.listingId == 'preview-listing') {
      return;
    }

    final normalizedAction = VisitTrackingService.normalizeActionTag(actionType);

    try {
      await _analytics.logEvent(
        name: 'listing_lead_action',
        parameters: {
          'action_type': normalizedAction,
          'target_value': targetValue ?? '',
          'listing_id': listing.listingId,
          'listing_name': listing.name,
          'listing_category': listing.category,
        },
      );
      if (kDebugMode) {
        debugPrint(
          '[Analytics Event: listing_lead_action] Type: $normalizedAction | Listing: ${listing.name}',
        );
      }
    } catch (e) {
      debugPrint('trackOutboundAction error: $e');
    }

    final visitorId = await getVisitorId();
    final identity = await _resolveIdentity(
      firebaseUser: firebaseUser,
      appUser: appUser,
    );

    await VisitTrackingService.recordListingAction(
      listingId: listing.listingId,
      listingName: listing.name,
      visitorId: visitorId,
      actionType: normalizedAction,
      userId: identity.userId,
      userName: identity.userName,
      userPhone: identity.userPhone,
      isAuthenticated: identity.isAuthenticated,
    );
  }

  // -------------------------------------------------------------
  // 4. SEARCH RESULT CLICK (GA4 select_item + Algolia Insights)
  // -------------------------------------------------------------
  // Search me hit tap hone par GA4 aur Algolia dono ko telemetry bhejte hain
  static Future<void> trackSearchClick({
    required String? queryID,
    required String objectID,
    required int position,
    required String listingName,
    required String category,
  }) async {
    final visitorId = await getVisitorId();

    // 1. Firebase GA4 ko select_item event
    try {
      await _analytics.logEvent(
        name: 'select_item',
        parameters: {
          'item_id': objectID,
          'item_name': listingName,
          'item_category': category,
          if (queryID != null && queryID.isNotEmpty) 'search_query_id': queryID,
          'search_position': position,
        },
      );
      if (kDebugMode) {
        debugPrint(
          '[Analytics Event: select_item] ID: $objectID, QueryID: $queryID, Pos: $position',
        );
      }
    } catch (e) {
      debugPrint('trackSearchClick GA4 error: $e');
    }

    // 2. Algolia Insights API ko click event (agar queryID present ho)
    if (queryID == null || queryID.isEmpty || objectID.isEmpty) {
      return;
    }

    try {
      final url = Uri.parse('https://insights.algolia.io/1/events');
      final payload = {
        'events': [
          {
            'eventType': 'click',
            'eventName': 'Listing Clicked After Search',
            'index': 'Listings',
            'userToken': visitorId,
            'queryID': queryID,
            'objectIDs': [objectID],
            'positions': [position <= 0 ? 1 : position],
            'timestamp': DateTime.now().millisecondsSinceEpoch,
          }
        ]
      };

      final response = await _client.post(
        url,
        headers: {
          'X-Algolia-Application-Id': _algoliaAppId,
          'X-Algolia-API-Key': _algoliaApiKey,
          'Content-Type': 'application/json',
        },
        body: jsonEncode(payload),
      );

      if (response.statusCode != 200 && kDebugMode) {
        debugPrint(
          'Algolia Insights response (${response.statusCode}): ${response.body}',
        );
      }
    } catch (e) {
      debugPrint('Algolia Insights click error: $e');
    }
  }

  // =============================================================
  // SECTION B: OVERVIEW ANALYTICS FETCH (GA4 `analyticsApi` Backend)
  // =============================================================

  /// Clears cached Overview analytics (for all listings or a single listing).
  static void clearOverviewCache([String? listingId]) {
    if (listingId == null || listingId.isEmpty) {
      _overviewCache.clear();
      return;
    }
    _overviewCache.removeWhere((key, _) => key.startsWith('${listingId}_'));
  }

  /// Returns cached Overview analytics synchronously if still within TTL.
  static ListingOverviewAnalytics? getCachedListingOverviewAnalytics({
    required String listingId,
    String timeRange = '30d',
  }) {
    if (listingId.isEmpty || listingId == 'preview-listing') {
      return null;
    }

    final normalizedRange =
        (timeRange == '7d' || timeRange == '90d') ? timeRange : '30d';
    final cacheKey = '${listingId}_$normalizedRange';
    final cached = _overviewCache[cacheKey];
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < _overviewCacheTtl) {
      return cached.data;
    }
    return null;
  }

  /// Fetches real-range (7d / 30d / 90d) GA4 Overview views & leads for a
  /// single listing from `analyticsApi` (`/listing/analytics`).
  static Future<ListingOverviewAnalytics?> fetchListingOverviewAnalytics({
    required String listingId,
    String timeRange = '30d',
    bool forceRefresh = false,
  }) async {
    if (listingId.isEmpty || listingId == 'preview-listing') {
      return null;
    }

    final normalizedRange =
        (timeRange == '7d' || timeRange == '90d') ? timeRange : '30d';
    final cacheKey = '${listingId}_$normalizedRange';

    if (!forceRefresh) {
      final cached = getCachedListingOverviewAnalytics(
        listingId: listingId,
        timeRange: normalizedRange,
      );
      if (cached != null) {
        return cached;
      }
    }

    try {
      final user = FirebaseAuth.instance.currentUser;
      final idToken = await user?.getIdToken();
      if (idToken == null || idToken.isEmpty) {
        return null;
      }

      final uri = Uri.parse('$_analyticsApiBaseUrl/listing/analytics').replace(
        queryParameters: {
          'listingId': listingId,
          'timeRange': normalizedRange,
        },
      );

      final response = await _client
          .get(
            uri,
            headers: {
              'Authorization': 'Bearer $idToken',
              'Content-Type': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        if (kDebugMode) {
          debugPrint(
            '[Overview Analytics] HTTP ${response.statusCode}: ${response.body}',
          );
        }
        return null;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }

      final parsed = ListingOverviewAnalytics.fromJson(decoded);
      _overviewCache[cacheKey] = _OverviewCacheEntry(
        data: parsed,
        fetchedAt: DateTime.now(),
      );
      return parsed;
    } catch (e) {
      debugPrint('fetchListingOverviewAnalytics error: $e');
      return null;
    }
  }
}

