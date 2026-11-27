/// Model representing rich metadata extracted from a URL
class UrlMetadata {
  final String originalUrl;
  final String title;
  final String? description;
  final String? imageUrl;
  final String domain;
  final String? faviconUrl;
  final String? siteName;

  const UrlMetadata({
    required this.originalUrl,
    required this.title,
    this.description,
    this.imageUrl,
    required this.domain,
    this.faviconUrl,
    this.siteName,
  });

  /// Human-friendly display domain (e.g. "github.com" stripped of "www.")
  String get displayDomain {
    if (domain.toLowerCase().startsWith('www.')) {
      return domain.substring(4);
    }
    return domain;
  }

  /// Clean title or fallback to domain if empty
  String get displayTitle {
    final t = title.trim();
    return t.isNotEmpty ? t : displayDomain;
  }

  Map<String, dynamic> toJson() => {
        'original_url': originalUrl,
        'title': title,
        'description': description,
        'image_url': imageUrl,
        'domain': domain,
        'favicon_url': faviconUrl,
        'site_name': siteName,
      };

  factory UrlMetadata.fromJson(Map<String, dynamic> json) => UrlMetadata(
        originalUrl: json['original_url'] as String? ?? '',
        title: json['title'] as String? ?? '',
        description: json['description'] as String?,
        imageUrl: json['image_url'] as String?,
        domain: json['domain'] as String? ?? '',
        faviconUrl: json['favicon_url'] as String?,
        siteName: json['site_name'] as String?,
      );

  UrlMetadata copyWith({
    String? originalUrl,
    String? title,
    String? description,
    String? imageUrl,
    String? domain,
    String? faviconUrl,
    String? siteName,
  }) {
    return UrlMetadata(
      originalUrl: originalUrl ?? this.originalUrl,
      title: title ?? this.title,
      description: description ?? this.description,
      imageUrl: imageUrl ?? this.imageUrl,
      domain: domain ?? this.domain,
      faviconUrl: faviconUrl ?? this.faviconUrl,
      siteName: siteName ?? this.siteName,
    );
  }
}
