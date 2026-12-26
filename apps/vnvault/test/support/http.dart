import 'dart:io';

/// Flutter normally replaces HTTP requests with a 400 response in widget tests.
/// Use this override only for local loopback fixtures.
class LoopbackHttpOverrides extends HttpOverrides {}
