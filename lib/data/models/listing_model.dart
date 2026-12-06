import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

class Listing {
  final String listingId;
  final String contributionId;
  final String name;
  final String address;
  final String description;
  final Map<String, String> details;
  final List<String> detailsOrder;
  final Geo geo;
  final String phone;
  final String alternatePhone;
  final String email;
  final String category;
  final String categoryId;
  final List<String> tags;
  final String addedBy;
  final String updatedBy;
  final bool isClaimed;
  final String ownerId;
  final String ownerName;
  final String claimStatus;
  bool isDeleted;
  DateTime? deletedAt;
  String? deletedBy;
  String? verifiedBy;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ImageFile> images;
  final int reviews;
  final int ratingCount;
  final double rating;
  final List<File>? localImages;
  final List<String>? imageOrder;
  final int since;
  int likes; //Keeping is non final for UI optimisation
  final int views;
  final bool isPremium;
  final Map<String, String> social;
  final Map<String, int> ratingStats;
  final Map<String, double> factorAvgRatings;
  final Map<String, DaySchedule> businessHours;
  final Map<String, int> leads;

  Listing({
    required this.listingId,
    required this.contributionId,
    required this.name,
    required this.address,
    required this.description,
    required this.details,
    required this.detailsOrder,
    required this.geo,
    required this.phone,
    required this.alternatePhone,
    required this.email,
    required this.category,
    required this.categoryId,
    required this.tags,
    required this.addedBy,
    required this.updatedBy,
    required this.isClaimed,
    required this.ownerId,
    required this.ownerName,
    required this.claimStatus,
    required this.isDeleted,
    this.deletedAt,
    this.deletedBy,
    this.verifiedBy,
    required this.createdAt,
    required this.updatedAt,
    required this.images,
    required this.reviews,
    required this.ratingCount,
    required this.rating,
    this.localImages,
    this.imageOrder,
    required this.since,
    required this.likes,
    required this.views,
    required this.isPremium,
    required this.social,
    required this.ratingStats,
    required this.factorAvgRatings,
    required this.businessHours,
    this.leads = const {'calls': 0, 'whatsapp': 0, 'directions': 0, 'website': 0, 'shares': 0, 'support': 0},
  });

  factory Listing.fromJson(Map<String, dynamic> json) {
    return Listing(
      listingId: json['listingId'] ?? '',
      contributionId: json['contributionId'] ?? '',
      name: json['name'] ?? '',
      address: json['address'] ?? '',
      description: json['description'] ?? '',
      details:
          json['details'] != null
              ? Map<String, String>.from(
                json['details'].map(
                  (k, v) => MapEntry(k.toString(), v.toString()),
                ),
              )
              : {},
      detailsOrder:
          json['detailsOrder'] != null
              ? List<String>.from(json['detailsOrder'])
              : [],
      geo: Geo.fromJson(json['geo'] ?? {}),
      phone: json['phone'] ?? '',
      alternatePhone: json['alternatePhone'] ?? '',
      email: json['email'] ?? '',
      category: json['category'] ?? '',
      categoryId: json['categoryId'] ?? '',
      tags: List<String>.from(json['tags'] ?? []),
      addedBy: json['addedBy'] ?? '',
      updatedBy: json['updatedBy'] ?? '',
      isClaimed: json['isClaimed'] ?? false,
      ownerId: json['ownerId'] ?? '',
      ownerName: json['ownerName'] ?? 'Unknown',
      claimStatus: json['claimStatus'] ?? 'unclaimed',
      isDeleted: json['isDeleted'] ?? false,
      deletedAt: _parseNullableDate(json['deletedAt']),
      deletedBy: json['deletedBy'],
      verifiedBy: json['verifiedBy'],
      createdAt: _parseDate(json['createdAt']),
      updatedAt: _parseDate(json['updatedAt']),
      images:
          (json['images'] as List<dynamic>? ?? [])
              .map((e) => ImageFile.fromJson(e))
              .toList(),
      imageOrder:
          json['imageOrder'] != null
              ? List<String>.from(json['imageOrder'])
              : null,
      reviews: json['reviews'] ?? 0,
      ratingCount: json['ratingCount'] ?? 0,
      rating: (json['rating'] as num?)?.toDouble() ?? 0.0,
      since: json['since'] ?? 2025,
      likes: json['likes'] ?? 0,
      views: json['views'] ?? 0,
      isPremium: json['isPremium'] ?? false,
      social:
          json['social'] != null
              ? Map<String, String>.from(json['social'])
              : {},

      ratingStats:
          (json['ratingStats'] as Map<String, dynamic>?)?.map(
            (k, v) => MapEntry(k, (v as num).toInt()),
          ) ??
          {'1': 0, '2': 0, '3': 0, '4': 0, '5': 0},

      factorAvgRatings:
          (json['factorAvgRatings'] as Map<String, dynamic>?)?.map(
            (k, v) => MapEntry(k, (v as num).toDouble()),
          ) ??
          {},

      businessHours:
          (json['businessHours'] as Map<String, dynamic>?)?.map(
            (day, value) => MapEntry(
              day,
              DaySchedule.fromJson(Map<String, dynamic>.from(value)),
            ),
          ) ??
          {},

      leads:
          (json['leads'] as Map<String, dynamic>?)?.map(
            (k, v) => MapEntry(k, (v as num).toInt()),
          ) ??
          const {'calls': 0, 'whatsapp': 0, 'directions': 0, 'website': 0, 'shares': 0, 'support': 0},
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'listingId': listingId,
      'contributionId': contributionId,
      'name': name,
      'address': address,
      'description': description,
      'details': details,
      'detailsOrder': detailsOrder,
      'geo': geo.toJson(),
      'phone': phone,
      'email': email,
      'alternatePhone': alternatePhone,
      'category': category,
      'categoryId': categoryId,
      'tags': tags,
      'addedBy': addedBy,
      'isClaimed': isClaimed,
      'ownerId': ownerId,
      'ownerName': ownerName,
      'claimStatus': claimStatus,
      'isDeleted': isDeleted,
      'deletedAt': deletedAt == null?null:Timestamp.fromDate(deletedAt!),
      'deletedBy': deletedBy,
      'verifiedBy': verifiedBy,
      'createdAt': Timestamp.fromDate(createdAt),
      'updatedAt': Timestamp.fromDate(updatedAt),
      'updatedBy': updatedBy,
      'images': images.map((e) => e.toJson()).toList(),
      // 'reviews': reviews,
      // 'ratingCount': ratingCount,
      // 'rating': reviews,
      'since': since,
      // 'likes': likes,
      // 'views': views,
      'isPremium': isPremium,
      // 'ratingStats': ratingStats,
      // 'factorsAvgRatings': factorAvgRatings,
      'social': social,
      // 'leads': leads,
      'businessHours': businessHours.map(
        (day, schedule) => MapEntry(day, schedule.toJson()),
      ),
    };
  }
}

class Geo {
  final double lat;
  final double lng;

  Geo({required this.lat, required this.lng});

  factory Geo.fromJson(dynamic json) {
    if (json == null) {
      return Geo(lat: 0.0, lng: 0.0);
    }

    // Handle Firestore GeoPoint
    if (json is GeoPoint) {
      return Geo(lat: json.latitude, lng: json.longitude);
    }

    // Handle Map {lat, lng} (string, int, double)
    if (json is Map<String, dynamic>) {
      double parse(dynamic value) {
        if (value is int) return value.toDouble();
        if (value is double) return value;
        if (value is String) return double.tryParse(value) ?? 0.0;
        return 0.0;
      }

      return Geo(lat: parse(json['lat']), lng: parse(json['lng']));
    }

    return Geo(lat: 0.0, lng: 0.0);
  }

  Map<String, dynamic> toJson() {
    return {'lat': lat, 'lng': lng};
  }
}

class ImageFile {
  final String fileId;
  final String fullUrl;
  final String thumbUrl;

  ImageFile({
    required this.fileId,
    required this.fullUrl,
    required this.thumbUrl,
  });

  factory ImageFile.fromJson(Map<String, dynamic> json) {
    return ImageFile(
      fileId: json['fileId'] ?? '',
      fullUrl: json['fullUrl'] ?? '',
      thumbUrl: json['thumbUrl'] ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'fileId': fileId,
    'fullUrl': fullUrl,
    'thumbUrl': thumbUrl,
  };
}

class TimeSlot {
  TimeOfDay open;
  TimeOfDay close;

  TimeSlot({required this.open, required this.close});

  factory TimeSlot.fromJson(Map<String, dynamic> json) {
    return TimeSlot(
      open: _parseTime(json['open']),
      close: _parseTime(json['close']),
    );
  }

  Map<String, dynamic> toJson() {
    return {"open": _formatTime(open), "close": _formatTime(close)};
  }

  static TimeOfDay _parseTime(String time) {
    final parts = time.split(":");
    return TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
  }

  static String _formatTime(TimeOfDay time) {
    return "${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}";
  }
}

class DaySchedule {
  bool isClosed;
  bool is24Hours;
  List<TimeSlot> slots;

  DaySchedule({
    required this.isClosed,
    this.is24Hours = false,
    required this.slots,
  });

  factory DaySchedule.fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      return DaySchedule(isClosed: true, is24Hours: false, slots: []);
    }

    return DaySchedule(
      isClosed: json['isClosed'] ?? false,
      is24Hours: json['is24Hours'] ?? false,
      slots:
          (json['slots'] as List<dynamic>? ?? [])
              .map((e) => TimeSlot.fromJson(Map<String, dynamic>.from(e)))
              .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      "isClosed": isClosed,
      "is24Hours": is24Hours,
      "slots": slots.map((e) => e.toJson()).toList(),
    };
  }
}

DateTime _parseDate(dynamic value) {
  if (value == null) return DateTime.now();

  if (value is Timestamp) return value.toDate();

  if (value is int) {
    return DateTime.fromMillisecondsSinceEpoch(value);
  }

  if (value is String) {
    return DateTime.tryParse(value) ?? DateTime.now();
  }

  return DateTime.now();
}

DateTime? _parseNullableDate(dynamic value) {
  if (value == null) return null;

  if (value is Timestamp) return value.toDate();

  if (value is int) {
    return DateTime.fromMillisecondsSinceEpoch(value);
  }

  if (value is String) {
    return DateTime.tryParse(value);
  }

  return null;
}
