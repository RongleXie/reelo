import 'package:flutter/animation.dart';

class ReeloMotion {
  const ReeloMotion._();

  static const fast = Duration(milliseconds: 120);
  static const standard = Duration(milliseconds: 180);
  static const page = Duration(milliseconds: 220);
  static const hero = Duration(milliseconds: 320);
  static const emphasized = Duration(milliseconds: 420);

  static const Curve enter = Curves.easeOutCubic;
  static const Curve exit = Curves.easeInCubic;
  static const Curve emphasis = Curves.easeOutBack;
}
