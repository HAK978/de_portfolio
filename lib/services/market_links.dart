/// The websites an item can be opened on.
enum MarketSite {
  steam('Steam'),
  csfloat('CSFloat'),
  buff('Buff163');

  const MarketSite(this.label);
  final String label;

  /// The page that sells [marketHashName] there.
  Uri urlFor(String marketHashName) {
    final name = Uri.encodeComponent(marketHashName);
    return Uri.parse(switch (this) {
      // Steam writes "(Holo/Foil)" as "(Holo-Foil)" in its links.
      steam => 'https://steamcommunity.com/market/listings/730/'
          '${Uri.encodeComponent(marketHashName.replaceAll('/', '-'))}',
      csfloat => 'https://csfloat.com/search?sort_by=lowest_price&type=buy_now'
          '&market_hash_name=$name',
      buff => 'https://buff.163.com/market/csgo#tab=selling&page_num=1&search=$name',
    });
  }
}
