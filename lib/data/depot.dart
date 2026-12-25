/// The one door to the data. The demo and Supabase stand behind it, and no
/// screen knows which one it is talking to.
abstract interface class Depot {
  Future<String> shopName();
}
