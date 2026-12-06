import 'dart:async';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_svg/svg.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:startup_20/core/constants/app_colors.dart';
import 'package:startup_20/data/models/listing_model.dart';
import 'package:startup_20/data/models/review_model.dart';
import 'package:startup_20/data/models/user_model.dart';
import 'package:startup_20/presentation/common_methods/common_methods.dart';
import 'package:startup_20/presentation/common_widgets/common_widgets.dart';
import 'package:startup_20/presentation/screens/add_listing_screen.dart';
import 'package:startup_20/presentation/screens/conversation/chat_room_screen.dart';
import 'package:startup_20/providers/auth_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import 'package:startup_20/core/services/listing_deletion_service.dart';
import 'package:startup_20/core/services/analytics_tracker.dart';
import 'package:startup_20/presentation/screens/listing_analytics_screen.dart';

class ListingDetailScreen extends StatefulWidget {
  final Listing listing;
  final List<Listing> similarListings;
  final bool isPreview;
  final bool isEditing;

  const ListingDetailScreen({
    super.key,
    required this.listing,
    required this.similarListings,
    this.isPreview = false,
    this.isEditing = false,
  });

  @override
  State<ListingDetailScreen> createState() => _ListingDetailScreenState();
}

class _ListingDetailScreenState extends State<ListingDetailScreen> {
  final PageController _pageController = PageController();
  late Listing currentListing;
  int _currentPage = 0;
  bool _isChatLoading = false;
  bool _isApproving = false;
  bool _isLoading = false;
  double _progress = 0;
  Timer? _progressIndicator;
  bool _isLiked = false;
  int _likes = 0;
  AppUser? listingUser;
  bool _isCheckingDuplicates = false;
  bool _hasCheckedDuplicates = false;
  List<DuplicateListingMatch> _duplicateMatches = [];

  static const List<String> weekDays = [
    "Monday",
    "Tuesday",
    "Wednesday",
    "Thursday",
    "Friday",
    "Saturday",
    "Sunday",
  ];

  bool _isFavorite = false;
  final TextEditingController _reviewController = TextEditingController();

  @override
  void initState() {
    super.initState();
    currentListing = widget.listing;
    if (!widget.isPreview) {
      _getListingOwner();
      _checkIfFavorite();
      _checkIfLiked();
      // Web ke view_item + analytics telemetry ki tarah visit record kar rahe hain
      final authProvider = Provider.of<AppAuthProvider>(context, listen: false);
      AnalyticsTracker.trackListingView(
        currentListing,
        firebaseUser: authProvider.firebaseUser,
        appUser: authProvider.appUser,
        isPreview: widget.isPreview,
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hasCheckedDuplicates && !widget.isPreview) {
      final appUser = Provider.of<AppAuthProvider>(context).appUser;
      if (appUser != null) {
        _hasCheckedDuplicates = true;
        final isPending = currentListing.verifiedBy == null ||
            currentListing.verifiedBy!.isEmpty;
        if (appUser.role == 'admin' && isPending) {
          _checkDuplicateListings();
        }
      }
    }
  }

  void _getListingOwner() async {
    listingUser = await CommonMethods.getUser(currentListing.ownerId);
  }

  // ---------- Helper Methods ----------
  String getRatingLabel(double rating) {
    if (rating <= 1) return "Poor";
    if (rating <= 2) return "Good";
    if (rating <= 3) return "Very Good";
    if (rating <= 4) return "Excellent";
    return "Outstanding";
  }

  Future<void> _increaseViewCount() async {
    try {
      if (widget.isPreview) {
        return;
      }
      await FirebaseFirestore.instance
          .collection('listings')
          .doc(currentListing.listingId)
          .update({'views': FieldValue.increment(1)});
    } catch (e) {
      debugPrint('❌ Failed to increase view count: $e');
    }
  }

  Future<void> _checkIfFavorite() async {
    if (AppAuthProvider.isAnonymousUser()) return;
    final userId = FirebaseAuth.instance.currentUser!.uid;
    final doc =
        await FirebaseFirestore.instance
            .collection('users')
            .doc(userId)
            .collection('favorites')
            .doc(currentListing.listingId)
            .get();

    if (mounted) {
      setState(() {
        _isFavorite = doc.exists;
      });
    }
  }

  Future<void> _checkIfLiked() async {
    _likes = currentListing.likes;
    if (AppAuthProvider.isAnonymousUser()) return;

    final userId = FirebaseAuth.instance.currentUser!.uid;

    final doc =
        await FirebaseFirestore.instance
            .collection('listings')
            .doc(currentListing.listingId)
            .collection('likedBy')
            .doc(userId)
            .get();

    if (mounted) {
      setState(() => _isLiked = doc.exists);
    }
  }

  Future<void> _toggleFavorite() async {
    if (AppAuthProvider.isAnonymousUser()) {
      CommonMethods.navigateToSignInScreen(context);
      return;
    }

    final userId = FirebaseAuth.instance.currentUser!.uid;
    final favRef = FirebaseFirestore.instance
        .collection('users')
        .doc(userId)
        .collection('favorites')
        .doc(currentListing.listingId);

    try {
      if (_isFavorite) {
        setState(() => _isFavorite = false);
        await favRef.delete();

        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text("Removed from favorites")));
      } else {
        setState(() => _isFavorite = true);
        await favRef.set({
          'listingId': currentListing.listingId,
          'name': currentListing.name,
          'image': currentListing.images.first.fullUrl,
          'createdAt': FieldValue.serverTimestamp(),
        });

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Added to favorites"),
            backgroundColor: AppColors.GREEN,
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error updating favorites: $e")));
    }
  }

  Future<List<Listing>> fetchListings() async {
    if (widget.isPreview) return [];

    if (widget.similarListings.isNotEmpty) {
      return widget.similarListings
          .where((listing) => listing.listingId != currentListing.listingId)
          .toList();
    }

    final snapshot =
        await FirebaseFirestore.instance
            .collection("listings")
            .where("category", isEqualTo: currentListing.category)
            .where("verifiedBy", isNull: false)
            .orderBy("createdAt", descending: true)
            .get();

    return snapshot.docs
        .map((doc) => Listing.fromJson(doc.data()))
        .where((listing) => listing.listingId != currentListing.listingId)
        .toList();
  }

  void _trackLead(String type, {String? targetValue}) {
    if (widget.isPreview) return;
    final authProvider = Provider.of<AppAuthProvider>(context, listen: false);
    AnalyticsTracker.trackOutboundAction(
      listing: currentListing,
      actionType: type,
      targetValue: targetValue,
      firebaseUser: authProvider.firebaseUser,
      appUser: authProvider.appUser,
      isPreview: widget.isPreview,
    );
  }

  void _launchCaller(String phoneNumber) async {
    if (AppAuthProvider.isAnonymousUser()) {
      CommonMethods.navigateToSignInScreen(context);
      return;
    }
    _trackLead('phone', targetValue: phoneNumber);
    final Uri launchUri = Uri(scheme: 'tel', path: phoneNumber);
    try {
      bool launched = await launchUrl(
        launchUri,
        mode: LaunchMode.platformDefault,
      );
      if (!launched) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Could not launch dialer")),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error launching dialer: $e")));
    }
  }

  Future<void> _handleListingApproval() async {
    try {
      setState(() => _isApproving = true);
      await FirebaseFirestore.instance
          .collection("listings")
          .doc(currentListing.listingId)
          .update({
            "verifiedBy":
                FirebaseAuth.instance.currentUser?.displayName ?? "admin",
            "updatedAt": FieldValue.serverTimestamp(),
          });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("Listing approved successfully!"),
          backgroundColor: AppColors.GREEN,
        ),
      );
      setState(() => _isApproving = false);
      Navigator.of(context).pop();
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Error: $e"), backgroundColor: AppColors.RED),
      );
      setState(() => _isApproving = false);
    }
  }

  Future<Uint8List?> _compressImage(
    File file, {
    required int targetSize,
    required int quality,
  }) async {
    try {
      if (kIsWeb) {
        return await file.readAsBytes();
      }

      final result = await FlutterImageCompress.compressWithFile(
        file.absolute.path,

        // Resize first
        minWidth: targetSize,
        minHeight: targetSize,

        // Then compress
        quality: quality,

        // WebP produces much smaller files
        format: CompressFormat.webp,
      );

      if (result == null) {
        throw Exception("Image compression failed");
      }

      return result;
    } catch (e) {
      debugPrint("Compression error: $e");

      try {
        return await file.readAsBytes();
      } catch (_) {
        return null;
      }
    }
  }


  final Map<String, int> _bytesTransferred = {};
  int _totalBytes = 0;

  void _updateOverallProgress() {
    if (_totalBytes == 0 || !mounted) return;
    final transferred = _bytesTransferred.values.fold<int>(0, (a, b) => a + b);
    setState(() {
      _progress = (transferred / _totalBytes).clamp(0.0, 1.0);
    });
  }

  Future<List<Map<String, dynamic>>> _uploadImages(
    String listingId,
    List<File> files,
  ) async {
    _bytesTransferred.clear();
    _totalBytes = 0;

    // parallel compression kr rhe hai
    final compressedList = await Future.wait(
      files.map((file) async {
        final results = await Future.wait([
          _compressImage(file, targetSize: 1280, quality: 75), //full image ke lie hai ye
          _compressImage(file, targetSize: 200, quality: 50), //thumb image ke lie hai ye
        ]);
        return {"full": results[0]!, "thumb": results[1]!};
      }),
    );

    // abb total kitne bytes transfer hua wo pta hai
    _totalBytes = compressedList.fold<int>(
      0,
      (sum, item) =>
          sum +
          (item["full"] as Uint8List).length +
          (item["thumb"] as Uint8List).length,
    );

    // parallel upload kr rhe hai, thumb aur full bhi parallely uplload ho rha hai
    return await Future.wait(
      compressedList.map(
        (item) => _uploadCompressed(
          listingId,
          item["full"] as Uint8List,
          item["thumb"] as Uint8List,
        ),
      ),
    );
  }

  Future<Map<String, dynamic>> _uploadCompressed(
    String listingId,
    Uint8List fullData,
    Uint8List thumbData,
  ) async {
    final storageRef = FirebaseStorage.instance.ref();
    final fileId = const Uuid().v4();

    final fullRef = storageRef.child("listings/$listingId/full_$fileId.webp");
    final thumbRef = storageRef.child("listings/$listingId/thumb_$fileId.webp");

    final fullTask = fullRef.putData(
      fullData,
      SettableMetadata(contentType: "image/webp"),
    );
    final thumbTask = thumbRef.putData(
      thumbData,
      SettableMetadata(contentType: "image/webp"),
    );

    fullTask.snapshotEvents.listen((s) {
      _bytesTransferred["full_$fileId"] = s.bytesTransferred;
      _updateOverallProgress();
    });
    thumbTask.snapshotEvents.listen((s) {
      _bytesTransferred["thumb_$fileId"] = s.bytesTransferred;
      _updateOverallProgress();
    });

    await Future.wait([fullTask, thumbTask]);

    final fullUrl = await fullRef.getDownloadURL();
    final thumbUrl = await thumbRef.getDownloadURL();

    return {"fileId": fileId, "fullUrl": fullUrl, "thumbUrl": thumbUrl};
  }

  /// Submit contribution
  Future<void> _submitContribution() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    _progress = 0;
    try {
      // validation unchanged...

      final firestore = FirebaseFirestore.instance;

      String listingId;

      if (widget.isEditing) {
        listingId = currentListing.listingId;
      } else {
        listingId = firestore.collection("listings").doc().id;
      }

      // ⭐ Upload only local images
      final uploadedNewImages = await _uploadImages(
        listingId,
        currentListing.localImages ?? [],
      );

      // Uploaded images ko local file paths se map kar rahe hain
      final localFiles = currentListing.localImages ?? [];
      final uploadedMap = <String, ImageFile>{};
      for (int i = 0; i < localFiles.length && i < uploadedNewImages.length; i++) {
        final img = uploadedNewImages[i];
        uploadedMap[localFiles[i].path] = ImageFile(
          fileId: img["fileId"],
          fullUrl: img["fullUrl"],
          thumbUrl: img["thumbUrl"],
        );
      }

      final remoteMap = {
        for (var r in currentListing.images)
          (r.fileId.isNotEmpty ? r.fileId : r.thumbUrl): r
      };

      // User ke set kiye hue exact sequence me final images list rebuild kar rahe hain
      List<ImageFile> finalImages = [];
      if (currentListing.imageOrder != null &&
          currentListing.imageOrder!.isNotEmpty) {
        for (final key in currentListing.imageOrder!) {
          if (key.startsWith('remote:')) {
            final id = key.substring(7);
            if (remoteMap.containsKey(id)) finalImages.add(remoteMap[id]!);
          } else if (key.startsWith('local:')) {
            final path = key.substring(6);
            if (uploadedMap.containsKey(path)) finalImages.add(uploadedMap[path]!);
          }
        }
        // Safety check: agar koi image reh gayi ho toh append ho jaye
        for (final r in currentListing.images) {
          if (!finalImages.contains(r)) finalImages.add(r);
        }
        for (final u in uploadedMap.values) {
          if (!finalImages.contains(u)) finalImages.add(u);
        }
      } else {
        finalImages = [
          ...currentListing.images,
          ...uploadedMap.values,
        ];
      }
      // ⭐ MODIFIED — create Listing model
      final listing = Listing(
        listingId: listingId,
        contributionId: '',
        name: currentListing.name,
        address: currentListing.address,
        description: currentListing.description,
        details: currentListing.details,
        detailsOrder: currentListing.detailsOrder,
        geo: currentListing.geo,
        phone: currentListing.phone,
        email: currentListing.email,
        alternatePhone: currentListing.alternatePhone,
        category: currentListing.category,
        categoryId: currentListing.categoryId,
        tags: currentListing.tags,
        addedBy: currentListing.addedBy,
        updatedBy: currentListing.updatedBy,
        ownerId: currentListing.ownerId,
        ownerName: currentListing.ownerName,
        claimStatus: "pending",
        isDeleted: currentListing.isDeleted,
        verifiedBy: null,
        createdAt: currentListing.createdAt,
        updatedAt: DateTime.now(),
        images: finalImages,
        reviews: currentListing.reviews,
        ratingCount: currentListing.ratingCount,
        rating: currentListing.rating,
        isClaimed: currentListing.isClaimed,
        since: currentListing.since,
        likes: currentListing.likes,
        views: currentListing.views,
        isPremium: false,
        social: currentListing.social,
        ratingStats: currentListing.ratingStats,
        factorAvgRatings: currentListing.factorAvgRatings,
        businessHours: currentListing.businessHours,
      );

      //Update or Create
      if (widget.isEditing) {
        await firestore
            .collection("listings")
            .doc(listingId)
            .update(listing.toJson());
      } else {
        await firestore
            .collection("listings")
            .doc(listingId)
            .set(listing.toJson());
      }

      setState(() {
        _progress = 1;
      });

      //draft issue cleared.....draft remove nhi ho rha tha shared preferences se
      if (!widget.isEditing) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove("listingDraft");
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.isEditing ? "Listing updated!" : "Contribution submitted!",
            textAlign: TextAlign.center,
          ),
          backgroundColor: AppColors.GREEN,
        ),
      );

      Navigator.pop(context, true);
      Navigator.pop(context, true);
      if (widget.isEditing) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      debugPrint("Error: $e");
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error: $e")));
    } finally {
      _progressIndicator?.cancel();
      if (!mounted) {
        setState(() {
          _isLoading = false;
          _progress = 0;
        });
      }
    }
  }

  void _shareListing() {
    _trackLead('share');
    final shareUrl = "https://needmet.in/listing/${currentListing.listingId}";
    SharePlus.instance.share(
      ShareParams(text: 'Check out this listing on NeedMet:\n$shareUrl'),
    );
  }

  isURL(String text) {
    final urlPattern = RegExp(
      r'(https?:\/\/)?([a-zA-Z0-9.-]+\.[a-zA-Z]{2,})(\/\S*)?',
    );
    return urlPattern.hasMatch(text);
  }

  Future<void> checkIfLiked(String listingId) async {
    if (AppAuthProvider.isAnonymousUser()) return;

    final userId = FirebaseAuth.instance.currentUser!.uid;

    final doc =
        await FirebaseFirestore.instance
            .collection('listings')
            .doc(listingId)
            .collection('likedBy')
            .doc(userId)
            .get();

    if (mounted) {
      setState(() => _isLiked = doc.exists);
    }
  }

  Future<void> toggleLike(Listing listing) async {
    if (AppAuthProvider.isAnonymousUser()) {
      CommonMethods.navigateToSignInScreen(context);
      return;
    }

    if (widget.isPreview) return;

    // 🔹 Optimistic UI update
    final previousLiked = _isLiked;
    final previousLikes = _likes;

    _isLiked = !_isLiked;
    _likes += _isLiked ? 1 : -1;
    listing.likes = _likes;

    if (_likes < 0) _likes = 0;
    setState(() {});

    final userId = FirebaseAuth.instance.currentUser!.uid;
    final firestore = FirebaseFirestore.instance;

    final listingRef = firestore.collection('listings').doc(listing.listingId);
    final likeRef = listingRef.collection('likedBy').doc(userId);

    try {
      await firestore.runTransaction((transaction) async {
        final listingSnap = await transaction.get(listingRef);
        if (!listingSnap.exists) {
          throw Exception("Listing not found");
        }

        final data = listingSnap.data() as Map<String, dynamic>;
        final currentLikes = (data['likes'] as int?) ?? 0;

        final likeSnap = await transaction.get(likeRef);

        if (likeSnap.exists) {
          // 🔴 Unlike
          transaction.delete(likeRef);
          transaction.update(listingRef, {
            'likes': currentLikes > 0 ? currentLikes - 1 : 0,
          });
        } else {
          // 🟢 Like
          transaction.set(likeRef, {
            'userId': userId,
            'createdAt': FieldValue.serverTimestamp(),
          });
          transaction.update(listingRef, {'likes': currentLikes + 1});
        }
      });
    } catch (e) {
      // 🔥 Rollback UI on failure
      _isLiked = previousLiked;
      _likes = previousLikes;
      setState(() {});

      debugPrint("❌ Like toggle failed: $e");
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Failed to update like")));
    }
  }

  void showRateListingBottomSheet(BuildContext context, Listing listing) {
    if (widget.isPreview) {
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder:
          (_) => _MultiFactorRatingSheet(
            listing: listing,
            onSubmit: (factorRatings, comment) {
              _submitListingReview(
                listing: listing,
                factorRatings: factorRatings,
                comment: comment,
              );
            },
          ),
    );
  }

  Future<void> _submitListingReview({
    required Listing listing,
    required Map<String, double> factorRatings,
    required String comment,
  }) async {
    if (AppAuthProvider.isAnonymousUser()) {
      CommonMethods.navigateToSignInScreen(context);
      return;
    }

    try {
      final firestore = FirebaseFirestore.instance;

      final user = FirebaseAuth.instance.currentUser!;

      final listingRef = firestore
          .collection('listings')
          .doc(listing.listingId);

      final countSnap =
          await listingRef
              .collection('reviews')
              .where('userId', isEqualTo: user.uid)
              .count()
              .get();

      final reviewCount = countSnap.count ?? 0;

      if (reviewCount >= 2) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              "Sorry You can add a maximum of 2 reviews for this Listing",
              textAlign: TextAlign.center,
            ),
          ),
        );
        return;
      }

      /// ✅ Remove unrated factors (0 values)
      final validValues = factorRatings.values.where((v) => v > 0).toList();

      if (validValues.isEmpty) {
        throw Exception("At least one rating is required");
      }

      /// ✅ Average rating (rounded to nearest whole number)
      final avgRating =
          (validValues.reduce((a, b) => a + b) / validValues.length)
              .roundToDouble();

      final isRatingOnly = comment.trim().isEmpty;

      await firestore.runTransaction((transaction) async {
        final listingSnap = await transaction.get(listingRef);
        if (!listingSnap.exists) {
          throw Exception("Listing not found");
        }

        final data = listingSnap.data() as Map<String, dynamic>;

        final currentRating = (data['rating'] as num?)?.toDouble() ?? 0.0;
        final currentReviews = (data['reviews'] as int?) ?? 0;
        final currentRatingOnly = (data['ratingCount'] as int?) ?? 0;

        /// 🔹 Rating stats (5★, 4★, etc.)
        final Map<String, dynamic> ratingStats = Map<String, dynamic>.from(
          data['ratingStats'] ?? {},
        );

        final ratingKey = avgRating.toInt().toString();
        ratingStats[ratingKey] = (ratingStats[ratingKey] ?? 0) + 1;

        /// 🔹 Factor average rating
        final Map<String, dynamic> factorAvgRating = Map<String, dynamic>.from(
          data['factorAvgRatings'] ?? {},
        );

        factorRatings.forEach((key, value) {
          if (value <= 0) return;

          final oldAvg = (factorAvgRating[key] as num?)?.toDouble() ?? 0.0;

          final newAvg =
              ((oldAvg * currentReviews) + value) / (currentReviews + 1);

          factorAvgRating[key] = double.parse(newAvg.toStringAsFixed(1));
        });

        /// 🔹 Overall listing rating
        final newListingRating =
            ((currentRating * currentReviews) + avgRating) /
            (currentReviews + 1);

        /// 🔹 Create review
        final reviewRef = listingRef.collection('reviews').doc();
        final review = Review(
          reviewId: reviewRef.id,
          userId: user.uid,
          userName: user.displayName ?? "Anonymous",
          rating: avgRating,
          factorRatings: factorRatings,
          comment: comment,
          createdAt: DateTime.now(),
        );

        transaction.set(reviewRef, review.toJson());

        transaction.update(listingRef, {
          'rating': double.parse(newListingRating.toStringAsFixed(1)),
          'reviews': currentReviews + 1,
          'ratingCount':
              isRatingOnly ? currentRatingOnly + 1 : currentRatingOnly,
          'ratingStats': ratingStats,
          'factorAvgRatings': factorAvgRating,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Review submitted successfully"),
          backgroundColor: AppColors.GREEN,
        ),
      );
    } catch (e) {
      debugPrint("❌ Review submit failed: $e");
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Failed to submit review")));
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    _reviewController.dispose();
    _increaseViewCount();
    _progressIndicator?.cancel();
    super.dispose();
  }

  // ---------- Widgets ----------
  Widget _buildImageCarousel(Listing listing) {
    final isPreview = widget.isPreview;

    // 🔥 Merge local + remote images in user-defined sequence
    final List<dynamic> combinedImages = [];
    if (listing.imageOrder != null && listing.imageOrder!.isNotEmpty) {
      final remoteMap = {
        for (var r in listing.images)
          (r.fileId.isNotEmpty ? r.fileId : r.thumbUrl): r
      };
      final localMap = {
        for (var l in (listing.localImages ?? [])) l.path: l
      };
      for (final key in listing.imageOrder!) {
        if (key.startsWith('remote:')) {
          final id = key.substring(7);
          if (remoteMap.containsKey(id)) combinedImages.add(remoteMap[id]!);
        } else if (key.startsWith('local:')) {
          final path = key.substring(6);
          if (localMap.containsKey(path)) combinedImages.add(localMap[path]!);
        }
      }
      for (final r in listing.images) {
        if (!combinedImages.contains(r)) combinedImages.add(r);
      }
      for (final l in (listing.localImages ?? [])) {
        if (!combinedImages.contains(l)) combinedImages.add(l);
      }
    } else {
      combinedImages.addAll([
        ...listing.images,
        ...(isPreview ? (listing.localImages ?? []) : []),
      ]);
    }

    final imageCount = combinedImages.length;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      height: 220,
      width: double.infinity,
      color: AppColors.GREY_SHADE_300,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          PageView.builder(
            controller: _pageController,
            itemCount: imageCount == 0 ? 1 : imageCount,
            onPageChanged: (index) => setState(() => _currentPage = index),
            itemBuilder: (context, index) {
              if (imageCount == 0) {
                return const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.broken_image, color: Colors.grey, size: 50),
                      Text('No Image'),
                    ],
                  ),
                );
              }

              final img = combinedImages[index];

              // 🟦 Local file image
              if (img is File) {
                return Image.file(
                  img,
                  fit: BoxFit.cover,
                  width: double.infinity,
                );
              }

              // 🟩 Remote network image
              if (img is ImageFile) {
                return GestureDetector(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder:
                            (_) => _FullScreenImageView(
                              images:
                                  listing.images.map((e) => e.fullUrl).toList(),
                              initialIndex: index,
                            ),
                      ),
                    );
                  },
                  child: CachedNetworkImage(
                    imageUrl: img.fullUrl,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    fadeInDuration: Duration.zero,
                    fadeOutDuration: Duration.zero,
                    placeholder:
                        (_, __) => Container(color: Colors.grey.shade200),
                    errorWidget:
                        (_, __, ___) =>
                            const Icon(Icons.broken_image, color: Colors.grey),
                  ),
                );
              }

              return const SizedBox();
            },
          ),

          if (imageCount > 1) _buildDotsIndicator(listing, imageCount),
          if (imageCount > 1) _buildImageCounter(imageCount),
          _buildEstablishText(),

          if (listing.isPremium) _buildPremiumUserTag(),
        ],
      ),
    );
  }

  Widget _buildDotsIndicator(Listing listing, int count) {
    return Positioned(
      bottom: 10,
      left: 0,
      right: 0,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(
          count,
          (index) => Container(
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: _currentPage == index ? 10 : 6,
            height: _currentPage == index ? 10 : 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color:
                  _currentPage == index
                      ? AppColors.WHITE
                      : AppColors.WHITE.withOpacity(0.5),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildImageCounter(int count) {
    return Positioned(
      bottom: 10,
      right: 12,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.WHITE.withAlpha(50),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          "${_currentPage + 1}/$count",
          style: const TextStyle(color: AppColors.WHITE, fontSize: 10),
        ),
      ),
    );
  }

  Widget _buildEstablishText() {
    return Positioned(
      top: 10,
      left: 10,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.BLACK.withAlpha(60),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          "Since ${currentListing.since}",
          style: const TextStyle(color: AppColors.WHITE, fontSize: 10),
        ),
      ),
    );
  }

  Widget _buildPremiumUserTag() {
    return Positioned(
      top: 10,
      right: 10,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.amber,
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Icon(
          Icons.workspace_premium,
          size: 20,
          color: Colors.black,
        ),
      ),
    );
  }

  Widget _buildListingInfo(Listing listing) {
    final today = weekDays[DateTime.now().weekday - 1];
    final todaySchedule = listing.businessHours[today];
    final bool isOpenNow = _isOpenNow(todaySchedule);
    final String displayAddress = CommonMethods.cleanAddress(listing.address);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Left side (Name + Location)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                listing.name.length > 25
                    ? '${listing.name.substring(0, 20)}...'
                    : listing.name,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Row(
                children: [
                  const Icon(
                    Icons.location_on,
                    size: 16,
                    color: AppColors.GREY,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    displayAddress.length > 30
                        ? '${displayAddress.substring(0, 30)}...'
                        : displayAddress,
                    style: const TextStyle(color: AppColors.GREY),
                  ),
                ],
              ),

              /// 🔥 OPEN NOW STATUS
              Visibility(
                visible: todaySchedule != null,
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 2),
                      child: Icon(
                        Icons.circle,
                        size: 12,
                        color: isOpenNow ? Colors.green : Colors.red,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      todaySchedule?.is24Hours == true
                          ? "Open 24 Hours"
                          : (isOpenNow ? "Open Now" : "Closed"),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: isOpenNow ? Colors.green : Colors.red,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          // Right side (Rating)
          Row(
            children: [
              const Icon(Icons.star, color: AppColors.AMBER, size: 20),
              const SizedBox(width: 4),
              Text(
                listing.rating.toStringAsFixed(1),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEngagementSection(Listing listing) {
    // if (currentListing.isDeleted) {
    //   return const SizedBox();
    // }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: Container(
        decoration: BoxDecoration(color: AppColors.WHITE),
        child: Row(
          children: [
            Container(
              padding: EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.GREY_SHADE_300),
                color: AppColors.WHITE,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  // 👍 Likes
                  _iconWithText(
                    icon: _isLiked ? Icons.thumb_up : Icons.thumb_up_outlined,
                    text: _likes.toString(),
                    isActive: _isLiked,
                    onTap: () => toggleLike(listing),
                  ),

                  Container(
                    margin: EdgeInsets.only(left: 10, right: 10),
                    height: 30,
                    width: 1,
                    color: Colors.grey.shade400,
                  ),

                  // 👁 Views
                  _iconWithText(
                    icon: Icons.remove_red_eye_outlined,
                    text: '${listing.views}',
                  ),
                ],
              ),
            ),

            const Spacer(),

            // 🌐 Website
            if (listing.social['Website'] != null)
              _socialIcon(
                imagePath: 'assets/images/website.svg',
                onTap: () => _openUrl(listing.social['Website']),
              ),

            // 💬 WhatsApp
            if (listing.social['WhatsApp'] != null)
              _socialIcon(
                imagePath: 'assets/images/whatsapp.svg',
                onTap: () {
                  _trackLead(
                    'whatsapp',
                    targetValue: listing.social['WhatsApp'],
                  );
                  CommonMethods.openWhatsApp(
                    listing.social['WhatsApp'] ?? '',
                  );
                },
              ),

            // 📘 Facebook
            if (listing.social['Facebook'] != null)
              _socialIcon(
                imagePath: 'assets/images/facebook.svg',
                onTap: () => _openUrl(listing.social['Facebook']),
              ),

            // 📸 Instagram
            if (listing.social['Instagram'] != null)
              _socialIcon(
                imagePath: 'assets/images/instagram.svg',
                onTap: () => _openUrl(listing.social['Instagram']),
              ),

            // LinkedIn
            if (listing.social['LinkedIn'] != null)
              _socialIcon(
                imagePath: 'assets/images/linkedin.svg',
                onTap: () => _openUrl(listing.social['LinkedIn']),
              ),
          ],
        ),
      ),
    );
  }

  Widget _iconWithText({
    required IconData icon,
    required String text,
    VoidCallback? onTap,
    bool isActive = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: isActive ? AppColors.THEME_COLOR : AppColors.GREY,
          ),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: isActive ? AppColors.THEME_COLOR : AppColors.BLACK,
            ),
          ),
        ],
      ),
    );
  }

  Widget _socialIcon({required String imagePath, required VoidCallback onTap}) {
    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: GestureDetector(
        onTap: onTap,
        child: SvgPicture.asset(
          imagePath,
          width: 30,
          height: 30,
          fit: BoxFit.contain,
        ),
      ),
    );
  }

  void _openUrl(String? url) async {
    if (url == null || url.isEmpty) return;
    _trackLead('website', targetValue: url);
    final uri = Uri.parse(url.startsWith('http') ? url : 'https://$url');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _buildSellerSection(Listing listing) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Row(
        children: [
          CircleAvatar(
            radius: 25,
            backgroundColor: AppColors.GREY,
            child: Text(
              CommonMethods.getInitials(listing.ownerName),
              style: TextStyle(color: AppColors.WHITE),
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                listing.ownerName.length > 16
                    ? '${listing.ownerName.substring(0, 16)}...'
                    : listing.ownerName,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              Row(
                children: [
                  Text("Contributor", style: TextStyle(color: AppColors.GREY)),
                  SizedBox(width: 5),
                  SvgPicture.asset(
                    'assets/images/blueTick.svg',
                    width: 17,
                    height: 17,
                  ),
                ],
              ),
            ],
          ),
          const Spacer(),
          _isChatLoading
              ? CircularProgressIndicator(
                color: AppColors.THEME_COLOR,
                padding: EdgeInsets.only(right: 20),
              )
              : listing.isClaimed
              ? TextButton.icon(
                onPressed: () {
                  if (widget.isPreview) {
                    return;
                  } else if (listing.isClaimed && listing.verifiedBy != null) {
                    _handleChat();
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          "Sorry, the chat service is currently unavailable for this seller.",
                        ),
                      ),
                    );
                  }
                },
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size(0, 0),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  Icons.chat_bubble,
                  color: AppColors.THEME_COLOR,
                  size: 20,
                ),
                label: Text(
                  "Chat",
                  style: TextStyle(color: AppColors.THEME_COLOR, fontSize: 17),
                ),
              )
              : TextButton.icon(
                onPressed: () {
                  if (widget.isPreview) {
                    return;
                  }
                  _openSupportChat();
                },
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size(0, 0),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(Icons.help, color: AppColors.THEME_COLOR, size: 20),
                label: Text(
                  "Need Help",
                  style: TextStyle(color: AppColors.THEME_COLOR, fontSize: 15),
                ),
              ),

          SizedBox(width: 10),
        ],
      ),
    );
  }

  Widget _buildDescription(Listing listing) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8),
      child: Text(
        listing.description.isEmpty ? 'No description' : listing.description,
        style: const TextStyle(color: AppColors.GREY, height: 1.4),
      ),
    );
  }

  Widget _buildPendingChangesSection(Listing listing) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.AMBER.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.AMBER.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "Modification Details",
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 8),

            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(4.5),
                  decoration: const BoxDecoration(
                    color: Color(0xFFFEF3C7),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.person_outline,
                    size: 15,
                    color: Color(0xFFD97706),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    "Updated By: ${listing.updatedBy}",
                    style: const TextStyle(color: AppColors.GREY),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 8),

            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(4.5),
                  decoration: const BoxDecoration(
                    color: Color(0xFFFEF3C7),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.access_time,
                    size: 15,
                    color: Color(0xFFD97706),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    "Updated On: ${_formatDate(listing.updatedAt)}",
                    style: const TextStyle(color: AppColors.GREY),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime? date) {
    if (date == null) return '-';

    return DateFormat('dd/MM/yyyy hh:mm a').format(date);
  }

  String _cleanPhoneNumber(String input) {
    String digits = input.replaceAll(RegExp(r'\D'), '');
    while (digits.startsWith('0') && digits.length > 10) {
      digits = digits.substring(1);
    }
    if (digits.startsWith('91') && digits.length > 10) {
      digits = digits.substring(2);
    }
    while (digits.startsWith('0') && digits.length > 10) {
      digits = digits.substring(1);
    }
    return digits;
  }

  Future<void> _checkDuplicateListings() async {
    final isPending = currentListing.verifiedBy == null ||
        currentListing.verifiedBy!.isEmpty;
    if (!isPending) return;

    final rawPhone = currentListing.phone.trim();
    final rawAltPhone = currentListing.alternatePhone.trim();
    final rawEmail = currentListing.email.trim();

    final cleanPhone = _cleanPhoneNumber(rawPhone);
    final cleanAltPhone = _cleanPhoneNumber(rawAltPhone);
    final cleanEmail = rawEmail.toLowerCase();

    final hasValidPhone = cleanPhone.length >= 8 && cleanPhone.length <= 13;
    final hasValidAltPhone =
        cleanAltPhone.length >= 8 && cleanAltPhone.length <= 13;
    final hasValidEmail =
        cleanEmail.length >= 5 &&
        cleanEmail.contains('@') &&
        cleanEmail.contains('.');

    if (!hasValidPhone && !hasValidAltPhone && !hasValidEmail) {
      return;
    }

    if (mounted) {
      setState(() {
        _isCheckingDuplicates = true;
      });
    }

    try {
      final List<Future<QuerySnapshot>> queries = [];

      List<String> getPhoneVariants(String digits, String raw) {
        final set = <String>{};
        if (raw.isNotEmpty) {
          set.add(raw.trim());
        }
        if (digits.isNotEmpty) {
          set.add(digits);
          set.add('+91$digits');
          set.add('+91 $digits');
          set.add('91$digits');
          set.add('0$digits');
          if (digits.length == 10) {
            set.add('${digits.substring(0, 5)} ${digits.substring(5)}');
            set.add('+91 ${digits.substring(0, 5)} ${digits.substring(5)}');
            set.add('${digits.substring(0, 5)}-${digits.substring(5)}');
            set.add('+91-${digits.substring(0, 5)}-${digits.substring(5)}');
          }
        }
        return set.take(10).toList();
      }

      if (hasValidPhone) {
        final variants = getPhoneVariants(cleanPhone, rawPhone);
        queries.add(
          FirebaseFirestore.instance
              .collection('listings')
              .where('phone', whereIn: variants)
              .limit(10)
              .get(),
        );
        queries.add(
          FirebaseFirestore.instance
              .collection('listings')
              .where('alternatePhone', whereIn: variants)
              .limit(10)
              .get(),
        );

        final intPhone = int.tryParse(cleanPhone);
        if (intPhone != null) {
          queries.add(
            FirebaseFirestore.instance
                .collection('listings')
                .where('phone', isEqualTo: intPhone)
                .limit(10)
                .get(),
          );
          queries.add(
            FirebaseFirestore.instance
                .collection('listings')
                .where('alternatePhone', isEqualTo: intPhone)
                .limit(10)
                .get(),
          );
        }
      }

      if (hasValidAltPhone) {
        final variants = getPhoneVariants(cleanAltPhone, rawAltPhone);
        queries.add(
          FirebaseFirestore.instance
              .collection('listings')
              .where('phone', whereIn: variants)
              .limit(10)
              .get(),
        );
        queries.add(
          FirebaseFirestore.instance
              .collection('listings')
              .where('alternatePhone', whereIn: variants)
              .limit(10)
              .get(),
        );

        final intAlt = int.tryParse(cleanAltPhone);
        if (intAlt != null) {
          queries.add(
            FirebaseFirestore.instance
                .collection('listings')
                .where('phone', isEqualTo: intAlt)
                .limit(10)
                .get(),
          );
          queries.add(
            FirebaseFirestore.instance
                .collection('listings')
                .where('alternatePhone', isEqualTo: intAlt)
                .limit(10)
                .get(),
          );
        }
      }

      if (hasValidEmail) {
        final emailVariants = {cleanEmail, rawEmail.trim()}.toList();
        queries.add(
          FirebaseFirestore.instance
              .collection('listings')
              .where('email', whereIn: emailVariants)
              .limit(10)
              .get(),
        );
      }

      final snapshots = await Future.wait(queries);

      if (!mounted) return;

      final Map<String, DuplicateListingMatch> matchMap = {};

      for (var snap in snapshots) {
        for (var doc in snap.docs) {
          try {
            final data = doc.data() as Map<String, dynamic>;
            final docId = doc.id;

            // Exclude current listing being viewed
            if (currentListing.listingId == docId ||
                data['listingId'] == currentListing.listingId) {
              continue;
            }

            // Exclude deleted listings
            if (data['isDeleted'] == true) {
              continue;
            }

            // Safely read contact fields directly from data
            final rawDocPhone =
                (data['phone'] ?? data['phoneNumber'] ?? '').toString();
            final rawDocAlt = (data['alternatePhone'] ?? '').toString();
            final rawDocEmail = (data['email'] ?? '').toString();

            final docCleanPhone = _cleanPhoneNumber(rawDocPhone);
            final docCleanAlt = _cleanPhoneNumber(rawDocAlt);
            final docEmail = rawDocEmail.trim().toLowerCase();

            final matchedReasons = <String>{};

            if (hasValidPhone) {
              if (docCleanPhone == cleanPhone ||
                  (cleanPhone.length >= 8 &&
                      docCleanPhone.contains(cleanPhone)) ||
                  (rawDocPhone.trim().isNotEmpty &&
                      rawDocPhone.trim() == rawPhone)) {
                matchedReasons.add('Phone');
              }
              if (docCleanAlt == cleanPhone ||
                  (cleanPhone.length >= 8 &&
                      docCleanAlt.contains(cleanPhone)) ||
                  (rawDocAlt.trim().isNotEmpty &&
                      rawDocAlt.trim() == rawPhone)) {
                matchedReasons.add('Alternate Phone');
              }
            }

            if (hasValidAltPhone) {
              if (docCleanPhone == cleanAltPhone ||
                  (cleanAltPhone.length >= 8 &&
                      docCleanPhone.contains(cleanAltPhone)) ||
                  (rawDocPhone.trim().isNotEmpty &&
                      rawDocPhone.trim() == rawAltPhone)) {
                matchedReasons.add('Phone');
              }
              if (docCleanAlt == cleanAltPhone ||
                  (cleanAltPhone.length >= 8 &&
                      docCleanAlt.contains(cleanAltPhone)) ||
                  (rawDocAlt.trim().isNotEmpty &&
                      rawDocAlt.trim() == rawAltPhone)) {
                matchedReasons.add('Alternate Phone');
              }
            }

            if (hasValidEmail &&
                (docEmail == cleanEmail ||
                    rawDocEmail.trim() == rawEmail.trim())) {
              matchedReasons.add('Email');
            }

            if (matchedReasons.isNotEmpty) {
              Listing listing;
              try {
                data['listingId'] = data['listingId'] ?? docId;
                listing = Listing.fromJson(data);
              } catch (e) {
                debugPrint('⚠️ Listing.fromJson fallback for $docId: $e');
                listing = _safeListingFromMap(docId, data);
              }

              if (matchMap.containsKey(docId)) {
                for (var reason in matchedReasons) {
                  if (!matchMap[docId]!.matchedReasons.contains(reason)) {
                    matchMap[docId]!.matchedReasons.add(reason);
                  }
                }
              } else {
                matchMap[docId] = DuplicateListingMatch(
                  listing: listing,
                  matchedReasons: matchedReasons.toList(),
                );
              }
            }
          } catch (docErr) {
            debugPrint('⚠️ Error processing duplicate doc: $docErr');
          }
        }
      }

      if (mounted) {
        setState(() {
          _duplicateMatches = matchMap.values.toList();
          _isCheckingDuplicates = false;
        });
      }
    } catch (e) {
      debugPrint('❌ Error checking duplicate listings: $e');
      if (mounted) {
        setState(() {
          _isCheckingDuplicates = false;
        });
      }
    }
  }

  Listing _safeListingFromMap(String docId, Map<String, dynamic> data) {
    return Listing(
      listingId: data['listingId']?.toString() ?? docId,
      contributionId: data['contributionId']?.toString() ?? '',
      name: data['name']?.toString() ?? 'Unnamed Listing',
      address: data['address']?.toString() ?? '',
      description: data['description']?.toString() ?? '',
      details: {},
      detailsOrder: [],
      geo: Geo(lat: 0.0, lng: 0.0),
      phone: data['phone']?.toString() ?? '',
      alternatePhone: data['alternatePhone']?.toString() ?? '',
      email: data['email']?.toString() ?? '',
      category: data['category']?.toString() ?? 'General',
      categoryId: data['categoryId']?.toString() ?? '',
      tags: [],
      addedBy: data['addedBy']?.toString() ?? '',
      updatedBy: data['updatedBy']?.toString() ?? '',
      isClaimed: data['isClaimed'] == true,
      ownerId: data['ownerId']?.toString() ?? '',
      ownerName: data['ownerName']?.toString() ?? '',
      claimStatus: data['claimStatus']?.toString() ?? 'pending',
      isDeleted: data['isDeleted'] == true,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      images: [],
      reviews: 0,
      ratingCount: 0,
      rating: 0.0,
      since: 2025,
      likes: 0,
      views: 0,
      isPremium: false,
      social: {},
      ratingStats: {'1': 0, '2': 0, '3': 0, '4': 0, '5': 0},
      factorAvgRatings: {},
      businessHours: {},
    );
  }

  Widget _buildDuplicateListingsSection() {
    final count = _duplicateMatches.length;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.AMBER.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.AMBER.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Header Row (compact)
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: const BoxDecoration(
                    color: Color(0xFFFEF3C7),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.warning_amber_rounded,
                    color: Color(0xFFD97706),
                    size: 16,
                  ),
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    "Past listings with same credentials",
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF92400E),
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFBBF24),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    "$count Found",
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 10),
            const Divider(height: 1, color: Color(0xFFFDE68A)),
            const SizedBox(height: 10),

            // 2. Listing Cards (compact white cards on yellow)
            Column(
              children: _duplicateMatches.map((match) {
                final listing = match.listing;
                final imageUrl = listing.images.isNotEmpty
                    ? (listing.images.first.thumbUrl.isNotEmpty
                        ? listing.images.first.thumbUrl
                        : listing.images.first.fullUrl)
                    : '';
                final hasImage = imageUrl.isNotEmpty;

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A), width: 1),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.03),
                        blurRadius: 4,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ListingDetailScreen(
                              listing: listing,
                              similarListings: const [],
                            ),
                          ),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            // Thumbnail (48x48 compact)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: hasImage
                                  ? CachedNetworkImage(
                                      imageUrl: imageUrl,
                                      width: 48,
                                      height: 48,
                                      fit: BoxFit.cover,
                                      placeholder: (context, url) => Container(
                                        width: 48,
                                        height: 48,
                                        color: Colors.grey.shade100,
                                      ),
                                      errorWidget: (context, url, error) =>
                                          _duplicateFallbackIcon(),
                                    )
                                  : _duplicateFallbackIcon(),
                            ),
                            const SizedBox(width: 10),

                            // Details
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    listing.name.isNotEmpty
                                        ? listing.name
                                        : "Unnamed Listing",
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.black87,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    listing.category.isNotEmpty
                                        ? listing.category
                                        : "General",
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.grey.shade600,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 4,
                                    runSpacing: 3,
                                    children: match.matchedReasons.map((reason) {
                                      final isEmail = reason.contains('Email');
                                      final isAlt =
                                          reason.contains('Alternate');

                                      final bg = isEmail
                                          ? const Color(0xFFF0FDF4)
                                          : const Color(0xFFFEF3C7);
                                      final border = isEmail
                                          ? const Color(0xFFBBF7D0)
                                          : const Color(0xFFF59E0B);
                                      final textColor = isEmail
                                          ? const Color(0xFF15803D)
                                          : const Color(0xFF92400E);
                                      final iconColor = isEmail
                                          ? const Color(0xFF16A34A)
                                          : const Color(0xFFD97706);
                                      final icon = isEmail
                                          ? Icons.email_rounded
                                          : (isAlt
                                              ? Icons.phone_callback_rounded
                                              : Icons.phone_rounded);

                                      return Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: bg,
                                          borderRadius:
                                              BorderRadius.circular(5),
                                          border: Border.all(
                                            color: border,
                                            width: 0.8,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              icon,
                                              size: 10,
                                              color: iconColor,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              "Matched: $reason",
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w600,
                                                color: textColor,
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),

                            // View Action Pill
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: const [
                                  Text(
                                    "View",
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF92400E),
                                    ),
                                  ),
                                  SizedBox(width: 2),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 14,
                                    color: Color(0xFF92400E),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),

            const SizedBox(height: 2),

            // 3. Footer info note (slim)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: const Color(0xFFFDE68A).withValues(alpha: 0.6),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: const [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 12,
                    color: Color(0xFFB45309),
                  ),
                  SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      "Review matched listings before approving to avoid duplicates.",
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _duplicateFallbackIcon() {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: AppColors.THEME_COLOR.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: AppColors.THEME_COLOR.withValues(alpha: 0.15),
          width: 0.8,
        ),
      ),
      child: const Center(
        child: Icon(
          Icons.storefront_rounded,
          color: AppColors.THEME_COLOR,
          size: 22,
        ),
      ),
    );
  }

  Widget buildRatingsOverview(Listing listing) {
    if (listing.isDeleted) {
      return const SizedBox();
    }
    if (widget.isPreview) {
      /// 🟡 PREVIEW MODE — use local listing object
      return _buildRatingsContentPreview(
        rating: listing.rating,
        reviews: listing.reviews,
        ratingCount: listing.ratingCount,
        ratingStats: listing.ratingStats,
        factorAvgRatings: listing.factorAvgRatings,
        listing: listing,
      );
    }

    return StreamBuilder<DocumentSnapshot>(
      stream:
          FirebaseFirestore.instance
              .collection('listings')
              .doc(listing.listingId)
              .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        if (!snapshot.hasData ||
            !snapshot.data!.exists ||
            snapshot.data!.data() == null) {
          return const SizedBox();
        }

        final data = snapshot.data!.data() as Map<String, dynamic>;

        final rating = (data['rating'] as num?)?.toDouble() ?? 0.0;
        final reviews = (data['reviews'] as int?) ?? 0;
        final ratingCount = (data['ratingCount'] as int?) ?? 0;
        final ratingStats = data['ratingStats'] as Map<String, dynamic>? ?? {};
        final factorAvgRatings =
            data['factorAvgRatings'] as Map<String, dynamic>? ?? {};

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              /// Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    "Ratings & Reviews",
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  OutlinedButton(
                    onPressed: () {
                      AppAuthProvider.isAnonymousUser()
                          ? CommonMethods.navigateToSignInScreen(context)
                          : showRateListingBottomSheet(context, listing);
                    },
                    child: const Text("Share Your Review"),
                  ),
                ],
              ),

              const SizedBox(height: 20),

              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _ratingSummary(rating, reviews, ratingCount),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 25),
                    height: 100,
                    width: 1,
                    color: Colors.grey.shade400,
                  ),
                  Expanded(child: _ratingDistribution(ratingStats)),
                ],
              ),
              SizedBox(height: 30),

              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _CategoryRating(
                    title: "Behaviour",
                    rating:
                        (factorAvgRatings['behaviour'] as num?)?.toDouble() ??
                        0.0,
                  ),
                  _CategoryRating(
                    title: "Quality",
                    rating:
                        (factorAvgRatings['quality'] as num?)?.toDouble() ??
                        0.0,
                  ),
                  _CategoryRating(
                    title: "Value",
                    rating:
                        (factorAvgRatings['value'] as num?)?.toDouble() ?? 0.0,
                  ),
                  _CategoryRating(title: "Overall", rating: rating),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRatingsContentPreview({
    required double rating,
    required int reviews,
    required int ratingCount,
    required Map<String, dynamic> ratingStats,
    required Map<String, dynamic> factorAvgRatings,
    required Listing listing,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          /// Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                "Ratings & Reviews",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              OutlinedButton(
                onPressed: () {
                  AppAuthProvider.isAnonymousUser()
                      ? CommonMethods.navigateToSignInScreen(context)
                      : showRateListingBottomSheet(context, listing);
                },
                child: const Text("Share Your Review"),
              ),
            ],
          ),

          const SizedBox(height: 20),

          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _ratingSummary(rating, reviews, ratingCount),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 25),
                height: 100,
                width: 1,
                color: Colors.grey.shade400,
              ),
              Expanded(child: _ratingDistribution(ratingStats)),
            ],
          ),

          const SizedBox(height: 30),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _CategoryRating(
                title: "Behaviour",
                rating:
                    (factorAvgRatings['behaviour'] as num?)?.toDouble() ?? 0.0,
              ),
              _CategoryRating(
                title: "Quality",
                rating:
                    (factorAvgRatings['quality'] as num?)?.toDouble() ?? 0.0,
              ),
              _CategoryRating(
                title: "Value",
                rating: (factorAvgRatings['value'] as num?)?.toDouble() ?? 0.0,
              ),
              _CategoryRating(title: "Overall", rating: rating),
            ],
          ),
        ],
      ),
    );
  }

  Widget _ratingSummary(double rating, int reviews, int ratingOnlyCount) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          rating >= 4
              ? "Excellent"
              : rating >= 3
              ? "Good"
              : "Average",
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),

        Row(
          children: List.generate(
            5,
            (index) => Icon(
              index < rating.round() ? Icons.star : Icons.star_border,
              color: AppColors.THEME_COLOR,
              size: 20,
            ),
          ),
        ),

        const SizedBox(height: 6),
        Text(
          "$ratingOnlyCount ratings and $reviews \nreviews",
          style: const TextStyle(color: Colors.grey),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  Widget _ratingDistribution(Map<String, dynamic>? ratingStats) {
    // Default rating buckets
    final Map<int, int> ratings = {5: 0, 4: 0, 3: 0, 2: 0, 1: 0};

    // Merge Firestore data safely
    if (ratingStats != null) {
      for (final entry in ratingStats.entries) {
        final key = int.tryParse(entry.key);
        final value = entry.value;

        if (key != null && ratings.containsKey(key)) {
          ratings[key] = (value as num?)?.toInt() ?? 0;
        }
      }
    }

    // Find max value safely
    final int maxValue = ratings.values.reduce((a, b) => a > b ? a : b);

    return Column(
      children:
          ratings.entries.map((entry) {
            // 🔑 CRITICAL FIX: never allow NaN
            final double progress =
                maxValue == 0 ? 0.0 : entry.value / maxValue;

            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Text("${entry.key}★"),
                  const SizedBox(width: 6),
                  Expanded(
                    child: LinearProgressIndicator(
                      value: progress, // always 0.0 → 1.0
                      minHeight: 8,
                      backgroundColor: Colors.grey.shade300,
                      color: AppColors.THEME_COLOR,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(entry.value.toString()),
                ],
              ),
            );
          }).toList(),
    );
  }

  Widget _buildOpenHoursSection(Listing listing) {
    if (listing.businessHours.isEmpty) return const SizedBox();

    final today = weekDays[DateTime.now().weekday - 1];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: const Text(
              "Open Hours",
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),

          const SizedBox(height: 12),

          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppColors.GREY_SHADE_300),
            ),
            child: Table(
              border: TableBorder.all(color: Colors.grey.shade300),
              columnWidths: const {
                0: FlexColumnWidth(2),
                1: FlexColumnWidth(3),
              },
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                /// HEADER
                const TableRow(
                  decoration: BoxDecoration(color: Color(0xFFF5F5F5)),
                  children: [
                    Padding(
                      padding: EdgeInsets.all(8),
                      child: Center(
                        child: Text(
                          "Day",
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.all(8),
                      child: Center(
                        child: Text(
                          "Hours",
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),

                /// ONE ROW PER DAY
                ...weekDays.map((day) {
                  final schedule = listing.businessHours[day];
                  final bool isToday = day == today;

                  return TableRow(
                    children: [
                      /// DAY CELL
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Center(
                          child: Text(
                            day,
                            style: TextStyle(
                              fontWeight:
                                  isToday ? FontWeight.bold : FontWeight.w500,
                              color:
                                  isToday
                                      ? AppColors.THEME_COLOR
                                      : Colors.black,
                            ),
                          ),
                        ),
                      ),

                      /// HOURS CELL
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child:
                            schedule == null || schedule.isClosed
                                ? const Center(
                                  child: Text(
                                    "Closed",
                                    style: TextStyle(color: Colors.grey),
                                  ),
                                )
                                : schedule.is24Hours
                                    ? const Center(
                                      child: Text(
                                        "Open 24 Hours",
                                        style: TextStyle(
                                          color: Colors.green,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    )
                                    : Column(
                                      crossAxisAlignment: CrossAxisAlignment.center,
                                      children:
                                          schedule.slots.map((slot) {
                                            return Padding(
                                              padding: const EdgeInsets.symmetric(
                                                vertical: 2,
                                              ),
                                              child: Text(
                                                "${_formatTime(slot.open)} – ${_formatTime(slot.close)}",
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                ),
                                              ),
                                            );
                                          }).toList(),
                                    ),
                      ),
                    ],
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatTime(TimeOfDay time) {
    final hour = time.hourOfPeriod == 0 ? 12 : time.hourOfPeriod;
    final minute = time.minute.toString().padLeft(2, '0');
    final period = time.period == DayPeriod.am ? "AM" : "PM";
    return "$hour:$minute $period";
  }

  bool _isOpenNow(DaySchedule? schedule) {
    if (schedule == null || schedule.isClosed) return false;
    if (schedule.is24Hours) return true;

    final now = TimeOfDay.now();

    for (var slot in schedule.slots) {
      final openMinutes = slot.open.hour * 60 + slot.open.minute;
      final closeMinutes = slot.close.hour * 60 + slot.close.minute;
      final nowMinutes = now.hour * 60 + now.minute;

      if (openMinutes <= closeMinutes) {
        if (nowMinutes >= openMinutes && nowMinutes <= closeMinutes) {
          return true;
        }
      } else {
        // Over midnight (e.g. 8 PM to 2 AM)
        if (nowMinutes >= openMinutes || nowMinutes <= closeMinutes) {
          return true;
        }
      }
    }

    return false;
  }

  Widget _buildReviews(Listing listing) {
    if (currentListing.isDeleted) {
      return const SizedBox();
    }
    return StreamBuilder<QuerySnapshot>(
      stream:
          FirebaseFirestore.instance
              .collection("listings")
              .doc(listing.listingId)
              .collection("reviews")
              .where("comment", isNotEqualTo: "")
              .orderBy("createdAt", descending: true)
              .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const SizedBox();
        }

        final reviews =
            snapshot.data!.docs
                .map(
                  (doc) => Review.fromJson(
                    doc.data() as Map<String, dynamic>,
                    doc.id,
                  ),
                )
                .toList();

        // if (reviews.isEmpty) {
        //   return const Text("No reviews yet.");
        // }

        return ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: reviews.length,
          itemBuilder: (context, index) {
            final r = reviews[index];
            return ListTile(
              leading: const CircleAvatar(
                backgroundColor: AppColors.GREY_SHADE_300,
                child: Icon(Icons.person, color: AppColors.BLACK),
              ),
              title: Text(
                r.userName,
                style: const TextStyle(fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis, // Truncate long names
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [const SizedBox(height: 4), Text(r.comment)],
              ),
              trailing: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // ⭐ Rating stars above date
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: List.generate(5, (i) {
                      return Icon(
                        i < r.rating ? Icons.star : Icons.star_border,
                        size: 18,
                        color: AppColors.AMBER,
                      );
                    }),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "${r.createdAt.day}/${r.createdAt.month}/${r.createdAt.year}",
                    style: const TextStyle(color: AppColors.GREY, fontSize: 12),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSimilarListings() {
    return FutureBuilder<List<Listing>>(
      future: fetchListings(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return GridView.builder(
            padding: const EdgeInsets.all(15),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: 6,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 3 / 3.5,
            ),
            itemBuilder: (context, index) => CommonWidgets.shimmerlistingCard(),
          );
        }
        if (snapshot.hasError) {
          return Center(child: Text("Error: ${snapshot.error}"));
        }

        final listings = snapshot.data ?? [];

        if (listings.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(15),
            child: const Text("No listings found"),
          );
        }

        return GridView.builder(
          padding: const EdgeInsets.all(15),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: listings.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 3 / 3.8,
          ),
          itemBuilder: (context, index) {
            final l = listings[index];
            return GestureDetector(
              onTap: () {
                CommonMethods.navigateToListingDetailScreen(
                  context,
                  l,
                  widget.similarListings,
                );
              },
              child: CommonWidgets.listingCard(l),
            );
          },
        );
      },
    );
  }

  Widget _buildSubmitButton() {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: const BoxDecoration(
          color: AppColors.WHITE,
          boxShadow: [
            BoxShadow(
              color: AppColors.BLACK_12,
              blurRadius: 8,
              offset: Offset(0, -2),
            ),
          ],
        ),
        child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.THEME_COLOR,
            foregroundColor: AppColors.WHITE,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          icon:
              _isLoading
                  ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      value: _progress,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        AppColors.WHITE,
                      ),
                    ),
                  )
                  : Icon(widget.isEditing ? Icons.update : Icons.check),
          label: Text(
            _isLoading
                ? "${(_progress * 100).toInt()}%"
                : widget.isEditing
                ? "Update "
                : "Submit",
          ),

          onPressed: () {
            if (_isLoading) return;
            _submitContribution();
          },
        ),
      ),
    );
  }

  Widget _buildBottomButtons() {
    if (currentListing.isDeleted) {
      return const SizedBox();
    }
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: const BoxDecoration(
          color: AppColors.WHITE,
          boxShadow: [
            BoxShadow(
              color: AppColors.BLACK_12,
              blurRadius: 8,
              offset: Offset(0, -2),
            ),
          ],
        ),
        child: Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.THEME_COLOR,
                  foregroundColor: AppColors.WHITE,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.directions),
                label: const Text("Direction"),
                onPressed: () async {
                  if (AppAuthProvider.isAnonymousUser()) {
                    CommonMethods.navigateToSignInScreen(context);
                    return;
                  }
                  _trackLead('directions');
                  final lat = currentListing.geo.lat;
                  final lng = currentListing.geo.lng;

                  Uri url;

                  if (Platform.isIOS) {
                    // Apple Maps
                    url = Uri.parse("http://maps.apple.com/?daddr=$lat,$lng");
                  } else {
                    // Google Maps (Android or fallback)
                    url = Uri.parse(
                      "https://www.google.com/maps/dir/?api=1&destination=$lat,$lng",
                    );
                  }

                  if (!await launchUrl(
                    url,
                    mode: LaunchMode.externalApplication,
                  )) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("Could not open Maps")),
                    );
                  }
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.THEME_COLOR,
                  foregroundColor: AppColors.WHITE,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.call),
                label: const Text("Call"),
                onPressed: () => _launchCaller(currentListing.phone),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String formatValue(dynamic value, String key) {
    // Boolean → Yes / No
    if (value is bool) {
      return value ? 'Yes' : 'No';
    }

    // Currency formatting
    if (key == 'Monthly Rent' || key == 'Electric Charge / unit') {
      return '₹$value';
    }

    // Currency range (min-max)
    if (value is Map && value.containsKey('min') && value.containsKey('max')) {
      final min = value['min'];
      final max = value['max'];

      if (min != null && max != null) {
        return '₹$min - ₹$max';
      } else if (min != null) {
        return 'From ₹$min';
      } else if (max != null) {
        return 'Up to ₹$max';
      }
    }

    // Default
    return value.toString();
  }

  Widget _buildDetailsTable(Listing listing) {
    final details = listing.details;

    if (details.isEmpty) {
      return const SizedBox();
    }

    if (details.isEmpty) {
      return const SizedBox();
    }

    // ✅ Step 1: Filter valid entries
    final validEntries = details.entries.toList();

    // ✅ Step 2: If nothing valid → hide entire section
    if (validEntries.isEmpty) {
      return const SizedBox();
    }

    final orderedEntries = <MapEntry<String, dynamic>>[];

    // New listings -> saved order use krenge
    for (final key in listing.detailsOrder) {
      if (details.containsKey(key)) {
        orderedEntries.add(MapEntry(key, details[key]));
      }
    }

    // Old listings fallback
    if (orderedEntries.isEmpty) {
      orderedEntries.addAll(validEntries);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10),
      child: Column(
        children: [
          const Center(
            child: Text(
              "Detailed Information",
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: 12),

          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppColors.GREY_SHADE_300, width: 1),
            ),
            child: Table(
              columnWidths: const {0: FlexColumnWidth(), 1: FlexColumnWidth()},
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              border: TableBorder(
                horizontalInside: BorderSide(
                  color: AppColors.GREY_SHADE_300,
                  width: 1,
                ),
                verticalInside: BorderSide(
                  color: AppColors.GREY_SHADE_300,
                  width: 1,
                ),
              ),
              children: [
                /// 🔹 Header Row
                TableRow(
                  decoration: BoxDecoration(
                    color: AppColors.GREY_SHADE_300.withAlpha(100),
                  ),
                  children: const [
                    Padding(
                      padding: EdgeInsets.all(8),
                      child: Center(
                        child: Text(
                          "Details",
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.all(8),
                      child: Center(
                        child: Text(
                          "Info",
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                /// 🔹 Data Rows
                ...orderedEntries
                    .where((e) {
                      final value = e.value;

                      // Case 1: Direct null
                      if (value == null) return false;

                      // Case 2: Map with all null values (like {min: null, max: null})
                      if (value is Map) {
                        return value.values.any((v) => v != null);
                      }

                      return true;
                    })
                    .map((e) {
                      final key = e.key;
                      final formattedValue = formatValue(e.value, e.key);

                      debugPrint(formattedValue);

                      return TableRow(
                        children: [
                          // Key column
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              key,
                              style: const TextStyle(
                                color: AppColors.BLACK,
                                fontSize: 14,
                              ),
                            ),
                          ),

                          // Value column
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child:
                                isURL(formattedValue)
                                    ? GestureDetector(
                                      onTap: () async {
                                        final uri = Uri.parse(
                                          formattedValue.startsWith("http")
                                              ? formattedValue
                                              : "https://$formattedValue",
                                        );
                                        await launchUrl(
                                          uri,
                                          mode: LaunchMode.externalApplication,
                                        );
                                      },
                                      child: Text(
                                        formattedValue,
                                        style: const TextStyle(
                                          color: Colors.blue,
                                          fontSize: 14,
                                          decoration: TextDecoration.underline,
                                        ),
                                      ),
                                    )
                                    : Text(
                                      formattedValue,
                                      style: const TextStyle(
                                        color: AppColors.GREY,
                                        fontSize: 14,
                                      ),
                                    ),
                          ),
                        ],
                      );
                    })
                    .toList(),
              ],
            ),
          ),
          const Divider(height: 30),
        ],
      ),
    );
  }

  void _showReportPopup(String type, String targetId, String messageId) {
    showDialog(
      context: context,
      builder: (context) {
        final TextEditingController _controller = TextEditingController();

        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          title: const Text(
            'Report',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          content: TextField(
            controller: _controller,
            maxLines: 4,
            decoration: InputDecoration(
              hintText: "Write your reason...",
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              contentPadding: const EdgeInsets.all(12),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () async {
                final text = _controller.text.trim();

                final currentUser = FirebaseAuth.instance.currentUser!;

                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text("Report submitted successfully")),
                );

                Navigator.pop(context);

                await FirebaseFirestore.instance.collection("reports").add({
                  "type": type,
                  "reportedBy": currentUser.displayName,
                  "reportedByUid": currentUser.uid,
                  "reportedTo": currentListing.ownerName,
                  "reportedToUid": currentListing.ownerId,
                  "targetId": targetId,
                  "messageId": messageId,
                  "reason": text,
                  "status": "pending",
                  "createdAt": FieldValue.serverTimestamp(),
                });
              },
              child: const Text('Report'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showDeleteDialog() async {
    final confirm = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),

          title: const Text("Delete Listing", textAlign: TextAlign.center),
          content: const Text(
            "Do You really want to delete this listing?",
            textAlign: TextAlign.center,
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context, false);
              },
              child: const Text("Cancel", style: TextStyle(color: Colors.red)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.THEME_COLOR,
              ),
              onPressed: () {
                Navigator.pop(context, true);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      "You can still access these listings in Deleted Listings section",
                      textAlign: TextAlign.center,
                    ),
                    duration: Duration(seconds: 1),
                  ),
                );
              },
              child: const Text(
                "Continue",
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        );
      },
    );

    if (confirm == true) {
      await _deleteListing();
    }
  }

  Future<void> _deleteListing() async {
    try {
      setState(() {
        _isLoading = true;
      });

      await ListingDeletionService.deleteListing(currentListing.listingId);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Listing moved to Deleted Listings")),
      );

      Navigator.pop(context, true);
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Failed to delete listing: $e")));
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _restoreListing() async {
    try {
      setState(() {
        _isLoading = true;
      });

      await ListingDeletionService.restoreListing(currentListing.listingId);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Listing restored and moved to Pending Approvals"),
        ),
      );

      Navigator.pop(context, true);
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Failed to restore listing: $e")));
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _showRestoreDialog() async {
    final confirm = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),

          title: const Text("Restore Listing", textAlign: TextAlign.center),
          content: const Text(
            "This listing will be restored and moved to Pending Approvals.",
            textAlign: TextAlign.center,
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context, false);
              },
              child: const Text("Cancel", style: TextStyle(color: Colors.red)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.THEME_COLOR,
              ),
              onPressed: () {
                Navigator.pop(context, true);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      "You can still access these listings in Deleted Listings section",
                      textAlign: TextAlign.center,
                    ),
                    duration: Duration(seconds: 1),
                  ),
                );
              },
              child: const Text(
                "Restore",
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        );
      },
    );

    if (confirm == true) {
      await _restoreListing();
    }
  }

  // ---------- Main Build ----------
  @override
  Widget build(BuildContext context) {
    final listing = currentListing;
    final appUser = context.read<AppAuthProvider>().appUser;

    return Scaffold(
      backgroundColor: AppColors.WHITE,
      appBar: AppBar(
        backgroundColor: AppColors.WHITE,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          "Details",
          style: TextStyle(color: AppColors.BLACK, fontWeight: FontWeight.bold),
        ),
        actions: [
          if (!widget.isPreview && currentListing.verifiedBy != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(
                _isFavorite ? Icons.favorite : Icons.favorite_border,
                color: _isFavorite ? AppColors.RED : AppColors.BLACK,
              ),
              onPressed: () {
                _toggleFavorite();
              },
            ),
          IconButton(
            icon: Icon(Icons.share_outlined),
            onPressed: () {
              _shareListing();
            },
          ),
          if (!AppAuthProvider.isAnonymousUser() &&
              !widget.isPreview &&
              appUser?.role == 'admin' &&
              currentListing.verifiedBy == null &&
              !currentListing.isDeleted)
            _isApproving
                ? SizedBox(
                  height: 35,
                  width: 35,
                  child: CircularProgressIndicator(
                    padding: EdgeInsets.all(8),
                    color: AppColors.THEME_COLOR,
                  ),
                )
                : IconButton(
                  icon: Icon(Icons.task_alt, color: AppColors.GREEN),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    _handleListingApproval();
                  },
                ),
          if (!widget.isPreview &&
              (currentListing.verifiedBy != null ||
                  (!AppAuthProvider.isAnonymousUser() &&
                      appUser?.role == 'admin')))
            PopupMenuButton(
              icon: const Icon(Icons.more_vert, color: Colors.black87),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              itemBuilder:
                  (context) => [
                    if (currentListing.verifiedBy != null) ...[
                      PopupMenuItem(
                        value: "share",
                        child: Row(
                          children: const [
                            Icon(Icons.share, color: Colors.blue, size: 20),
                            SizedBox(width: 10),
                            Text("Share"),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: "need help",
                        child: Row(
                          children: const [
                            Icon(
                              Icons.help_outline,
                              color: AppColors.THEME_COLOR,
                              size: 20,
                            ),
                            SizedBox(width: 10),
                            Text("Need Help"),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: "report",
                        child: Row(
                          children: const [
                            Icon(
                              Icons.flag_outlined,
                              color: AppColors.RED,
                              size: 20,
                            ),
                            SizedBox(width: 10),
                            Text("Report"),
                          ],
                        ),
                      ),
                    ],

                    if (currentListing.verifiedBy != null &&
                        currentListing.isClaimed &&
                        (appUser?.role == 'admin' || appUser?.role == 'sales'))
                      PopupMenuItem(
                        value: "Manage Campaigns",
                        child: Row(
                          children: const [
                            Icon(
                              Icons.workspace_premium,
                              color: AppColors.GREEN,
                              size: 20,
                            ),
                            SizedBox(width: 10),
                            Text("Manage Campaigns"),
                          ],
                        ),
                      ),

                    if (currentListing.verifiedBy != null &&
                        appUser?.role == 'admin')
                      PopupMenuItem(
                        value: "Analytics",
                        child: Row(
                          children: const [
                            Icon(
                              Icons.insights_rounded,
                              color: AppColors.THEME_COLOR,
                              size: 20,
                            ),
                            SizedBox(width: 10),
                            Text("Analytics"),
                          ],
                        ),
                      ),

                    if (!AppAuthProvider.isAnonymousUser() &&
                        appUser?.role == 'admin') ...[
                      PopupMenuItem(
                        value: "edit",
                        child: Row(
                          children: const [
                            Icon(
                              Icons.edit,
                              color: AppColors.THEME_COLOR,
                              size: 20,
                            ),
                            SizedBox(width: 10),
                            Text("Edit"),
                          ],
                        ),
                      ),
                      if (currentListing.isDeleted == true)
                        PopupMenuItem(
                          value: "restore",
                          child: Row(
                            children: const [
                              Icon(
                                Icons.restore,
                                color: AppColors.GREEN,
                                size: 20,
                              ),
                              SizedBox(width: 10),
                              Text("Restore"),
                            ],
                          ),
                        )
                      else
                        PopupMenuItem(
                          value: "delete",
                          child: Row(
                            children: const [
                              Icon(
                                Icons.delete_outline,
                                color: AppColors.RED,
                                size: 20,
                              ),
                              SizedBox(width: 10),
                              Text(
                                "Delete",
                                style: TextStyle(color: AppColors.RED),
                              ),
                            ],
                          ),
                        ),
                    ],

                    if (currentListing.verifiedBy != null &&
                        (appUser?.role == 'admin' || appUser?.role == 'sales'))
                      PopupMenuItem(
                        value: "Change Owner",
                        child: Row(
                          children: [
                            Icon(
                              currentListing.isClaimed
                                  ? Icons.swap_horiz
                                  : Icons.person_add_alt_1,
                              color:
                                  currentListing.isClaimed
                                      ? AppColors.RED
                                      : AppColors.GREEN,
                              size: 20,
                            ),
                            SizedBox(width: 10),
                            currentListing.isClaimed
                                ? Text(
                                  "Change Owner",
                                  style: TextStyle(color: AppColors.RED),
                                )
                                : Text("Assign Owner"),
                          ],
                        ),
                      ),
                  ],
              onSelected: (value) {
                if (value == "share") {
                  _shareListing();
                } else if (value == 'need help') {
                  _openSupportChat();
                } else if (value == "report") {
                  _showReportPopup('listing', currentListing.listingId, '');
                } else if (value == 'Manage Campaigns') {
                  CommonMethods.launchWebsite('https://needmet-digital.web.app/');
                  
                } else if (value == "Analytics") {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder:
                          (_) =>
                              ListingAnalyticsScreen(listing: currentListing),
                    ),
                  );
                } else if (value == "edit") {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder:
                          (context) =>
                              AddListingScreen(existingListing: listing),
                    ),
                  );
                } else if (value == "delete") {
                  _showDeleteDialog();
                } else if (value == "restore") {
                  _showRestoreDialog();
                } else if (value == "Change Owner") {
                  _showChangeOwnerBottomSheet();
                }
              },
            ),
        ],
      ),
      body: Stack(
        children: [
          SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RepaintBoundary(child: _buildImageCarousel(listing)),
                const SizedBox(height: 15),
                _buildListingInfo(listing),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: const Divider(height: 30),
                ),
                _buildEngagementSection(listing),

                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: const Divider(height: 30),
                ),
                _buildSellerSection(listing),

                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: const Divider(height: 30),
                ),

                _buildOpenHoursSection(listing),

                _buildDetailsTable(listing),

                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16.0),
                  child: Text(
                    "Description",
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
                _buildDescription(listing),

                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: const Divider(height: 30),
                ),

                if (appUser?.role == 'admin' && listing.updatedBy.isNotEmpty)
                  _buildPendingChangesSection(listing),

                if (appUser?.role == 'admin' &&
                    (currentListing.verifiedBy == null ||
                        currentListing.verifiedBy!.isEmpty) &&
                    _isCheckingDuplicates)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.THEME_COLOR,
                          ),
                        ),
                        SizedBox(width: 8),
                        Text(
                          "Checking for duplicate listings...",
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.GREY,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),

                if (appUser?.role == 'admin' &&
                    (currentListing.verifiedBy == null ||
                        currentListing.verifiedBy!.isEmpty) &&
                    _duplicateMatches.isNotEmpty)
                  _buildDuplicateListingsSection(),

                buildRatingsOverview(currentListing),

                if (currentListing.reviews > 0)
                  const Padding(
                    padding: EdgeInsets.only(top: 20),
                    child: Center(
                      child: Text(
                        "Reviews",
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: AppColors.BLACK_54,
                        ),
                      ),
                    ),
                  ),

                _buildReviews(currentListing),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: const Divider(height: 30),
                ),

                if (!widget.isPreview)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16.0),
                    child: Text(
                      "Similar Listings",
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                if (!widget.isPreview) _buildSimilarListings(),
              ],
            ),
          ),
          // 🔹 Loading overlay
          if (_isLoading)
            Container(
              color: AppColors.BLACK_54,
              child: const Center(
                child: CircularProgressIndicator(color: AppColors.THEME_COLOR),
              ),
            ),
        ],
      ),
      bottomNavigationBar:
          widget.isPreview ? _buildSubmitButton() : _buildBottomButtons(),
    );
  }

  void _handleChat() async {
    if (AppAuthProvider.isAnonymousUser()) {
      CommonMethods.navigateToSignInScreen(context);
      return;
    }
    setState(() => _isChatLoading = true);
    final currentUser = FirebaseAuth.instance.currentUser!;
    final ownerId = currentListing.ownerId;

    if (currentUser.uid == ownerId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("You cannot chat with yourself.")),
      );
      setState(() => _isChatLoading = false);

      return;
    }

    final conversationRef = FirebaseFirestore.instance.collection(
      "conversations",
    );

    // Check if conversation already exists between the two users
    final existingConversation =
        await conversationRef
            .where("type", isEqualTo: "direct")
            .where("participantIds", arrayContains: currentUser.uid)
            .get();

    String? existingId;
    for (var doc in existingConversation.docs) {
      final participants = List<String>.from(doc["participantIds"]);
      if (participants.contains(ownerId)) {
        existingId = doc.id;
        break;
      }
    }

    String conversationId;
    if (existingId != null) {
      conversationId = existingId;
    } else {
      // Create new conversation
      final newDoc = conversationRef.doc();
      conversationId = newDoc.id;
    }

    setState(() => _isChatLoading = false);

    // Navigate to Chat Room
    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (context) => ChatRoomScreen(
              conversationId: conversationId,
              otherUserId: currentListing.ownerId,
              type: "direct",
              title: currentListing.ownerName,
            ),
      ),
    );
  }

  Future<void> _openSupportChat() async {
    setState(() => _isLoading = true);
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) {
      CommonMethods.navigateToSignInScreen(context);
      return;
    }
    _trackLead('support');

    final firestore = FirebaseFirestore.instance;

    // Step 1: Fetch all admins
    final adminSnap =
        await firestore
            .collection("users")
            .where("role", isEqualTo: "admin")
            .get();

    final adminIds = adminSnap.docs.map((e) => e.id).toList();

    // 2️⃣ Build participant map list
    List<Map<String, String>> participants = [];

    // Add current user
    participants.add({
      currentUser.uid: currentUser.displayName ?? "Unknown User",
    });

    // Add admins
    for (var doc in adminSnap.docs) {
      final adminId = doc.id;
      final adminName = doc['name'] ?? "Admin";
      participants.add({adminId: adminName});
    }
    // Participants
    final participantsIds = [currentUser.uid, ...adminIds];

    // Step 2: Generate deterministic conversationId (same support room reused)
    final conversationId = "support_${currentUser.uid}";

    final convRef = firestore.collection("conversations").doc(conversationId);
    final convSnap = await convRef.get();

    // Step 3: If chat does not exist → create it
    if (!convSnap.exists) {
      await convRef.set({
        "conversationId": conversationId,
        "type": "support",
        "initiatedBy": FirebaseAuth.instance.currentUser?.displayName ?? '',
        "participantIds": participantsIds,
        "participants": participants,
        "lastMessage": "Hi, I need assistance regarding this listing.",
        "lastMessageAt": FieldValue.serverTimestamp(),
        "createdAt": FieldValue.serverTimestamp(),
        "updatedAt": FieldValue.serverTimestamp(),
      });
    }

    // Auto-send first message
    final msgRef = convRef.collection("messages").doc();
    await msgRef.set({
      "messageId": msgRef.id,
      "senderId": currentUser.uid,
      "senderName": currentUser.displayName ?? "User",
      "text": "I need help with this listing",
      "attachments": {"type": "listing", "data": currentListing.toJson()},
      "status": "sent",
      "createdAt": FieldValue.serverTimestamp(),
      "replyTo": null,
    });

    setState(() => _isLoading = false);

    // Step 4: Navigate to ChatRoomScreen
    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => ChatRoomScreen(
              conversationId: conversationId,
              otherUserId: "support",
              type: "support",
              title: "Support 24/7",
            ),
      ),
    );
  }

  void _showChangeOwnerBottomSheet() {
    final TextEditingController searchController = TextEditingController();

    List<AppUser> users = [];
    bool isLoading = true;
    bool initialLoaded = false;

    Future<void> loadInitialUsers(StateSetter setModalState) async {
      try {
        final snapshot =
            await FirebaseFirestore.instance
                .collection('users')
                .orderBy('createdAt', descending: true)
                .limit(10)
                .get();

        users =
            snapshot.docs
                .map((doc) => AppUser.fromMap(doc.data(), doc.id))
                .toList();
      } catch (e) {
        debugPrint("Load users error: $e");
      }

      isLoading = false;
      setModalState(() {});
    }

    Future<void> searchUsers(
      String searchText,
      StateSetter setModalState,
    ) async {
      if (searchText.isEmpty) {
        isLoading = true;
        setModalState(() {});
        return loadInitialUsers(setModalState);
      }

      try {
        isLoading = true;
        setModalState(() {});

        QuerySnapshot snapshot;

        /// 🔥 Phone search
        if (RegExp(r'^[0-9+]+$').hasMatch(searchText)) {
          snapshot =
              await FirebaseFirestore.instance
                  .collection('users')
                  .where('phone', isGreaterThanOrEqualTo: searchText)
                  .where('phone', isLessThanOrEqualTo: '$searchText\uf8ff')
                  .limit(10)
                  .get();
        }
        /// 🔥 Name search
        else {
          snapshot =
              await FirebaseFirestore.instance
                  .collection('users')
                  .where('name', isGreaterThanOrEqualTo: searchText)
                  .where('name', isLessThanOrEqualTo: '$searchText\uf8ff')
                  .limit(10)
                  .get();
        }

        users =
            snapshot.docs
                .map(
                  (doc) => AppUser.fromMap(
                    doc.data() as Map<String, dynamic>,
                    doc.id,
                  ),
                )
                .toList();
      } catch (e) {
        debugPrint("Search error: $e");
      }

      isLoading = false;
      setModalState(() {});
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            /// 🔥 Load only once
            if (!initialLoaded) {
              initialLoaded = true;
              loadInitialUsers(setModalState);
            }

            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(context).viewInsets.bottom + 16,
              ),
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.75,
                child: Column(
                  children: [
                    Container(
                      width: 50,
                      height: 5,
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),

                    const Text(
                      "Change Owner",
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 16),

                    TextField(
                      controller: searchController,
                      decoration: InputDecoration(
                        hintText: "Search by name or phone",
                        prefixIcon: const Icon(Icons.search),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onChanged: (value) {
                        searchUsers(value, setModalState);
                      },
                    ),

                    const SizedBox(height: 16),

                    Expanded(
                      child:
                          isLoading
                              ? const Center(child: CircularProgressIndicator())
                              : users.isEmpty
                              ? const Center(child: Text("No users found"))
                              : ListView.separated(
                                itemCount: users.length,
                                separatorBuilder:
                                    (_, __) => const Divider(height: 1),
                                itemBuilder: (context, index) {
                                  final user = users[index];

                                  return ListTile(
                                    leading: CircleAvatar(
                                      backgroundColor: AppColors.THEME_COLOR,
                                      child: Text(
                                        CommonMethods.getInitials(user.name),
                                        style: const TextStyle(
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),

                                    title: Text(user.name),

                                    subtitle: Text(user.phone ?? ''),

                                    trailing: ElevatedButton(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppColors.THEME_COLOR,
                                      ),
                                      onPressed: () async {
                                        CommonWidgets.showLoader(context);

                                        try {
                                          await FirebaseFirestore.instance
                                              .collection('listings')
                                              .doc(currentListing.listingId)
                                              .update({
                                                'ownerId': user.userId,
                                                'isClaimed': true,
                                                'updatedAt':
                                                    FieldValue.serverTimestamp(),
                                              });

                                          /// 🔥 Instantly update UI
                                          setState(() {
                                            currentListing = Listing(
                                              listingId:
                                                  currentListing.listingId,
                                              contributionId:
                                                  currentListing.contributionId,
                                              name: currentListing.name,
                                              address: currentListing.address,
                                              description:
                                                  currentListing.description,
                                              details: currentListing.details,
                                              detailsOrder: [],
                                              geo: currentListing.geo,
                                              phone: currentListing.phone,
                                              alternatePhone:
                                                  currentListing.alternatePhone,
                                              email: currentListing.email,
                                              category: currentListing.category,
                                              categoryId:
                                                  currentListing.categoryId,
                                              tags: currentListing.tags,
                                              addedBy: currentListing.addedBy,
                                              updatedBy:
                                                  currentListing.updatedBy,

                                              /// 🔥 updated values
                                              ownerId: user.userId,
                                              ownerName:
                                                  currentListing.ownerName,
                                              isClaimed: true,

                                              claimStatus:
                                                  currentListing.claimStatus,
                                              isDeleted:
                                                  currentListing.isDeleted,
                                              verifiedBy:
                                                  currentListing.verifiedBy,
                                              createdAt:
                                                  currentListing.createdAt,
                                              updatedAt: DateTime.now(),
                                              images: currentListing.images,
                                              reviews: currentListing.reviews,
                                              ratingCount:
                                                  currentListing.ratingCount,
                                              rating: currentListing.rating,
                                              localImages:
                                                  currentListing.localImages,
                                              imageOrder:
                                                  currentListing.imageOrder,
                                              since: currentListing.since,
                                              likes: currentListing.likes,
                                              views: currentListing.views,
                                              isPremium:
                                                  currentListing.isPremium,
                                              social: currentListing.social,
                                              ratingStats:
                                                  currentListing.ratingStats,
                                              factorAvgRatings:
                                                  currentListing
                                                      .factorAvgRatings,
                                              businessHours:
                                                  currentListing.businessHours,
                                            );
                                          });

                                          CommonWidgets.hideLoader();

                                          if (context.mounted) {
                                            Navigator.pop(context);

                                            ScaffoldMessenger.of(
                                              context,
                                            ).showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                  "Owner changed successfully",
                                                  style: TextStyle(
                                                    color: AppColors.WHITE,
                                                  ),
                                                ),
                                                backgroundColor:
                                                    AppColors.GREEN,
                                              ),
                                            );
                                          }
                                        } catch (e) {
                                          CommonWidgets.hideLoader();
                                          debugPrint("Assign error: $e");
                                        }
                                      },
                                      child: const Text(
                                        "Assign",
                                        style: TextStyle(color: Colors.white),
                                      ),
                                    ),
                                  );
                                },
                              ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _FullScreenImageView extends StatefulWidget {
  final List<String> images;
  final int initialIndex;

  const _FullScreenImageView({required this.images, this.initialIndex = 0});

  @override
  State<_FullScreenImageView> createState() => _FullScreenImageViewState();
}

class _FullScreenImageViewState extends State<_FullScreenImageView> {
  late PageController _controller;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        alignment: Alignment.center,
        children: [
          /// 🔹 Image PageView
          PageView.builder(
            controller: _controller,
            itemCount: widget.images.length,
            onPageChanged: (index) => setState(() => _currentIndex = index),
            itemBuilder: (context, index) {
              return InteractiveViewer(
                minScale: 1,
                maxScale: 4,
                child: CachedNetworkImage(
                  imageUrl: widget.images[index],
                  fit: BoxFit.contain,
                  fadeInDuration: Duration.zero,
                  fadeOutDuration: Duration.zero,
                  placeholder:
                      (context, url) =>
                          const Center(child: CircularProgressIndicator()),
                  errorWidget:
                      (context, url, error) =>
                          const Icon(Icons.broken_image, color: Colors.white),
                ),
              );
            },
          ),

          /// 🔹 Close Button (top-right)
          Positioned(
            top: 40,
            right: 20,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.white, size: 28),
              onPressed: () => Navigator.pop(context),
            ),
          ),

          /// 🔹 Dots Indicator (bottom-center)
          Positioned(
            bottom: 30,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                widget.images.length,
                (index) => AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  width: _currentIndex == index ? 10 : 6,
                  height: _currentIndex == index ? 10 : 6,
                  decoration: BoxDecoration(
                    color:
                        _currentIndex == index
                            ? AppColors.THEME_COLOR
                            : Colors.white.withOpacity(0.5),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryRating extends StatelessWidget {
  final String title;
  final double rating;

  const _CategoryRating({required this.title, required this.rating});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              height: 60,
              width: 60,
              child: CircularProgressIndicator(
                value: rating / 5,
                strokeWidth: 6,
                backgroundColor: AppColors.GREY_SHADE_300,
                color: AppColors.THEME_COLOR,
              ),
            ),
            Text(
              rating.toStringAsFixed(1),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(title, style: const TextStyle(fontSize: 13)),
      ],
    );
  }
}

class _MultiFactorRatingSheet extends StatefulWidget {
  final Listing listing;
  final Function(Map<String, double> ratings, String review) onSubmit;

  const _MultiFactorRatingSheet({
    required this.listing,
    required this.onSubmit,
  });

  @override
  State<_MultiFactorRatingSheet> createState() =>
      _MultiFactorRatingSheetState();
}

class _MultiFactorRatingSheetState extends State<_MultiFactorRatingSheet> {
  final Map<String, double> _ratings = {};
  final TextEditingController _reviewController = TextEditingController();

  @override
  void initState() {
    super.initState();
    for (final factor in ratingFactors) {
      _ratings[factor.key] = 0;
    }
  }

  int get averageRating {
    final values = _ratings.values.where((v) => v > 0).toList();
    if (values.isEmpty) return 0;
    return (values.reduce((a, b) => a + b) / values.length).round();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.WHITE,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            /// Drag handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: AppColors.GREY_SHADE_300,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),

            Text(
              "Rate ${widget.listing.name}",
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),

            const SizedBox(height: 16),

            /// ⭐ Factor ratings
            ...ratingFactors.map((factor) {
              return _RatingRow(
                label: factor.label,
                rating: _ratings[factor.key]!,
                onChanged: (value) {
                  setState(() {
                    _ratings[factor.key] = value;
                  });
                },
              );
            }).toList(),

            const SizedBox(height: 12),

            /// ⭐ Average Rating Preview
            if (averageRating > 0)
              Row(
                children: [
                  const Text(
                    "Overall Rating:",
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    averageRating.toStringAsFixed(1),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: AppColors.THEME_COLOR,
                    ),
                  ),
                ],
              ),

            const SizedBox(height: 12),

            /// ✍️ Review text
            TextField(
              controller: _reviewController,
              maxLines: 4,
              decoration: InputDecoration(
                hintText: "Write your experience (optional)",
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),

            const SizedBox(height: 20),

            /// Submit
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.THEME_COLOR,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed:
                    averageRating == 0
                        ? null
                        : () {
                          widget.onSubmit(
                            _ratings,
                            _reviewController.text.trim(),
                          );
                          Navigator.pop(context);
                        },
                child: const Text(
                  "Submit Rating",
                  style: TextStyle(color: AppColors.WHITE),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RatingRow extends StatelessWidget {
  final String label;
  final double rating;
  final ValueChanged<double> onChanged;

  const _RatingRow({
    required this.label,
    required this.rating,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          Row(
            children: List.generate(5, (index) {
              return IconButton(
                onPressed: () => onChanged(index + 1.0),
                icon: Icon(
                  index < rating ? Icons.star : Icons.star_border,
                  color: AppColors.AMBER,
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

class RatingFactor {
  final String key;
  final String label;

  RatingFactor({required this.key, required this.label});
}

final List<RatingFactor> ratingFactors = [
  RatingFactor(key: 'behaviour', label: "Owner's Behaviour"),
  RatingFactor(key: 'quality', label: "Service / Product Quality"),
  RatingFactor(key: 'value', label: "Value for Money"),
];
