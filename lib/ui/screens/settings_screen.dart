import 'package:flutter_svg/flutter_svg.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../presentation/providers/miniplayer_visibility_provider.dart';
import '../../core/utils/app_logger.dart';
import 'package:file_picker/file_picker.dart';
import 'package:filesystem_picker/filesystem_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../presentation/providers/settings_provider.dart';
import '../../presentation/providers/equalizer_provider.dart';
import '../../service/auth_service.dart';
import '../../service/oauth_service.dart';
import '../../service/listenbrainz_service.dart';
import '../../data/datasources/remote/youtube_remote_datasource.dart';
import 'youtube_login_webview.dart';
import '../../core/services/artist_learner.dart';
import '../../core/services/audio_cache_service.dart';
import '../../core/services/update_service.dart';
import 'equalizer_screen.dart';
import 'search_screen.dart';
import '../widgets/aurora_glass.dart';
import '../../core/theme/app_theme.dart';

enum SettingsCategory {
  look,
  homeUi,
  audio,
  downloads,
  connections,
  system,
  about,
}

extension SettingsCategoryLabel on SettingsCategory {
  String get label {
    switch (this) {
      case SettingsCategory.look:
        return 'Look';
      case SettingsCategory.homeUi:
        return 'Home & UI';
      case SettingsCategory.audio:
        return 'Audio';
      case SettingsCategory.downloads:
        return 'Downloads';
      case SettingsCategory.connections:
        return 'Connections';
      case SettingsCategory.system:
        return 'System';
      case SettingsCategory.about:
        return 'About';
    }
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  MiniplayerVisibilityProvider? _visibilityProvider;
  SettingsCategory _selectedCategory = SettingsCategory.look;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityProvider?.hide();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visibilityProvider ??= context.read<MiniplayerVisibilityProvider>();
  }

  @override
  void dispose() {
    _visibilityProvider?.show();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<SettingsProvider>(
      builder: (context, provider, child) {
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: Stack(
            children: [
              SafeArea(
                child: Column(
                  children: [
                    // Custom Header Top Bar
                    _buildTopBar(),
                    
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        children: [
                          // Horizontal scrollable Category Tabs (sticky-like, placed at start of content list)
                          _buildCategoryTabs(),
                          const SizedBox(height: 10),

                          // Current category content
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 220),
                            transitionBuilder: (child, animation) {
                              return FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, 0.05),
                                    end: Offset.zero,
                                  ).animate(animation),
                                  child: child,
                                ),
                              );
                            },
                            child: KeyedSubtree(
                              key: ValueKey(_selectedCategory),
                              child: _buildCategoryContent(provider),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTopBar() {
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          const SizedBox(width: 4),
          SettingIconButton(
            icon: PhosphorIconsRegular.caretLeft,
            tooltip: 'Back',
            onTap: () => Navigator.of(context).pop(),
          ),
          const Expanded(
            child: Text(
              'Settings',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: ZypColors.text,
              ),
            ),
          ),
          SettingIconButton(
            icon: PhosphorIconsRegular.magnifyingGlass,
            tooltip: 'Search music',
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SearchScreen()),
              );
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  Widget _buildCategoryTabs() {
    return SizedBox(
      height: 44,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: SettingsCategory.values.length,
        itemBuilder: (context, index) {
          final category = SettingsCategory.values[index];
          final isActive = _selectedCategory == category;
          return Padding(
            padding: const EdgeInsets.only(right: 8.0),
            child: Semantics(
              button: true,
              selected: isActive,
              label: category.label,
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _selectedCategory = category),
                child: Center(
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(ZypRadius.control),
                      border: Border.all(
                        color: isActive ? ZypColors.accent : ZypColors.line,
                      ),
                      color: isActive ? ZypColors.accent : ZypColors.raised,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      category.label,
                      style: TextStyle(
                        color: isActive ? ZypColors.onAccent : ZypColors.text2,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildCategoryContent(SettingsProvider provider) {
    switch (_selectedCategory) {
      case SettingsCategory.look:
        return _buildLookContent(provider);
      case SettingsCategory.homeUi:
        return _buildHomeUiContent(provider);
      case SettingsCategory.audio:
        return _buildAudioContent(provider);
      case SettingsCategory.downloads:
        return _buildDownloadsContent(provider);
      case SettingsCategory.connections:
        return _buildConnectionsContent(provider);
      case SettingsCategory.system:
        return _buildSystemContent(provider);
      case SettingsCategory.about:
        return _buildAboutContent();
    }
  }

  // ---------------------------------------------------------------------------
  // Categories Page Builders
  // ---------------------------------------------------------------------------

  Widget _buildLookContent(SettingsProvider provider) {
    return Column(
      key: const ValueKey('look_content'),
      children: [
        SettingGroup(
          title: 'Colour and motion',
          child: Column(
            children: [
              SettingRow(
                title: 'Colour from artwork',
                subtitle: 'Tint the mini player and sleep timer with the colour of the song\'s artwork.',
                glowColor: ZypColors.accent,
                right: SettingSwitch(
                  value: provider.dynamicAccentColor,
                  onChanged: (v) => provider.setBoolSetting('dynamicAccentColor', v),
                ),
              ),
              SettingRow(
                title: 'Light progress bar',
                subtitle: 'Use a light progress bar instead of the accent colour.',
                glowColor: ZypColors.accent,
                right: SettingSwitch(
                  value: provider.invertSeekbarColor,
                  onChanged: (v) => provider.setInvertSeekbarColor(v),
                ),
              ),
              SettingRow(
                title: 'Progress bar style',
                subtitle: 'How the progress bar in the player looks.',
                glowColor: ZypColors.accent,
                right: SettingSelectPill(
                  value: provider.seekbarStyle,
                  onTap: () => _showSeekbarStylePicker(provider),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHomeUiContent(SettingsProvider provider) {
    return Column(
      key: const ValueKey('home_ui_content'),
      children: [
        SettingGroup(
          title: 'Home',
          child: Column(
            children: [
              SettingRow(
                title: 'Suggested songs',
                subtitle: 'Show on Home.',
                right: SettingSwitch(
                  value: provider.showRecommendedSongs,
                  onChanged: (v) => provider.setBoolSetting('showRecommendedSongs', v),
                ),
              ),
              SettingRow(
                title: 'Albums from artists you play',
                subtitle: 'Show on Home.',
                right: SettingSwitch(
                  value: provider.showRecommendedAlbums,
                  onChanged: (v) => provider.setBoolSetting('showRecommendedAlbums', v),
                ),
              ),
              SettingRow(
                title: 'Artists you like',
                subtitle: 'Show on Home.',
                right: SettingSwitch(
                  value: provider.showRecommendedArtists,
                  onChanged: (v) => provider.setBoolSetting('showRecommendedArtists', v),
                ),
              ),
              SettingRow(
                title: 'Songs you like',
                subtitle: 'Show on Home.',
                right: SettingSwitch(
                  value: provider.showJumpBackIn,
                  onChanged: (v) => provider.setBoolSetting('showJumpBackIn', v),
                ),
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Music tab',
          child: Column(
            children: [
              SettingRow(
                title: 'Trending now',
                subtitle: 'Show on the Music tab.',
                right: SettingSwitch(
                  value: provider.showTrendingNow,
                  onChanged: (v) => provider.setBoolSetting('showTrendingNow', v),
                ),
              ),
              SettingRow(
                title: 'Suggested artists',
                subtitle: 'Show on the Music tab.',
                right: SettingSwitch(
                  value: provider.showSuggestedArtists,
                  onChanged: (v) => provider.setBoolSetting('showSuggestedArtists', v),
                ),
              ),
              SettingRow(
                title: 'Start listening',
                subtitle: 'Show on the Music tab.',
                right: SettingSwitch(
                  value: provider.showStartListening,
                  onChanged: (v) => provider.setBoolSetting('showStartListening', v),
                ),
              ),
              SettingRow(
                title: 'Top artists',
                subtitle: 'Show on the Music tab.',
                right: SettingSwitch(
                  value: provider.showTopArtists,
                  onChanged: (v) => provider.setBoolSetting('showTopArtists', v),
                ),
              ),
              SettingRow(
                title: 'Popular albums and singles',
                subtitle: 'Show on the Music tab.',
                right: SettingSwitch(
                  value: provider.showPopularAlbums,
                  onChanged: (v) => provider.setBoolSetting('showPopularAlbums', v),
                ),
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Search sources',
          child: Column(
            children: [
              SettingRow(
                title: 'YouTube',
                subtitle: 'Include YouTube results.',
                right: SettingSwitch(
                  value: provider.searchSourceYoutube,
                  onChanged: (v) => provider.setBoolSetting('searchSourceYoutube', v),
                ),
              ),
              SettingRow(
                title: 'YouTube Music',
                subtitle: 'Include YouTube Music results.',
                right: SettingSwitch(
                  value: provider.searchSourceYTMusic,
                  onChanged: (v) => provider.setBoolSetting('searchSourceYTMusic', v),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAudioContent(SettingsProvider provider) {
    return Column(
      key: const ValueKey('audio_content'),
      children: [
        SettingGroup(
          title: 'Sound',
          child: Column(
            children: [
              const InlineEqualizerSettingCard(),
            ],
          ),
        ),
        SettingGroup(
          title: 'Streaming',
          child: Column(
            children: [
              SettingRow(
                title: 'Streaming quality',
                subtitle: 'Higher quality uses more data.',
                right: SettingSelectPill(
                  value: provider.youtubeMusicQuality == 'adaptive' ? 'Adaptive' : provider.youtubeMusicQuality.replaceAll('yt', '') + ' kbps',
                  onTap: () => _showBitratePicker(provider),
                ),
              ),
              SettingRow(
                title: 'Streaming format',
                subtitle: 'Preferred audio file format.',
                right: SettingSelectPill(
                  value: provider.youtubeMusicFormat == 'Any' ? 'Any' : provider.youtubeMusicFormat.toUpperCase(),
                  onTap: () => _showAudioFormatPicker(provider),
                ),
              ),
              SettingRow(
                title: 'Explicit songs',
                subtitle: 'Choose which versions of songs to play.',
                right: SettingSelectPill(
                  value: provider.explicitFilter == 'both' ? 'Both' : provider.explicitFilter == 'clean' ? 'Clean' : 'Explicit',
                  onTap: () => _showExplicitPicker(provider),
                ),
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Caching',
          child: SettingSlider(
            title: 'Songs to load ahead',
            subtitle: 'How many upcoming songs to download in advance (1 to 5).',
            value: provider.prebufferCountClamped.toDouble(),
            min: 1,
            max: 5,
            divisions: 4,
            label: provider.prebufferCountClamped.toString(),
            onChanged: (val) {
              provider.setPrebufferCount(val.toInt());
            },
          ),
        ),
      ],
    );
  }

  Widget _buildDownloadsContent(SettingsProvider provider) {
    return Column(
      key: const ValueKey('downloads_content'),
      children: [
        SettingGroup(
          title: 'Download settings',
          child: Column(
            children: [
              SettingRow(
                title: 'Download quality',
                subtitle: 'Quality of downloaded songs.',
                right: SettingSelectPill(
                  value: provider.downloadQuality,
                  onTap: () => _showDownloadQualityPicker(provider),
                ),
              ),
              SettingRow(
                title: 'Download folder',
                subtitle: provider.androidDownloadFolder.isEmpty
                    ? 'Default download path'
                    : provider.androidDownloadFolder,
                right: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (provider.androidDownloadFolder.isNotEmpty) ...[
                      SettingIconButton(
                        icon: PhosphorIconsRegular.x,
                        onTap: () {
                          provider.setStringSetting('androidDownloadFolder', '');
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    SettingIconButton(
                      icon: PhosphorIconsRegular.folderSimple,
                      onTap: () async {
                        if (await Permission.manageExternalStorage.isDenied) {
                          await Permission.manageExternalStorage.request();
                        }
                        if (await Permission.storage.isDenied) {
                          await Permission.storage.request();
                        }
                        
                        final Directory rootDir = Platform.isAndroid 
                            ? Directory('/storage/emulated/0') 
                            : await getApplicationDocumentsDirectory();

                        String? selectedDirectory = await FilesystemPicker.open(
                          title: 'Save to folder',
                          context: context,
                          rootDirectory: rootDir,
                          fsType: FilesystemType.folder,
                          pickText: 'Save here',
                          folderIconColor: Theme.of(context).colorScheme.primary,
                        );

                        if (selectedDirectory != null) {
                          provider.setStringSetting('androidDownloadFolder', selectedDirectory);
                        }
                      },
                    ),
                  ],
                ),
              ),
              SettingRow(
                title: 'Downloading several songs',
                subtitle: 'How to save several songs at once.',
                right: SettingSelectPill(
                  value: provider.bulkDownloadMethod,
                  onTap: () => _showBulkDownloadPicker(provider),
                ),
              ),
              SettingRow(
                title: 'Save as a single ZIP file',
                subtitle: 'Use this if saving to a folder fails.',
                right: SettingSwitch(
                  value: provider.forceZipAsBlob,
                  onChanged: (v) => provider.setBoolSetting('forceZipAsBlob', v),
                ),
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Smart cache',
          child: Column(
            children: [
              SettingRow(
                title: 'Clear temporary files',
                subtitle: 'Removes partly downloaded songs.',
                right: SettingIconButton(
                  icon: PhosphorIconsRegular.trash,
                  onTap: () async {
                    await AudioCacheService().clearCache();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Temporary files cleared')),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildConnectionsContent(SettingsProvider provider) {
    return Column(
      key: const ValueKey('connections_content'),
      children: [
        SettingGroup(
          title: 'Scrobbling',
          child: Column(
            children: [
              SettingSlider(
                title: 'Scrobble after',
                subtitle: 'How much of a song plays before it is scrobbled.',
                value: provider.scrobbleThreshold.toDouble(),
                min: 1,
                max: 100,
                divisions: 99,
                label: '${provider.scrobbleThreshold}%',
                onChanged: (val) {
                  provider.setIntSetting('scrobbleThreshold', val.toInt());
                },
              ),
              SettingRow(
                title: 'ListenBrainz',
                subtitle: 'Scrobble with your ListenBrainz token.',
                right: _buildListenBrainzButton(context),
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Streaming accounts',
          child: Column(
            children: [
              FutureBuilder<bool>(
                future: AuthService().validateYoutubeCookies(),
                initialData: false,
                builder: (ctx, snap) {
                  final connected = snap.data ?? false;
                  return SettingRow(
                    title: 'YouTube',
                    subtitle: connected ? 'Connected' : 'Not connected',
                    right: connected
                        ? _buildDisconnectButton(
                            onTap: () async {
                              await AuthService().clearCookies();
                              await YoutubeRemoteDataSource.instance?.refreshNetworkClientHeaders();
                              setState(() {});
                            },
                          )
                        : _buildConnectButton(
                            onTap: () async {
                              final result = await Navigator.of(context).push<bool>(
                                MaterialPageRoute(builder: (_) => const YoutubeLoginWebview()),
                              );
                              if (result == true) {
                                await YoutubeRemoteDataSource.instance?.refreshNetworkClientHeaders();
                                setState(() {});
                              }
                            },
                          ),
                  );
                },
              ),
              SettingRow(
                title: 'Spotify',
                subtitle: 'Adds tempo, energy and genre details for Smart DJ.',
                right: const Icon(PhosphorIconsRegular.arrowUpRight, color: ZypColors.text2, size: 20),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: TextFormField(
                  initialValue: provider.spotifyClientId,
                  style: const TextStyle(color: ZypColors.text, fontSize: 14),
                  decoration: InputDecoration(
                    labelText: 'Spotify Client ID',
                    labelStyle: TextStyle(color: ZypColors.text2),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: ZypColors.line),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: const BorderSide(color: ZypColors.accent),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    filled: true,
                    fillColor: ZypColors.raised,
                  ),
                  onChanged: (val) => provider.setSpotifyClientId(val),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: TextFormField(
                  initialValue: provider.spotifyClientSecret,
                  style: const TextStyle(color: ZypColors.text, fontSize: 14),
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'Spotify Client Secret',
                    labelStyle: TextStyle(color: ZypColors.text2),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: ZypColors.line),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: const BorderSide(color: ZypColors.accent),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    filled: true,
                    fillColor: ZypColors.raised,
                  ),
                  onChanged: (val) => provider.setSpotifyClientSecret(val),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildConnectButton({required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: ZypColors.accent,
        ),
        alignment: Alignment.center,
        child: const Text(
          'Connect',
          style: TextStyle(
            color: ZypColors.ground,
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
      ),
    );
  }

  Widget _buildDisconnectButton({required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: ZypColors.liveText.withOpacity(0.12),
          border: Border.all(color: ZypColors.liveText.withOpacity(0.35)),
        ),
        alignment: Alignment.center,
        child: const Text(
          'Disconnect',
          style: TextStyle(
            color: ZypColors.liveText,
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
      ),
    );
  }

  Widget _buildListenBrainzButton(BuildContext context) {
    return FutureBuilder<bool>(
      future: ListenBrainzService().hasToken(),
      builder: (ctx, snap) {
        final connected = snap.data ?? false;
        if (connected) {
          return GestureDetector(
            onTap: () => _showListenBrainzTokenDialog(context, hasToken: true),
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: ZypColors.liveText.withValues(alpha: 0.6)),
              ),
              alignment: Alignment.center,
              child: const Text(
                'Disconnect',
                style: TextStyle(
                  color: ZypColors.liveText,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ),
          );
        }
        return _buildConnectButton(
          onTap: () => _showListenBrainzTokenDialog(context, hasToken: false),
        );
      },
    );
  }

  Future<void> _showListenBrainzTokenDialog(BuildContext context,
      {required bool hasToken}) async {
    final controller = TextEditingController();
    if (hasToken) {
      controller.text = (await ListenBrainzService().getToken()) ?? '';
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ZypColors.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'ListenBrainz Token',
          style: TextStyle(color: ZypColors.text, fontWeight: FontWeight.w700),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Enter your ListenBrainz API token from\n'
              'https://listenbrainz.org/settings/',
              style: TextStyle(color: ZypColors.text2, fontSize: 13),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              style: const TextStyle(color: ZypColors.text),
              decoration: InputDecoration(
                hintText: 'Paste your token here',
                hintStyle: const TextStyle(color: ZypColors.text3),
                filled: true,
                fillColor: ZypColors.raised2,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (hasToken)
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Disconnect',
                  style: TextStyle(color: ZypColors.liveText)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('Cancel',
                style: TextStyle(color: ZypColors.text2)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save',
                style: TextStyle(color: ZypColors.accent)),
          ),
        ],
      ),
    );

    if (saved == null) return;

    if (saved == false) {
      await ListenBrainzService().clearToken();
    } else {
      final token = controller.text.trim();
      if (token.isEmpty) return;
      await ListenBrainzService().setToken(token);
    }
    if (context.mounted) setState(() {});
  }

  Widget _buildSystemContent(SettingsProvider provider) {
    return Column(
      key: const ValueKey('system_content'),
      children: [
        SettingGroup(
          title: 'System and storage',
          child: Column(
            children: [
              SettingRow(
                title: 'Keep playing in the background',
                subtitle: 'Stops Android from closing ZYP Music while it plays.',
                right: SettingIconButton(
                  icon: PhosphorIconsRegular.batteryWarning,
                  onTap: () async {
                    if (await Permission.ignoreBatteryOptimizations.isDenied) {
                      await Permission.ignoreBatteryOptimizations.request();
                    }
                  },
                ),
              ),
              SettingRow(
                title: 'Check for updates',
                subtitle: 'Look for a newer version of ZYP Music.',
                right: SettingIconButton(
                  icon: PhosphorIconsRegular.downloadSimple,
                  onTap: () => UpdateService.checkForUpdatesManual(context),
                ),
              ),
              SettingRow(
                title: 'Region',
                subtitle: provider.preferredGl != null
                    ? SettingsProvider.countryOptions.firstWhere(
                        (c) => c['code'] == provider.preferredGl,
                        orElse: () => {'name': provider.preferredGl!},
                      )['name']!
                    : 'Not set',
                right: SettingIconButton(
                  icon: PhosphorIconsRegular.globeHemisphereWest,
                  onTap: () => _showRegionPicker(provider),
                ),
              ),
              SettingRow(
                title: 'Only artists from my region',
                subtitle:
                    'Leave out chart songs by artists from other countries.',
                right: SettingSwitch(
                  value: provider.chartsLocalOnly,
                  onChanged: provider.setChartsLocalOnly,
                ),
              ),
              SettingRow(
                title: 'Clear cache and reset',
                subtitle: 'Deletes cached songs and resets all settings.',
                danger: true,
                right: SettingIconButton(
                  icon: PhosphorIconsRegular.trash,
                  color: ZypColors.liveText,
                  onTap: () => _handleClearCacheAndReset(),
                ),
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Diagnostics',
          child: Column(
            children: [
              SettingRow(
                title: 'Share app logs',
                subtitle: 'Send the app\'s log file to help fix a problem.',
                right: SettingIconButton(
                  icon: PhosphorIconsRegular.shareNetwork,
                  onTap: () async {
                    final file = AppLogger.logFile;
                    if (file != null && await file.exists()) {
                      await Share.shareXFiles([XFile(file.path)], text: 'ZYPMusic App Logs');
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Log file not found or empty.')),
                      );
                    }
                  },
                ),
              ),
              if (_learner case final learner?)
                SettingRow(
                  title: 'Artists learned',
                  subtitle: '${learner.learnedCount} on this phone · '
                      '${learner.outbox.pending} waiting to send',
                ),
            ],
          ),
        ),
      ],
    );
  }

  ArtistLearner? get _learner {
    try {
      return context.read<ArtistLearner>();
    } catch (_) {
      return null;
    }
  }

  Future<void> _handleClearCacheAndReset() async {
    final confirm = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withOpacity(0.5),
      builder: (ctx) => SizedBox(
 child: AlertDialog(
          backgroundColor: ZypColors.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: ZypColors.line, width: 0.5),
          ),
          title: const Text('Clear Cache?', style: TextStyle(color: ZypColors.text)),
          content: const Text('This will delete all cached audio and reset settings. This action cannot be undone.', style: TextStyle(color: ZypColors.text2)),
          actions: [
            TextButton(
              child: const Text('Cancel', style: TextStyle(color: ZypColors.text2)),
              onPressed: () => Navigator.pop(ctx, false),
            ),
            TextButton(
              child: const Text('Clear', style: TextStyle(color: ZypColors.liveText)),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );

    if (confirm == true) {
      if (Platform.isAndroid) {
        try {
          const channel = MethodChannel('com.benjamindarko.monochrome/system');
          await channel.invokeMethod('clearAppData');
        } catch (e) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.clear();
          await AudioCacheService().clearCache();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Cache cleared. Please restart the app.')),
            );
          }
        }
      } else {
        final prefs = await SharedPreferences.getInstance();
        await prefs.clear();
        await AudioCacheService().clearCache();
        
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Cache cleared. Please restart the app to apply default settings.')),
          );
        }
      }
    }
  }

  Widget _buildAboutContent() {
    return Column(
      key: const ValueKey('about_content'),
      children: [
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(ZypRadius.surface),
            border: Border.all(color: ZypColors.line),
            color: ZypColors.raised,
          ),
          padding: const EdgeInsets.all(22),
          child: Column(
            children: [
              SvgPicture.asset(
                'assets/branding/zyp-music-icon.svg',
                width: 112,
                height: 112,
                semanticsLabel: 'ZYP Music logo',
              ),
              const SizedBox(height: 22),
              const Text(
                'ZYP Music',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 7),
              FutureBuilder<PackageInfo>(
                future: PackageInfo.fromPlatform(),
                builder: (context, snap) => Text(
                  snap.hasData ? 'Version ${snap.data!.version}' : ' ',
                  style: TextStyle(
                    fontSize: 14,
                    color: ZypColors.text2,
                  ),
                ),
              ),
              const SizedBox(height: 22),
              const Text(
                'About the project',
                style: TextStyle(
                  color: ZypColors.accent,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'ZYP Music is a premium open-source native audio streaming application designed for Android. It features high-fidelity YouTube audio streaming, robust offline caching, gapless crossfade transitions, synchronized lyrics, and smart Auto-DJ recommendations.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: ZypColors.text2,
                  fontSize: 13,
                  height: 1.58,
                ),
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Creator',
          child: Column(
            children: [
              SettingRow(
                title: 'Benjamin Akuffo Darko',
                subtitle: 'Lead developer and creator',
                right: const Icon(PhosphorIconsRegular.arrowUpRight, color: ZypColors.text2, size: 20),
                onTap: () async {
                  final uri = Uri.parse('https://github.com/BENJAMINDARKO');
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
              ),
              SettingRow(
                title: 'Antwi Isaac Benoah',
                subtitle: 'Co-creator',
                right: const Icon(PhosphorIconsRegular.arrowUpRight, color: ZypColors.text2, size: 20),
                onTap: () async {
                  final uri = Uri.parse('https://github.com/iykex');
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
              ),
              SettingRow(
                title: 'NiiAbe',
                subtitle: 'Co-creator',
                right: const Icon(PhosphorIconsRegular.arrowUpRight, color: ZypColors.text2, size: 20),
                onTap: () async {
                  final uri = Uri.parse('https://github.com/niiabe');
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Links',
          child: SettingRow(
            title: 'Source code on GitHub',
            subtitle: 'github.com/BENJAMINDARKO/zyp_music',
            right: const Icon(PhosphorIconsRegular.arrowUpRight, color: ZypColors.text2, size: 20),
            onTap: () async {
              final uri = Uri.parse('https://github.com/BENJAMINDARKO/zyp_music');
              if (await canLaunchUrl(uri)) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Option Picker Sheets
  // ---------------------------------------------------------------------------

  void _showSeekbarStylePicker(SettingsProvider provider) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _buildSelectionSheet(
        title: 'Progress bar style',
        options: ['Prism', 'Gradient', 'Minimal', 'Wavy', 'Segmented'],
        currentValue: provider.seekbarStyle,
        onSelected: (val) {
          provider.setSeekbarStyle(val);
        },
      ),
    );
  }

  void _showBitratePicker(SettingsProvider provider) {
    final Map<String, String> items = {
      'adaptive': 'Adaptive (Auto-switching)',
      'yt48': 'Low (~48-50 kbps)',
      'yt128': 'Medium (~128 kbps)',
      'yt256': 'High (~160-256 kbps)',
    };
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _buildSelectionSheet(
        title: 'Streaming quality',
        options: items.keys.toList(),
        currentValue: provider.youtubeMusicQuality,
        displayMapper: (key) => items[key]!,
        onSelected: (val) {
          provider.setStringSetting('youtubeMusicQuality', val);
        },
      ),
    );
  }

  void _showAudioFormatPicker(SettingsProvider provider) {
    final Map<String, String> items = {
      'Any': 'Any (Best Compatible)',
      'm4a': 'M4A (AAC)',
      'webm': 'WebM (Opus)',
    };
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _buildSelectionSheet(
        title: 'Streaming format',
        options: items.keys.toList(),
        currentValue: provider.youtubeMusicFormat,
        displayMapper: (key) => items[key]!,
        onSelected: (val) {
          provider.setStringSetting('youtubeMusicFormat', val);
        },
      ),
    );
  }

  void _showExplicitPicker(SettingsProvider provider) {
    final Map<String, String> items = {
      'both': 'Both',
      'clean': 'Clean Only',
      'explicit': 'Explicit Only',
    };
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _buildSelectionSheet(
        title: 'Explicit songs',
        options: items.keys.toList(),
        currentValue: provider.explicitFilter,
        displayMapper: (key) => items[key]!,
        onSelected: (val) {
          provider.setStringSetting('explicitFilter', val);
        },
      ),
    );
  }

  void _showDownloadQualityPicker(SettingsProvider provider) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _buildSelectionSheet(
        title: 'Download quality',
        options: const ['AAC 320kbps', 'FLAC Lossless', 'M4A 128kbps'],
        currentValue: provider.downloadQuality,
        onSelected: (val) {
          provider.setStringSetting('downloadQuality', val);
        },
      ),
    );
  }

  void _showBulkDownloadPicker(SettingsProvider provider) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _buildSelectionSheet(
        title: 'Downloading several songs',
        options: const ['ZIP Archive', 'Individual Files'],
        currentValue: provider.bulkDownloadMethod,
        onSelected: (val) {
          provider.setStringSetting('bulkDownloadMethod', val);
        },
      ),
    );
  }

  void _showRegionPicker(SettingsProvider provider) async {
    final code = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _SettingsCountryPicker(provider: provider),
    );
    if (code != null) {
      await provider.setPreferredGl(code);
    }
  }

  Widget _buildSelectionSheet({
    required String title,
    required List<String> options,
    required String currentValue,
    required ValueChanged<String> onSelected,
    String Function(String)? displayMapper,
  }) {
    return Container(
      decoration: const BoxDecoration(
        color: ZypColors.panel,
        borderRadius: BorderRadius.vertical(top: Radius.circular(ZypRadius.sheet)),
        border: Border(top: BorderSide(color: ZypColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(top: 12, bottom: 16),
                decoration: BoxDecoration(
                  color: ZypColors.lineStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                title,
                style: const TextStyle(
                  color: ZypColors.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: options.map((opt) {
                  final displayStr = displayMapper != null ? displayMapper(opt) : opt;
                  final isSelected = opt == currentValue;
                  return ListTile(
                    selected: isSelected,
                    title: Text(
                      displayStr,
                      style: TextStyle(
                        fontSize: 15,
                        color: isSelected ? ZypColors.accent : ZypColors.text,
                        fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                    trailing: isSelected
                        ? const Icon(PhosphorIconsRegular.check, color: ZypColors.accent, size: 22)
                        : null,
                    onTap: () {
                      onSelected(opt);
                      Navigator.pop(context);
                    },
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Custom Sub-components for Settings
// -----------------------------------------------------------------------------

class SettingGroup extends StatelessWidget {
  final String title;
  final Widget child;
  final String? action;
  final VoidCallback? onActionTap;

  const SettingGroup({
    super.key,
    required this.title,
    required this.child,
    this.action,
    this.onActionTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 24, 0, 8),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: const TextStyle(
                      color: ZypColors.text2,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (action != null)
                TextButton(onPressed: onActionTap, child: Text(action!)),
            ],
          ),
        ),
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(ZypRadius.surface),
            border: Border.all(color: ZypColors.line),
            color: ZypColors.panel,
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      ],
    );
  }
}

class SettingRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? right;
  final Color glowColor;
  final bool danger;
  final VoidCallback? onTap;

  const SettingRow({
    super.key,
    required this.title,
    this.subtitle,
    this.right,
    this.glowColor = ZypColors.accent,
    this.danger = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          width: double.infinity,
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: ZypColors.line)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: danger ? ZypColors.liveText : ZypColors.text,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 13,
                          color: danger ? ZypColors.liveText : ZypColors.text2,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (right != null) ...[
                const SizedBox(width: 12),
                right!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class SettingSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;

  const SettingSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Switch(value: value, onChanged: onChanged);
  }
}

class SettingSelectPill extends StatelessWidget {
  final String value;
  final VoidCallback onTap;

  const SettingSelectPill({
    super.key,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Change, currently $value',
      excludeSemantics: true,
      child: Material(
        color: ZypColors.raised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ZypRadius.control),
          side: const BorderSide(color: ZypColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minWidth: 88, maxWidth: 200),
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    value,
                    style: const TextStyle(
                      color: ZypColors.text,
                      fontWeight: FontWeight.w500,
                      fontSize: 13,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(
                  PhosphorIconsRegular.caretDown,
                  color: ZypColors.text2,
                  size: 16,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SettingIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final Color? color;
  final String? tooltip;

  const SettingIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.color,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      icon: Icon(icon, color: color ?? ZypColors.text2, size: 22),
    );
  }
}

class SettingSlider extends StatelessWidget {
  final String title;
  final String subtitle;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String label;
  final ValueChanged<double> onChanged;

  const SettingSlider({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.label,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: ZypColors.text,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 13,
                    color: ZypColors.text2,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 13, color: ZypColors.text2),
          ),
          Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: label,
            semanticFormatterCallback: (_) => label,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _SettingsCountryPicker extends StatelessWidget {
  final SettingsProvider provider;
  const _SettingsCountryPicker({required this.provider});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(ZypRadius.sheet)),
      child: SizedBox(
 child: Container(
          decoration: BoxDecoration(
            color: ZypColors.panel,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(ZypRadius.sheet)),
            border: Border.all(color: ZypColors.line, width: 0.5),
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).padding.bottom + 16,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 12),
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: ZypColors.line,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Select Region',
                        style: TextStyle(
                          color: ZypColors.text,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Personalised music recommendations for your region',
                        style: TextStyle(color: ZypColors.text2, fontSize: 14),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                ...SettingsProvider.countryOptions.map((c) => Material(
                  color: Colors.transparent,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    leading: const Icon(PhosphorIconsRegular.globeHemisphereWest,
                        color: ZypColors.text2),
                    title: Text(c['name']!, style: const TextStyle(color: ZypColors.text)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (provider.preferredGl == c['code'])
                          const Icon(PhosphorIconsFill.checkCircle,
                              color: ZypColors.accent, size: 22),
                        const SizedBox(width: 8),
                        Text(c['code']!,
                            style: const TextStyle(color: ZypColors.text2, fontSize: 12)),
                      ],
                    ),
                    onTap: () => Navigator.pop(context, c['code']),
                  ),
                )),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The equalizer's row in Settings: shows whether it is on and which preset
/// is active, and opens the equalizer screen.
class InlineEqualizerSettingCard extends StatelessWidget {
  const InlineEqualizerSettingCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<EqualizerProvider>(
      builder: (context, eq, _) {
        final settings = eq.settings;
        final preset = settings.selectedPresetId == 'custom'
            ? 'Custom'
            : eq.presets
                .firstWhere(
                  (p) => p.id == settings.selectedPresetId,
                  orElse: () => eq.presets.first,
                )
                .name;
        return SettingRow(
          title: 'Equalizer',
          subtitle: settings.enabled ? 'On · $preset' : 'Off',
          right: const Icon(
            PhosphorIconsRegular.caretRight,
            color: ZypColors.text3,
            size: 20,
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const EqualizerScreen()),
          ),
        );
      },
    );
  }
}
