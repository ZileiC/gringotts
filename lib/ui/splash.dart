import 'package:flutter/material.dart';

import 'vault_intro.dart';

/// Vault-door intro gate (UI rework P0).
///
/// Replaces the old brand splash with the cinematic vault-door animation.
/// [child] (the tab shell) is mounted and laid out from the first frame; the
/// overlay plays the vault intro, then removes itself. No route is pushed, so
/// the app entry path is unchanged.
///
/// Accessibility: with `disableAnimations` the vault intro shows a static
/// frame briefly and fades out (DESIGN_T09 section 5).
class SplashGate extends StatefulWidget {
  const SplashGate({
    super.key,
    required this.child,
    this.holdDuration = hold,
    this.fadeDuration = fade,
  });

  final Widget child;

  /// Total intro duration (production).
  static const Duration hold = Duration(milliseconds: 1450);

  /// Skip fade-out length.
  static const Duration fade = Duration(milliseconds: 170);

  final Duration holdDuration;
  final Duration fadeDuration;

  /// Key of the intro overlay (integration evidence anchor).
  static const Key brandMomentKey = Key('splash_brand_moment');

  /// Key of the centred brand logo (kept for test compatibility).
  static const Key logoKey = Key('splash_logo');

  /// Key of the Playfair wordmark (kept for test compatibility).
  static const Key wordmarkKey = Key('splash_wordmark');

  /// Key of the splash fade transition (evidence anchor).
  static const Key fadeKey = Key('splash_fade');

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  bool _visible = true;

  void _onDone() {
    if (mounted && _visible) {
      setState(() => _visible = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Accessibility: no animated intro at all when animations are off.
    if (_visible && MediaQuery.of(context).disableAnimations) {
      _visible = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_visible)
          Positioned.fill(
            key: SplashGate.brandMomentKey,
            child: VaultIntro(onDone: _onDone),
          ),
      ],
    );
  }
}
