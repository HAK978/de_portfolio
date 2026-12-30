/// How far back a price change looks. The server tracks all three.
enum PricePeriod {
  day('24h'),
  week('7d'),
  month('30d');

  const PricePeriod(this.label);
  final String label;
}

/// One copy of a skin. Copies of the same item differ in these two.
class ItemCopy {
  const ItemCopy(this.float, {this.pattern});

  /// How worn it is, from 0 to 1.
  final double float;

  /// The pattern number (0 to 1000), also called paint seed. Null if saved
  /// before 1.6.0.
  final int? pattern;

  Map<String, dynamic> toJson() => {'float': float, if (pattern != null) 'pattern': pattern};

  factory ItemCopy.fromJson(Map<String, dynamic> json) =>
      ItemCopy((json['float'] as num).toDouble(), pattern: (json['pattern'] as num?)?.toInt());
}

/// Represents a CS2 inventory item.
///
/// In Phase 1 we use mock data; later phases will populate this
/// from Steam API responses and Firestore documents.
class CS2Item {
  static const _unchanged = Object();
  final String id;
  final String name;
  final String weaponType; // "Rifle", "Pistol", "Knife", "Gloves", etc.
  final String skinName; // "Redline", "Asiimov", etc.
  final String? wear; // "Factory New", "Minimal Wear", etc. (null for non-skin items)
  final String rarity;
  final String rarityColor; // hex color string
  final bool isStatTrak;
  final bool isSouvenir;
  final double currentPrice; // Steam Community Market price
  final double? csfloatPrice; // CSFloat lowest listing price
  final double? buffPrice; // Buff163 lowest listing price, from the server only
  final double? priceChange24h; // percentage
  final double? priceChange7d; // null until 7 days of history are available
  final double? priceChange30d; // null until 30 days of history are available
  final DateTime? pricedAt; // when the prices are from (null if saved before 1.3.2)
  final int quantity;
  final String location; // "inventory", "Storage Unit 1", etc.
  final String imageUrl;
  final String marketHashName; // Steam market identifier
  final String? collection; // e.g. "The Bravo Collection" (from Steam tag "ItemSet")
  final List<ItemCopy> copies; // each copy of a skin, lowest float first (empty for other items)
  final bool? marketable; // what Steam says (null for storage items, and if saved before 1.4.0)

  const CS2Item({
    required this.id,
    required this.name,
    required this.weaponType,
    required this.skinName,
    required this.wear,
    required this.rarity,
    required this.rarityColor,
    this.isStatTrak = false,
    this.isSouvenir = false,
    required this.currentPrice,
    this.csfloatPrice,
    this.buffPrice,
    this.priceChange24h,
    this.priceChange7d,
    this.priceChange30d,
    this.pricedAt,
    this.quantity = 1,
    this.location = 'inventory',
    required this.imageUrl,
    required this.marketHashName,
    this.collection,
    this.copies = const [],
    this.marketable,
  });

  /// Creates a copy of this item with the given fields replaced.
  ///
  /// This is the standard Dart pattern for updating immutable objects.
  /// Since all fields are `final`, we can't modify them — instead we
  /// create a new CS2Item with the changed values and keep the rest.
  CS2Item copyWith({
    String? id,
    String? name,
    String? weaponType,
    String? skinName,
    String? wear,
    String? rarity,
    String? rarityColor,
    bool? isStatTrak,
    bool? isSouvenir,
    double? currentPrice,
    double? csfloatPrice,
    Object? buffPrice = _unchanged,
    Object? priceChange24h = _unchanged,
    Object? priceChange7d = _unchanged,
    Object? priceChange30d = _unchanged,
    DateTime? pricedAt,
    int? quantity,
    String? location,
    String? imageUrl,
    String? marketHashName,
    String? collection,
    List<ItemCopy>? copies,
    bool? marketable,
  }) {
    return CS2Item(
      id: id ?? this.id,
      name: name ?? this.name,
      weaponType: weaponType ?? this.weaponType,
      skinName: skinName ?? this.skinName,
      wear: wear ?? this.wear,
      rarity: rarity ?? this.rarity,
      rarityColor: rarityColor ?? this.rarityColor,
      isStatTrak: isStatTrak ?? this.isStatTrak,
      isSouvenir: isSouvenir ?? this.isSouvenir,
      currentPrice: currentPrice ?? this.currentPrice,
      csfloatPrice: csfloatPrice ?? this.csfloatPrice,
      buffPrice: identical(buffPrice, _unchanged) ? this.buffPrice : (buffPrice as num?)?.toDouble(),
      priceChange24h: identical(priceChange24h, _unchanged) ? this.priceChange24h : (priceChange24h as num?)?.toDouble(),
      priceChange7d: identical(priceChange7d, _unchanged) ? this.priceChange7d : (priceChange7d as num?)?.toDouble(),
      priceChange30d: identical(priceChange30d, _unchanged) ? this.priceChange30d : (priceChange30d as num?)?.toDouble(),
      pricedAt: pricedAt ?? this.pricedAt,
      quantity: quantity ?? this.quantity,
      location: location ?? this.location,
      imageUrl: imageUrl ?? this.imageUrl,
      marketHashName: marketHashName ?? this.marketHashName,
      collection: collection ?? this.collection,
      copies: copies ?? this.copies,
      marketable: marketable ?? this.marketable,
    );
  }

  /// This item with [other]'s prices. For freshly fetched items, which come
  /// without any.
  CS2Item withPricesOf(CS2Item other) => copyWith(
    currentPrice: other.currentPrice,
    csfloatPrice: other.csfloatPrice,
    buffPrice: other.buffPrice,
    priceChange24h: other.priceChange24h,
    priceChange7d: other.priceChange7d,
    priceChange30d: other.priceChange30d,
    pricedAt: other.pricedAt,
  );

  bool hasSamePricesAs(CS2Item other) =>
      currentPrice == other.currentPrice &&
      csfloatPrice == other.csfloatPrice &&
      buffPrice == other.buffPrice &&
      priceChange24h == other.priceChange24h &&
      priceChange7d == other.priceChange7d &&
      priceChange30d == other.priceChange30d &&
      pricedAt == other.pricedAt;

  /// Coins, medals, opened graffiti and the like, which have no market.
  ///
  /// Items on a trade hold also say they aren't marketable, but those have a
  /// price, or at least a wear if they're too new to have one yet.
  bool get isUnsellable {
    if (currentPrice > 0 || csfloatPrice != null || buffPrice != null || wear != null) return false;
    return !(marketable ?? !_looksUnsellable);
  }

  // For inventories saved before 1.4.0, until the next refresh from Steam.
  bool get _looksUnsellable =>
      location == 'inventory' &&
      (weaponType == 'Collectible' ||
          marketHashName.startsWith('Graffiti | ') || // "Sealed Graffiti | " is sold
          marketHashName == 'Music Kit | Valve, CS:GO' ||
          marketHashName == 'Charm Detachment Pack');

  /// Percent change over [period], or null if the server has no price from
  /// that long ago.
  double? changeOver(PricePeriod period) => switch (period) {
    PricePeriod.day => priceChange24h,
    PricePeriod.week => priceChange7d,
    PricePeriod.month => priceChange30d,
  };

  /// What one copy gained or lost over [period] in dollars, worked back from
  /// the percentage. 0 if that's unknown.
  double dollarChangeOver(PricePeriod period) {
    final percent = changeOver(period);
    if (percent == null || !percent.isFinite || percent <= -100) return 0;
    return currentPrice - currentPrice / (1 + percent / 100);
  }

  /// Converts this item to a JSON-compatible map for disk caching.
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'weaponType': weaponType,
    'skinName': skinName,
    'wear': wear,
    'rarity': rarity,
    'rarityColor': rarityColor,
    'isStatTrak': isStatTrak,
    'isSouvenir': isSouvenir,
    'currentPrice': currentPrice,
    'csfloatPrice': csfloatPrice,
    'priceChange24h': priceChange24h,
    'priceChange7d': priceChange7d,
    'priceChange30d': priceChange30d,
    'pricedAt': pricedAt?.millisecondsSinceEpoch,
    'quantity': quantity,
    'location': location,
    'imageUrl': imageUrl,
    'marketHashName': marketHashName,
    'collection': collection,
    if (copies.isNotEmpty) 'copies': [for (final copy in copies) copy.toJson()],
    if (buffPrice != null) 'buffPrice': buffPrice,
    if (marketable != null) 'marketable': marketable,
  };

  /// Creates a CS2Item from a JSON map (loaded from cache).
  factory CS2Item.fromJson(Map<String, dynamic> json) => CS2Item(
    id: json['id'] as String,
    name: json['name'] as String,
    weaponType: json['weaponType'] as String,
    skinName: json['skinName'] as String,
    wear: json['wear'] as String?,
    rarity: json['rarity'] as String,
    rarityColor: json['rarityColor'] as String,
    isStatTrak: json['isStatTrak'] as bool? ?? false,
    isSouvenir: json['isSouvenir'] as bool? ?? false,
    currentPrice: (json['currentPrice'] as num).toDouble(),
    csfloatPrice: (json['csfloatPrice'] as num?)?.toDouble(),
    buffPrice: (json['buffPrice'] as num?)?.toDouble(),
    priceChange24h: (json['priceChange24h'] as num?)?.toDouble(),
    priceChange7d: (json['priceChange7d'] as num?)?.toDouble(),
    priceChange30d: (json['priceChange30d'] as num?)?.toDouble(),
    pricedAt: json['pricedAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(json['pricedAt'] as int),
    quantity: json['quantity'] as int? ?? 1,
    location: json['location'] as String? ?? 'inventory',
    imageUrl: json['imageUrl'] as String,
    marketHashName: json['marketHashName'] as String,
    collection: json['collection'] as String?,
    copies: _copiesFromJson(json),
    marketable: json['marketable'] as bool?,
  );

  static List<ItemCopy> _copiesFromJson(Map<String, dynamic> json) {
    if (json['copies'] case final List<dynamic> copies) {
      return [for (final copy in copies) ItemCopy.fromJson(copy as Map<String, dynamic>)];
    }
    // Saved before 1.6.0: only floats.
    final floats = json['individualFloats'] as List<dynamic>? ?? [?json['floatValue']];
    return [for (final float in floats) ItemCopy((float as num).toDouble())];
  }

  /// The float of the best copy, or null for items without one.
  double? get floatValue => copies.firstOrNull?.float;

  /// Full display name including StatTrak/Souvenir prefix and wear.
  ///
  /// Names from Steam and the storage VM already carry the prefix
  /// ("StatTrak\u2122 AUG | Chameleon"), so it's only added when missing.
  /// Knives keep the star first, as on the market: "\u2605 StatTrak\u2122 Karambit".
  String get displayName {
    var base = name;
    if (isStatTrak && !base.contains('StatTrak\u2122')) {
      base = base.startsWith('\u2605 ')
          ? '\u2605 StatTrak\u2122 ${base.substring(2)}'
          : 'StatTrak\u2122 $base';
    } else if (isSouvenir && !base.startsWith('Souvenir ')) {
      base = 'Souvenir $base';
    }
    return wear != null ? '$base ($wear)' : base;
  }
}

/// [copies] with the lowest float first.
List<ItemCopy> sortCopies(Iterable<ItemCopy> copies) =>
    copies.toList()..sort((a, b) => a.float.compareTo(b.float));
