import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../app/app_flavor.dart';

const _purchasedKey = 'feloosy_pro_purchased';

/// Lifetime one-time purchase product ID.
const kProductLifetime = 'feloosy_pro_lifetime';
const kProProductIds = {kProductLifetime};

/// Store outcomes the paywall surfaces to the user. A successful purchase is
/// reported through the provider's state instead.
enum PurchaseEvent { pending, failed }

final purchaseProvider =
    AsyncNotifierProvider<PurchaseNotifier, bool>(PurchaseNotifier.new);

class PurchaseNotifier extends AsyncNotifier<bool> {
  static const _storage = FlutterSecureStorage();
  StreamSubscription<List<PurchaseDetails>>? _sub;
  final _events = StreamController<PurchaseEvent>.broadcast();

  /// Pending (e.g. carrier billing / cash payment awaiting confirmation) and
  /// failed purchases — `buy()` returns as soon as the store sheet opens, so
  /// these only arrive later on the purchase stream.
  Stream<PurchaseEvent> get events => _events.stream;

  @override
  Future<bool> build() async {
    if (AppFlavor.isDev) return true;

    _sub?.cancel();
    _sub = InAppPurchase.instance.purchaseStream.listen(_onPurchaseUpdate);
    ref.onDispose(() => _sub?.cancel());

    if (await _readStorage()) return true;

    // Silent background restore on Android only (a local Play Billing query).
    // On iOS restorePurchases() can pop an Apple ID sign-in prompt, so it is
    // only run when the user taps "Restore" on the paywall.
    if (Platform.isAndroid) InAppPurchase.instance.restorePurchases();

    return false;
  }

  Future<bool> _readStorage() async {
    final val = await _storage.read(key: _purchasedKey);
    return val == 'true';
  }

  Future<void> _onPurchaseUpdate(List<PurchaseDetails> purchases) async {
    for (final p in purchases) {
      if (!kProProductIds.contains(p.productID)) continue;
      if (p.status == PurchaseStatus.purchased ||
          p.status == PurchaseStatus.restored) {
        await _storage.write(key: _purchasedKey, value: 'true');
        state = const AsyncData(true);
      } else if (p.status == PurchaseStatus.pending) {
        _events.add(PurchaseEvent.pending);
      } else if (p.status == PurchaseStatus.error) {
        _events.add(PurchaseEvent.failed);
      }
      if (p.pendingCompletePurchase) {
        await InAppPurchase.instance.completePurchase(p);
      }
    }
  }

  /// Returns the localized price for the lifetime product, or null.
  Future<String?> fetchPrice() async {
    try {
      final response =
          await InAppPurchase.instance.queryProductDetails(kProProductIds);
      return response.productDetails.firstOrNull?.price;
    } catch (_) {
      return null;
    }
  }

  Future<void> buy() async {
    final available = await InAppPurchase.instance.isAvailable();
    if (!available) throw Exception('Store not available');

    final response =
        await InAppPurchase.instance.queryProductDetails(kProProductIds);
    final product = response.productDetails.firstOrNull;
    if (product == null) throw Exception('Product not found in store');

    await InAppPurchase.instance.buyNonConsumable(
      purchaseParam: PurchaseParam(productDetails: product),
    );
  }

  Future<void> restore() async {
    await InAppPurchase.instance.restorePurchases();
  }
}
