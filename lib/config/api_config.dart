/// 런타임 주입 API 설정.
///
/// 키는 절대 소스에 하드코딩하지 않는다.
/// 실행: `flutter run --dart-define=YT_API_KEY=<YOUR_KEY>`
class ApiConfig {
  ApiConfig._();

  /// `--dart-define=YT_API_KEY=...` 로 주입되는 YouTube Data API v3 키.
  /// 주입되지 않으면 빈 문자열.
  static const String youtubeApiKey =
      String.fromEnvironment('YT_API_KEY', defaultValue: '');

  /// 키가 주입되었는지 여부.
  static bool get hasApiKey => youtubeApiKey.isNotEmpty;

  /// YouTube Data API v3 베이스 URL.
  static const String youtubeApiBaseUrl =
      'https://www.googleapis.com/youtube/v3';
}
