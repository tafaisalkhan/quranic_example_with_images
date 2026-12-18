import 'dart:math';
import 'package:flutter/material.dart';

import '../../../core/ads/ad_service.dart';
import '../../../core/content/repositories.dart';
import '../../../core/engagement/engagement_controller.dart';
import '../../../core/settings/language_controller.dart';
import '../../../core/update/app_update_service.dart';
import '../../examples/presentation/examples_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../support/presentation/support_prompt.dart';

class HomeMenuScreen extends StatefulWidget {
  const HomeMenuScreen({
    super.key,
    required this.languages,
    required this.engagement,
    required this.examples,
    required this.quran,
    required this.translations,
  });

  final LanguageController languages;
  final EngagementController engagement;
  final ExampleRepository examples;
  final QuranRepository quran;
  final QuranTranslationRepository translations;

  @override
  State<HomeMenuScreen> createState() => _HomeMenuScreenState();
}

class _HomeMenuScreenState extends State<HomeMenuScreen> {
  String _bgImage = 'assets/images/examples/background.png';

  @override
  void initState() {
    super.initState();
    _pickRandomBackground();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (!mounted) return;
      final updateShown = await showUpdatePromptIfAvailable(context);
      if (mounted && !updateShown) await showRandomSupportPrompt(context);
    });
  }

  Future<void> _pickRandomBackground() async {
    try {
      final list = await widget.examples.getExamples();
      final images = list.map((e) => e.image).where((p) => p.isNotEmpty).toList();
      if (images.isNotEmpty && mounted) {
        setState(() {
          _bgImage = images[Random().nextInt(images.length)];
        });
      }
    } catch (_) {}
  }

  void _openExamples(BuildContext context, {bool favoritesOnly = false}) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ExamplesScreen(
          languages: widget.languages,
          engagement: widget.engagement,
          examples: widget.examples,
          quran: widget.quran,
          translations: widget.translations,
          initialFavoritesOnly: favoritesOnly,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        bottomNavigationBar: const SafeArea(top: false, child: AdBannerSlot()),
        body: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 500),
              child: Image.asset(
                _bgImage,
                key: ValueKey(_bgImage),
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x55042320), Color(0xBB041C18)],
                ),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    const SizedBox(height: 20),
                    const Text(
                      'Quranic Example',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Color(0xFFFFF4DE),
                        fontFamily: 'sans-serif-black',
                        fontSize: 42,
                        height: 1.05,
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.w900,
                        shadows: [
                          Shadow(
                            color: Color(0xFF082B5B),
                            offset: Offset(0, 3),
                            blurRadius: 2,
                          ),
                          Shadow(
                            color: Color(0xAA000000),
                            offset: Offset(0, 8),
                            blurRadius: 14,
                          ),
                        ],
                      ),
                    ),
                    const Spacer(flex: 2),
                    _MenuButton(
                      icon: Icons.auto_stories_rounded,
                      label: 'Quranic Examples',
                      onPressed: () => _openExamples(context),
                    ),
                    const SizedBox(height: 14),
                    _MenuButton(
                      icon: Icons.favorite_rounded,
                      label: 'Favorites',
                      onPressed: () =>
                          _openExamples(context, favoritesOnly: true),
                    ),
                    const SizedBox(height: 14),
                    _MenuButton(
                      icon: Icons.settings_rounded,
                      label: 'Settings',
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              SettingsScreen(languages: widget.languages),
                        ),
                      ),
                    ),
                    ListenableBuilder(
                      listenable: AdsController.instance,
                      builder: (context, _) {
                        final ads = AdsController.instance;
                        if (!ads.rewardedReady || ads.isAdFree) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: _MenuButton(
                            icon: Icons.play_circle_filled_rounded,
                            label: 'Watch Ad · Ad-Free Session',
                            onPressed: () =>
                                ads.showRewardedAdFor24hAdFree(context),
                          ),
                        );
                      },
                    ),
                    const Spacer(),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
}

class _MenuButton extends StatelessWidget {
  const _MenuButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        height: 62,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xE60E5A4C), Color(0xEB07332B)],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0x99D4AF37), width: 1.2),
          boxShadow: const [
            BoxShadow(
              color: Color(0x55000000),
              offset: Offset(0, 8),
              blurRadius: 16,
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: const Color(0x26D4AF37),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0x66D4AF37)),
                    ),
                    child: Icon(icon, color: const Color(0xFFFFE082), size: 22),
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: .3,
                        shadows: [
                          Shadow(
                            color: Color(0x66000000),
                            offset: Offset(0, 2),
                            blurRadius: 2,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.arrow_forward_ios_rounded,
                    color: Color(0xDDFFFFFF),
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
