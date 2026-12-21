sed -i 's/clientId: _clientIdController.text.trim()//g' lib/screens/oauth_poc_screen.dart
sed -i 's/clientId: clean//g' lib/screens/oauth_poc_screen.dart
sed -i 's/clientId: currentId//g' lib/screens/oauth_poc_screen.dart
sed -i 's/account.displayName/account.name/g' lib/services/google_drive_service.dart
