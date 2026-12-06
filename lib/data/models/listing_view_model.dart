import 'package:cloud_firestore/cloud_firestore.dart';

/// Represents a single 30-minute user/visitor session in `analytics`.
class ListingView {
  final String viewId;
  final String listingId;
  final String listingName;
  final String? userId;
  final String userName;
  final String? userPhone;
  final String visitorId;
  final bool isAuthenticated;
  final DateTime? visitedAt;
  final DateTime? lastActiveAt;
  final List<String> actions;
  final int sessionCount;

  const ListingView({
    required this.viewId,
    required this.listingId,
    required this.listingName,
    this.userId,
    required this.userName,
    this.userPhone,
    required this.visitorId,
    required this.isAuthenticated,
    this.visitedAt,
    this.lastActiveAt,
    required this.actions,
    this.sessionCount = 1,
  });

  bool get isGuest => !isAuthenticated || userId == null || userId!.isEmpty;

  List<String> get leadActions =>
      actions.where((action) => action != 'view').toList();

  bool get hasLeadAction => leadActions.isNotEmpty;

  DateTime? get effectiveTimestamp => lastActiveAt ?? visitedAt;

  factory ListingView.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    return ListingView.fromMap(data, viewId: doc.id);
  }

  factory ListingView.fromMap(
    Map<String, dynamic> data, {
    String viewId = '',
  }) {
    final rawActions = data['actions'] as List<dynamic>? ?? const [];
    final parsedActions = rawActions
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final rawName = data['userName']?.toString().trim() ?? '';
    final rawPhone = data['userPhone']?.toString().trim();
    final rawUserId = data['userId']?.toString().trim();

    final rawSessionCount = (data['sessionCount'] as num?)?.toInt() ?? 1;

    return ListingView(
      viewId: viewId,
      listingId: data['listingId']?.toString() ?? '',
      listingName: data['listingName']?.toString() ?? '',
      userId: (rawUserId != null && rawUserId.isNotEmpty) ? rawUserId : null,
      userName: rawName.isNotEmpty ? rawName : 'Guest',
      userPhone: (rawPhone != null && rawPhone.isNotEmpty) ? rawPhone : null,
      visitorId: data['visitorId']?.toString() ?? '',
      isAuthenticated: data['isAuthenticated'] == true,
      visitedAt: _parseTimestamp(data['visitedAt']),
      lastActiveAt: _parseTimestamp(data['lastActiveAt']),
      actions: parsedActions.isNotEmpty ? parsedActions : const ['view'],
      sessionCount: rawSessionCount > 0 ? rawSessionCount : 1,
    );
  }

  static DateTime? _parseTimestamp(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value);
    return null;
  }
}

