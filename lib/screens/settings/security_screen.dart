import 'package:flutter/material.dart';

import 'privacy_screen.dart';

/// Compatibility alias: Security settings are now unified inside the
/// Telegram-style Privacy & Security hub ([PrivacyScreen]).
class SecurityScreen extends StatelessWidget {
  const SecurityScreen({super.key});

  @override
  Widget build(BuildContext context) => const PrivacyScreen();
}
