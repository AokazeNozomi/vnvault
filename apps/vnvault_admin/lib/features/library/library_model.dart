/// Library details, cover review, and metadata lookup models.
library;

import '../../core/json.dart';

class ReviewedCover {
  const ReviewedCover({
    required this.game,
    required this.index,
    required this.version,
  });

  factory ReviewedCover.fromJson(Json json) => ReviewedCover(
    game: json.field('game'),
    index: json['index'] is int ? json['index'] as int : 0,
    version: json.field('version'),
  );

  final String game;
  final int index;
  final String version;
}

class TitleDetails {
  const TitleDetails({
    required this.vndbId,
    required this.title,
    required this.original,
    required this.developer,
    required this.description,
    this.reviewedCover,
  });

  factory TitleDetails.fromJson(Json payload) {
    final data = payload['metadata'] != null
        ? payload.objectOrEmpty('metadata')
        : payload;
    final cover = data['reviewedCover'] != null
        ? ReviewedCover.fromJson(data.objectOrEmpty('reviewedCover'))
        : null;
    return TitleDetails(
      vndbId: data.field('id'),
      title: data.field('title'),
      original: data.field('original'),
      developer: data.field('developer'),
      description: data.field('description'),
      reviewedCover: cover,
    );
  }

  final String vndbId;
  final String title;
  final String original;
  final String developer;
  final String description;
  final ReviewedCover? reviewedCover;

  List<String> get visibleFields => [
    for (final value in [title, original, developer, description])
      if (value.isNotEmpty) value,
  ];
}

class CoverPreview {
  const CoverPreview({
    required this.game,
    required this.index,
    required this.count,
    required this.available,
    required this.digest,
    required this.bytesBase64,
    required this.standardOnly,
    required this.hasVersion,
    this.version,
  });

  factory CoverPreview.fromJson(Json json) => CoverPreview(
    game: json.field('game'),
    index: json.requiredInt('index'),
    count: json.requiredInt('count'),
    available: json['available'] != false,
    digest: json.field('digest'),
    bytesBase64: json['bytes'] is String ? json['bytes'] as String : '',
    standardOnly: json['standardOnly'] != false,
    hasVersion: json.containsKey('version'),
    version: json['version'] is String ? json['version'] as String : null,
  );

  final String game;
  final int index;
  final int count;
  final bool available;
  final String digest;
  final String bytesBase64;
  final bool standardOnly;
  final bool hasVersion;
  final String? version;
}

class MetadataSearchItem {
  const MetadataSearchItem({
    required this.id,
    required this.title,
    this.released,
  });

  factory MetadataSearchItem.fromJson(Json json) => MetadataSearchItem(
    id: json.field('id'),
    title: json.field('title'),
    released: json['released']?.toString(),
  );

  final String id;
  final String title;
  final String? released;
}

class MetadataSearchResult {
  const MetadataSearchResult({required this.items, required this.more});

  factory MetadataSearchResult.fromJson(Json json) => MetadataSearchResult(
    items: json.rows('items').map(MetadataSearchItem.fromJson).toList(),
    more: json['more'] == true,
  );

  final List<MetadataSearchItem> items;
  final bool more;
}

class MetadataRecordDetails {
  const MetadataRecordDetails({
    required this.id,
    required this.title,
    required this.available,
    this.original,
    this.released,
    this.rating,
    this.votes,
    this.description,
    this.developers = const [],
    this.artworkCount,
  });

  factory MetadataRecordDetails.fromJson(Json json) => MetadataRecordDetails(
    id: json.field('id'),
    title: json.field('title'),
    available: json['available'] != false,
    original: json['original']?.toString(),
    released: json['released']?.toString(),
    rating: json['rating']?.toString(),
    votes: json['votes']?.toString(),
    description: json['description']?.toString(),
    developers: json
        .rows('developers')
        .map((row) => row.field('name'))
        .where((name) => name.isNotEmpty)
        .toList(),
    artworkCount: json['artwork'] != null ? json.rows('artwork').length : null,
  );

  final String id;
  final String title;
  final bool available;
  final String? original;
  final String? released;
  final String? rating;
  final String? votes;
  final String? description;
  final List<String> developers;
  final int? artworkCount;
}
