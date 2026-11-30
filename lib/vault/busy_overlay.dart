import 'package:flutter/material.dart';

import 'widgets.dart';

/// Blocking scrim with a spinner / progress bar and a label while the vault runs a short operation. Use as a Stack child.
class BusyOverlay extends StatelessWidget {
  const BusyOverlay({super.key});

  @override
  Widget build(BuildContext context) => const BusyScrim();
}
