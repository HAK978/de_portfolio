/// Where the app can look up what the user bought.
enum PurchaseSource {
  csfloat('CSFloat'),
  steam('Steam');

  const PurchaseSource(this.label);
  final String label;
}

/// Something the user bought on a market.
class Purchase {
  const Purchase({
    required this.id,
    required this.source,
    required this.name,
    required this.price,
    required this.at,
    this.quantity = 1,
    this.float,
  });

  /// The market's own number for it, so the same one isn't counted twice.
  final String id;
  final PurchaseSource source;

  /// The item's market hash name.
  final String name;

  /// What one copy cost in USD, with any fees and tax on top.
  final double price;
  final DateTime at;
  final int quantity;

  /// The float of the copy, which tells it apart from others. Null if the item
  /// has none or the market doesn't say.
  final double? float;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'price': price,
    'at': at.millisecondsSinceEpoch,
    if (quantity != 1) 'quantity': quantity,
    if (float != null) 'float': float,
  };

  factory Purchase.fromJson(PurchaseSource source, Map<String, dynamic> json) => Purchase(
    id: json['id'] as String,
    source: source,
    name: json['name'] as String,
    price: (json['price'] as num).toDouble(),
    at: DateTime.fromMillisecondsSinceEpoch(json['at'] as int),
    quantity: json['quantity'] as int? ?? 1,
    float: (json['float'] as num?)?.toDouble(),
  );
}
