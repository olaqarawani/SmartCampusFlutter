class AppConstants {
  AppConstants._();

  // Global UI layout tokens. Keep screen spacing consistent from one place.
  static const double screenPadding = 16;
  static const double sectionGap = 16;
  static const double itemGap = 8;
  static const double cardRadius = 20;
  static const double fieldRadius = 22;

  static const String baseUrl = 'http://192.168.1.9:8000';
  // University
  static const String universityName = 'Birzeit University';
  static const String buildingName = 'IT Building';

  // Floors
  static const int totalFloors = 5;

  // Network timeouts
  static const int connectTimeout = 10;
  static const int receiveTimeout = 15;

  // Storage keys (for SharedPreferences)
  static const String tokenKey = 'auth_token';
  static const String userKey = 'auth_user';
  static const String googleWebClientId =
      '744973934182-2qfptgei76dr16krec5vv9pmvm4mlgt3.apps.googleusercontent.com';
}
