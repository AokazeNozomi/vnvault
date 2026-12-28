import 'dart:io';

bool get isWeb => false;
bool get isNative => true;
bool get isWindows => Platform.isWindows;
bool get isLinux => Platform.isLinux;
bool get isIOS => Platform.isIOS;
bool get isDesktop => isWindows || isLinux;
