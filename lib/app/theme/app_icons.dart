library;

import 'package:flutter/widgets.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

const _os4 = 'NagoMiuixOS4';

/// OS4 矢量字形的 IconData 映射，缺少对应含义时使用 Phosphor。
abstract final class AppIcons {
  static const IconData add = IconData(0xe000, fontFamily: _os4); // add/regular
  static const IconData addCircle = IconData(
    0xe001,
    fontFamily: _os4,
  ); // addCircle/regular
  static const IconData addLink = IconData(
    0xe002,
    fontFamily: _os4,
  ); // link/regular
  static const IconData addPhotos = IconData(
    0xe003,
    fontFamily: _os4,
  ); // photos/regular
  static const IconData alarm = IconData(
    0xe004,
    fontFamily: _os4,
  ); // alarm/regular
  static const IconData album = PhosphorIconsRegular.disc;
  static const IconData arrowLeft = IconData(
    0xe005,
    fontFamily: _os4,
    matchTextDirection: true,
  ); // back/regular
  static const IconData arrowRight = IconData(
    0xe006,
    fontFamily: _os4,
    matchTextDirection: true,
  ); // forward/regular
  static const IconData arrowDown = PhosphorIconsRegular.arrowDown;
  static const IconData arrowUp = PhosphorIconsRegular.arrowUp;
  static const IconData arrowsLeftRight = PhosphorIconsRegular.arrowsLeftRight;
  static const IconData arrowsClockwise = IconData(
    0xe007,
    fontFamily: _os4,
  ); // refresh/regular
  static const IconData alignCenter = PhosphorIconsRegular.textAlignCenter;
  static const IconData alignLeft = PhosphorIconsRegular.textAlignLeft;
  static const IconData alignRight = PhosphorIconsRegular.textAlignRight;
  static const IconData sparkle = PhosphorIconsRegular.sparkle;
  static const IconData magicWand = PhosphorIconsRegular.magicWand;
  static const IconData hardDrive = PhosphorIconsRegular.hardDrive;
  static const IconData chartBar = PhosphorIconsRegular.chartBar;
  static const IconData battery = PhosphorIconsRegular.batteryChargingVertical;
  static const IconData bookmark = PhosphorIconsRegular.bookmarkSimple;
  static const IconData calendar = IconData(
    0xe008,
    fontFamily: _os4,
  ); // months/regular
  static const IconData checkCircle = PhosphorIconsRegular.checkCircle;
  static const IconData checks = PhosphorIconsRegular.checks;
  static const IconData chevronDown = IconData(
    0xe009,
    fontFamily: _os4,
  ); // expandMore/regular
  static const IconData chevronLeft = IconData(
    0xe00a,
    fontFamily: _os4,
    matchTextDirection: true,
  ); // chevronBackward/regular
  static const IconData chevronRight = IconData(
    0xe00b,
    fontFamily: _os4,
    matchTextDirection: true,
  ); // chevronForward/regular
  static const IconData chevronUp = IconData(
    0xe00c,
    fontFamily: _os4,
  ); // expandLess/regular
  static const IconData check = IconData(
    0xe00d,
    fontFamily: _os4,
  ); // ok/regular
  static const IconData close = IconData(
    0xe00e,
    fontFamily: _os4,
  ); // close/regular
  static const IconData closeCircle = PhosphorIconsRegular.xCircle;
  static const IconData circle = PhosphorIconsRegular.circle;
  static const IconData cloud = IconData(
    0xe00f,
    fontFamily: _os4,
  ); // cloudFill/regular
  static const IconData cloudCheck = PhosphorIconsRegular.cloudCheck;
  static const IconData cloudDownload = PhosphorIconsRegular.cloudArrowDown;
  static const IconData cloudOff = PhosphorIconsRegular.cloudSlash;
  static const IconData cloudUpload = IconData(
    0xe010,
    fontFamily: _os4,
  ); // uploadCloud/regular
  static const IconData copy = IconData(
    0xe011,
    fontFamily: _os4,
  ); // copy/regular
  static const IconData download = IconData(
    0xe012,
    fontFamily: _os4,
  ); // download/regular
  static const IconData dragHandle = PhosphorIconsRegular.dotsSixVertical;
  static const IconData error = PhosphorIconsRegular.warningCircle;
  static const IconData fire = PhosphorIconsRegular.fire;
  static const IconData file = IconData(
    0xe013,
    fontFamily: _os4,
  ); // file/regular
  static const IconData fileText = PhosphorIconsRegular.fileText;
  static const IconData folder = IconData(
    0xe014,
    fontFamily: _os4,
  ); // folder/regular
  static const IconData folderAdd = IconData(
    0xe015,
    fontFamily: _os4,
  ); // addFolder/regular
  static const IconData folderOff = PhosphorIconsRegular.folderMinus;
  static const IconData folderOpen = PhosphorIconsRegular.folderOpen;
  static const IconData folderFavorite = IconData(
    0xe014,
    fontFamily: _os4,
  ); // folder/regular
  static const IconData grid = IconData(
    0xe016,
    fontFamily: _os4,
  ); // gridView/regular
  static const IconData heart = PhosphorIconsRegular.heart;
  static const IconData history = IconData(
    0xe017,
    fontFamily: _os4,
  ); // recent/regular
  static const IconData home = IconData(
    0xe018,
    fontFamily: _os4,
  ); // home/regular
  static const IconData hourglass = PhosphorIconsRegular.hourglass;
  static const IconData image = IconData(
    0xe019,
    fontFamily: _os4,
  ); // image/regular
  static const IconData info = IconData(
    0xe01a,
    fontFamily: _os4,
  ); // info/regular
  static const IconData list = IconData(
    0xe01b,
    fontFamily: _os4,
  ); // listView/regular
  static const IconData listNumbers = PhosphorIconsRegular.listNumbers;
  static const IconData locate = PhosphorIconsRegular.crosshair;
  static const IconData logOut = PhosphorIconsRegular.signOut;
  static const IconData mapPin = IconData(
    0xe01c,
    fontFamily: _os4,
  ); // location/regular
  static const IconData menu = IconData(
    0xe01d,
    fontFamily: _os4,
  ); // menu/regular
  static const IconData moreHorizontal = IconData(
    0xe01e,
    fontFamily: _os4,
  ); // more/regular
  static const IconData moreVertical = PhosphorIconsRegular.dotsThreeVertical;
  static const IconData moon = PhosphorIconsRegular.moon;
  static const IconData musicNote = IconData(
    0xe01f,
    fontFamily: _os4,
  ); // music/regular
  static const IconData musicNotes = IconData(
    0xe01f,
    fontFamily: _os4,
  ); // music/regular
  static const IconData notifications = IconData(
    0xe020,
    fontFamily: _os4,
  ); // notifications/regular
  static const IconData openInNew = PhosphorIconsRegular.arrowSquareOut;
  static const IconData palette = IconData(
    0xe021,
    fontFamily: _os4,
  ); // theme/regular
  static const IconData pause = IconData(
    0xe022,
    fontFamily: _os4,
  ); // pause/regular
  static const IconData pencil = IconData(
    0xe023,
    fontFamily: _os4,
  ); // edit/regular
  static const IconData person = IconData(
    0xe024,
    fontFamily: _os4,
  ); // contacts/regular
  static const IconData personOff = IconData(
    0xe025,
    fontFamily: _os4,
  ); // removeContact/regular
  static const IconData play = IconData(
    0xe026,
    fontFamily: _os4,
  ); // play/regular
  static const IconData playCircle = PhosphorIconsRegular.playCircle;
  static const IconData playlist = IconData(
    0xe027,
    fontFamily: _os4,
  ); // playlist/regular
  static const IconData queue = IconData(
    0xe027,
    fontFamily: _os4,
  ); // playlist/regular
  static const IconData radar = PhosphorIconsRegular.radio;
  static const IconData refresh = IconData(
    0xe007,
    fontFamily: _os4,
  ); // refresh/regular
  static const IconData repeat = PhosphorIconsRegular.repeat;
  static const IconData repeatOnce = PhosphorIconsRegular.repeatOnce;
  static const IconData search = IconData(
    0xe028,
    fontFamily: _os4,
  ); // search/regular
  static const IconData save = PhosphorIconsRegular.floppyDisk;
  static const IconData settings = IconData(
    0xe029,
    fontFamily: _os4,
  ); // settings/regular
  static const IconData shuffle = PhosphorIconsRegular.shuffle;
  static const IconData skipNext = PhosphorIconsRegular.skipForward;
  static const IconData skipPrevious = PhosphorIconsRegular.skipBack;
  static const IconData smartphone = PhosphorIconsRegular.deviceMobile;
  static const IconData star = PhosphorIconsRegular.star;
  static const IconData sort = IconData(
    0xe02a,
    fontFamily: _os4,
  ); // sort/regular
  static const IconData sliders = IconData(
    0xe02b,
    fontFamily: _os4,
  ); // tune/regular
  static const IconData clock = PhosphorIconsRegular.clock;
  static const IconData sun = PhosphorIconsRegular.sun;
  static const IconData timer = IconData(
    0xe02c,
    fontFamily: _os4,
  ); // timer/regular
  static const IconData trash = IconData(
    0xe02d,
    fontFamily: _os4,
  ); // delete/regular
  static const IconData undo = IconData(
    0xe02e,
    fontFamily: _os4,
  ); // undo/regular
  static const IconData users = IconData(
    0xe02f,
    fontFamily: _os4,
  ); // community/regular
  static const IconData video = IconData(
    0xe030,
    fontFamily: _os4,
  ); // movie/regular
  static const IconData visibility = IconData(
    0xe031,
    fontFamily: _os4,
  ); // show/regular
  static const IconData visibilityOff = IconData(
    0xe032,
    fontFamily: _os4,
  ); // hide/regular
  static const IconData volumeLow = PhosphorIconsRegular.speakerLow;
  static const IconData wifi = PhosphorIconsRegular.wifiHigh;
}

/// 选中态图标。不要用颜色代替实心/空心的状态差异。
abstract final class AppIconsFilled {
  static const IconData heart = PhosphorIconsFill.heart;
  // 底栏四个 Tab 的选中态。实心 / 空心是这里唯一的状态信号 —— 底栏收起来只剩
  // 一个圆圈时标签没了，全靠图标本身告诉你停在哪一项。
  static const IconData home = IconData(
    0xe033,
    fontFamily: _os4,
  ); // home/demibold
  static const IconData musicNotes = IconData(
    0xe034,
    fontFamily: _os4,
  ); // music/demibold
  static const IconData video = IconData(
    0xe035,
    fontFamily: _os4,
  ); // movie/demibold
  static const IconData person = IconData(
    0xe036,
    fontFamily: _os4,
  ); // contacts/demibold
  static const IconData pause = IconData(
    0xe037,
    fontFamily: _os4,
  ); // pause/demibold
  static const IconData play = IconData(
    0xe038,
    fontFamily: _os4,
  ); // play/demibold
  static const IconData skipNext = PhosphorIconsFill.skipForward;
  static const IconData skipPrevious = PhosphorIconsFill.skipBack;
  static const IconData star = PhosphorIconsFill.star;
}
