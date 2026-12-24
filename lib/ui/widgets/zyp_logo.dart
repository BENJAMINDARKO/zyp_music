import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Which ZYP Music logo is shown: the Christmas one, with a Santa hat, all
/// through December of every year, and the usual one the rest of the year.
class ZypBrand {
  ZypBrand._();

  /// The time the season is read from; tests set it.
  static DateTime Function() clock = DateTime.now;

  /// Whether it is December, on the phone's own clock.
  static bool get isChristmas => clock().month == DateTime.december;

  static const String mark = 'assets/branding/zyp-music-mark.svg';
  static const String christmasMark = 'assets/branding/zyp-music-mark-xmas.svg';
  static const String icon = 'assets/branding/zyp-music-icon.svg';
  static const String christmasIcon = 'assets/branding/zyp-music-icon-xmas.svg';

  /// How much taller the Christmas mark's picture is than the usual one's,
  /// because of the hat (view boxes 438 and 392 high).
  static const double hatRoom = 438 / 392;
}

/// The ZYP Music mark, [height] high. In December it wears a Santa hat, which
/// rises above [height] without moving anything around it.
class ZypMark extends StatelessWidget {
  const ZypMark({super.key, required this.height, this.semanticsLabel});

  final double height;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    if (!ZypBrand.isChristmas) {
      return SvgPicture.asset(
        ZypBrand.mark,
        height: height,
        semanticsLabel: semanticsLabel,
      );
    }
    final width = height * 770 / 392;
    return SizedBox(
      width: width,
      height: height,
      child: OverflowBox(
        maxHeight: height * ZypBrand.hatRoom,
        alignment: Alignment.bottomCenter,
        child: SvgPicture.asset(
          ZypBrand.christmasMark,
          height: height * ZypBrand.hatRoom,
          width: width,
          semanticsLabel: semanticsLabel,
        ),
      ),
    );
  }
}

/// The ZYP Music app icon, with a Santa hat in December.
class ZypIcon extends StatelessWidget {
  const ZypIcon({super.key, required this.size, this.semanticsLabel});

  final double size;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    ZypBrand.isChristmas ? ZypBrand.christmasIcon : ZypBrand.icon,
    width: size,
    height: size,
    semanticsLabel: semanticsLabel,
  );
}
