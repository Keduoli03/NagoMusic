import 'package:flutter/material.dart';

abstract final class AboutStyle {
  static const logoSize = 96.0;
  static const lightPeriod = Duration(seconds: 16);
  static const darkPeriod = Duration(seconds: 22);
  static const anchors = [
    Offset(.8, .2),
    Offset(.8, .9),
    Offset(.2, .9),
    Offset(.2, .2),
  ];
  static double heroTopSpace(Size size) => (size.height * .17).clamp(16, 168);

  static const blush = [
    Color(0xffffe5f0),
    Color(0xffffd6e3),
    Color(0xfff7bad1),
    Color(0xffa3a6fa),
  ];
  static const blue = [
    Color(0xff94bdff),
    Color(0xffffe5ed),
    Color(0xffbdc2ff),
    Color(0xfff7c4d6),
  ];
  static const lilac = [
    Color(0xfffadbe5),
    Color(0xff99bafa),
    Color(0xffebedff),
    Color(0xff8fb0ff),
  ];
  static const light = [blush, blue, blush, lilac];
  static const plum = [
    Color(0xff352940),
    Color(0xff463047),
    Color(0xff56354c),
    Color(0xff34305d),
  ];
  static const midnight = [
    Color(0xff263955),
    Color(0xff463249),
    Color(0xff38335b),
    Color(0xff493149),
  ];
  static const dusk = [
    Color(0xff472e43),
    Color(0xff264651),
    Color(0xff39374c),
    Color(0xff303853),
  ];
  static const dark = [plum, midnight, plum, dusk];
}
