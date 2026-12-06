import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:startup_20/core/constants/app_colors.dart';
import 'package:startup_20/data/models/listing_view_model.dart';
import 'package:startup_20/presentation/common_methods/common_methods.dart';
import 'package:url_launcher/url_launcher.dart';

class _ActionBadgeStyle {
  final String label;
  final IconData icon;
  final Color color;

  const _ActionBadgeStyle({
    required this.label,
    required this.icon,
    required this.color,
  });
}

/// Admin-only real-time visitors & leads log backed by `analytics`.
class ListingVisitorsTab extends StatefulWidget {
  final String listingId;

  const ListingVisitorsTab({super.key, required this.listingId});

  @override
  State<ListingVisitorsTab> createState() => _ListingVisitorsTabState();
}

class _ListingVisitorsTabState extends State<ListingVisitorsTab> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedFilter = 'all'; // 'all', 'leads', 'registered', 'guests'

  static const Map<String, _ActionBadgeStyle> _actionStyles = {
    'view': _ActionBadgeStyle(
      label: 'Viewed',
      icon: Icons.visibility_outlined,
      color: AppColors.BLACK_54,
    ),
    'phone': _ActionBadgeStyle(
      label: 'Called',
      icon: Icons.call_outlined,
      color: AppColors.GREEN,
    ),
    'calls': _ActionBadgeStyle(
      label: 'Called',
      icon: Icons.call_outlined,
      color: AppColors.GREEN,
    ),
    'whatsapp': _ActionBadgeStyle(
      label: 'WhatsApp',
      icon: Icons.chat_bubble_outline,
      color: Color(0xFF0F9D58),
    ),
    'directions': _ActionBadgeStyle(
      label: 'Directions',
      icon: Icons.directions_outlined,
      color: Color(0xFF1A73E8),
    ),
    'website': _ActionBadgeStyle(
      label: 'Website',
      icon: Icons.language_outlined,
      color: Color(0xFF5E35B1),
    ),
    'share': _ActionBadgeStyle(
      label: 'Shared',
      icon: Icons.share_outlined,
      color: Color(0xFFE65100),
    ),
    'shares': _ActionBadgeStyle(
      label: 'Shared',
      icon: Icons.share_outlined,
      color: Color(0xFFE65100),
    ),
    'support': _ActionBadgeStyle(
      label: 'Need Help',
      icon: Icons.support_agent_outlined,
      color: AppColors.THEME_COLOR,
    ),
  };

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('analytics')
          .where('listingId', isEqualTo: widget.listingId)
          .orderBy('lastActiveAt', descending: true)
          .limit(100)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _buildErrorState(snapshot.error.toString());
        }

        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(color: AppColors.THEME_COLOR),
          );
        }

        final docs = snapshot.data?.docs ?? const [];
        final allViews = docs.map(ListingView.fromFirestore).toList();
        final filteredViews = _applyFilters(allViews);

        final uniqueVisitorKeys = allViews
            .map(
              (v) =>
                  (v.userId != null && v.userId!.isNotEmpty)
                      ? v.userId!
                      : v.visitorId,
            )
            .where((id) => id.isNotEmpty)
            .toSet();
        final totalSessions = allViews.fold<int>(
          0,
          (total, v) => total + v.sessionCount,
        );
        final convertedCount = allViews.where((v) => v.hasLeadAction).length;

        return Column(
          children: [
            _buildSummaryStrip(
              totalSessions: totalSessions,
              uniqueVisitors: uniqueVisitorKeys.length,
              convertedSessions: convertedCount,
            ),
            _buildControlsSection(),
            Expanded(
              child:
                  allViews.isEmpty
                      ? _buildEmptyState(
                        title: 'No visitor logs yet',
                        subtitle:
                            'Visits and CTA leads for this listing will appear here in real time.',
                      )
                      : filteredViews.isEmpty
                      ? _buildEmptyState(
                        title: 'No matching visitors',
                        subtitle:
                            'Try clearing the search query or switching filter tabs.',
                      )
                      : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        itemCount: filteredViews.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder:
                            (_, index) => _buildVisitorCard(filteredViews[index]),
                      ),
            ),
          ],
        );
      },
    );
  }

  List<ListingView> _applyFilters(List<ListingView> views) {
    final query = _searchQuery.trim().toLowerCase();
    return views.where((view) {
      if (_selectedFilter == 'leads' && !view.hasLeadAction) return false;
      if (_selectedFilter == 'registered' && view.isGuest) return false;
      if (_selectedFilter == 'guests' && !view.isGuest) return false;

      if (query.isEmpty) return true;
      final nameMatch = view.userName.toLowerCase().contains(query);
      final phoneMatch = (view.userPhone ?? '').toLowerCase().contains(query);
      final visitorMatch = view.visitorId.toLowerCase().contains(query);
      return nameMatch || phoneMatch || visitorMatch;
    }).toList();
  }

  Widget _buildSummaryStrip({
    required int totalSessions,
    required int uniqueVisitors,
    required int convertedSessions,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      decoration: BoxDecoration(
        color: AppColors.WHITE,
        border: Border(
          bottom: BorderSide(
            color: AppColors.GREY_SHADE_300.withValues(alpha: 0.7),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildStatPill(
              label: 'Sessions',
              value: '$totalSessions',
              icon: Icons.history_rounded,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _buildStatPill(
              label: 'Visitors',
              value: '$uniqueVisitors',
              icon: Icons.people_outline_rounded,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _buildStatPill(
              label: 'With Leads',
              value: '$convertedSessions',
              icon: Icons.bolt_rounded,
              highlight: convertedSessions > 0,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatPill({
    required String label,
    required String value,
    required IconData icon,
    bool highlight = false,
  }) {
    final accent = highlight ? AppColors.THEME_COLOR : AppColors.BLACK_54;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color:
            highlight
                ? AppColors.THEME_COLOR.withValues(alpha: 0.08)
                : AppColors.GREY_SHADE_50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color:
              highlight
                  ? AppColors.THEME_COLOR.withValues(alpha: 0.25)
                  : AppColors.GREY_SHADE_300.withValues(alpha: 0.8),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: accent),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: highlight ? AppColors.THEME_COLOR : AppColors.BLACK,
                  ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5, color: AppColors.GREY),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControlsSection() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Column(
        children: [
          TextField(
            controller: _searchController,
            onChanged: (val) => setState(() => _searchQuery = val),
            decoration: InputDecoration(
              hintText: 'Search by visitor name or phone...',
              hintStyle: const TextStyle(fontSize: 13, color: AppColors.GREY),
              prefixIcon: const Icon(
                Icons.search,
                size: 19,
                color: AppColors.GREY,
              ),
              suffixIcon:
                  _searchQuery.isNotEmpty
                      ? IconButton(
                        icon: const Icon(
                          Icons.close,
                          size: 18,
                          color: AppColors.GREY,
                        ),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                      : null,
              filled: true,
              fillColor: AppColors.GREY_SHADE_50,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: AppColors.GREY_SHADE_300),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(
                  color: AppColors.GREY_SHADE_300.withValues(alpha: 0.9),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppColors.THEME_COLOR),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildFilterChip('All', 'all'),
                const SizedBox(width: 8),
                _buildFilterChip('With Leads', 'leads'),
                const SizedBox(width: 8),
                _buildFilterChip('Registered', 'registered'),
                const SizedBox(width: 8),
                _buildFilterChip('Guests', 'guests'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, String key) {
    final isSelected = _selectedFilter == key;
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => setState(() => _selectedFilter = key),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.THEME_COLOR : AppColors.GREY_SHADE_100,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: isSelected ? AppColors.WHITE : AppColors.BLACK_54,
          ),
        ),
      ),
    );
  }

  Widget _buildVisitorCard(ListingView view) {
    final phone = view.userPhone;
    final hasPhone = phone != null && phone.isNotEmpty;
    final timeLabel = _formatRelativeTime(view.effectiveTimestamp);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.GREY_SHADE_50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color:
              view.hasLeadAction
                  ? AppColors.THEME_COLOR.withValues(alpha: 0.28)
                  : AppColors.GREY_SHADE_300.withValues(alpha: 0.8),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 17,
                backgroundColor:
                    view.isGuest
                        ? AppColors.GREY_SHADE_300
                        : AppColors.THEME_COLOR.withValues(alpha: 0.14),
                child:
                    view.isGuest
                        ? const Icon(
                          Icons.person_outline,
                          size: 18,
                          color: AppColors.BLACK_54,
                        )
                        : Text(
                          CommonMethods.getInitials(view.userName),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: AppColors.THEME_COLOR,
                          ),
                        ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            view.userName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.bold,
                              color: AppColors.BLACK,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color:
                                view.isGuest
                                    ? AppColors.GREY_SHADE_300.withValues(
                                      alpha: 0.6,
                                    )
                                    : AppColors.THEME_COLOR.withValues(
                                      alpha: 0.12,
                                    ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            view.isGuest ? 'Guest' : 'User',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color:
                                  view.isGuest
                                      ? AppColors.BLACK_54
                                      : AppColors.THEME_COLOR,
                            ),
                          ),
                        ),
                        if (view.sessionCount > 1) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.AMBER.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${view.sessionCount} sessions',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: AppColors.BLACK,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    if (hasPhone)
                      Row(
                        children: [
                          const Icon(
                            Icons.phone_outlined,
                            size: 12,
                            color: AppColors.BLACK_54,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            phone,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.BLACK_54,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(width: 6),
                          InkWell(
                            onTap: () => _copyPhone(phone),
                            borderRadius: BorderRadius.circular(4),
                            child: const Padding(
                              padding: EdgeInsets.all(2),
                              child: Icon(
                                Icons.copy_rounded,
                                size: 13,
                                color: AppColors.THEME_COLOR,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            onTap: () => _callPhone(phone),
                            borderRadius: BorderRadius.circular(4),
                            child: const Padding(
                              padding: EdgeInsets.all(2),
                              child: Icon(
                                Icons.call_outlined,
                                size: 13.5,
                                color: AppColors.GREEN,
                              ),
                            ),
                          ),
                        ],
                      )
                    else
                      Text(
                        _shortVisitorId(view.visitorId),
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.GREY,
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                timeLabel,
                style: const TextStyle(fontSize: 11, color: AppColors.GREY),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children:
                view.actions.toSet().map((rawAction) {
                  final style = _styleForAction(rawAction);
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5.5,
                    ),
                    decoration: BoxDecoration(
                      color: style.color.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(style.icon, size: 13, color: style.color),
                        const SizedBox(width: 5),
                        Text(
                          style.label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: style.color,
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
          ),
        ],
      ),
    );
  }

  _ActionBadgeStyle _styleForAction(String rawAction) {
    final key = rawAction.trim().toLowerCase();
    return _actionStyles[key] ??
        _ActionBadgeStyle(
          label: rawAction,
          icon: Icons.touch_app_outlined,
          color: AppColors.THEME_COLOR,
        );
  }

  String _shortVisitorId(String visitorId) {
    if (visitorId.isEmpty) return 'Anonymous visitor';
    if (visitorId.length <= 18) return visitorId;
    return '${visitorId.substring(0, 15)}...';
  }

  String _formatRelativeTime(DateTime? dt) {
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays == 1) return 'Yesterday';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return DateFormat('MMM d, h:mm a').format(dt);
  }

  Future<void> _copyPhone(String phone) async {
    await Clipboard.setData(ClipboardData(text: phone));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied $phone'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _callPhone(String phone) async {
    final uri = Uri(scheme: 'tel', path: phone);
    try {
      await launchUrl(uri, mode: LaunchMode.platformDefault);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not open dialer: $e')));
    }
  }

  Widget _buildEmptyState({required String title, required String subtitle}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.people_outline_rounded,
              size: 40,
              color: AppColors.GREY,
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: AppColors.BLACK_54,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: AppColors.GREY),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(String error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 36, color: AppColors.RED),
            const SizedBox(height: 10),
            const Text(
              'Unable to load visitor logs',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.bold,
                color: AppColors.BLACK,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              error,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11.5, color: AppColors.GREY),
            ),
          ],
        ),
      ),
    );
  }
}

