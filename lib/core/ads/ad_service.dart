import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract final class AdIds {
  static const androidBanner = String.fromEnvironment('ADMOB_BANNER_ID');
  static const androidInterstitial = String.fromEnvironment(
    'ADMOB_INTERSTITIAL_ID',
  );
  static const androidRewarded = String.fromEnvironment('ADMOB_REWARDED_ID');

  static bool isValidUnitId(String id) {
    final trimmed = id.trim();
    if (!RegExp(r'^ca-app-pub-\d+/\d+$').hasMatch(trimmed)) return false;
    if (kReleaseMode && trimmed.contains('3940256099942544')) return false;
    return true;
  }

  static bool get hasProductionIds =>
      isValidUnitId(androidBanner) && isValidUnitId(androidInterstitial);
}

class AdsController extends ChangeNotifier {
  AdsController._();

  static final instance = AdsController._();
  static const removeAdsProductId = 'remove_ads';
  static const coffeeProductId = 'cofee';
  static const _entitlementKey = 'remove_ads_entitlement';
  static const _appRatedKey = 'support_app_rated';
  static const _coffeePurchasedKey = 'support_coffee_purchased';
  static const _streakDaysKey = 'open_streak_days';
  static const _lastOpenDateKey = 'last_open_date';
  static const _adFreeUntilUnixKey = 'ad_free_until_unix';
  static const _pendingStreakNoticeKey = 'pending_streak_ad_free_notice';
  static const _lastInterstitialUnixKey = 'ads_last_interstitial_unix';
  static const _lastRewardedUnixKey = 'ads_last_rewarded_unix';
  static const _hourlyTimestampsKey = 'ads_hourly_interstitial_timestamps';

  static const adsTemporarilySuspended = false;
  static const int streakRewardDays = 4;
  static const int _minInterstitialCooldownSec = 120;
  static const int _sessionWarmupSec = 60;
  static const int _postRewardedCooldownSec = 90;
  static const int _maxInterstitialsPerHour = 10;
  static const int _maxBackoffAttempts = 6;

  static bool get adsServingEnabled =>
      !adsTemporarilySuspended && AdIds.hasProductionIds;

  final Random _random = Random();
  final InAppPurchase _store = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSubscription;
  SharedPreferences? _preferences;
  ProductDetails? _removeAdsProduct;
  InterstitialAd? _interstitial;
  RewardedAd? _rewarded;
  Timer? _interstitialRetryTimer;
  Timer? _rewardedRetryTimer;

  final int _sessionStartUnix = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  int _openCount = 0;
  int _nextInterstitialAt = 3;
  int _lastInterstitialUnix = 0;
  int _lastRewardedUnix = 0;
  List<int> _hourlyInterstitialTimestamps = <int>[];
  int _interstitialBackoffAttempts = 0;
  int _rewardedBackoffAttempts = 0;

  bool _loadingInterstitial = false;
  bool _loadingRewarded = false;
  bool _rewardedReady = false;
  bool _privacyOptionsRequired = false;
  bool _initialized = false;
  bool _storeAvailable = false;
  bool _purchasePending = false;
  bool _adsRemoved = false;
  bool _appRated = false;
  bool _coffeePurchased = false;
  int _streakDays = 0;
  String _lastOpenDate = '';
  int _adFreeUntilUnix = 0;
  bool _sessionAdFree = false;
  bool _pendingStreakNotice = false;
  String? _purchaseError;

  static int _nowUnix() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static String _dateKey(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  bool get initialized => _initialized;
  bool get adsRemoved => _adsRemoved;
  bool get isStreakAdFreeActive =>
      _sessionAdFree || _adFreeUntilUnix > _nowUnix();
  bool get isAdFree => _adsRemoved || isStreakAdFreeActive;
  bool get appRated => _appRated;
  bool get coffeePurchased => _coffeePurchased;
  int get streakDays => _streakDays;
  bool get rewardedReady => _rewardedReady;
  bool get privacyOptionsRequired => _privacyOptionsRequired;
  bool get storeAvailable => _storeAvailable;
  bool get purchasePending => _purchasePending;
  bool get canPurchase =>
      _storeAvailable && _removeAdsProduct != null && !_purchasePending;
  String? get removeAdsPrice => _removeAdsProduct?.price;
  String? get purchaseError => _purchaseError;

  Future<void> initialize() async {
    if (_initialized) return;
    _preferences = await SharedPreferences.getInstance();
    _adsRemoved = _preferences?.getBool(_entitlementKey) ?? false;
    _appRated = _preferences?.getBool(_appRatedKey) ?? false;
    _coffeePurchased = _preferences?.getBool(_coffeePurchasedKey) ?? false;
    _streakDays = _preferences?.getInt(_streakDaysKey) ?? 0;
    _lastOpenDate = _preferences?.getString(_lastOpenDateKey) ?? '';
    _adFreeUntilUnix = _preferences?.getInt(_adFreeUntilUnixKey) ?? 0;
    _pendingStreakNotice =
        _preferences?.getBool(_pendingStreakNoticeKey) ?? false;
    _lastInterstitialUnix =
        _preferences?.getInt(_lastInterstitialUnixKey) ?? 0;
    _lastRewardedUnix = _preferences?.getInt(_lastRewardedUnixKey) ?? 0;

    final rawTimes =
        _preferences?.getStringList(_hourlyTimestampsKey) ?? const <String>[];
    final cutoff = _nowUnix() - 3600;
    _hourlyInterstitialTimestamps = rawTimes
        .map((e) => int.tryParse(e) ?? 0)
        .where((ts) => ts >= cutoff)
        .toList();

    await recordAppOpenStreak();

    _purchaseSubscription = _store.purchaseStream.listen(
      _handlePurchaseUpdates,
      onError: (Object error) {
        _purchasePending = false;
        _purchaseError = 'Purchase update failed. Please try again.';
        notifyListeners();
      },
    );

    _storeAvailable = await _store.isAvailable();
    if (_storeAvailable) {
      final response = await _store.queryProductDetails(const {
        removeAdsProductId,
      });
      if (response.productDetails.isNotEmpty) {
        _removeAdsProduct = response.productDetails.first;
      } else if (response.error != null) {
        _purchaseError = response.error!.message;
      } else {
        _purchaseError =
            'Product remove_ads is not active for this app in Google Play.';
      }
    } else {
      _purchaseError = 'Google Play purchases are unavailable.';
    }

    _initialized = true;
    notifyListeners();

    if (!kIsWeb && (adsServingEnabled || AdIds.isValidUnitId(AdIds.androidRewarded))) {
      _requestUmpAndStartAds();
    }

    if (_storeAvailable) {
      unawaited(restorePurchases(silent: true));
    }
  }

  Future<bool> recordAppOpenStreak() async {
    final prefs = _preferences ?? await SharedPreferences.getInstance();
    _preferences = prefs;
    final today = _dateKey(DateTime.now());
    if (_lastOpenDate == today) return false;

    final yesterday = _dateKey(DateTime.now().subtract(const Duration(days: 1)));
    _streakDays = (_lastOpenDate == yesterday) ? _streakDays + 1 : 1;
    _lastOpenDate = today;

    if (_streakDays >= streakRewardDays) {
      final now = _nowUnix();
      _adFreeUntilUnix = max(_adFreeUntilUnix, now) + 86400;
      _streakDays = 0;
      _pendingStreakNotice = true;
      await prefs.setInt(_adFreeUntilUnixKey, _adFreeUntilUnix);
      await prefs.setBool(_pendingStreakNoticeKey, true);
    }

    await prefs.setString(_lastOpenDateKey, _lastOpenDate);
    await prefs.setInt(_streakDaysKey, _streakDays);
    notifyListeners();
    return true;
  }

  Future<bool> consumeStreakAdFreeNotice() async {
    if (!_pendingStreakNotice) return false;
    _pendingStreakNotice = false;
    await _preferences?.setBool(_pendingStreakNoticeKey, false);
    return true;
  }

  Future<void> markAppRated() async {
    if (_appRated) return;
    _appRated = true;
    await _preferences?.setBool(_appRatedKey, true);
    notifyListeners();
  }

  Future<void> markCoffeePurchased() async {
    if (_coffeePurchased) return;
    _coffeePurchased = true;
    await _preferences?.setBool(_coffeePurchasedKey, true);
    notifyListeners();
  }

  void _requestUmpAndStartAds() {
    final params = ConsentRequestParameters();
    ConsentInformation.instance.requestConsentInfoUpdate(
      params,
      () async {
        await _syncPrivacyOptionsStatus();
        ConsentForm.loadAndShowConsentFormIfRequired((_) async {
          await _syncPrivacyOptionsStatus();
          if (await ConsentInformation.instance.canRequestAds()) {
            await _startMobileAds();
          }
        });
      },
      (_) async {
        await _syncPrivacyOptionsStatus();
        if (await ConsentInformation.instance.canRequestAds()) {
          await _startMobileAds();
        }
      },
    );
  }

  Future<void> _syncPrivacyOptionsStatus() async {
    try {
      final status =
          await ConsentInformation.instance.getPrivacyOptionsRequirementStatus();
      _privacyOptionsRequired =
          status == PrivacyOptionsRequirementStatus.required;
      notifyListeners();
    } catch (_) {}
  }

  void showPrivacyOptionsForm() {
    if (kIsWeb) return;
    ConsentForm.showPrivacyOptionsForm((_) {
      unawaited(_syncPrivacyOptionsStatus());
    });
  }

  Future<void> _startMobileAds() async {
    await MobileAds.instance.initialize();
    _resetThreshold();
    if (!isAdFree && adsServingEnabled) {
      _loadInterstitial();
    }
    _loadRewarded();
    notifyListeners();
  }

  Future<bool> buyRemoveAds() async {
    final product = _removeAdsProduct;
    if (!_storeAvailable || product == null || _purchasePending) return false;
    _purchasePending = true;
    _purchaseError = null;
    notifyListeners();
    try {
      final started = await _store.buyNonConsumable(
        purchaseParam: PurchaseParam(productDetails: product),
      );
      if (!started) {
        _purchasePending = false;
        _purchaseError = 'The Google Play purchase screen could not open.';
        notifyListeners();
      }
      return started;
    } catch (error) {
      _purchasePending = false;
      _purchaseError = 'Unable to start purchase: $error';
      notifyListeners();
      return false;
    }
  }

  Future<void> restorePurchases({bool silent = false}) async {
    if (!_storeAvailable || _purchasePending) return;
    if (!silent) {
      _purchasePending = true;
      _purchaseError = null;
      notifyListeners();
    }
    try {
      await _store.restorePurchases();
    } catch (error) {
      _purchasePending = false;
      if (!silent) _purchaseError = 'Unable to restore purchases: $error';
      notifyListeners();
    } finally {
      if (!silent && !_adsRemoved) {
        _purchasePending = false;
        notifyListeners();
      }
    }
  }

  Future<void> _handlePurchaseUpdates(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      if (purchase.productID == coffeeProductId) {
        if (purchase.status == PurchaseStatus.purchased ||
            purchase.status == PurchaseStatus.restored) {
          await markCoffeePurchased();
        }
        if (purchase.pendingCompletePurchase) {
          await _store.completePurchase(purchase);
        }
        continue;
      }

      if (purchase.productID != removeAdsProductId) continue;

      switch (purchase.status) {
        case PurchaseStatus.pending:
          _purchasePending = true;
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          if (await _verifyPurchase(purchase)) {
            await _grantRemoveAds();
          } else {
            _purchaseError = 'Google Play could not verify this purchase.';
          }
          _purchasePending = false;
        case PurchaseStatus.error:
          _purchasePending = false;
          _purchaseError = purchase.error?.message ?? 'Purchase failed.';
        case PurchaseStatus.canceled:
          _purchasePending = false;
      }

      if (purchase.pendingCompletePurchase) {
        await _store.completePurchase(purchase);
      }
    }
    notifyListeners();
  }

  Future<bool> _verifyPurchase(PurchaseDetails purchase) async {
    return purchase.productID == removeAdsProductId &&
        purchase.verificationData.serverVerificationData.isNotEmpty;
  }

  Future<void> _grantRemoveAds() async {
    if (_adsRemoved) return;
    _adsRemoved = true;
    await _preferences?.setBool(_entitlementKey, true);
    _interstitial?.dispose();
    _interstitial = null;
    _interstitialRetryTimer?.cancel();
    _loadingInterstitial = false;
    notifyListeners();
  }

  void _resetThreshold() {
    _openCount = 0;
    _nextInterstitialAt = 3 + _random.nextInt(2);
  }

  void _scheduleInterstitialRetry() {
    if (_interstitialBackoffAttempts >= _maxBackoffAttempts || isAdFree) return;
    _interstitialBackoffAttempts++;
    final exp = min(_interstitialBackoffAttempts - 1, 5);
    final delaySec = min(64, 1 << (exp + 1));
    _interstitialRetryTimer?.cancel();
    _interstitialRetryTimer = Timer(Duration(seconds: delaySec), () {
      _loadInterstitial();
    });
  }

  void _loadInterstitial() {
    if (!adsServingEnabled || isAdFree) return;
    if (_loadingInterstitial || _interstitial != null) return;
    _loadingInterstitial = true;
    InterstitialAd.load(
      adUnitId: AdIds.androidInterstitial,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _loadingInterstitial = false;
          _interstitialBackoffAttempts = 0;
          if (isAdFree) {
            ad.dispose();
          } else {
            _interstitial = ad;
          }
        },
        onAdFailedToLoad: (_) {
          _loadingInterstitial = false;
          _interstitial = null;
          _scheduleInterstitialRetry();
        },
      ),
    );
  }

  void _scheduleRewardedRetry() {
    if (_rewardedBackoffAttempts >= _maxBackoffAttempts) return;
    _rewardedBackoffAttempts++;
    final exp = min(_rewardedBackoffAttempts - 1, 5);
    final delaySec = min(64, 1 << (exp + 1));
    _rewardedRetryTimer?.cancel();
    _rewardedRetryTimer = Timer(Duration(seconds: delaySec), () {
      _loadRewarded();
    });
  }

  void _loadRewarded() {
    if (kIsWeb || _loadingRewarded || _rewarded != null) return;
    if (!AdIds.isValidUnitId(AdIds.androidRewarded)) return;
    _loadingRewarded = true;
    RewardedAd.load(
      adUnitId: AdIds.androidRewarded,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: (ad) {
          _loadingRewarded = false;
          _rewardedBackoffAttempts = 0;
          _rewarded = ad;
          _rewardedReady = true;
          notifyListeners();
        },
        onAdFailedToLoad: (_) {
          _loadingRewarded = false;
          _rewarded = null;
          _rewardedReady = false;
          notifyListeners();
          _scheduleRewardedRetry();
        },
      ),
    );
  }

  Future<void> _grant24HoursAdFree() async {
    final now = _nowUnix();
    _sessionAdFree = true;
    _lastRewardedUnix = now;
    _interstitial?.dispose();
    _interstitial = null;
    await _preferences?.setInt(_lastRewardedUnixKey, _lastRewardedUnix);
    notifyListeners();
  }

  Future<void> showRewardedAdFor24hAdFree(BuildContext context) async {
    final ad = _rewarded;
    if (kIsWeb || ad == null) {
      _loadRewarded();
      return;
    }
    _rewarded = null;
    _rewardedReady = false;
    notifyListeners();
    final messenger = ScaffoldMessenger.maybeOf(context);

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (shownAd) {
        shownAd.dispose();
        _loadRewarded();
      },
      onAdFailedToShowFullScreenContent: (failedAd, _) {
        failedAd.dispose();
        _scheduleRewardedRetry();
      },
    );

    await ad.show(
      onUserEarnedReward: (shownAd, reward) async {
        await _grant24HoursAdFree();
        messenger?.showSnackBar(
          const SnackBar(
            content: Text('Ad-free reading unlocked for this session!'),
          ),
        );
      },
    );
  }

  Future<void> _savePacing() async {
    await _preferences?.setInt(_lastInterstitialUnixKey, _lastInterstitialUnix);
    await _preferences?.setStringList(
      _hourlyTimestampsKey,
      _hourlyInterstitialTimestamps.map((e) => e.toString()).toList(),
    );
  }

  @override
  void dispose() {
    unawaited(_purchaseSubscription?.cancel());
    _interstitialRetryTimer?.cancel();
    _rewardedRetryTimer?.cancel();
    _interstitial?.dispose();
    _rewarded?.dispose();
    super.dispose();
  }

  void beforeExampleNavigation(VoidCallback navigate) {
    if (isAdFree || !adsServingEnabled) {
      navigate();
      return;
    }
    _openCount++;
    final ad = _interstitial;
    final now = _nowUnix();
    final cutoff = now - 3600;
    _hourlyInterstitialTimestamps =
        _hourlyInterstitialTimestamps.where((ts) => ts >= cutoff).toList();

    final warmingUp = (now - _sessionStartUnix) < _sessionWarmupSec;
    final coolingDown = _lastInterstitialUnix > 0 &&
        (now - _lastInterstitialUnix) < _minInterstitialCooldownSec;
    final postRewarded = _lastRewardedUnix > 0 &&
        (now - _lastRewardedUnix) < _postRewardedCooldownSec;

    if (_openCount < _nextInterstitialAt ||
        ad == null ||
        warmingUp ||
        coolingDown ||
        postRewarded ||
        _hourlyInterstitialTimestamps.length >= _maxInterstitialsPerHour) {
      _loadInterstitial();
      navigate();
      return;
    }

    _interstitial = null;
    _lastInterstitialUnix = now;
    _hourlyInterstitialTimestamps.add(now);
    unawaited(_savePacing());
    _resetThreshold();
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (shownAd) {
        shownAd.dispose();
        _loadInterstitial();
        navigate();
      },
      onAdFailedToShowFullScreenContent: (failedAd, _) {
        failedAd.dispose();
        _scheduleInterstitialRetry();
        navigate();
      },
    );
    ad.show();
  }
}

class AdBannerSlot extends StatefulWidget {
  const AdBannerSlot({super.key});

  @override
  State<AdBannerSlot> createState() => _AdBannerSlotState();
}

class _AdBannerSlotState extends State<AdBannerSlot> {
  BannerAd? _ad;
  bool _loaded = false;
  int _retryAttempts = 0;
  Timer? _retryTimer;
  AdsController get _controller => AdsController.instance;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncAdState);
    _syncAdState();
  }

  void _syncAdState() {
    if (_controller.isAdFree || !AdsController.adsServingEnabled) {
      _retryTimer?.cancel();
      _ad?.dispose();
      _ad = null;
      if (mounted) setState(() => _loaded = false);
      return;
    }
    if (_controller.initialized && _ad == null) _loadBanner();
  }

  void _loadBanner() {
    if (!mounted || _controller.isAdFree || !AdsController.adsServingEnabled) {
      return;
    }
    final ad = BannerAd(
      adUnitId: AdIds.androidBanner,
      request: const AdRequest(),
      size: AdSize.banner,
      listener: BannerAdListener(
        onAdLoaded: (_) {
          _retryAttempts = 0;
          if (mounted && !_controller.isAdFree) {
            setState(() => _loaded = true);
          }
        },
        onAdFailedToLoad: (failedAd, _) {
          failedAd.dispose();
          if (identical(_ad, failedAd)) _ad = null;
          if (_retryAttempts < 4 && mounted && !_controller.isAdFree) {
            final delaySec = 3 * (1 << _retryAttempts);
            _retryAttempts++;
            _retryTimer?.cancel();
            _retryTimer = Timer(Duration(seconds: delaySec), _loadBanner);
          }
        },
      ),
    );
    _ad = ad;
    ad.load();
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _controller.removeListener(_syncAdState);
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _ad;
    if (_controller.isAdFree ||
        !AdsController.adsServingEnabled ||
        !_loaded ||
        ad == null) {
      return const SizedBox.shrink();
    }
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: SizedBox(
        height: ad.size.height.toDouble(),
        child: Center(
          child: SizedBox(
            width: ad.size.width.toDouble(),
            height: ad.size.height.toDouble(),
            child: AdWidget(ad: ad),
          ),
        ),
      ),
    );
  }
}
