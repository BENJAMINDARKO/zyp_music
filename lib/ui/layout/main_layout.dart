import '../../presentation/providers/player_provider.dart';
import 'package:provider/provider.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '../../core/theme/app_theme.dart';
import '../../core/services/update_service.dart';
import '../widgets/glass_sidebar.dart';
import '../screens/home_screen.dart';
import '../screens/music_now_screen.dart';
import '../screens/search_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/library_screen.dart';
import '../widgets/bottom_player.dart';
import '../widgets/guide_tour.dart';
import '../widgets/measure_height.dart';

class MainLayout extends StatefulWidget {
  const MainLayout({super.key});

  @override
  State<MainLayout> createState() => _MainLayoutState();
}

class _MainLayoutState extends State<MainLayout> {
  int _selectedIndex = 0;

  /// Height of the mini player and the bottom bar, which lie over the pages.
  double _overlayHeight = 0;
  final List<GlobalKey<NavigatorState>> _navigatorKeys = [
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
  ];

  late final List<NavigatorObserver> _navigatorObservers;

  @override
  void initState() {
    super.initState();
    _navigatorObservers = List.generate(
      4,
      (index) => _TabNavigatorObserver(() {
        if (mounted) {
          setState(() {});
        }
      }),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _player = context.read<PlayerProvider>();
        _player!.noticeNotifier.addListener(_showPlayerNotice);
        UpdateService.checkForUpdates(context);
        UpdateService.startPeriodicCheck(context);
      }
    });
  }

  final _tabKeys = List.generate(4, (_) => GlobalKey());
  final _settingsKey = GlobalKey();
  bool _guideOffered = false;

  /// Explains the tabs the first time they are on screen with nothing over
  /// them.
  void _offerGuide() {
    if (_guideOffered) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_guideOffered || !mounted) return;
      if (_settingsKey.currentContext == null) return;
      _guideOffered = true;
      Guide.offer(context, 'tabs', [
        GuideStep(_tabKeys[0], 'Home',
            'Songs, artists and charts picked from what you play and follow.'),
        GuideStep(_tabKeys[1], 'Search',
            'Find any song, album, artist or playlist.'),
        GuideStep(_tabKeys[2], 'Music',
            'New music and mixes to explore, sorted for you.'),
        GuideStep(_tabKeys[3], 'Library',
            'Your liked songs, playlists, downloads and listening stats.'),
        GuideStep(_settingsKey, 'Settings',
            'Set the sound quality for playing and for downloads, the '
                'equalizer, and what shows on Home.'),
      ]);
    });
  }

  PlayerProvider? _player;

  void _showPlayerNotice() {
    final message = _player?.noticeNotifier.value;
    if (message == null || !mounted) return;
    _player!.noticeNotifier.value = null;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    _player?.noticeNotifier.removeListener(_showPlayerNotice);
    UpdateService.stopPeriodicCheck();
    super.dispose();
  }

  void _selectTab(int index) {
    if (_selectedIndex == index) {
      _navigatorKeys[index].currentState?.popUntil((route) => route.isFirst);
    } else {
      setState(() => _selectedIndex = index);
    }
  }

  String _getTabTitle(int index) {
    switch (index) {
      case 0:
        return 'ZYP Music';
      case 1:
        return 'Search';
      case 2:
        return 'Music';
      case 3:
        return 'Library';
      default:
        return 'Home';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.of(context).size.width >= 800;
    final bool hasPushedRoute = _navigatorKeys[_selectedIndex].currentState?.canPop() ?? false;

    if (!isDesktop && (ModalRoute.of(context)?.isCurrent ?? false)) {
      _offerGuide();
    }

    return WillPopScope(
      onWillPop: () async {
        final navigator = _navigatorKeys[_selectedIndex].currentState;
        if (navigator != null && navigator.canPop()) {
          navigator.maybePop();
          return false;
        }
        if (_selectedIndex != 0) {
          setState(() => _selectedIndex = 0);
          return false;
        }
        return true;
      },
      child: Scaffold(
        appBar: hasPushedRoute ? null : AppBar(
          titleSpacing: 16,
          title: Row(
            children: [
              SvgPicture.asset(
                'assets/branding/zyp-music-mark.svg',
                height: 20,
                semanticsLabel: 'ZYP Music',
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _getTabTitle(_selectedIndex),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: ZypColors.text,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              key: _settingsKey,
              tooltip: 'Settings',
              icon: const Icon(PhosphorIconsRegular.gear),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen())
                );
              },
            ),
            const SizedBox(width: 4),
          ],
          bottom: const PreferredSize(
            preferredSize: Size.fromHeight(1),
            child: Divider(height: 1),
          ),
        ),
        body: Stack(
          children: [
            Positioned.fill(
              child: Row(
                children: [
                  if (isDesktop)
                    GlassSidebar(
                      selectedIndex: _selectedIndex,
                      onItemSelected: _selectTab,
                      onSettingsTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const SettingsScreen())
                        );
                      },
                    ),
                  Expanded(
                    // Every page in a tab sees the covered part as bottom
                    // padding, so its last item can scroll clear of it.
                    child: Builder(
                      builder: (context) {
                        final media = MediaQuery.of(context);
                        final covered = isDesktop ? 0.0 : _overlayHeight;
                        return MediaQuery(
                          data: covered <= media.padding.bottom
                              ? media
                              : media.copyWith(
                                  padding: media.padding.copyWith(bottom: covered),
                                  viewPadding: media.viewPadding.copyWith(bottom: covered),
                                ),
                          child: IndexedStack(
                            index: _selectedIndex,
                            children: [
                              _buildTabNavigator(0, const HomeScreen()),
                              _buildTabNavigator(1, const SearchScreen()),
                              _buildTabNavigator(2, const MusicNowScreen()),
                              _buildTabNavigator(3, const LibraryScreen()),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            if (!isDesktop)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: MeasureHeight(
                  onChange: (height) {
                    if (mounted) setState(() => _overlayHeight = height);
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const BottomPlayer(),
                      const SizedBox(height: 8),
                      _buildBottomNav(),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomNav() {
    const items = [
      (PhosphorIconsRegular.house, PhosphorIconsFill.house, 'Home'),
      (PhosphorIconsRegular.magnifyingGlass, PhosphorIconsBold.magnifyingGlass, 'Search'),
      (PhosphorIconsRegular.musicNotesSimple, PhosphorIconsFill.musicNotesSimple, 'Music'),
      (PhosphorIconsRegular.books, PhosphorIconsFill.books, 'Library'),
    ];

    return DecoratedBox(
      decoration: const BoxDecoration(
        color: ZypColors.panel,
        border: Border(top: BorderSide(color: ZypColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: List.generate(items.length, (index) {
              final (icon, selectedIcon, label) = items[index];
              final isSelected = _selectedIndex == index;
              return Expanded(
                child: Semantics(
                  button: true,
                  selected: isSelected,
                  label: label,
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: () => _selectTab(index),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          key: _tabKeys[index],
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          width: 56,
                          height: 30,
                          decoration: BoxDecoration(
                            color: isSelected ? ZypColors.accentSoft : Colors.transparent,
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Icon(
                            isSelected ? selectedIcon : icon,
                            size: 22,
                            color: isSelected ? ZypColors.accent : ZypColors.text2,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                            color: isSelected ? ZypColors.text : ZypColors.text2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  Widget _buildTabNavigator(int index, Widget rootScreen) {
    return Navigator(
      key: _navigatorKeys[index],
      observers: [_navigatorObservers[index]],
      onGenerateRoute: (routeSettings) {
        return MaterialPageRoute(
          builder: (context) => rootScreen,
        );
      },
    );
  }
}

class _TabNavigatorObserver extends NavigatorObserver {
  final VoidCallback onStateChanged;

  _TabNavigatorObserver(this.onStateChanged);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    WidgetsBinding.instance.addPostFrameCallback((_) => onStateChanged());
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    WidgetsBinding.instance.addPostFrameCallback((_) => onStateChanged());
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    WidgetsBinding.instance.addPostFrameCallback((_) => onStateChanged());
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    WidgetsBinding.instance.addPostFrameCallback((_) => onStateChanged());
  }
}
