sed -i 's/final String clientId;/static const String clientId = "248951238987-njechohn0vd3ddt240f3gp27ku483l8r.apps.googleusercontent.com";/' lib/services/google_oauth_service.dart
sed -i 's/GoogleOAuthService({required this.clientId});/GoogleOAuthService();/' lib/services/google_oauth_service.dart
