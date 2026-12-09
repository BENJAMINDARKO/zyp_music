import 'package:zyp_music/core/theme/app_theme.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:ota_update/ota_update.dart';
import 'package:permission_handler/permission_handler.dart';
import '../utils/app_logger.dart';

class UpdateService {
  static const String _repoUrl =
      'https://api.github.com/repos/BENJAMINDARKO/zyp_music/releases/latest';

  static Timer? _periodicTimer;

  /// Start a background timer that checks for updates every 8 hours.
  /// The context must remain valid (use the root navigator context).
  static void startPeriodicCheck(BuildContext context) {
    _periodicTimer?.cancel();
    _periodicTimer = Timer.periodic(
      const Duration(hours: 8),
      (_) {
        if (context.mounted) {
          checkForUpdates(context);
        }
      },
    );
    AppLogger.log('Periodic update check started (every 8 hours)', name: 'UpdateService');
  }

  static void stopPeriodicCheck() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
  }

  /// Check for updates and show dialog if a newer version is available.
  static Future<void> checkForUpdates(BuildContext context) async {
    try {
      final PackageInfo packageInfo = await PackageInfo.fromPlatform();
      final String currentVersion = packageInfo.version;

      AppLogger.log(
        'Checking for updates. Current version: $currentVersion',
        name: 'UpdateService',
      );

      final response = await http.get(
        Uri.parse(_repoUrl),
        headers: {'Accept': 'application/vnd.github.v3+json'},
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final Map<String, dynamic> data = json.decode(response.body);
        final String latestVersion = data['tag_name'] ?? '';
        final List<dynamic> assets = data['assets'] ?? [];
        final String? changelog = _sanitizeChangelog(data['body']);

        if (latestVersion.isEmpty) return;

        AppLogger.log(
          'Latest version on GitHub: $latestVersion',
          name: 'UpdateService',
        );

        if (_isNewerVersion(currentVersion, latestVersion)) {
          // Find the first APK asset
          String? apkUrl;
          for (final asset in assets) {
            final String name = asset['name'] ?? '';
            if (name.endsWith('.apk')) {
              apkUrl = asset['browser_download_url'];
              break;
            }
          }

          if (apkUrl != null && context.mounted) {
            _showUpdateDialog(context, latestVersion, apkUrl, changelog);
          } else {
            AppLogger.log(
              'New version found but no APK asset is attached to the release.',
              name: 'UpdateService',
            );
          }
        } else {
          AppLogger.log('App is up to date.', name: 'UpdateService');
        }
      } else {
        AppLogger.log(
          'GitHub API returned status code: ${response.statusCode}',
          name: 'UpdateService',
        );
      }
    } catch (e) {
      AppLogger.log('Update check failed: $e', name: 'UpdateService');
    }
  }

  /// Check for updates manually with user feedback (SnackBar / Dialogs).
  static Future<void> checkForUpdatesManual(BuildContext context) async {
    // Show a SnackBar to indicate we are checking
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            ),
            SizedBox(width: 16),
            Text('Checking for updates...'),
          ],
        ),
        duration: Duration(seconds: 2),
      ),
    );

    try {
      final PackageInfo packageInfo = await PackageInfo.fromPlatform();
      final String currentVersion = packageInfo.version;

      final response = await http.get(
        Uri.parse(_repoUrl),
        headers: {'Accept': 'application/vnd.github.v3+json'},
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final Map<String, dynamic> data = json.decode(response.body);
        final String latestVersion = data['tag_name'] ?? '';
        final List<dynamic> assets = data['assets'] ?? [];
        final String? changelog = _sanitizeChangelog(data['body']);

        if (latestVersion.isEmpty) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('No release version found on GitHub.')),
            );
          }
          return;
        }

        if (_isNewerVersion(currentVersion, latestVersion)) {
          String? apkUrl;
          for (final asset in assets) {
            final String name = asset['name'] ?? '';
            if (name.endsWith('.apk')) {
              apkUrl = asset['browser_download_url'];
              break;
            }
          }

          if (context.mounted) {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            if (apkUrl != null) {
              _showUpdateDialog(context, latestVersion, apkUrl, changelog);
            } else {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('New version found but no APK asset is attached.')),
              );
            }
          }
        } else {
          if (context.mounted) {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('ZYPMusic is up to date (v$currentVersion).')),
            );
          }
        }
      } else {
        if (context.mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to check for updates: Server returned ${response.statusCode}')),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Update check failed: $e')),
        );
      }
    }
  }

  /// Compare two version strings component-by-component.
  /// E.g., '1.2.8' vs '1.2.9' -> returns true.
  static bool _isNewerVersion(String currentStr, String latestStr) {
    try {
      final cleanCurrent = currentStr.replaceAll(RegExp(r'^[vV]'), '').split('+')[0].trim();
      final cleanLatest = latestStr.replaceAll(RegExp(r'^[vV]'), '').split('+')[0].trim();

      if (cleanCurrent == cleanLatest) {
        AppLogger.log(
          'Versions match exactly ($cleanCurrent). No update needed.',
          name: 'UpdateService',
        );
        return false;
      }

      final currentParts = cleanCurrent.split('.').map((e) => int.tryParse(e) ?? 0).toList();
      final latestParts = cleanLatest.split('.').map((e) => int.tryParse(e) ?? 0).toList();

      final length = max(currentParts.length, latestParts.length);
      for (var i = 0; i < length; i++) {
        final currentPart = i < currentParts.length ? currentParts[i] : 0;
        final latestPart = i < latestParts.length ? latestParts[i] : 0;
        if (latestPart > currentPart) return true;
        if (currentPart > latestPart) return false;
      }
    } catch (e) {
      AppLogger.log('Error parsing version strings: $e', name: 'UpdateService');
    }
    return false;
  }

  static String? _sanitizeChangelog(String? changelog) {
    if (changelog == null) return null;
    final lines = changelog.split('\n');
    final cleanLines = lines.where((line) {
      final l = line.trim().toLowerCase();
      if (l.contains('automated release for zyp music') ||
          l.contains('signed with the debug key') ||
          l.contains('compiled apk signed with')) {
        return false;
      }
      return true;
    }).toList();
    final result = cleanLines.join('\n').trim();
    return result.isEmpty ? null : result;
  }

  /// Prompt the user to update.
  static void _showUpdateDialog(
    BuildContext context,
    String latestVersion,
    String downloadUrl,
    String? changelog,
  ) {
    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withOpacity(0.5),
      builder: (BuildContext dialogContext) {
        return SizedBox(
 child: AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: Colors.white.withOpacity(0.08), width: 0.5),
            ),
            backgroundColor: ZypColors.panel,
            title: Text(
              'Update Available ($latestVersion)',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'A new version of ZYP Music is available. Would you like to download and install it now?',
                    style: TextStyle(fontSize: 14),
                  ),
                  if (changelog != null && changelog.trim().isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'What\'s New:',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.maxFinite,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.05),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Colors.white.withOpacity(0.08),
                          width: 0.5,
                        ),
                      ),
                      child: Text(
                        changelog,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withOpacity(0.85),
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text(
                  'Later',
                  style: TextStyle(color: Colors.white60),
                ),
              ),
              ElevatedButton(
                onPressed: () async {
                  Navigator.pop(dialogContext);
                  final status = await Permission.requestInstallPackages.status;
                  if (!status.isGranted) {
                    final reqStatus = await Permission.requestInstallPackages.request();
                    if (!reqStatus.isGranted) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Please enable "Install unknown apps" permission for ZYP Music in system settings to perform the update.',
                            ),
                            duration: Duration(seconds: 5),
                          ),
                        );
                      }
                      return;
                    }
                  }
                  if (context.mounted) {
                    _showDownloadProgressDialog(context, downloadUrl);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text('Update Now'),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Show progress dialog while downloading.
  static void _showDownloadProgressDialog(BuildContext context, String downloadUrl) {
    final ValueNotifier<double> progressNotifier = ValueNotifier<double>(0.0);
    final ValueNotifier<String> statusNotifier = ValueNotifier<String>('Initializing...');
    final navigator = Navigator.of(context, rootNavigator: true);

    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withOpacity(0.5),
      builder: (BuildContext progressContext) {
        return SizedBox(
 child: PopScope(
            canPop: false,
            child: AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: Colors.white.withOpacity(0.08), width: 0.5),
              ),
              backgroundColor: ZypColors.panel,
              title: const Text(
                'Downloading Update',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              content: ValueListenableBuilder2<double, String>(
                first: progressNotifier,
                second: statusNotifier,
                builder: (context, progress, status, _) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(status),
                      const SizedBox(height: 16),
                      LinearProgressIndicator(
                        value: progress >= 0 ? progress / 100.0 : null,
                        backgroundColor: Colors.white10,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (progress >= 0)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            '${progress.toStringAsFixed(0)}%',
                            style: const TextStyle(fontSize: 12, color: Colors.white54),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );

    // Start download process using ota_update
    try {
      OtaUpdate()
          .execute(
        downloadUrl,
        destinationFilename: 'zyp_music_update.apk',
        androidProviderAuthority: 'com.zyx.music.ota_update_provider',
      )
          .listen(
        (OtaEvent event) {
          switch (event.status) {
            case OtaStatus.DOWNLOADING:
              final double value = double.tryParse(event.value ?? '') ?? 0.0;
              progressNotifier.value = value;
              statusNotifier.value = 'Downloading files...';
              break;
            case OtaStatus.INSTALLING:
              statusNotifier.value = 'Launching package installer...';
              progressNotifier.value = -1.0; // Indeterminate
              // Close progress dialog since OS installer takes over the screen
              Future.delayed(const Duration(seconds: 1), () {
                try {
                  navigator.pop();
                } catch (e) {
                  AppLogger.log('Ignored error at update_service:436: $e', name: 'Ignored');
                }
              });
              break;
            case OtaStatus.INSTALLATION_DONE:
              statusNotifier.value = 'Installation complete.';
              _closeProgressWithDelay(navigator);
              break;
            case OtaStatus.INSTALLATION_ERROR:
              statusNotifier.value = 'Installation failed.';
              _closeProgressWithDelay(navigator);
              break;
            case OtaStatus.CANCELED:
              statusNotifier.value = 'Update canceled.';
              _closeProgressWithDelay(navigator);
              break;
            case OtaStatus.ALREADY_RUNNING_ERROR:
              statusNotifier.value = 'An update is already running.';
              _closeProgressWithDelay(navigator);
              break;
            case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
              statusNotifier.value = 'Permission to install packages not granted.';
              _closeProgressWithDelay(navigator);
              break;
            case OtaStatus.INTERNAL_ERROR:
            case OtaStatus.DOWNLOAD_ERROR:
            case OtaStatus.CHECKSUM_ERROR:
              statusNotifier.value = 'Error downloading update: ${event.status.name}';
              _closeProgressWithDelay(navigator);
              break;
          }
        },
        onError: (error) {
          statusNotifier.value = 'Download error: $error';
          _closeProgressWithDelay(navigator);
        },
      );
    } catch (e) {
      statusNotifier.value = 'Failed to execute update: $e';
      _closeProgressWithDelay(navigator);
    }
  }

  static void _closeProgressWithDelay(NavigatorState navigator) {
    Future.delayed(const Duration(seconds: 3), () {
      try {
        navigator.pop();
      } catch (e) {
        AppLogger.log('Ignored error at update_service:482: $e', name: 'Ignored');
      }
    });
  }
}

/// Helper class to combine two ValueListenables
class ValueListenableBuilder2<A, B> extends StatelessWidget {
  final ValueNotifier<A> first;
  final ValueNotifier<B> second;
  final Widget Function(BuildContext context, A a, B b, Widget? child) builder;
  final Widget? child;

  const ValueListenableBuilder2({
    super.key,
    required this.first,
    required this.second,
    required this.builder,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<A>(
      valueListenable: first,
      builder: (context, a, _) {
        return ValueListenableBuilder<B>(
          valueListenable: second,
          builder: (context, b, _) {
            return builder(context, a, b, child);
          },
        );
      },
    );
  }
}
