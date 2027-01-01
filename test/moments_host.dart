// The app's looks, with the real faces, for the moment card's tests and shots.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';

enum MomentLook {
  glass,
  m3Light,
  m3Dark;

  bool get isGlass => this == MomentLook.glass;
}

ThemeData momentTheme(MomentLook look) => switch (look) {
      MomentLook.glass => GlassTheme.build(const Color(0xFF6C8CFF)),
      _ => M3Theme.build(
          scheme: schemeFromSeed(M3Color.fallbackSeed,
              look == MomentLook.m3Light ? Brightness.light : Brightness.dark),
          black: false),
    };

Widget momentApp(MomentLook look,
        {required Widget home, double scale = 1, bool reduced = false}) =>
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: momentTheme(look),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale), disableAnimations: reduced),
        child: child!,
      ),
      home: Material(
        color: look.isGlass ? const Color(0xFF101014) : null,
        child: home,
      ),
    );

Future<void> loadMomentFonts() async {
  Future<void> load(String family, List<Future<ByteData>> faces) async {
    final loader = FontLoader(family);
    faces.forEach(loader.addFont);
    await loader.load();
  }

  await load('Google Sans Flex',
      [rootBundle.load('assets/m3_fonts/GoogleSansFlex.ttf')]);
  // google_fonts' names for the bundled faces the glass styles ask for.
  for (final (name, file) in const [
    ('regular', 'Regular'),
    ('500', 'Medium'),
    ('600', 'SemiBold'),
    ('700', 'Bold'),
  ]) {
    await load('PlusJakartaSans_$name', [
      rootBundle.load('assets/google_fonts/PlusJakartaSans-$file.ttf'),
    ]);
  }
  var dir = File(Platform.resolvedExecutable).parent;
  while (!Directory('${dir.path}/artifacts/material_fonts').existsSync() &&
      dir.parent.path != dir.path) {
    dir = dir.parent;
  }
  final icons =
      File('${dir.path}/artifacts/material_fonts/MaterialIcons-Regular.otf');
  await load('MaterialIcons',
      [Future.value(icons.readAsBytesSync().buffer.asByteData())]);
}
