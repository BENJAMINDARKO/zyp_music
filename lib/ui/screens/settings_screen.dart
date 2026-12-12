import 'package:flutter_svg/flutter_svg.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../presentation/providers/miniplayer_visibility_provider.dart';
import '../../core/utils/app_logger.dart';
import 'package:filesystem_picker/filesystem_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../presentation/providers/settings_provider.dart';
import '../../presentation/providers/equalizer_provider.dart';
import '../../core/constants/stream_quality.dart';
import '../../core/services/artist_learner.dart';
import '../../core/services/hybrid_cache_service.dart';
import '../../core/services/update_service.dart';
import '../../presentation/providers/player_provider.dart';
import 'equalizer_screen.dart';
import 'settings_accounts.dart';
import '../../core/theme/app_theme.dart';

enum SettingsCategory {
  look('Look'),
  home('Home'),
  playback('Playback'),
  storage('Storage'),
  accounts('Accounts'),
  about('About');

  const SettingsCategory(this.label);
  final String label;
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
    return switch (_selectedCategory) {
      SettingsCategory.look => _buildLook(provider),
      SettingsCategory.home => _buildHome(provider),
      SettingsCategory.playback => _buildPlayback(provider),
      SettingsCategory.storage => _buildStorage(provider),
      SettingsCategory.accounts => const AccountsSettings(),
      SettingsCategory.about => _buildAbout(),
    };
  }

  // ---------------------------------------------------------------------------
  // Tabs
  // ---------------------------------------------------------------------------

  Widget _switchRow(
    SettingsProvider provider, {
    required String title,
    required String subtitle,
    required bool value,
    required String settingKey,
  }) {
    return SettingRow(
      title: title,
      subtitle: subtitle,
      right: SettingSwitch(
        value: value,
        onChanged: (v) => provider.setBoolSetting(settingKey, v),
      ),
    );
  }

  Widget _buildLook(SettingsProvider provider) {
    return SettingGroup(
      title: 'Player',
      child: Column(
        children: [
          _switchRow(
            provider,
            title: 'Colour from artwork',
            subtitle: 'Tints the mini player\'s progress and sleep timer to '
                'match the song\'s cover.',
            value: provider.dynamicAccentColor,
            settingKey: 'dynamicAccentColor',
          ),
          _switchRow(
            provider,
            title: 'Light progress bar',
            subtitle: 'White in both players, whatever the cover.',
            value: provider.invertSeekbarColor,
            settingKey: 'invertSeekbarColor',
          ),
          SettingRow(
            title: 'Progress bar style',
            subtitle: 'The shape of the bar in the full player.',
            right: SettingSelectPill(
              value: provider.seekbarStyle,
              onTap: () => _pick(
                title: 'Progress bar style',
                options: const {
                  'Prism': 'Prism',
                  'Gradient': 'Gradient',
                  'Minimal': 'Minimal',
                  'Wavy': 'Wavy',
                  'Segmented': 'Segmented',
                },
                current: provider.seekbarStyle,
                onSelected: provider.setSeekbarStyle,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHome(SettingsProvider provider) {
    final region = provider.preferredGl;
    final regionName = region == null
        ? 'Not set'
        : SettingsProvider.countryOptions.firstWhere(
            (c) => c['code'] == region,
            orElse: () => {'name': region},
          )['name']!;
    return Column(
      children: [
        SettingGroup(
          title: 'Region',
          child: Column(
            children: [
              SettingRow(
                title: 'Your region',
                subtitle: 'Sets the chart behind Suggested songs and Trending '
                    'now, and guides search and Smart DJ.',
                right: SettingSelectPill(
                  value: regionName,
                  onTap: () => _showRegionPicker(provider),
                ),
              ),
              SettingRow(
                title: 'Only artists from my region',
                subtitle: 'Leaves artists known to be from elsewhere out of '
                    'the chart, when enough songs remain.',
                right: SettingSwitch(
                  value: provider.chartsLocalOnly,
                  onChanged: provider.setChartsLocalOnly,
                ),
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Show on Home',
          child: Column(
            children: [
              _switchRow(
                provider,
                title: 'Suggested songs',
                subtitle: 'From your region\'s chart.',
                value: provider.showRecommendedSongs,
                settingKey: 'showRecommendedSongs',
              ),
              _switchRow(
                provider,
                title: 'Albums from artists you play',
                subtitle: 'Picked from your listening history.',
                value: provider.showRecommendedAlbums,
                settingKey: 'showRecommendedAlbums',
              ),
              _switchRow(
                provider,
                title: 'Artists you like',
                subtitle: 'Artists you have liked.',
                value: provider.showRecommendedArtists,
                settingKey: 'showRecommendedArtists',
              ),
              _switchRow(
                provider,
                title: 'Songs you like',
                subtitle: 'Songs you have liked.',
                value: provider.showJumpBackIn,
                settingKey: 'showJumpBackIn',
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Show on the Music tab',
          child: Column(
            children: [
              _switchRow(
                provider,
                title: 'Trending now',
                subtitle: 'Your region\'s chart.',
                value: provider.showTrendingNow,
                settingKey: 'showTrendingNow',
              ),
              _switchRow(
                provider,
                title: 'Suggested artists',
                subtitle: 'Artists you play most.',
                value: provider.showSuggestedArtists,
                settingKey: 'showSuggestedArtists',
              ),
              _switchRow(
                provider,
                title: 'Start listening',
                subtitle: 'Mixes by mood. Appears once you have some history.',
                value: provider.showStartListening,
                settingKey: 'showStartListening',
              ),
              _switchRow(
                provider,
                title: 'Top artists',
                subtitle: 'Artists you have liked.',
                value: provider.showTopArtists,
                settingKey: 'showTopArtists',
              ),
              _switchRow(
                provider,
                title: 'Popular albums and singles',
                subtitle: 'Picked from your listening history.',
                value: provider.showPopularAlbums,
                settingKey: 'showPopularAlbums',
              ),
            ],
          ),
        ),
      ],
    );
  }

  static const _qualities = {
    StreamQuality.best: 'Best (up to 256 kbps)',
    StreamQuality.normal: 'Normal (about 128 kbps)',
    StreamQuality.low: 'Low (about 48 kbps)',
  };

  static const _shortQualities = {
    StreamQuality.best: 'Best',
    StreamQuality.normal: 'Normal',
    StreamQuality.low: 'Low',
    StreamQuality.sameAsPlayback: 'Same as playback',
  };

  Widget _buildPlayback(SettingsProvider provider) {
    const formats = {'Any': 'Any', 'm4a': 'M4A (AAC)', 'webm': 'WebM (Opus)'};
    const versions = {
      'both': 'No preference',
      'clean': 'Clean',
      'explicit': 'Explicit',
    };
    return Column(
      children: [
        const SettingGroup(title: 'Sound', child: InlineEqualizerSettingCard()),
        SettingGroup(
          title: 'Songs from YouTube',
          child: Column(
            children: [
              SettingRow(
                title: 'Audio quality',
                subtitle: 'For songs you play from now on. Higher uses more '
                    'data. Songs already loaded stay as they are.',
                right: SettingSelectPill(
                  value: _shortQualities[provider.playbackQuality]!,
                  onTap: () => _pick(
                    title: 'Audio quality',
                    options: _qualities,
                    current: provider.playbackQuality,
                    onSelected: (v) => provider.setStringSetting(
                        StreamQuality.playbackKey, v),
                  ),
                ),
              ),
              SettingRow(
                title: 'Preferred format',
                subtitle: 'Used when YouTube has the song in it.',
                right: SettingSelectPill(
                  value: formats[provider.youtubeMusicFormat] ?? 'Any',
                  onTap: () => _pick(
                    title: 'Preferred format',
                    options: formats,
                    current: provider.youtubeMusicFormat,
                    onSelected: (v) =>
                        provider.setStringSetting('youtubeMusicFormat', v),
                  ),
                ),
              ),
              SettingRow(
                title: 'Preferred version',
                subtitle: 'Searches ask for this version first. Others can '
                    'still appear.',
                right: SettingSelectPill(
                  value: versions[provider.explicitFilter] ?? 'No preference',
                  onTap: () => _pick(
                    title: 'Preferred version',
                    options: versions,
                    current: provider.explicitFilter,
                    onSelected: (v) =>
                        provider.setStringSetting('explicitFilter', v),
                  ),
                ),
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Uninterrupted playback',
          child: Column(
            children: [
              SettingSlider(
                title: 'Songs to load ahead',
                subtitle: 'Upcoming songs fetched early, so they start at once '
                    'and survive a lost connection.',
                value: provider.prebufferCountClamped.toDouble(),
                min: SettingsProvider.minPrebufferCount.toDouble(),
                max: SettingsProvider.maxPrebufferCount.toDouble(),
                divisions: SettingsProvider.maxPrebufferCount -
                    SettingsProvider.minPrebufferCount,
                label: '${provider.prebufferCountClamped}',
                onChanged: (v) => provider.setPrebufferCount(v.round()),
              ),
              const BackgroundPlaybackRow(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStorage(SettingsProvider provider) {
    return Column(
      children: [
        SettingGroup(
          title: 'Downloads',
          child: SettingRow(
            title: 'Download quality',
            subtitle: 'For songs you download or export from now on.',
            right: SettingSelectPill(
              value: _shortQualities[provider.downloadQuality]!,
              onTap: () => _pick(
                title: 'Download quality',
                options: const {
                  StreamQuality.sameAsPlayback: 'Same as playback',
                  ..._qualities,
                },
                current: provider.downloadQuality,
                onSelected: (v) =>
                    provider.setStringSetting(StreamQuality.downloadKey, v),
              ),
            ),
          ),
        ),
        SettingGroup(
          title: 'Export to folder',
          child: Column(
            children: [
              SettingRow(
                title: 'Export folder',
                subtitle: provider.exportFolder
                    .replaceFirst('/storage/emulated/0', 'Phone storage'),
                right: SettingIconButton(
                  icon: PhosphorIconsRegular.folderSimple,
                  tooltip: 'Choose a folder',
                  onTap: () => _chooseExportFolder(provider),
                ),
              ),
              SettingRow(
                title: 'Albums and playlists',
                subtitle: 'How several songs are exported at once.',
                right: SettingSelectPill(
                  value: provider.exportAsZip ? 'One ZIP file' : 'Separate files',
                  onTap: () => _pick(
                    title: 'Albums and playlists',
                    options: const {
                      'files': 'Separate files',
                      'zip': 'One ZIP file',
                    },
                    current: provider.exportAsZip ? 'zip' : 'files',
                    onSelected: (v) =>
                        provider.setBoolSetting('exportAsZip', v == 'zip'),
                  ),
                ),
              ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Space on this phone',
          child: Column(
            children: [
              SettingRow(
                title: 'Clear loaded songs',
                subtitle: 'Removes songs kept from listening. Liked and '
                    'downloaded songs stay.',
                right: SettingIconButton(
                  icon: PhosphorIconsRegular.broom,
                  tooltip: 'Clear loaded songs',
                  onTap: _clearLoadedSongs,
                ),
              ),
              SettingRow(
                title: 'Erase all app data',
                subtitle: 'Removes everything and closes the app.',
                danger: true,
                right: SettingIconButton(
                  icon: PhosphorIconsRegular.trash,
                  tooltip: 'Erase all app data',
                  color: ZypColors.liveText,
                  onTap: _eraseEverything,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _chooseExportFolder(SettingsProvider provider) async {
    for (final permission in [
      Permission.manageExternalStorage,
      Permission.storage,
    ]) {
      if (await permission.isDenied) await permission.request();
    }
    if (!await Permission.manageExternalStorage.isGranted &&
        !await Permission.storage.isGranted) {
      _say('Allow access to files to choose a folder.');
      return;
    }
    if (!mounted) return;
    final folder = await FilesystemPicker.open(
      title: 'Export folder',
      context: context,
      rootDirectory: Directory('/storage/emulated/0'),
      fsType: FilesystemType.folder,
      pickText: 'Use this folder',
      folderIconColor: ZypColors.accent,
    );
    if (folder != null) {
      await provider.setStringSetting('androidDownloadFolder', folder);
    }
  }

  Future<void> _clearLoadedSongs() async {
    final cache = context.read<HybridCacheService>();
    final player = context.read<PlayerProvider>();
    // The player may be about to open the songs that come next.
    final from = player.currentIndex < 0 ? 0 : player.currentIndex;
    final keep = {
      if (player.currentTrack case final track?) track.id,
      for (final t in player.queue
          .skip(from)
          .take(SettingsProvider.maxPrebufferCount + 1))
        t.id,
    };
    try {
      final cleared = await cache.clearLoadedSongs(keep: keep);
      final size = (cleared.bytes / (1024 * 1024)).toStringAsFixed(0);
      _say(cleared.songs == 0
          ? 'Nothing to clear.'
          : 'Cleared ${cleared.songs} '
              '${cleared.songs == 1 ? 'song' : 'songs'} ($size MB).');
    } catch (_) {
      _say('The loaded songs could not be cleared.');
    }
  }

  Future<void> _eraseEverything() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ZypColors.panel,
        title: const Text('Erase all app data?',
            style: TextStyle(color: ZypColors.text, fontSize: 18)),
        content: const Text(
          'Your playlists, likes, downloads, listening history, sign-ins and '
          'settings will be removed from this phone. This can\'t be undone. '
          'Songs in your export folder stay.',
          style: TextStyle(color: ZypColors.text2, fontSize: 14, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child:
                const Text('Cancel', style: TextStyle(color: ZypColors.text2)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Erase everything',
                style: TextStyle(color: ZypColors.liveText)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await const MethodChannel('com.benjamindarko.monochrome/system')
          .invokeMethod('clearAppData');
    } catch (_) {
      _say('Android did not allow this. Use Clear storage in the app\'s '
          'system settings.');
    }
  }

  ArtistLearner? get _learner {
    try {
      return context.read<ArtistLearner>();
    } catch (_) {
      return null;
    }
  }

  Future<void> _shareLogs() async {
    final file = AppLogger.logFile;
    if (file == null || !await file.exists()) {
      _say('There are no logs yet.');
      return;
    }
    await Share.shareXFiles([XFile(file.path)], text: 'ZYP Music logs');
  }

  late final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();

  Widget _linkRow(String title, String subtitle, String url) => SettingRow(
        title: title,
        subtitle: subtitle,
        right: const Icon(PhosphorIconsRegular.arrowUpRight,
            color: ZypColors.text2, size: 20),
        onTap: () async {
          final opened = await launchUrl(Uri.parse(url),
                  mode: LaunchMode.externalApplication)
              .catchError((_) => false);
          if (!opened) _say('No app could open this link.');
        },
      );

  Widget _buildAbout() {
    return Column(
      children: [
        const SizedBox(height: 24),
        SvgPicture.asset(
          'assets/branding/zyp-music-icon.svg',
          width: 88,
          height: 88,
          semanticsLabel: 'ZYP Music logo',
        ),
        const SizedBox(height: 12),
        const Text(
          'ZYP Music',
          style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: ZypColors.text),
        ),
        const SizedBox(height: 4),
        FutureBuilder<PackageInfo>(
          future: _packageInfo,
          builder: (context, snap) => Text(
            snap.hasData ? 'Version ${snap.data!.version}' : ' ',
            style: const TextStyle(fontSize: 14, color: ZypColors.text2),
          ),
        ),
        SettingGroup(
          title: 'This app',
          child: Column(
            children: [
              SettingRow(
                title: 'Check for updates',
                subtitle: 'Looks for a newer version on GitHub.',
                right: const Icon(PhosphorIconsRegular.arrowsClockwise,
                    color: ZypColors.text2, size: 20),
                onTap: () => UpdateService.checkForUpdatesManual(context),
              ),
              SettingRow(
                title: 'Share app logs',
                subtitle: 'Opens the share sheet with the log file, to help '
                    'fix a problem.',
                right: const Icon(PhosphorIconsRegular.shareNetwork,
                    color: ZypColors.text2, size: 20),
                onTap: _shareLogs,
              ),
              if (_learner case final learner?)
                SettingRow(
                  title: 'Artists learned',
                  subtitle: '${learner.learnedCount} on this phone, '
                      '${learner.outbox.pending} waiting to send',
                ),
            ],
          ),
        ),
        SettingGroup(
          title: 'Made by',
          child: Column(
            children: [
              _linkRow('Benjamin Akuffo Darko', 'Lead developer and creator',
                  'https://github.com/BENJAMINDARKO'),
              _linkRow('Antwi Isaac Benoah', 'Co-creator',
                  'https://github.com/iykex'),
              _linkRow('NiiAbe', 'Co-creator', 'https://github.com/niiabe'),
              _linkRow('Source code', 'github.com/BENJAMINDARKO/zyp_music',
                  'https://github.com/BENJAMINDARKO/zyp_music'),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Pickers
  // ---------------------------------------------------------------------------

  void _pick({
    required String title,
    required Map<String, String> options,
    required String current,
    required ValueChanged<String> onSelected,
  }) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _buildSelectionSheet(
        title: title,
        options: options.keys.toList(),
        currentValue: current,
        displayMapper: (key) => options[key]!,
        onSelected: onSelected,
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
                  return Material(
                    type: MaterialType.transparency,
                    child: ListTile(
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
                    ),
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
  final ValueChanged<double>? onChanged;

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
                        'Your region',
                        style: TextStyle(
                          color: ZypColors.text,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Sets the chart on Home and the Music tab',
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

/// Says whether Android may stop the app while music plays, and asks for the
/// exemption when it may.
class BackgroundPlaybackRow extends StatefulWidget {
  const BackgroundPlaybackRow({super.key});

  @override
  State<BackgroundPlaybackRow> createState() => _BackgroundPlaybackRowState();
}

class _BackgroundPlaybackRowState extends State<BackgroundPlaybackRow>
    with WidgetsBindingObserver {
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    try {
      final allowed = await Permission.ignoreBatteryOptimizations.isGranted;
      if (mounted) setState(() => _allowed = allowed);
    } catch (_) {}
  }

  Future<void> _ask() async {
    await Permission.ignoreBatteryOptimizations.request();
    await _check();
  }

  @override
  Widget build(BuildContext context) {
    final allowed = _allowed ?? false;
    return SettingRow(
      title: 'Keep playing in the background',
      subtitle: allowed
          ? 'Allowed. Battery saving won\'t stop your music.'
          : 'Battery saving may stop your music when the screen is off.',
      right: allowed
          ? const Icon(PhosphorIconsRegular.check,
              color: ZypColors.ok, size: 22)
          : TextButton(onPressed: _ask, child: const Text('Allow')),
    );
  }
}
