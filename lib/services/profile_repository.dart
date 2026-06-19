import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../logic/user_profile.dart';

/// [UserProfile] 영속성 — shared_preferences 에 JSON 으로 저장/복원.
class ProfileRepository {
  static const String _key = 'user_profile_v1';

  /// 저장된 프로필 JSON 을 읽는다. 없거나 깨졌으면 null.
  Future<Map<String, dynamic>?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// 프로필을 저장한다.
  Future<void> save(UserProfile profile) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(profile.toJson()));
  }
}
