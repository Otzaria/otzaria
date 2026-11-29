import 'package:otzaria/core/windowing/device_chrome.dart';

const interfaceScalePercentages = [100, 125, 150];

int resolveInterfaceScalePercent(Object? value) =>
    value is int && interfaceScalePercentages.contains(value) ? value : 100;

double interfaceScaleFactor(int percent) =>
    DeviceChrome.isMobile ? 1 : resolveInterfaceScalePercent(percent) / 100;
