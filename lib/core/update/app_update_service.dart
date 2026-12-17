import 'dart:io';

import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:url_launcher/url_launcher.dart';

const _packageName = 'com.quranmicexmpale.daily';

Future<bool> showUpdatePromptIfAvailable(BuildContext context) async {
  if (!Platform.isAndroid) return false;

  try {
    final info = await InAppUpdate.checkForUpdate();
    if ((info.updateAvailability != UpdateAvailability.updateAvailable &&
            info.updateAvailability !=
                UpdateAvailability.developerTriggeredUpdateInProgress) ||
        !context.mounted) {
      return false;
    }

    final updateNow = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.system_update_rounded, size: 42),
        title: const Text('Update available'),
        content: const Text(
          'A new version is available on Google Play. Update now for the latest improvements.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Update now'),
          ),
        ],
      ),
    );

    if (updateNow == true) {
      if (info.immediateUpdateAllowed) {
        await InAppUpdate.performImmediateUpdate();
      } else if (info.flexibleUpdateAllowed) {
        await InAppUpdate.startFlexibleUpdate();
        await InAppUpdate.completeFlexibleUpdate();
      } else {
        final opened = await launchUrl(
          Uri.parse('market://details?id=$_packageName'),
          mode: LaunchMode.externalApplication,
        );
        if (!opened) {
          await launchUrl(
            Uri.parse(
              'https://play.google.com/store/apps/details?id=$_packageName',
            ),
            mode: LaunchMode.externalApplication,
          );
        }
      }
    }
    return true;
  } catch (_) {
    return false;
  }
}
