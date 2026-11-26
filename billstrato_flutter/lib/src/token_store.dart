import 'package:billstrato/billstrato.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers an anonymous customer between app starts.
class SharedPreferencesTokenStore implements TokenStore {
  @override
  Future<String?> read(String key) async => (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> write(String key, String value) async => (await SharedPreferences.getInstance()).setString(key, value);

  @override
  Future<void> delete(String key) async => (await SharedPreferences.getInstance()).remove(key);
}
