import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/listing_picture_service.dart';
import 'price_history_provider.dart';

final listingPictureServiceProvider = Provider<ListingPictureService>(
  (ref) => ListingPictureService(market: ref.watch(steamMarketProvider)),
);
