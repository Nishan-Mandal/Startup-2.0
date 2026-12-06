import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:startup_20/core/constants/app_colors.dart';
import 'package:startup_20/presentation/common_methods/common_methods.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final ValueNotifier<bool> _isMarkingAll = ValueNotifier<bool>(false);
  late final Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  _notificationsStream;

  @override
  void initState() {
    super.initState();
    _notificationsStream = _getUserNotifications();
  }

  @override
  void dispose() {
    _isMarkingAll.dispose();
    super.dispose();
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message, textAlign: TextAlign.center),
        ),
      );
  }

  /// Stream user-specific notifications
  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _getUserNotifications() {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null || user.isAnonymous) {
      // Anonymous users cannot have notifications
      return const Stream.empty();
    }

    return FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('notifications')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) => snapshot.docs);
  }

  /// Marks a user-specific notification as read
  Future<void> _markAsRead(QueryDocumentSnapshot<Map<String, dynamic>> doc) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('notifications')
          .doc(doc.id)
          .update({'isRead': true});
    } catch (e) {
      debugPrint('❌ Error marking notification as read: $e');
    }
  }

  Future<void> _confirmMarkAllAsRead() async {
    if (_isMarkingAll.value) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: AppColors.WHITE,
          surfaceTintColor: AppColors.WHITE,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: AppColors.THEME_COLOR.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.done_all_rounded,
                  color: AppColors.THEME_COLOR,
                  size: 28,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                "Mark all as read?",
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.bold,
                  color: AppColors.BLACK,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                "All unread notifications will be marked as read.",
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: AppColors.BLACK_54,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.BLACK_54,
                        side: BorderSide(
                          color: AppColors.GREY_SHADE_300.withValues(alpha: 0.9),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        "Cancel",
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.THEME_COLOR,
                        foregroundColor: AppColors.WHITE,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        "Mark All",
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );

    if (confirmed == true) {
      await _markAllAsRead();
    }
  }

  /// Marks all unread user notifications as read in batches
  Future<void> _markAllAsRead() async {
    if (_isMarkingAll.value) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous) return;

    _isMarkingAll.value = true;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('notifications')
          .get();

      final unreadDocs = snapshot.docs
          .where((doc) => doc.data()['isRead'] != true)
          .toList();

      if (unreadDocs.isEmpty) {
        _showSnack("All notifications are already read");
        return;
      }

      const int batchLimit = 500;
      for (int i = 0; i < unreadDocs.length; i += batchLimit) {
        final batch = FirebaseFirestore.instance.batch();
        final chunk = unreadDocs.skip(i).take(batchLimit);
        for (final doc in chunk) {
          batch.update(doc.reference, {'isRead': true});
        }
        await batch.commit();
      }

      final count = unreadDocs.length;
      _showSnack(
        count == 1
            ? "1 notification marked as read"
            : "$count notifications marked as read",
      );
    } catch (e) {
      debugPrint('❌ Error marking all notifications as read: $e');
      _showSnack("Failed to mark notifications as read");
    } finally {
      _isMarkingAll.value = false;
    }
  }

  /// Handles navigation when notification is tapped
  void _handleNavigation(BuildContext context, Map<String, dynamic> notif) {
    final data = notif['data'] as Map<String, dynamic>? ?? {};
    final route = data['route'];
    if (route == null) return;

    switch (route) {
      case '/listing':
        final listingId = data['listingId'];
        if (listingId != null) {
          Navigator.pushNamed(
            context,
             '/listing/$listingId',
          );
        }
        break;

      case '/chatRoom':
        final conversationId = data['conversationId'];
        if (conversationId != null) {
          Navigator.pushNamed(
            context,
            route,
            arguments: {'conversationId': conversationId},
          );
        }
        break;

      default:
        Navigator.pushNamed(context, route);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      stream: _notificationsStream,
      builder: (context, snapshot) {
        final notifications = snapshot.data ?? const [];
        final hasUnread = notifications.any(
          (doc) => doc.data()['isRead'] != true,
        );

        return Scaffold(
          backgroundColor: AppColors.GREY_SHADE_100,
          appBar: AppBar(
            title: const Text(
              "Notifications",
              style: TextStyle(color: AppColors.WHITE),
            ),
            iconTheme: const IconThemeData(color: AppColors.WHITE),
            centerTitle: true,
            backgroundColor: AppColors.THEME_COLOR,
            actions: [
              ValueListenableBuilder<bool>(
                valueListenable: _isMarkingAll,
                builder: (context, isMarking, _) {
                  if (isMarking) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: AppColors.WHITE,
                          ),
                        ),
                      ),
                    );
                  }

                  return PopupMenuButton<String>(
                    color: AppColors.WHITE,
                    surfaceTintColor: AppColors.WHITE,
                    icon: const Icon(Icons.more_vert, color: AppColors.WHITE),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    onSelected: (value) {
                      if (value == 'mark_all_read' && hasUnread) {
                        _confirmMarkAllAsRead();
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem<String>(
                        value: 'mark_all_read',
                        enabled: hasUnread,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.done_all,
                              color:
                                  hasUnread
                                      ? AppColors.THEME_COLOR
                                      : AppColors.GREY.withValues(alpha: 0.65),
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Text(
                              "Mark all as read",
                              style: TextStyle(
                                color:
                                    hasUnread
                                        ? AppColors.BLACK
                                        : AppColors.GREY.withValues(alpha: 0.75),
                                fontWeight:
                                    hasUnread
                                        ? FontWeight.w500
                                        : FontWeight.normal,
                              ),
                            ),
                            if (!hasUnread) ...[
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.GREY_SHADE_100,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  "All read",
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.GREY.withValues(
                                      alpha: 0.85,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
          body: _buildNotificationsBody(snapshot, notifications),
        );
      },
    );
  }

  Widget _buildNotificationsBody(
    AsyncSnapshot<List<QueryDocumentSnapshot<Map<String, dynamic>>>> snapshot,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> notifications,
  ) {
    if (snapshot.connectionState == ConnectionState.waiting &&
        !snapshot.hasData) {
      return const Center(child: CircularProgressIndicator());
    }

    if (notifications.isEmpty) {
      return const Center(child: Text("No notifications yet"));
    }

    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: notifications.length,
      itemBuilder: (context, index) {
        final doc = notifications[index];
        final notif = doc.data();
        final title = notif["title"] ?? "";
        final body = notif["body"] ?? "";
        final type = notif["type"] ?? "system";
        final isRead = notif["isRead"] ?? false;
        final createdAt = (notif["createdAt"] as Timestamp?)?.toDate();

        IconData iconData;
        switch (type) {
          case 'offer':
            iconData = Icons.local_offer;
            break;
          case 'chat':
            iconData = Icons.chat_bubble;
            break;
          case 'reminder':
            iconData = Icons.alarm;
            break;
          case 'alert':
            iconData = Icons.warning;
            break;
          default:
            iconData = Icons.notifications;
        }

        return GestureDetector(
          key: ValueKey(doc.id),
          onTap: () async {
            _handleNavigation(context, notif);
            await _markAsRead(doc);
          },
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              color: isRead ? AppColors.GREY_SHADE_300 : AppColors.WHITE,
              borderRadius: BorderRadius.circular(12),
              boxShadow: [
                if (!isRead)
                  BoxShadow(
                    color: AppColors.BLACK_12.withOpacity(0.15),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
              ],
            ),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: AppColors.THEME_COLOR.withOpacity(0.2),
                child: Icon(iconData, color: AppColors.THEME_COLOR),
              ),
              title: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(body),
                  const SizedBox(height: 4),
                  Text(
                    CommonMethods.formatMessageTime(createdAt),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.BLACK_54,
                    ),
                  ),
                ],
              ),
              trailing:
                  !isRead
                      ? const Icon(
                        Icons.circle,
                        color: AppColors.THEME_COLOR,
                        size: 12,
                      )
                      : null,
            ),
          ),
        );
      },
    );
  }
}
