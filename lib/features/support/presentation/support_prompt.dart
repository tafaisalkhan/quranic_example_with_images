import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/ads/ad_service.dart';

enum SupportAction { rate, share, coffee, noAds }

const _packageName = 'com.quranmicexmpale.daily';
const _playUrl = 'https://play.google.com/store/apps/details?id=$_packageName';
const _coffeeProductId = 'cofee';
bool _shownThisSession = false;

Future<void> showRandomSupportPrompt(BuildContext context) async {
  if (!context.mounted) return;
  if (await AdsController.instance.consumeStreakAdFreeNotice()) {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.celebration_rounded, size: 42),
        title: const Text('4-Day Streak Reward!', textAlign: TextAlign.center),
        content: const Text(
          'You opened the app 4 days in a row. Enjoy ad-free reading for this session!',
          textAlign: TextAlign.center,
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Awesome!'),
          ),
        ],
      ),
    );
    return;
  }

  if (_shownThisSession || !context.mounted) return;
  final ads = AdsController.instance;
  final actions = <SupportAction>[
    if (!ads.appRated) SupportAction.rate,
    if (!ads.coffeePurchased) SupportAction.coffee,
    if (!ads.adsRemoved) SupportAction.noAds,
  ];
  if (actions.isEmpty) return;
  _shownThisSession = true;
  await showDialog<void>(
    context: context,
    builder: (_) =>
        _SupportDialog(action: actions[Random().nextInt(actions.length)]),
  );
}

class _SupportDialog extends StatefulWidget {
  const _SupportDialog({required this.action});
  final SupportAction action;

  @override
  State<_SupportDialog> createState() => _SupportDialogState();
}

class _SupportDialogState extends State<_SupportDialog> {
  final _store = InAppPurchase.instance;
  ProductDetails? _coffee;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    if (widget.action == SupportAction.coffee) unawaited(_loadCoffee());
  }

  Future<void> _loadCoffee() async {
    setState(() => _busy = true);
    try {
      if (!await _store.isAvailable()) throw StateError('Store unavailable');
      final response = await _store.queryProductDetails({_coffeeProductId});
      if (!mounted) return;
      setState(() {
        _coffee = response.productDetails
            .where((item) => item.id == _coffeeProductId)
            .firstOrNull;
        _message = _coffee == null ? 'Coffee support is unavailable.' : null;
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'Coffee support is unavailable.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _act() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      switch (widget.action) {
        case SupportAction.rate:
          await AdsController.instance.markAppRated();
          final market = Uri.parse('market://details?id=$_packageName');
          if (!await launchUrl(market, mode: LaunchMode.externalApplication)) {
            await launchUrl(
              Uri.parse(_playUrl),
              mode: LaunchMode.externalApplication,
            );
          }
          if (mounted) Navigator.pop(context);
        case SupportAction.share:
          await Share.share('Explore Quranic examples:\n$_playUrl');
          if (mounted) Navigator.pop(context);
        case SupportAction.coffee:
          final product = _coffee;
          if (product == null) throw StateError('Coffee unavailable');
          await _store.buyConsumable(
            purchaseParam: PurchaseParam(productDetails: product),
          );
          if (mounted) Navigator.pop(context);
        case SupportAction.noAds:
          final started = await AdsController.instance.buyRemoveAds();
          if (!started) {
            throw StateError(
              AdsController.instance.purchaseError ??
                  'Remove Ads is unavailable.',
            );
          }
          if (mounted) Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _message = error is StateError
              ? error.message.toString()
              : 'Could not complete this action.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final icon = switch (widget.action) {
      SupportAction.rate => Icons.star_rounded,
      SupportAction.share => Icons.ios_share_rounded,
      SupportAction.coffee => Icons.coffee_rounded,
      SupportAction.noAds => Icons.block_rounded,
    };
    final title = switch (widget.action) {
      SupportAction.rate => 'Enjoying Quranic Examples?',
      SupportAction.share => 'Share something meaningful.',
      SupportAction.coffee => 'A little coffee. A lot of support.',
      SupportAction.noAds => 'Keep your reading peaceful.',
    };
    final description = switch (widget.action) {
      SupportAction.rate => 'Leave an honest Google Play review.',
      SupportAction.share =>
        'Invite family and friends to explore Quranic examples.',
      SupportAction.coffee =>
        'Support continued development with an optional coffee.',
      SupportAction.noAds =>
        'Remove advertising permanently with one purchase.',
    };
    final label = switch (widget.action) {
      SupportAction.rate => 'Rate on Google Play',
      SupportAction.share => 'Share the app',
      SupportAction.coffee =>
        _coffee == null
            ? 'Currently unavailable'
            : 'Buy coffee · ${_coffee!.price}',
      SupportAction.noAds =>
        AdsController.instance.removeAdsPrice == null
            ? 'Remove Ads'
            : 'Remove Ads · ${AdsController.instance.removeAdsPrice}',
    };
    final available = widget.action != SupportAction.coffee || _coffee != null;
    return AlertDialog(
      icon: Icon(icon, size: 42, color: colors.primary),
      title: Text(title, textAlign: TextAlign.center),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(description, textAlign: TextAlign.center),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(_message!, style: TextStyle(color: colors.error)),
          ],
        ],
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Maybe later'),
        ),
        FilledButton.icon(
          onPressed: _busy || !available ? null : _act,
          icon: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(icon),
          label: Text(label),
        ),
      ],
    );
  }
}
